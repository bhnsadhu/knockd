import Foundation
import Testing
@testable import KnockCore
@testable import KnockdApp

@MainActor
struct DetectionStateTests {
    @Test func overlappingActionsCannotLaunchCompetingApps() {
        var config = AppConfig()
        config.triggers[TriggerSlot.left.rawValue] = TriggerAction(kind: .open, value: "/Applications/First.app")
        config.triggers[TriggerSlot.right.rawValue] = TriggerAction(kind: .open, value: "/Applications/Second.app")
        var actions: [TriggerAction] = []
        var complete: ((String?) -> Void)?
        let model = AppModel(config: config, startServices: false, saveConfiguration: { _ in }, runAction: {
            actions.append($0)
            complete = $1
        })

        model.test(.left)
        model.test(.left)
        model.test(.right)
        #expect(actions.count == 1)
        #expect(model.runningSlots == [.left])

        complete?(nil)
        #expect(model.runningSlots.isEmpty)
        #expect(actions.count == 1) // Ignored actions are not queued to open later.
        model.test(.right)
        #expect(actions.count == 2)
        #expect(model.runningSlots == [.right])

        complete?("The app closed.")
        #expect(model.runningSlots.isEmpty)
        model.test(.right)
        #expect(actions.count == 3)
    }

    /// A knock that tips the Mac toward `side` (1 left, -1 right).
    private func tap(_ time: Double, side: Double = 1, magnitude: Double = 0.2) -> Tap {
        Tap(time: time, magnitude: magnitude, accelFirst: Vec3(side, 0, 0), accelPeak: Vec3(side, 0, 0),
            gyroSum: Vec3(1, side, 0), gyroPeak: Vec3(1, side, 0))
    }

    private var healthy: SensorStatus {
        SensorStatus(level: 0, noise: 0, threshold: 0.05, accelRate: 1000, gyroRate: 1000, moving: false, sensorOK: true)
    }

    private func model(pointerIdle: @escaping () -> Double = { .infinity }) -> AppModel {
        var config = AppConfig()
        config.playSound = false
        config.sideModel = SideModel.train(left: Array(repeating: tap(0), count: 4),
                                           right: Array(repeating: tap(0, side: -1), count: 4))
        let model = AppModel(config: config, startServices: false, saveConfiguration: { _ in }, pointerIdle: pointerIdle)
        model.connected = true
        model.status = healthy
        return model
    }

    private func addDouble(_ model: AppModel, start: Double = 10) {
        model.handleTap(tap(start))
        model.handleTap(tap(start + 0.3))
    }

    @Test func detectsHealthyDoubleKnock() {
        let model = model()
        addDouble(model)
        model.tick(now: 11)
        #expect(model.lastSlot == .left)
    }

    @Test func outdatedServiceCannotClaimToBeListeningOrFireActions() {
        let model = model()
        model.handle(DaemonMessage(kind: .hello, message: "knockd 1.0"))
        addDouble(model)
        model.tick(now: 11)
        #expect(model.serviceNeedsUpdate)
        #expect(model.health == .error)
        #expect(model.statusText.contains("outdated"))
        #expect(model.lastSlot == nil)

        model.handle(DaemonMessage(kind: .hello, detectorRevision: TapDetector.revision))
        #expect(!model.serviceNeedsUpdate)
        addDouble(model, start: 12)
        model.tick(now: 13)
        #expect(model.lastSlot == .left)
    }

    @Test func commandPickerDiscardsKnocksAndResumesAfterClosing() {
        let model = model()
        addDouble(model)
        model.isPopoverOpen = true
        model.isEditingAppCommand = true
        model.tick(now: 11)
        #expect(model.lastSlot == nil)
        #expect(model.statusText == "Paused while choosing a command")
        addDouble(model, start: 12)
        model.isPopoverOpen = false
        model.tick(now: 13)
        #expect(model.lastSlot == nil)

        addDouble(model, start: 14)
        model.tick(now: 15)
        #expect(model.lastSlot == .left)
        #expect(model.config.enabled) // Temporary suppression never changes the saved setting.
    }

    @Test func leavingCommandEditorResumesWithoutReplayingOldKnocks() {
        let model = model()
        model.isPopoverOpen = true
        model.isEditingAppCommand = true
        addDouble(model)
        model.isEditingAppCommand = false
        model.tick(now: 11)
        #expect(model.lastSlot == nil)
        addDouble(model, start: 12)
        model.tick(now: 13)
        #expect(model.lastSlot == .left)
    }

