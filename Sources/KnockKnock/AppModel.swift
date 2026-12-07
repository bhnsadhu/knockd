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

/// Collects calibration knocks: first the left side, then the right.
struct CalibrationSession {
    enum Step { case left, right, done }

    static let perSide = 8

    var step = Step.left
    var left: [Tap] = []
    var right: [Tap] = []
    var result: SideModel?
    var suggestedThreshold: Double?

    /// Quiet needed after the left side before right knocks count. Without it,
    /// a left knock still in rhythm lands as the first right knock.
    static let switchPause = 1.2
    /// Knocks closer than this to the last counted one are echoes or rattle;
    /// teaching asks for about one knock a second.
    static let minSpacing = 0.3

    private(set) var ignoreUntil = -Double.infinity
    private var lastCounted: Double?

    enum Outcome: Equatable { case counted, switchingSides, tooSoon, finished }

    /// Whether the user should wait before knocking on the right.
    func isPausing(at now: Double) -> Bool { step == .right && right.isEmpty && now < ignoreUntil }

    @discardableResult
    mutating func add(_ tap: Tap) -> Outcome {
        if step == .done { return .finished }
        if tap.time < ignoreUntil {
            ignoreUntil = tap.time + Self.switchPause  // still knocking: wait for real quiet
            return .switchingSides
        }
        if let last = lastCounted, tap.time - last < Self.minSpacing { return .tooSoon }
        lastCounted = tap.time
        switch step {
        case .left:
            left.append(tap)
            if left.count >= Self.perSide {
                step = .right
                ignoreUntil = tap.time + Self.switchPause
            }
        case .right:
            right.append(tap)
            if right.count >= Self.perSide { finish() }
        case .done:
            break
        }
        return .counted
    }

    mutating func undo() {
        switch step {
        case .left:
            _ = left.popLast()
        case .right:
            if right.isEmpty {
                step = .left
                ignoreUntil = -.infinity
                _ = left.popLast()
            } else {
                _ = right.popLast()
            }
        case .done:
            break
        }
    }

    private mutating func finish() {
        result = SideModel.train(left: left.map(\.features), right: right.map(\.features))
        let strengths = (left + right).map(\.magnitude).sorted()
        if !strengths.isEmpty {
            // 40% of a soft-ish knock: catches your knocks, skips light bumps.
            let soft = strengths[strengths.count / 5]
            suggestedThreshold = min(max(soft * 0.4, Sensitivity.light), Sensitivity.firm)
        }
        step = .done
    }
}

@Observable
final class AppModel {
    static let shared = AppModel()

    var config: AppConfig {
        didSet {
            guard config != oldValue else { return }
            saveConfiguration(config)
            grouper.reset()
            grouper.maxGap = config.maxGap
            if config.threshold != oldValue.threshold { pushConfig() }
        }
    }

    var connected = false {
        didSet { if !connected { grouper.reset() } }
    }
    var status: SensorStatus? {
        didSet { if status?.sensorOK != true || status?.moving == true { grouper.reset() } }
    }
    var daemonError: String? {
        didSet { if daemonError != nil { grouper.reset() } }
    }
    var serviceNeedsUpdate = false {
        didSet { if serviceNeedsUpdate { grouper.reset() } }
    }
    var lastPattern: String?
    var lastSlot: TriggerSlot?
    var lastTapSide: Side?
    var tapPulse = 0
    var flash = false
    var log: [LogEntry] = []
    var accessibilityTrusted = AXIsProcessTrusted()
    var calibration: CalibrationSession?
    var shortcutNames: [String] = []
    var loadingShortcuts = false
    var runningSlots: Set<TriggerSlot> = []
    var isPopoverOpen = false {
        didSet { if isPopoverOpen != oldValue { grouper.reset() } }
    }
    var isEditingAppCommand = false {
        didSet { if isEditingAppCommand != oldValue { grouper.reset() } }
    }

    private var isChoosingCommand: Bool { isPopoverOpen && isEditingAppCommand }

