import AppKit
import Testing
@testable import KnockdApp

struct ActionTests {
    @Test(arguments: ["cmd+shift+p", "ctrl+grave", "option+left", "space", " CMD + SHIFT + P \n"])
    func acceptsKeyboardCommands(_ text: String) throws {
        let combo = try #require(KeyCombo(text))
        #expect(combo.supportsApplicationTarget)
    }

    @Test(arguments: ["", "+", "cmd+", "+p", "cmd++p", "cmd+shift", "typo+p", "cmd+playpause"])
    func rejectsMalformedKeyboardCommands(_ text: String) {
        #expect(KeyCombo(text) == nil)
    }

    @Test func mediaKeysCannotTargetAnApplication() throws {
        #expect(try #require(KeyCombo("playpause")).supportsApplicationTarget == false)
        let action = TriggerAction(kind: .appKeystroke, value: "playpause", application: "com.apple.TextEdit")
        #expect(action.validationError != nil)
        #expect(TriggerAction(kind: .keystroke, value: "playpause").validationError == nil)
    }

    @Test func applicationCommandRequiresATarget() {
        #expect(TriggerAction(kind: .appKeystroke, value: "cmd+n").validationError != nil)
        #expect(TriggerAction(kind: .appKeystroke, value: "cmd+n", application: "com.apple.TextEdit").validationError == nil)
    }

    @Test func olderActionsKeepTheirChoices() throws {
        let action = try JSONDecoder().decode(TriggerAction.self, from: Data(#"{"kind":"keystroke","value":"playpause"}"#.utf8))
        #expect(action.enabled)
        #expect(action.application == nil)
        #expect(action.displayName == "Play / Pause")
    }

    @Test func appCommandRoundTripsIncludingDisabledState() throws {
        let action = TriggerAction(kind: .appKeystroke, value: "cmd+shift+p", enabled: false,
                                   application: "com.microsoft.VSCode", applicationName: "Visual Studio Code")
        let decoded = try JSONDecoder().decode(TriggerAction.self, from: JSONEncoder().encode(action))
        #expect(decoded == action)
        #expect(!decoded.isOn)
        #expect(decoded.displayName == "Visual Studio Code: Command Palette")
    }

    @Test func settingsClampOutOfRangeDetectionValues() throws {
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"threshold":-1,"maxGap":100}"#.utf8))
        #expect(config.threshold == Sensitivity.light)
        #expect(config.maxGap == 1.2)
    }

    @Test func fourTriggersBecomeTwoKeepingWhatWasOn() throws {
        let json = #"{"triggers":{"left2":{"kind":"open","value":"A","enabled":false},"left3":{"kind":"open","value":"B"},"#
            + #""right2":{"kind":"open","value":"C"},"right3":{"kind":"open","value":"D"}}}"#
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        #expect(config.action(for: .left).value == "B")    // ×2 was off, so ×3's action
        #expect(config.action(for: .right).value == "C")
        #expect(Set(config.triggers.keys) == ["left", "right"])
    }

    @Test func corruptCalibrationDoesNotDiscardTriggers() throws {
        let json = #"{"sideModel":{"meanLeft":[1,2],"meanRight":[1],"variance":[1],"accuracy":1,"samples":16},"triggers":{"left2":{"kind":"open","value":"Safari"}}}"#
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        #expect(config.sideModel == nil)
        #expect(config.action(for: .left).value == "Safari")   // ×2 settings move to the side
    }

    @Test func feedbackEmailStartsBlank() throws {
        let url = try #require(Feedback.url)
        #expect(url.absoluteString == "mailto:\(Feedback.address)?subject=Knockd%20feedback")
    }
}