    @Test func pauseDiscardsPendingPatternEvenAfterResume() {
        let model = model()
        addDouble(model)
        model.config.enabled = false
        model.config.enabled = true
        model.tick(now: 11)
        #expect(model.lastSlot == nil)
        addDouble(model, start: 12)
        model.tick(now: 13)
        #expect(model.lastSlot == .left)
    }

    @Test func disconnectDiscardsPendingPattern() {
        let model = model()
        addDouble(model)
        model.connected = false
        model.connected = true
        model.tick(now: 11)
        #expect(model.lastSlot == nil)
    }

    @Test func movementDiscardsPendingPattern() {
        let model = model()
        addDouble(model)
        var status = healthy
        status.moving = true
        model.status = status
        model.status = healthy
        model.tick(now: 11)
        #expect(model.lastSlot == nil)
    }

    @Test func bumpsJustAfterTheMacMovedDoNothing() {
        // Setting the Mac down or shifting it on your lap ends in a few bumps.
        let model = model()
        model.tick(now: 20)
        var moving = healthy
        moving.moving = true
        model.status = moving
        model.status = healthy
        addDouble(model, start: 20.5)
        model.tick(now: 21.5)
        #expect(model.lastSlot == nil)
        addDouble(model, start: 23)       // settled: knocks work again
        model.tick(now: 24)
        #expect(model.lastSlot == .left)
    }

    @Test func lateKeyboardEventCancelsVibrationPattern() {
        let model = model()
        addDouble(model)
        model.noteInput(at: 10.35)
        model.tick(now: 11)
        #expect(model.lastSlot == nil)
    }

    @Test func handGoingBackToTheKeysRightAfterIsNotAKnock() {
        // Coming down to type, a hand bumps the palm rest first.
        let model = model()
        addDouble(model)
        model.noteInput(at: 10.6)
        model.tick(now: 11)
        #expect(model.lastSlot == nil)
        addDouble(model, start: 12)
        model.noteInput(at: 12.8)         // long enough after to have waited for it
        model.tick(now: 13)
        #expect(model.lastSlot == .left)
    }

    @Test func movingThePointerIsAHandOnTheMac() {
        var moved = 10.1
        var now = 0.0
        let model = model(pointerIdle: { now - moved })
        func tick(_ time: Double) {
            now = time
            model.tick(now: time)
        }
        addDouble(model)
        tick(10.35)
        moved = 10.95                     // and again, long after
        tick(11)
        #expect(model.lastSlot == nil)

        moved = 19.5                      // stopped half a second before knocking
        addDouble(model, start: 20)
        tick(20.35)
        tick(21)
        #expect(model.lastSlot == .left)
    }

    @Test func suppressedTapCannotBridgeTwoUnrelatedKnocks() {
        let model = model()
        model.handleTap(tap(10))
        model.noteInput(at: 10.2)
        model.handleTap(tap(10.3))
        model.handleTap(tap(10.59))
        model.tick(now: 11.3)
        #expect(model.lastSlot == nil)
    }

    @Test func uncalibratedKnocksCannotDefaultToLeftAction() {
        let model = model()
        model.config.sideModel = nil
        addDouble(model)
        model.tick(now: 11)
        #expect(model.lastSlot == nil)
        #expect(model.log.last?.text.contains("Set up") == true)
    }

    /// Knocks one prompt's pattern starting at `t`, and returns when it closes.
    @discardableResult
    private func knock(_ session: inout CalibrationSession, _ count: Int, at t: Double,
                       spacing: Double = 0.4) -> CalibrationSession.Feedback? {
        let side: Double = session.prompt?.side == .left ? 1 : -1
        for i in 0..<count { _ = session.add(tap(t + Double(i) * spacing, side: side)) }
        let end = t + Double(count - 1) * spacing
        return session.poll(now: end + CalibrationSession.attemptGap + 0.05)
    }