    @ObservationIgnored private let saveConfiguration: (AppConfig) -> Void
    @ObservationIgnored private let runAction: (TriggerAction, @escaping (String?) -> Void) -> Void
    @ObservationIgnored private var grouper = PatternGrouper()
    @ObservationIgnored private var recentInput: [Double] = []
    /// Knocks before this time are ignored: the action's own sound and the
    /// user's follow-through shake the chassis right after a trigger fires.
    @ObservationIgnored private var quietUntil = -Double.infinity
    /// Latest knock or tick time, on the same clock as knock timestamps.
    @ObservationIgnored private var latestTime = -Double.infinity

    /// How long after a trigger fires, and after its action finishes, knocks are ignored.
    static let cooldownAfterFire = 1.2
    static let cooldownAfterAction = 0.8
    /// A pattern whose side is less certain than this does nothing, so a
    /// muddled knock never runs the other side's action.
    static let minSideConfidence = 0.8
    @ObservationIgnored private let client = DaemonClient()
    @ObservationIgnored private var timers: [Timer] = []
    @ObservationIgnored private var inputMonitor: InputMonitor?

    init(config: AppConfig = .load(), startServices: Bool = true,
         saveConfiguration: @escaping (AppConfig) -> Void = { $0.save() },
         runAction: @escaping (TriggerAction, @escaping (String?) -> Void) -> Void = ActionRunner.run) {
        self.saveConfiguration = saveConfiguration
        self.runAction = runAction
        var loaded = config
        if let left = loaded.calibrationLeft, let right = loaded.calibrationRight,
           let retrained = SideModel.train(left: left, right: right), retrained != loaded.sideModel {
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
            if up {
                self.pushConfig()
            } else {
                self.status = nil
            }
        }
        client.start()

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
        guard let status else { return .warning }
        if !status.sensorOK || status.moving || !config.enabled || isChoosingCommand { return .warning }
        return .ok
    }

