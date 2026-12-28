import AppKit
import ApplicationServices
import Observation
import ServiceManagement
import KnockCore

struct LogEntry: Identifiable {
    let id = UUID()
    let time = Date()
    let text: String
}

/// Guided setup, one prompt at a time, like Touch ID: "Knock twice on the
/// left", each knock lights a dot, a check and a short pause, then the next
/// prompt. It learns from real double knocks, so follow-up knocks and the
/// user's own rhythm are part of what it learns.
struct CalibrationSession: Equatable {
    struct Prompt: Equatable {
        let side: Side
        let count: Int
        var title: String { "Knock twice on the \(side.rawValue)" }
    }

    enum Feedback: Equatable {
        case accepted
        case wrongCount(heard: Int, wanted: Int)
        /// A knock in the pattern looked like the other side.
        case wrongSide(wanted: Side)
        /// The final check found patterns with stray knocks; they're asked again.
        case redo(count: Int)
    }

    enum Outcome: Equatable { case heard, paused, finished }

    struct Attempt: Equatable {
        let prompt: Prompt
        let knocks: [Tap]
    }

    /// Five doubles a side, alternating, so neither side is taught all at once.
    static let prompts: [Prompt] = (0..<10).map { .init(side: $0 % 2 == 0 ? .left : .right, count: 2) }
    /// Quiet that ends an attempt. Generous, since the user's rhythm isn't known
    /// yet; some people leave over a second between knocks.
    static let attemptGap = 1.2
    /// After each accepted prompt, knocks are ignored this long (and until they
    /// stop), so the chime, rattle or a knock still in rhythm can't start the next one.
    static let pause = 0.9
    /// A knock this sure (log-odds) of the other side is a wrong-side knock.
    static let wrongSideScore = 3.0
    /// Checking as you go only once the sides already separate this well.
    static let checkFromAccuracy = 0.9
    /// Final check rounds before accepting what there is.
    static let maxRedoRounds = 2

    private(set) var attempts: [Attempt] = []
    private(set) var queue: [Prompt] = CalibrationSession.prompts
    /// Knocks heard in the current attempt.
    private(set) var heard: [Tap] = []
    private(set) var feedback: Feedback?
    private(set) var pauseUntil = -Double.infinity
    private(set) var redoRounds = 0
    private(set) var isDone = false
    private(set) var result: SideModel?
    private(set) var suggestedThreshold: Double?
    private(set) var suggestedGap: Double?
    /// The median taught knock, in g.
    private(set) var knockStrength: Double?

    var left: [Tap] { attempts.filter { $0.prompt.side == .left }.flatMap(\.knocks) }
    var right: [Tap] { attempts.filter { $0.prompt.side == .right }.flatMap(\.knocks) }
    var index: Int { attempts.count }
    var total: Int { attempts.count + queue.count }
    var prompt: Prompt? { isDone ? nil : queue.first }

    mutating func add(_ tap: Tap) -> Outcome {
        if isDone { return .finished }
        if tap.time < pauseUntil {
            pauseUntil = tap.time + Self.pause  // still knocking: wait for real quiet
            return .paused
        }
        if feedback != .accepted { feedback = nil }
        heard.append(tap)
        return .heard
    }

    /// Whether knocks are being ignored between prompts.
    func isPausing(at now: Double) -> Bool { now < pauseUntil }

    /// Call regularly. Closes an attempt after a quiet gap, returning how it
    /// went, and clears the check once the pause is over.
    @discardableResult
    mutating func poll(now: Double) -> Feedback? {
        if feedback == .accepted, now >= pauseUntil { feedback = nil }
        guard let prompt, let last = heard.last, now - last.time > Self.attemptGap else { return nil }
        let counted = CountRule.standard.knocks(heard)
        heard.removeAll()
        // Any count a trigger takes is fine; a third hit is often the hand
        // coming to rest. No pause after a miss: the attempt already ended in
        // quiet, and a quick retry must count.
        guard TriggerSlot.knockCounts.contains(counted.count) else {
            feedback = .wrongCount(heard: counted.count, wanted: prompt.count)
            return feedback
        }
        // Learn from the asked knocks only; later hits carry the rocking of the first ones.
        let knocks = Array(counted.prefix(prompt.count))
        if looksLikeOtherSide(knocks, wanted: prompt.side) {
            feedback = .wrongSide(wanted: prompt.side)
            return feedback
        }
        attempts.append(Attempt(prompt: prompt, knocks: knocks))
        queue.removeFirst()
        pauseUntil = now + Self.pause
        feedback = .accepted
        if queue.isEmpty { verify() }
        return feedback
    }

