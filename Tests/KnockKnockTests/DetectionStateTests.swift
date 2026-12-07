import Testing
import KnockCore
@testable import KnockKnock

@MainActor
struct DetectionStateTests {
    @Test func overlappingActionsCannotLaunchCompetingApps() {
        var config = AppConfig()
        config.triggers[TriggerSlot.left2.rawValue] = TriggerAction(kind: .open, value: "/Applications/First.app")
        config.triggers[TriggerSlot.right2.rawValue] = TriggerAction(kind: .open, value: "/Applications/Second.app")
        var actions: [TriggerAction] = []
        var complete: ((String?) -> Void)?
        let model = AppModel(config: config, startServices: false, saveConfiguration: { _ in }, runAction: {
            actions.append($0)
            complete = $1
        })

        model.test(.left2)
        model.test(.left2)
        model.test(.right2)
        #expect(actions.count == 1)
        #expect(model.runningSlots == [.left2])

        complete?(nil)
        #expect(model.runningSlots.isEmpty)
        #expect(actions.count == 1) // Ignored actions are not queued to open later.
        model.test(.right2)
        #expect(actions.count == 2)
        #expect(model.runningSlots == [.right2])

        complete?("The app closed.")
        #expect(model.runningSlots.isEmpty)
        model.test(.right2)
        #expect(actions.count == 3)
    }

    private func tap(_ time: Double, side: Double = 1, magnitude: Double = 0.2) -> Tap {
        Tap(time: time, magnitude: magnitude, accelFirst: Vec3(side, 0, 0), accelPeak: Vec3(side, 0, 0),
            gyroSum: Vec3(0, side, 0), gyroPeak: Vec3(0, side, 0))
    }

    private var healthy: SensorStatus {
        SensorStatus(level: 0, noise: 0, threshold: 0.05, accelRate: 1000, gyroRate: 1000, moving: false, sensorOK: true)
    }

    private func model() -> AppModel {
        var config = AppConfig()
        config.playSound = false
        config.sideModel = SideModel.train(left: Array(repeating: tap(0).features, count: 4),
                                           right: Array(repeating: tap(0, side: -1).features, count: 4))
        let model = AppModel(config: config, startServices: false, saveConfiguration: { _ in })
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
        #expect(model.lastSlot == .left2)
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
        #expect(model.lastSlot == .left2)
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
        #expect(model.lastSlot == .left2)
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
        #expect(model.lastSlot == .left2)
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
        #expect(model.lastSlot == .left2)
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

    @Test func lateKeyboardEventCancelsVibrationPattern() {
        let model = model()
        addDouble(model)
        model.noteInput(at: 10.35)
        model.tick(now: 11)
        #expect(model.lastSlot == nil)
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

    @Test func leftKnockStillInRhythmIsNotTheFirstRightKnock() {
        // From the log: 8 left knocks 0.6 s apart, then a 9th left knock
        // 0.59 s later filled the first right dot by itself.
        var session = CalibrationSession()
        for i in 0..<8 { session.add(tap(10 + Double(i) * 0.65)) }
        #expect(session.step == .right)
        let last = 10 + 7 * 0.65
        #expect(session.add(tap(last + 0.59)) == .switchingSides)
        #expect(session.add(tap(last + 1.3)) == .switchingSides)  // still going: pause restarts
        #expect(session.right.isEmpty)
        #expect(session.isPausing(at: last + 2))
        #expect(session.add(tap(last + 2.6, side: -1)) == .counted)
        #expect(session.right.count == 1)
    }

    @Test func teachingIgnoresEchoesOfACountedKnock() {
        var session = CalibrationSession()
        session.add(tap(10))
        #expect(session.add(tap(10.15)) == .tooSoon)
        session.add(tap(10.9))
        #expect(session.left.count == 2)
    }

    @Test func undoAcrossTheSwitchCancelsThePause() {
        var session = CalibrationSession()
        for i in 0..<8 { session.add(tap(10 + Double(i))) }
        session.undo()
        #expect(session.step == .left && session.left.count == 7)
        #expect(session.add(tap(17.5)) == .counted)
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
        config.sideModel = SideModel.train(left: Array(repeating: tap(0).features, count: 4),
                                           right: Array(repeating: tap(0, side: -1).features, count: 4))
        config.triggers[TriggerSlot.left2.rawValue] = TriggerAction(kind: .open, value: "/Applications/Claude.app")
        config.triggers[TriggerSlot.left3.rawValue] = TriggerAction(kind: .open, value: "/Applications/Granola.app")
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
}