    @Test func guidedTeachingWalksThroughEveryPrompt() {
        var session = CalibrationSession()
        var t = 10.0
        for prompt in CalibrationSession.prompts {
            #expect(session.prompt == prompt)
            #expect(knock(&session, prompt.count, at: t) == .accepted)
            t += 4
        }
        #expect(session.isDone)
        #expect(session.left.count == 10 && session.right.count == 10)
        #expect(session.result != nil)
        #expect(session.suggestedGap.map { abs($0 - 0.56) < 0.001 } == true) // 0.4 s × 1.4
    }

    /// Knocks a pattern where `sides` says which side each knock really lands on.
    @discardableResult
    private func knockMixed(_ session: inout CalibrationSession, _ sides: [Double], at t: Double) -> CalibrationSession.Feedback? {
        for (i, side) in sides.enumerated() {
            // A little spread, as real knocks have, so the model isn't degenerate.
            let wobble = 0.1 * Double(i % 2 == 0 ? 1 : -1)
            _ = session.add(Tap(time: t + Double(i) * 0.4, magnitude: 0.2,
                                accelFirst: Vec3(side, wobble, 0), accelPeak: Vec3(side, 0, wobble),
                                gyroSum: Vec3(1, side + wobble, 0), gyroPeak: Vec3(1, side, wobble)))
        }
        return session.poll(now: t + Double(sides.count - 1) * 0.4 + CalibrationSession.attemptGap + 0.05)
    }

    @Test func oneLeftOneRightIsRejectedOnceTheSidesAreKnown() {
        // From the user: "I was knocking one left and one right".
        var session = CalibrationSession()
        #expect(knockMixed(&session, [1, 1], at: 10) == .accepted)
        #expect(knockMixed(&session, [-1, -1], at: 14) == .accepted)
        #expect(knockMixed(&session, [1, -1, 1], at: 18) == .wrongSide(wanted: .left))
        #expect(session.index == 2 && session.prompt == CalibrationSession.prompts[2])
        #expect(knockMixed(&session, [1, 1], at: 22) == .accepted)
    }