    /// Checks a new pattern against what's been taught so far, once that's
    /// already good enough to judge by.
    private func looksLikeOtherSide(_ knocks: [Tap], wanted side: Side) -> Bool {
        guard let model = SideModel.train(left: left, right: right),
              model.accuracy >= Self.checkFromAccuracy else { return false }
        // A few patterns in, scores run large, so a knock only counts as the
        // other side if it reads that way about half as surely as your taught
        // knocks read as their own side. The final check catches subtler strays.
        let own = (left.map { model.score($0) } + right.map { -model.score($0) }).sorted()
        let bar = max(Self.wrongSideScore, own[own.count / 2] * 0.5)
        let sign: Double = side == .left ? 1 : -1
        return knocks.contains { model.score($0) * sign <= -bar }
    }

    /// Final check. Each knock is classified by a model taught on every other
    /// knock; a pattern with a knock on the wrong side is asked again, so the
    /// model only learns knocks that are really yours on that side.
    private mutating func verify() {
        let strays = attempts.indices.filter { a in
            attempts[a].knocks.indices.contains { k in
                let knock = attempts[a].knocks[k]
                let others = attempts.indices.flatMap { i in
                    attempts[i].knocks.indices.filter { i != a || $0 != k }.map { (attempts[i].prompt.side, attempts[i].knocks[$0]) }
                }
                let l = others.filter { $0.0 == .left }.map(\.1)
                let r = others.filter { $0.0 == .right }.map(\.1)
                guard let model = SideModel.train(left: l, right: r) else { return false }
                let sign: Double = attempts[a].prompt.side == .left ? 1 : -1
                return model.score(knock) * sign < 0
            }
        }
        guard !strays.isEmpty, redoRounds < Self.maxRedoRounds else {
            finish()
            return
        }
        redoRounds += 1
        queue = strays.map { attempts[$0].prompt }
        attempts = attempts.indices.filter { !strays.contains($0) }.map { attempts[$0] }
        feedback = .redo(count: strays.count)
    }

    private mutating func finish() {
        isDone = true
        result = SideModel.train(left: left, right: right)
        let strengths = (left + right).map(\.magnitude).sorted()
        if !strengths.isEmpty {
            // 40% of a soft-ish knock: catches your knocks, skips light bumps.
            let soft = strengths[strengths.count / 5]
            suggestedThreshold = min(max(soft * 0.4, Sensitivity.light), Sensitivity.firm)
            knockStrength = strengths[strengths.count / 2]
        }
        let intervals = attempts.flatMap { a in zip(a.knocks.dropFirst(), a.knocks).map { $0.time - $1.time } }
        if let slowest = intervals.max() {
            // Your slowest gap between knocks, with room to spare.
            suggestedGap = min(max(slowest * 1.4, 0.45), 1.0)
        }
    }
}

/// What the popover shows of a report from the service.
struct SensorState: Equatable {
    let isOK: Bool
    let isMoving: Bool
    /// Readings a second, to the nearest 50, so it holds still.
    let rate: Int

    init(_ status: SensorStatus) {
        isOK = status.sensorOK
        isMoving = status.moving
        rate = Int((status.accelRate / 50).rounded() * 50)
    }
}

@Observable
final class AppModel {
    static let shared = AppModel(pointerIdle: InputMonitor.pointerIdle)

    var config: AppConfig {
        didSet {
            guard config != oldValue else { return }
            saveConfiguration(config)
            grouper.reset()
            grouper.maxGap = config.maxGap
            if config.enabled != oldValue.enabled { daemonError = nil }  // the service starts over
        }
    }