    var statusText: String {
        if !connected { return "Background service isn't running" }
        if serviceNeedsUpdate { return "Background service outdated — reinstall KnockKnock" }
        if let daemonError { return daemonError }
        guard let status else { return "Connecting…" }
        if !status.sensorOK { return "Motion sensor isn't responding" }
        if !config.enabled { return "Paused" }
        if isChoosingCommand { return "Paused while choosing a command" }
        if status.moving { return "Paused while the Mac is moving" }
        return "Listening · \(Int((status.accelRate / 50).rounded() * 50)) Hz"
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
                KnockLog.event("Background service is outdated (needs detector revision \(TapDetector.revision)). Reinstall KnockKnock.")
            }
        case .status:
            status = message.status
            if message.status?.sensorOK == true { daemonError = nil }
        case .tap:
            if let tap = message.tap { handleTap(tap) }
        case .error:
            daemonError = message.message
        }
    }

    func handleTap(_ tap: Tap) {
        let nearInput = isNearInput(tap.time)
        let guess = config.sideModel?.classify([tap])

        if calibration != nil {
            flushSkipped()
            if nearInput {
                KnockLog.knock(tap, guess: guess, skipped: "typing")
            } else {
                switch calibration?.add(tap) {
                case .switchingSides: KnockLog.knock(tap, guess: guess, skipped: "switching sides, wait a moment")
                case .tooSoon: KnockLog.knock(tap, guess: guess, skipped: "echo of the last knock")
                default: KnockLog.knock(tap, guess: guess, skipped: nil)
                }
            }
            tapPulse += 1
            if calibration?.step == .done { commitCalibration() }
            return
        }
        guard canListen else {
            grouper.reset()
            skip("paused", at: tap.time)
            return
        }
        if config.suppressWhileTyping && nearInput {
            grouper.reset()
            skip("typing or clicking", at: tap.time)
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
        config.enabled && calibration == nil && connected && daemonError == nil && !serviceNeedsUpdate
            && status?.sensorOK == true && status?.moving == false && !isChoosingCommand
    }

    func tick(now: Double = Date().timeIntervalSince1970) {
        latestTime = max(latestTime, now)
        if let skipped, now - skipped.last > 3 { flushSkipped() }
        guard canListen else {
            grouper.reset()
            return
        }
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
            : "\(count) knocks in a row: only ×2 and ×3 are triggers" + droppedNote)
        grouper.clearRejected()
    }

    private func fire(_ pattern: KnockPattern, at now: Double) {
        guard canListen else { return }
        // A keyboard/click event can arrive after its vibration was detected.
        guard !config.suppressWhileTyping || !pattern.taps.contains(where: { isNearInput($0.time) }) else {
            KnockLog.ignored("×\(pattern.count): typing or clicking at the same time")
            return
        }
        let (side, confidence) = config.sideModel?.classify(pattern.taps) ?? (.unknown, 0)
        guard side != .unknown else {
            addLog("Set up left and right knocks before running actions.")
            return
        }
        guard confidence >= Self.minSideConfidence else {
            KnockLog.ignored("×\(pattern.count): not sure which side (\(side.rawValue) \(Int(confidence * 100))%)" + droppedNote)
            addLog("Knock ×\(pattern.count): not sure which side. Try again.")
            return
        }
        guard let slot = resolveSlot(side: side, count: pattern.count) else { return }
        let action = config.action(for: slot)
        lastSlot = slot
        let sideNote = side == .unknown ? "side unknown" : "\(side.rawValue) \(Int(confidence * 100))%"
        lastPattern = slot.title + (side == .unknown ? "" : " · \(Int(confidence * 100))% sure")

        guard action.isOn else {
            KnockLog.ignored("\(slot.title) is off (\(sideNote))" + droppedNote)
            addLog("\(slot.title) is off")
            return
        }
        KnockLog.fired("\(slot.title) → \(action.summary)   (\(sideNote))" + droppedNote)
        quietUntil = now + Self.cooldownAfterFire
        flashIcon()
        if config.playSound { NSSound(named: "Tink")?.play() }
        run(action, for: slot)
    }

    private func resolveSlot(side: Side, count: Int) -> TriggerSlot? {
        TriggerSlot.slot(side: side, count: count)
    }

    private func pushConfig() {
        client.send(ClientMessage(kind: .config, threshold: config.threshold))
    }

    // MARK: - Typing / clicking suppression

    private func installInputMonitor() {
        inputMonitor = nil
        inputMonitor = InputMonitor { [weak self] in self?.noteInput() }
    }

    func noteInput(at now: Double = Date().timeIntervalSince1970) {
        recentInput.append(now)
        recentInput.removeAll { now - $0 > 2 }
    }

    /// Keys and trackpad clicks shake the chassis too. Ignore knocks that land
    /// just before or after one.
    private func isNearInput(_ time: Double) -> Bool {
        recentInput.contains { time - $0 > -0.15 && time - $0 < 0.35 }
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

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                addLog("Open at login: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Calibration

    func startCalibration() {
        grouper.reset()
        KnockLog.event("Teaching your knock: 8 left, then 8 right")
        calibration = CalibrationSession()
    }

    func undoCalibrationTap() {
        calibration?.undo()
    }

    func cancelCalibration() {
        calibration = nil
    }

    /// Saves as soon as calibration finishes, so closing the popup can't lose it.
    /// The finished session stays on screen to show the result.
    private func commitCalibration() {
        guard let session = calibration, let model = session.result else { return }
        var updated = config
        updated.sideModel = model
        updated.calibrationLeft = session.left.map(\.features)
        updated.calibrationRight = session.right.map(\.features)
        if let t = session.suggestedThreshold { updated.threshold = t }
        config = updated
        KnockLog.event(String(format: "Learned your knock: left/right %d%% distinct, threshold %.3f g",
                              Int(model.accuracy * 100), updated.threshold))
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
        config = updated
    }

    // MARK: - Helpers

    func addLog(_ text: String) {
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

/// Notices keyboard and mouse/trackpad clicks anywhere on the system.
/// Key events from other apps only arrive once Accessibility is granted.
final class InputMonitor {
    private var monitors: [Any] = []

    init(handler: @escaping () -> Void) {
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in handler() }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            handler()
            return event
        }) {
            monitors.append(local)
        }
    }

    deinit {
        monitors.forEach(NSEvent.removeMonitor)
    }
}