    @Test func finalCheckRedoesPatternsWithAStrayKnock() {
        // The first pattern can't be checked as it lands (nothing to compare with yet),
        // so the final check catches it and asks for it again.
        var session = CalibrationSession()
        var t = 10.0
        for (n, prompt) in CalibrationSession.prompts.enumerated() {
            let side: Double = prompt.side == .left ? 1 : -1
            var sides = Array(repeating: side, count: prompt.count)
            if n == 0 { sides[0] = -side }
            let feedback = knockMixed(&session, sides, at: t)
            t += 4
            if n == CalibrationSession.prompts.count - 1 { #expect(feedback == .redo(count: 1)) }
        }
        #expect(!session.isDone)
        #expect(session.prompt == CalibrationSession.prompts[0])
        #expect(session.total == CalibrationSession.prompts.count)
        #expect(knockMixed(&session, [1, 1], at: t) == .accepted)
        #expect(session.isDone)
        #expect(session.result?.accuracy == 1)
        #expect(session.left.count == 10 && session.right.count == 10)
    }

    @Test func rattleBetweenKnocksDoesNotFailAPrompt() {
        // From the log: "Knock twice", heard 0.110, 0.099 g 0.18 s later, 0.113 g; was "heard 3".
        var session = CalibrationSession()
        for (dt, g) in [(0.0, 0.110), (0.18, 0.099), (0.41, 0.113)] {
            _ = session.add(tap(10 + dt, magnitude: g))
        }
        #expect(session.poll(now: 10.41 + CalibrationSession.attemptGap + 0.05) == .accepted)
        #expect(session.left.count == 2)
    }

    @Test func handComingToRestIsNotAThirdKnock() {
        // From the log, "Knock twice" heard as 3: the hand landed 0.33 s after
        // the last knock at 56% and 85% of its strength.
        for hits in [[(0.0, 0.128), (0.26, 0.147), (0.59, 0.083)],
                     [(0.0, 0.077), (0.40, 0.078), (0.73, 0.066)]] {
            var session = CalibrationSession()
            for (dt, g) in hits { _ = session.add(tap(10 + dt, magnitude: g)) }
            #expect(session.poll(now: 10.73 + CalibrationSession.attemptGap + 0.05) == .accepted)
            #expect(session.left.map(\.magnitude) == Array(hits.prefix(2).map(\.1)))
        }
    }

    @Test func slowDoubleIsOneAttempt() {
        // From the log: second knock 0.93 s after the first was "heard 1".
        var session = CalibrationSession()
        _ = session.add(tap(10))
        #expect(session.poll(now: 10.93) == nil)
        _ = session.add(tap(10.93))
        #expect(session.poll(now: 10.93 + CalibrationSession.attemptGap + 0.05) == .accepted)
    }

    @Test func wrongCountIsRejectedAndThePromptRepeats() {
        var session = CalibrationSession()
        #expect(knock(&session, 1, at: 10) == .wrongCount(heard: 1, wanted: 2))
        #expect(knock(&session, 5, at: 14) == .wrongCount(heard: 5, wanted: 2))   // drumming, not a knock
        #expect(session.index == 0 && session.left.isEmpty)
        #expect(knock(&session, 3, at: 20) == .accepted)                           // any trigger count is fine
        #expect(session.index == 1 && session.left.count == 2)
    }

    @Test func quickRetryAfterAWrongCountIsHeard() {
        // From the log: after a miss, the retry knocks were skipped.
        var session = CalibrationSession()
        #expect(knock(&session, 1, at: 10) == .wrongCount(heard: 1, wanted: 2))  // closes at 11.25
        #expect(session.add(tap(11.4)) == .heard)
    }

    @Test func rattleRightAfterAKnockDoesNotMakeATripleIntoFour() {
        // From the log: 0.165, 0.233, 0.228, then 0.074 g 0.18 s later.
        let knocks = CountRule.standard.knocks([
            tap(16.39, magnitude: 0.165), tap(16.68, magnitude: 0.233),
            tap(16.97, magnitude: 0.228), tap(17.15, magnitude: 0.074), tap(17.48, magnitude: 0.045),
        ])
        #expect(knocks.count == 3)
    }

    @Test func knockStillInRhythmAfterAPromptIsNotTheNextAttempt() {
        // From the log: knocks kept coming in rhythm after a side was done and
        // one was counted for the next side by itself.
        var session = CalibrationSession()
        knock(&session, 2, at: 10)                       // closes at 11.35
        #expect(session.add(tap(11.5)) == .paused)       // chime / extra knock
        #expect(session.add(tap(12.2)) == .paused)       // still going: pause restarts
        #expect(session.heard.isEmpty)
        #expect(session.isPausing(at: 13))
        #expect(knock(&session, 2, at: 13.2) == .accepted)
        #expect(session.right.count == 2)
    }

    /// Answers every teaching prompt, starting at 10 s. Returns when it's done.
    @discardableResult
    private func teach(_ model: AppModel) -> Double {
        model.isPopoverOpen = true
        model.startCalibration()
        var t = 10.0
        for prompt in CalibrationSession.prompts {
            let side: Double = prompt.side == .left ? 1 : -1
            for i in 0..<prompt.count { model.handleTap(tap(t + Double(i) * 0.5, side: side)) }
            model.tick(now: t + Double(prompt.count - 1) * 0.5 + 1)
            model.tick(now: t + 3)
            t += 4
        }
        return t
    }

    @Test func teachingSavesSideTimingAndStrength() {
        let model = model()
        teach(model)
        #expect(model.calibration?.isDone == true)
        #expect(model.config.calibrationLeft?.count == 10)
        #expect(abs(model.config.maxGap - 0.7) < 0.001)   // 0.5 s × 1.4
        #expect(model.config.knockStrength == 0.2)
    }

    @Test func teachingWhilePausedListensAndEndsThePause() {
        let model = model()
        model.config.enabled = false
        #expect(model.statusText == "Paused" && model.health == .warning)
        model.startCalibration()
        #expect(model.statusText == "Learning your knock" && model.health == .ok)
        model.cancelCalibration()
        #expect(model.statusText == "Paused" && !model.config.enabled)   // cancelling changes nothing

        let end = teach(model)
        #expect(model.config.enabled)
        #expect(model.statusText.hasPrefix("Listening"))
        // The result is still up, saying "Knock away", so knocking has to work.
        #expect(model.calibration?.isDone == true)
        addDouble(model, start: end)
        model.tick(now: end + 1.5)
        #expect(model.lastSlot == .left)
    }

    @Test func closingThePopoverAfterTeachingGoesBackToTheTriggers() {
        let model = model()
        teach(model)
        #expect(model.calibration?.isDone == true)
        model.isPopoverOpen = false
        #expect(model.calibration == nil)
    }

    @Test func teachingLeftUnfinishedIsGivenUp() {
        let model = model()
        model.isPopoverOpen = true
        model.startCalibration()
        model.tick(now: 10)
        model.tick(now: 200)                      // taking your time is fine
        model.isPopoverOpen = false               // a stray click
        model.tick(now: 201)
        model.tick(now: 230)
        #expect(model.calibration?.isDone == false)
        model.isPopoverOpen = true                // picked up again
        model.tick(now: 300)
        model.isPopoverOpen = false
        model.tick(now: 301)
        model.tick(now: 360)
        #expect(model.calibration?.isDone == false)
        model.tick(now: 362)
        #expect(model.calibration == nil)
        addDouble(model, start: 363)
        model.tick(now: 364)
        #expect(model.lastSlot == .left)
    }

    @Test func pausingClosesTheSensorAndTeachingOpensIt() {
        var told: [ClientMessage] = []
        var config = AppConfig()
        config.playSound = false
        let model = AppModel(config: config, startServices: false, saveConfiguration: { _ in }, sendToService: { told.append($0) })
        model.tick(now: 1)
        #expect(told.isEmpty)                     // nobody to tell yet
        model.connected = true
        model.status = healthy
        model.tick(now: 2)
        model.tick(now: 3)
        #expect(told.map(\.listening) == [true])  // once, not every tick
        model.config.enabled = false
        model.tick(now: 4)
        #expect(told.map(\.listening) == [true, false])
        #expect(model.statusText == "Paused")

        model.status?.sensorOK = false            // closed, and still teachable
        #expect(model.canTeach && model.statusText == "Paused")
        model.status = healthy
        teach(model)
        // Teaching opened it, and finishing never closed it in between.
        #expect(told.map(\.listening) == [true, false, true, true])
        #expect(told.last?.threshold == model.config.threshold && model.config.enabled)
    }

    /// Reports keep coming ten times a second, popover open or not. Only one that
    /// changes what's on screen may have it drawn again.
    @Test func reportsThatShowNothingNewDrawNothing() {
        let model = model()
        func draws(_ change: (inout SensorStatus) -> Void) -> Bool {
            final class Flag: @unchecked Sendable { var isUp = false }
            let flag = Flag()
            withObservationTracking {
                _ = (model.statusText, model.health, model.canTeach, model.menuSymbol, model.message)
            } onChange: { flag.isUp = true }
            var status = healthy
            change(&status)
            model.handle(DaemonMessage(kind: .status, status: status))
            return flag.isUp
        }
        for i in 1...20 {
            #expect(!draws { ($0.level, $0.noise, $0.accelRate) = (Double(i) / 100, Double(i) / 1000, 990 + Double(i)) })
        }
        #expect(draws { $0.moving = true } && model.statusText == "Paused while the Mac is moving")
        #expect(draws { _ in } && model.statusText == "Listening · 1000 Hz")
        #expect(draws { $0.accelRate = 800 } && model.statusText == "Listening · 800 Hz")
        #expect(draws { $0.sensorOK = false } && model.health == .warning)
        model.daemonError = "No data from the motion sensor"
        #expect(draws { _ in } && model.daemonError == nil)
    }

    @Test func teachingNeedsAWorkingService() {
        let model = model()
        #expect(model.canTeach)
        model.serviceNeedsUpdate = true
        #expect(!model.canTeach)
        model.serviceNeedsUpdate = false
        model.daemonError = "No data from the motion sensor"
        #expect(!model.canTeach)
        model.daemonError = nil
        model.status?.sensorOK = false
        #expect(!model.canTeach)
        model.status = healthy
        model.connected = false
        #expect(!model.canTeach)
    }

    @Test func calibrationDiscardsPendingActions() {
        let model = model()
        addDouble(model)
        model.startCalibration()
        model.cancelCalibration()
        model.tick(now: 11)
        #expect(model.lastSlot == nil)
    }

    // MARK: - Wrong or repeated actions

    private func recordingModel() -> (AppModel, () -> [TriggerAction], () -> Void) {
        var config = AppConfig()
        config.playSound = false
        config.sideModel = SideModel.train(left: Array(repeating: tap(0), count: 4),
                                           right: Array(repeating: tap(0, side: -1), count: 4))
        config.triggers[TriggerSlot.left.rawValue] = TriggerAction(kind: .open, value: "/Applications/Claude.app")
        config.triggers[TriggerSlot.right.rawValue] = TriggerAction(kind: .open, value: "/Applications/Granola.app")
        var actions: [TriggerAction] = []
        var complete: ((String?) -> Void)?
        let model = AppModel(config: config, startServices: false, saveConfiguration: { _ in }, runAction: {
            actions.append($0)
            complete = $1
        })
        model.connected = true
        model.status = healthy
        return (model, { actions }, { complete?(nil) })
    }

    @Test func soundAndRattleAfterATriggerCannotStartAnotherOne() {
        // From the log: Left ×2 fired, then the chime and chassis rattle made
        // three more "knocks" within 0.7 s, which ran Left ×3 (Granola).
        let (model, actions, finish) = recordingModel()
        addDouble(model)
        model.tick(now: 10.95)
        #expect(actions().map(\.value) == ["/Applications/Claude.app"])
        finish()
        model.handleTap(tap(11.05))
        model.handleTap(tap(11.35))
        model.handleTap(tap(11.6))
        model.tick(now: 12.4)
        #expect(actions().count == 1)
    }

    @Test func tailOfAKnockBurstDuringCooldownIsNotAPattern() {
        let (model, actions, finish) = recordingModel()
        addDouble(model)
        model.tick(now: 10.95)
        finish()
        for i in 0..<5 { model.handleTap(tap(11.6 + Double(i) * 0.3)) }  // keeps knocking past the cooldown
        model.tick(now: 14)
        #expect(actions().count == 1)
    }

    @Test func knocksWhileAnActionRunsAreDroppedNotReplayed() {
        let (model, actions, finish) = recordingModel()
        addDouble(model)
        model.tick(now: 10.95)
        addDouble(model, start: 13)       // action still running (slow app)
        model.tick(now: 14)
        finish()
        model.tick(now: 14.5)
        #expect(actions().count == 1)
        addDouble(model, start: 16)       // after the cooldown, works again
        model.tick(now: 17)
        #expect(actions().count == 2)
    }

    @Test func weakEchoCannotTurnADoubleIntoATriple() {
        let (model, actions, _) = recordingModel()
        model.handleTap(tap(10, magnitude: 0.10))
        model.handleTap(tap(10.14, magnitude: 0.044))  // echo right after the first knock
        model.handleTap(tap(10.4, magnitude: 0.09))
        model.tick(now: 11.1)
        #expect(actions().map(\.value) == ["/Applications/Claude.app"])
    }

    @Test func faintNoiseAroundOneKnockIsNotAPattern() {
        let (model, actions, _) = recordingModel()
        model.handleTap(tap(10, magnitude: 0.059))
        model.handleTap(tap(10.12, magnitude: 0.051))
        model.handleTap(tap(10.38, magnitude: 0.398))
        model.tick(now: 11.1)
        #expect(actions().isEmpty)
    }

    @Test func unsureSidePatternDoesNothing() {
        let (model, actions, _) = recordingModel()
        model.handleTap(tap(10, side: 1))
        model.handleTap(tap(10.3, side: -0.9))   // one left, one right: muddled
        model.tick(now: 11)
        #expect(actions().isEmpty)
        #expect(model.lastSlot == nil)
    }

    // MARK: - Bumps that aren't knocks

    /// A knock whose direction only leans toward `side` (1 left, -1 right).
    private func leaningTap(_ time: Double, side: Double, lean: Double, magnitude: Double = 0.2) -> Tap {
        Tap(time: time, magnitude: magnitude, accelFirst: Vec3(side * lean, 1, 0), accelPeak: Vec3(side * lean, 0, 1),
            gyroSum: Vec3(1, side * lean, 0), gyroPeak: Vec3(1, side * lean, 1))
    }

    @Test func strongKnockCannotOutvoteABumpOnTheOtherSide() {
        // From the log: right 51%, then left 100%, ran Left ×2 as "left 99%".
        let (model, actions, _) = recordingModel()
        model.handleTap(leaningTap(10, side: -1, lean: 0.2))
        model.handleTap(tap(10.3))
        #expect(model.config.sideModel?.classify([leaningTap(0, side: -1, lean: 0.2), tap(0)]).side == .left)
        model.tick(now: 11)
        #expect(actions().isEmpty)
        #expect(model.lastSlot == nil)
    }

    @Test func bumpsMuchSofterThanYourKnockDoNothing() {
        let (model, actions, _) = recordingModel()
        model.config.knockStrength = 0.19
        // From the log, while typing on and off: 0.068, 0.032, 0.043 g ran Left ×3,
        // and 0.065, 0.057 g ran Left ×2. Taught knocks were about 0.19 g.
        for (t, g) in [(10.0, 0.068), (10.25, 0.032), (10.56, 0.043)] { model.handleTap(tap(t, magnitude: g)) }
        model.tick(now: 11.3)
        for (t, g) in [(13.0, 0.065), (13.3, 0.057)] { model.handleTap(tap(t, magnitude: g)) }
        model.tick(now: 14)
        #expect(actions().isEmpty)
        // A real knock with a softer second one still works.
        for (t, g) in [(16.0, 0.20), (16.3, 0.11)] { model.handleTap(tap(t, magnitude: g)) }
        model.tick(now: 17)
        #expect(actions().map(\.value) == ["/Applications/Claude.app"])
    }

    @Test func popoverSaysWhyKnocksDidNothing() {
        let (model, actions, _) = recordingModel()
        model.config.knockStrength = 0.2
        var moving = healthy
        moving.moving = true
        func burst(_ knocks: [Tap], quietAt: Double) -> String? {
            knocks.forEach { model.handleTap($0) }
            model.tick(now: quietAt)
            return model.message
        }

        // Closed, a bump leaves nothing behind.
        #expect(burst([tap(10), tap(10.3, side: -1)], quietAt: 11) == nil)

        model.isPopoverOpen = true
        #expect(burst([tap(20), tap(20.3, side: -1)], quietAt: 21) == "Heard both sides. Keep every knock on one side.")
        #expect(burst([tap(30, magnitude: 0.06), tap(30.3, magnitude: 0.06)], quietAt: 31) == "Too soft. Knock a little harder.")
        #expect(burst([tap(40)], quietAt: 41) == "Heard 1 knock. Knock twice.")
        #expect(burst((0..<5).map { tap(50 + Double($0) * 0.3) }, quietAt: 52) == "Heard 5 knocks. Knock twice.")
        model.status = moving
        model.status = healthy
        #expect(burst([tap(53), tap(53.3)], quietAt: 53.9) == "The Mac had just moved. Try again.")
        #expect(actions().isEmpty)

        // It's gone the next time the popover opens.
        model.isPopoverOpen = false
        model.isPopoverOpen = true
        #expect(model.message == nil)

        // A proper one runs, and says so.
        #expect(burst([tap(60), tap(60.3)], quietAt: 61)?.hasPrefix("Knock left") == true)
        #expect(actions().count == 1)
    }

    @Test func olderSideModelIsLearnedAgainFromTheSavedKnocks() throws {
        // Settings from before the side was read from how the Mac tips: a model of
        // 12 directions, and the taught knocks it came from.
        var old = AppConfig()
        old.sideModel = SideModel(meanLeft: Array(repeating: 1, count: 12), meanRight: Array(repeating: -1, count: 12),
                                  variance: Array(repeating: 0.02, count: 12), accuracy: 0.95, samples: 20)
        old.calibrationLeft = (0..<10).map { _ in tap(0).features }
        old.calibrationRight = (0..<10).map { _ in tap(0, side: -1).features }
        let read = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(old))
        #expect(read.sideModel == nil)

        var saved: AppConfig?
        let model = AppModel(config: read, startServices: false, saveConfiguration: { saved = $0 })
        #expect(model.config.sideModel?.classify([tap(0)]).side == .left)
        #expect(model.config.sideModel?.classify([tap(0, side: -1)]).side == .right)
        #expect(saved?.sideModel == model.config.sideModel)
    }

    @Test func usualKnockComesFromTeachingOrTheThreshold() throws {
        let old = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"threshold": 0.06}"#.utf8))
        #expect(abs(old.usualKnock - 0.15) < 0.0001)   // taught before knockStrength was saved
        let taught = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"threshold": 0.06, "knockStrength": 0.19}"#.utf8))
        #expect(taught.usualKnock == 0.19)
        let broken = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"knockStrength": -1}"#.utf8))
        #expect(broken.knockStrength == nil)
    }
}