    var connected = false {
        didSet { if !connected { grouper.reset() } }
    }
    /// The service's latest report. One comes ten times a second, so nothing on
    /// screen reads it: SwiftUI would lay out the whole popover for each, even a
    /// closed one, and that took 9% of a CPU core. Views get `sensor`.
    @ObservationIgnored var status: SensorStatus? {
        didSet {
            if status?.moving == true { lastMoved = latestTime }
            if status?.sensorOK != true || status?.moving == true { grouper.reset() }
            let new = status.map(SensorState.init)
            if new != sensor { sensor = new }
        }
    }
    private(set) var sensor: SensorState?
    var daemonError: String? {
        didSet { if daemonError != nil { grouper.reset() } }
    }
    var serviceNeedsUpdate = false {
        didSet { if serviceNeedsUpdate { grouper.reset() } }
    }
    var lastSlot: TriggerSlot?
    var lastTapSide: Side?
    var tapPulse = 0
    var flash = false
    var log: [LogEntry] = []
    /// Why the last knocks did nothing. Only while the popover is open, for
    /// someone trying it out: bumps on the desk shouldn't leave messages behind.
    private var hint: String?
    /// The line under the triggers: that, or the last thing that happened.
    var message: String? { hint ?? log.last?.text }
    var accessibilityTrusted = AXIsProcessTrusted()
    var calibration: CalibrationSession?
    var shortcutNames: [String] = []
    var loadingShortcuts = false
    var runningSlots: Set<TriggerSlot> = []
    var isPopoverOpen = false {
        didSet {
            guard isPopoverOpen != oldValue else { return }
            grouper.reset()
            hint = nil
            if !isPopoverOpen, calibration?.isDone == true { calibration = nil }  // seen the result
        }
    }
    var isEditingAppCommand = false {
        didSet { if isEditingAppCommand != oldValue { grouper.reset() } }
    }

    private var isChoosingCommand: Bool { isPopoverOpen && isEditingAppCommand }

    @ObservationIgnored private let saveConfiguration: (AppConfig) -> Void
    @ObservationIgnored private let runAction: (TriggerAction, @escaping (String?) -> Void) -> Void
    @ObservationIgnored private var grouper = PatternGrouper(minCount: TriggerSlot.knockCounts.lowerBound,
                                                             maxCount: TriggerSlot.knockCounts.upperBound)
    @ObservationIgnored private var recentInput: [Double] = []
    /// Seconds since the pointer last moved.
    @ObservationIgnored private let pointerIdle: () -> Double
    /// Knocks before this time are ignored: the action's own sound and the
    /// user's follow-through shake the chassis right after a trigger fires.
    @ObservationIgnored private var quietUntil = -Double.infinity
    /// Latest knock or tick time, on the same clock as knock timestamps.
    @ObservationIgnored private var latestTime = -Double.infinity
    /// Since when teaching has been going on behind a closed popover.
    @ObservationIgnored private var teachingHiddenSince: Double?
    /// When the sensor last said the Mac was moving.
    @ObservationIgnored private var lastMoved = -Double.infinity

    /// Picking the Mac up, setting it down or shifting it on your lap ends in
    /// bumps. A pattern starting this soon after the Mac moved does nothing.
    static let settleAfterMoving = 2.0
    /// A stray click closes the popover, so teaching waits this long to be
    /// picked up again. Then it's given up, or knocks would stay off for good.
    static let abandonTeachingAfter = 60.0
    /// How long after a trigger fires, and after its action finishes, knocks are ignored.
    static let cooldownAfterFire = 1.2
    static let cooldownAfterAction = 0.8
    /// A pattern whose side is less certain than this does nothing, so a
    /// muddled knock never runs the other side's action.
    static let minSideConfidence = 0.8
    /// Knocks must tip the Mac at least this much like the ones you taught on
    /// that side. In the log, bumps that tipped it neither way ran the right's
    /// action at 0.20 to 0.27. The least alike of 29 real doubles was 0.41.
    static let minLikeness = 0.4
    /// Bumps from typing, shifting the Mac or setting something down are mostly
    /// softer than a deliberate knock. A pattern's strongest knock must reach
    /// this share of your usual knock, and every knock in it the smaller share.
    static let minPeakShare = 0.8
    static let minKnockShare = 0.5
    /// A hand leaving or landing on the keys or trackpad bumps the Mac too. So
    /// both must be left alone this long before the first knock, and until this
    /// long after the last: someone who knocked waits to see it work.
    static let handsOffBefore = 0.35
    static let handsOffAfter = 0.4
    @ObservationIgnored private let client = DaemonClient()
    @ObservationIgnored private let sendToService: ((ClientMessage) -> Void)?
    /// What the service was last told.
    @ObservationIgnored private var told: ClientMessage?
    @ObservationIgnored private var timers: [Timer] = []
    @ObservationIgnored private var inputMonitor: InputMonitor?

    init(config: AppConfig = .load(), startServices: Bool = true,
         saveConfiguration: @escaping (AppConfig) -> Void = { $0.save() },
         sendToService: ((ClientMessage) -> Void)? = nil,
         pointerIdle: @escaping () -> Double = { .infinity },
         runAction: @escaping (TriggerAction, @escaping (String?) -> Void) -> Void = ActionRunner.run) {
        self.saveConfiguration = saveConfiguration
        self.runAction = runAction
        self.sendToService = sendToService
        self.pointerIdle = pointerIdle
        var loaded = config
        if let left = loaded.calibrationLeft, let right = loaded.calibrationRight,
           let retrained = SideModel.train(savedLeft: left, savedRight: right), retrained != loaded.sideModel {
            // Pick up classifier improvements without recalibrating.
            loaded.sideModel = retrained
            saveConfiguration(loaded)
        }
        self.config = loaded
        grouper.maxGap = loaded.maxGap

        guard startServices else { return }

        client.onMessage = { [weak self] in self?.handle($0) }
        client.onConnectionChange = { [weak self] up in
            guard let self else { return }
            self.connected = up
            self.told = nil
            if up { self.syncService() } else { self.status = nil }
        }
        client.start()

        setUpLoginItemOnce()
        installInputMonitor()
        every(0.1) { [weak self] in self?.tick() }
        every(2) { [weak self] in self?.refreshTrust() }
        reloadShortcuts()
    }

    // MARK: - Status

    enum Health { case ok, warning, error }

    var health: Health {
        if !connected { return .error }
        if serviceNeedsUpdate { return .error }
        if daemonError != nil { return .error }
        guard wantsKnocks, let sensor, sensor.isOK, !sensor.isMoving else { return .warning }
        return isChoosingCommand && !isTeaching ? .warning : .ok
    }

    /// Teaching listens even while triggers are paused.
    private var isTeaching: Bool { calibration?.isDone == false }

    /// The service keeps the motion sensor open only while this is true, so
    /// pausing Knockd really turns it off.
    private var wantsKnocks: Bool { config.enabled || isTeaching }

    /// Teaching needs a service that is running, up to date and hearing the
    /// sensor. While paused the sensor is closed, and teaching opens it.
    var canTeach: Bool {
        connected && !serviceNeedsUpdate && daemonError == nil && (!wantsKnocks || sensor?.isOK == true)
    }

    var statusText: String {
        if !connected { return "Background service isn't running" }
        if serviceNeedsUpdate { return "Background service outdated — reinstall Knockd" }
        if let daemonError { return daemonError }
        if !wantsKnocks { return "Paused" }
        guard let sensor else { return "Connecting…" }
        if !sensor.isOK { return "Motion sensor isn't responding" }
        if isTeaching { return sensor.isMoving ? "Keep the Mac still" : "Learning your knock" }
        if isChoosingCommand { return "Paused while choosing a command" }
        if sensor.isMoving { return "Paused while the Mac is moving" }
        return sensor.rate > 0 ? "Listening · \(sensor.rate) Hz" : "Listening"
    }

    var menuSymbol: String {
        if flash { return "hand.tap.fill" }
        return connected && daemonError == nil ? "hand.tap" : "hand.raised.slash"
    }

    // MARK: - Daemon messages

    func handle(_ message: DaemonMessage) {
        switch message.kind {
        case .hello:
            daemonError = nil
            serviceNeedsUpdate = (message.detectorRevision ?? 0) < TapDetector.revision
            if serviceNeedsUpdate {
                KnockLog.event("Background service is outdated (needs detector revision \(TapDetector.revision)). Reinstall Knockd.")
            }
        case .status:
            status = message.status
            if daemonError != nil, message.status?.sensorOK == true { daemonError = nil }
        case .tap:
            if let tap = message.tap { handleTap(tap) }
        case .error:
            daemonError = message.message
        }
    }

    func handleTap(_ tap: Tap) {
        let nearInput = isNearInput(tap.time)
        let guess = config.sideModel?.classify([tap])

        if isTeaching {
            flushSkipped()
            if nearInput {
                KnockLog.knock(tap, guess: guess, skipped: "typing")
            } else if calibration?.add(tap) == .paused {
                KnockLog.knock(tap, guess: guess, skipped: "between prompts")
            } else {
                KnockLog.knock(tap, guess: guess)
            }
            tapPulse += 1
            return
        }
        guard config.enabled else { return }  // on its way to closing the sensor
        guard canListen else {
            grouper.reset()
            skip("paused", at: tap.time)
            return
        }
        if config.suppressWhileTyping && nearInput {
            grouper.reset()
            skip("typing or using the trackpad", at: tap.time)
            return
        }
        latestTime = max(latestTime, tap.time)
        if !runningSlots.isEmpty || tap.time < quietUntil {
            // Stay quiet until this burst ends, so its tail can't become a pattern.
            quietUntil = max(quietUntil, tap.time + config.maxGap)
            grouper.reset()
            flushSkipped()
            KnockLog.knock(tap, guess: guess, skipped: "a trigger just fired")
            return
        }
        flushSkipped()
        KnockLog.knock(tap, guess: guess)

        lastTapSide = guess?.side ?? .unknown
        tapPulse += 1
        let pattern = grouper.add(tap)
        logRejectedGroup()
        if let pattern { fire(pattern, at: tap.time) }
    }

    private var canListen: Bool {
        config.enabled && !isTeaching && connected && daemonError == nil && !serviceNeedsUpdate
            && status?.sensorOK == true && status?.moving == false && !isChoosingCommand
    }

    func tick(now: Double = Date().timeIntervalSince1970) {
        defer { syncService() }
        latestTime = max(latestTime, now)
        if isTeaching, !isPopoverOpen {
            let since = teachingHiddenSince ?? now
            teachingHiddenSince = since
            if now - since > Self.abandonTeachingAfter {
                KnockLog.event("Teaching left unfinished")
                cancelCalibration()
            }
        } else {
            teachingHiddenSince = nil
        }
        if var session = calibration, !session.isDone {
            let prompt = session.prompt
            let feedback = session.poll(now: now)
            if session != calibration { calibration = session }
            switch feedback {
            case .accepted?:
                KnockLog.fired("Teaching \(session.index)/\(session.total): \(prompt?.title ?? "")")
                if config.playSound { NSSound(named: "Tink")?.play() }
                if session.isDone { commitCalibration() }
            case .redo(let count)?:
                KnockLog.ignored("Teaching: \(count) pattern\(count == 1 ? "" : "s") had a knock from the other side, asking again")
                if config.playSound { NSSound(named: "Tink")?.play() }
            case .wrongCount(let heard, let wanted)?:
                KnockLog.ignored("Teaching: heard \(heard) knock\(heard == 1 ? "" : "s"), wanted \(wanted)")
            case .wrongSide(let wanted)?:
                KnockLog.ignored("Teaching: a knock looked like the other side, wanted \(wanted.rawValue)")
            case nil:
                break
            }
        }
        if let skipped, now - skipped.last > 3 { flushSkipped() }
        guard canListen else {
            grouper.reset()
            return
        }
        if grouper.pendingCount > 0 { notePointer(at: now) }
        let pattern = grouper.poll(now: now)
        logRejectedGroup()
        if let pattern { fire(pattern, at: now) }
    }

    /// Knocks skipped while typing or paused are collapsed into one line.
    @ObservationIgnored private var skipped: (reason: String, count: Int, last: Double)?

    private func skip(_ reason: String, at time: Double) {
        if skipped?.reason != reason { flushSkipped() }
        skipped = (reason, (skipped?.count ?? 0) + 1, time)
    }

    private func flushSkipped() {
        guard let skipped else { return }
        self.skipped = nil
        KnockLog.detail("\(skipped.count) knock\(skipped.count == 1 ? "" : "s") skipped while \(skipped.reason)")
    }

    private var droppedNote: String {
        let n = grouper.lastDroppedCount
        return n == 0 ? "" : " (\(n) echo\(n == 1 ? "" : "es") ignored)"
    }

    private func logRejectedGroup() {
        guard let count = grouper.lastRejectedCount else { return }
        KnockLog.ignored(count == 1
            ? "single knock: no second knock in time" + droppedNote
            : "\(count) knocks in a row: knock 2 to 4 times" + droppedNote)
        explain("Heard \(count) knock\(count == 1 ? "" : "s"). Knock twice.")
        grouper.clearRejected()
    }

    private func fire(_ pattern: KnockPattern, at now: Double) {
        guard canListen else { return }
        // A keyboard/click event can arrive after its vibration was detected.
        guard !config.suppressWhileTyping || !handsWereBusy(during: pattern) else {
            KnockLog.ignored("\(pattern.count) knocks: typing or using the trackpad at the same time")
            explain("Hand on the keys or trackpad. Try again.")
            return
        }
        if let first = pattern.taps.first, first.time - lastMoved < Self.settleAfterMoving {
            KnockLog.ignored("\(pattern.count) knocks: the Mac had just moved")
            explain("The Mac had just moved. Try again.")
            return
        }
        let usual = config.usualKnock
        let strengths = pattern.taps.map(\.magnitude)
        guard let peak = strengths.max(), let softest = strengths.min(),
              peak >= usual * Self.minPeakShare, softest >= usual * Self.minKnockShare else {
            KnockLog.ignored(String(format: "%d knocks: too soft for a knock (%@ g; yours are about %.2f g)", pattern.count,
                                    strengths.map { String(format: "%.3f", $0) }.joined(separator: ", "), usual))
            explain("Too soft. Knock a little harder.")
            return
        }
        guard let sideModel = config.sideModel else {
            addLog("Set up left and right knocks before running actions.")
            return
        }
        let (side, confidence) = sideModel.classify(pattern.taps)
        guard side != .unknown else {
            addLog("Set up left and right knocks before running actions.")
            return
        }
        // Your knocks in one pattern land on one side. A strong knock on one
        // side mustn't outvote a bump on the other.
        let eachKnock = pattern.taps.map { sideModel.classify([$0]) }
        guard eachKnock.allSatisfy({ $0.side == side }) else {
            KnockLog.ignored("\(pattern.count) knocks: on both sides ("
                + eachKnock.map { "\($0.side.rawValue) \(Int($0.confidence * 100))%" }.joined(separator: ", ") + ")"
                + droppedNote)
            explain("Heard both sides. Keep every knock on one side.")
            return
        }
        guard confidence >= Self.minSideConfidence else {
            KnockLog.ignored("\(pattern.count) knocks: not sure which side (\(side.rawValue) \(Int(confidence * 100))%)" + droppedNote)
            explain("Not sure which side. Try again.")
            return
        }
        let likeness = sideModel.likeness(pattern.taps)
        guard likeness >= Self.minLikeness else {
            KnockLog.ignored("\(pattern.count) knocks: tipped the Mac only \(Int(likeness * 100))% as much as yours on the \(side.rawValue)" + droppedNote)
            explain("Not sure which side. Try again.")
            return
        }
        guard let slot = TriggerSlot.slot(side: side) else { return }
        let action = config.action(for: slot)
        lastSlot = slot
        let sideNote = side == .unknown ? "side unknown" : "\(side.rawValue) \(Int(confidence * 100))%"

        guard action.isOn else {
            KnockLog.ignored("\(slot.title) is off (\(sideNote))" + droppedNote)
            explain("\(slot.title) is off.")
            return
        }
        KnockLog.fired("\(slot.title) → \(action.summary)   (\(sideNote))" + droppedNote)
        quietUntil = now + Self.cooldownAfterFire
        flashIcon()
        if config.playSound { NSSound(named: "Tink")?.play() }
        run(action, for: slot)
    }

    /// Tells the service how hard a knock is and whether anyone wants knocks,
    /// whenever that has changed.
    private func syncService() {
        let wanted = ClientMessage(kind: .config, threshold: config.threshold, listening: wantsKnocks)
        guard connected, wanted != told else { return }
        told = wanted
        if let sendToService { sendToService(wanted) } else { client.send(wanted) }
    }

    // MARK: - Typing / clicking suppression

    private func installInputMonitor() {
        inputMonitor = nil
        inputMonitor = InputMonitor { [weak self] in self?.noteInput() }
    }

    /// Notes when the pointer last moved. Only asked while a pattern is open, so
    /// moving the pointer costs nothing the rest of the time.
    private func notePointer(at now: Double) {
        let idle = pointerIdle()
        if idle < 2 { noteInput(at: now - idle) }
    }

    func noteInput(at now: Double = Date().timeIntervalSince1970) {
        recentInput.append(now)
        recentInput.removeAll { now - $0 > 2 }
    }

    /// Keys and trackpad clicks shake the chassis too. Ignore knocks that land
    /// just before or after one.
    private func isNearInput(_ time: Double) -> Bool {
        recentInput.contains { time - $0 > -0.15 && time - $0 < Self.handsOffBefore }
    }

    private func handsWereBusy(during pattern: KnockPattern) -> Bool {
        guard let first = pattern.taps.first?.time, let last = pattern.taps.last?.time else { return false }
        return recentInput.contains { $0 > first - Self.handsOffBefore && $0 < last + Self.handsOffAfter }
    }

    private func refreshTrust() {
        let trusted = AXIsProcessTrusted()
        if trusted != accessibilityTrusted {
            accessibilityTrusted = trusted
            installInputMonitor()  // key monitoring only starts once trusted
        }
    }

    /// Registers the app with Accessibility and opens that settings page.
    /// macOS only shows its own prompt once, so always open the page too.
    func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        accessibilityTrusted = AXIsProcessTrustedWithOptions(options)
        guard !accessibilityTrusted else { return }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Settings actions

    func binding(for slot: TriggerSlot) -> (get: () -> TriggerAction, set: (TriggerAction) -> Void) {
        ({ self.config.action(for: slot) }, { self.config.triggers[slot.rawValue] = $0 })
    }

    func test(_ slot: TriggerSlot) {
        let action = config.action(for: slot)
        guard action.isOn else { return }
        run(action, for: slot)
    }

    private func run(_ action: TriggerAction, for slot: TriggerSlot) {
        // Never queue a second action that could steal focus after the first one finishes.
        guard runningSlots.isEmpty else {
            addLog("An action is still running. Try again when it finishes.")
            return
        }
        runningSlots.insert(slot)
        addLog("\(slot.title): running \(action.displayName)…")
        runAction(action) { [weak self] error in
            guard let self else { return }
            self.runningSlots.remove(slot)
            self.grouper.reset()
            self.quietUntil = max(self.quietUntil, self.latestTime + Self.cooldownAfterAction)
            if let error { KnockLog.event("\(slot.title) failed: \(error)") }
            let success = action.kind == .appKeystroke ? "Sent to \(action.targetName): \(action.value)" : action.displayName
            self.addLog(error.map { "\(slot.title) failed: \($0)" } ?? "\(slot.title) → \(success)")
        }
    }

    func reloadShortcuts() {
        guard !loadingShortcuts else { return }
        loadingShortcuts = true
        ActionRunner.listShortcuts { [weak self] in
            self?.shortcutNames = $0
            self?.loadingShortcuts = false
        }
    }

    /// A menu bar app is only useful if it's running, so it opens at login
    /// without a setting. Done once, so removing it in System Settings sticks.
    private func setUpLoginItemOnce() {
        guard !config.loginItemSetUp else { return }
        if SMAppService.mainApp.status != .enabled {
            do {
                try SMAppService.mainApp.register()
            } catch {
                KnockLog.event("Could not add Knockd to login items: \(error.localizedDescription)")
            }
        }
        config.loginItemSetUp = true
    }

    // MARK: - Calibration

    func startCalibration() {
        grouper.reset()
        KnockLog.event("Teaching your knock: \(CalibrationSession.prompts.count) prompts")
        calibration = CalibrationSession()
    }

    func cancelCalibration() {
        calibration = nil
    }

    /// Saves as soon as calibration finishes, so closing the popup can't lose it.
    /// The finished session stays on screen to show the result. Someone who just
    /// taught their knock wants to use it, so this also ends a pause.
    private func commitCalibration() {
        guard let session = calibration, let model = session.result else { return }
        var updated = config
        updated.enabled = true
        updated.sideModel = model
        updated.calibrationLeft = session.left.map(\.saved)
        updated.calibrationRight = session.right.map(\.saved)
        if let t = session.suggestedThreshold { updated.threshold = t }
        if let gap = session.suggestedGap { updated.maxGap = gap }
        updated.knockStrength = session.knockStrength
        config = updated
        KnockLog.event(String(format: "Learned your knock: left/right %d%% distinct, usual knock %.2f g, knocks up to %.2f s apart",
                              Int(model.accuracy * 100), updated.usualKnock, updated.maxGap))
        addLog("Learned your knock · left/right \(Int(model.accuracy * 100))% distinct")
    }

    func finishCalibration() {
        calibration = nil
    }

    func resetCalibration() {
        var updated = config
        updated.sideModel = nil
        updated.calibrationLeft = nil
        updated.calibrationRight = nil
        updated.knockStrength = nil
        config = updated
    }

    // MARK: - Helpers

    private func explain(_ text: String) {
        if isPopoverOpen { hint = text }
    }

    func addLog(_ text: String) {
        hint = nil
        log.append(LogEntry(text: text))
        if log.count > 50 { log.removeFirst(log.count - 50) }
    }

    private func flashIcon() {
        flash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.flash = false }
    }

    private func every(_ seconds: Double, _ block: @escaping () -> Void) {
        let timer = Timer(timeInterval: seconds, repeats: true) { _ in block() }
        RunLoop.main.add(timer, forMode: .common)
        timers.append(timer)
    }
}

/// Notices keys, clicks, scrolls and trackpad gestures anywhere on the system.
/// Key events from other apps only arrive once Accessibility is granted.
final class InputMonitor {
    private var monitors: [Any] = []

    init(handler: @escaping () -> Void) {
        // Hands on the keys or trackpad also bump the palm rests.
        let mask: NSEvent.EventTypeMask = [
            .keyDown, .keyUp, .flagsChanged,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp, .scrollWheel, .swipe, .magnify, .rotate, .smartMagnify,
        ]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in
            if Self.isHandOnMac(event) { handler() }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            if Self.isHandOnMac(event) { handler() }
            return event
        }) {
            monitors.append(local)
        }
    }

    /// Seconds since a hand last moved the pointer.
    static func pointerIdle() -> Double {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved)
    }

    /// Momentum scrolling keeps going after the fingers have left the trackpad.
    static func isHandOnMac(_ event: NSEvent) -> Bool {
        !(event.type == .scrollWheel && !event.momentumPhase.isEmpty)
    }

    deinit {
        monitors.forEach(NSEvent.removeMonitor)
    }
}
