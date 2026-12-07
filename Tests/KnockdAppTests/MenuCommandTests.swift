import Foundation
import Testing
@testable import KnockdApp

struct MenuCommandTests {
    @Test @MainActor func closedAppDiscoveryRequiresAnExplicitOpen() {
        var lookups: [String] = []
        var completions = 0
        var failure: CommandError?
        AppMenuCommands.load(application: "test.closed-app", isTrusted: { true }, findRunningApplication: {
            lookups.append($0)
            return nil
        }) { result in
            completions += 1
            if case .failure(let error) = result { failure = error }
        }
        #expect(lookups == ["test.closed-app"])
        #expect(completions == 1)
        #expect(failure?.requiresOpenApplication == true)
    }

    @Test @MainActor func discoveryWithoutPermissionDoesNotTouchOtherApps() {
        var lookedUpApp = false
        var failure: CommandError?
        AppMenuCommands.load(application: "test.closed-app", isTrusted: { false }, findRunningApplication: { _ in
            lookedUpApp = true
            return nil
        }) { result in
            if case .failure(let error) = result { failure = error }
        }
        #expect(!lookedUpApp)
        #expect(failure?.requiresOpenApplication == false)
        #expect(failure?.message.contains("Accessibility") == true)
    }

    @Test func readsNestedCommandsWithoutSeparatorsOrMenuContainers() {
        let nodes = [MenuCommandNode(title: "Edit", children: [
            MenuCommandNode(title: "", children: [
                MenuCommandNode(title: "Undo", canPress: true),
                MenuCommandNode(title: ""),
                MenuCommandNode(title: "Find", children: [
                    MenuCommandNode(title: "", children: [MenuCommandNode(title: "Find…", canPress: true)])
                ])
            ])
        ])]
        #expect(MenuCommandNode.commands(in: nodes).map(\.path) == [["Edit", "Undo"], ["Edit", "Find", "Find…"]])
    }

    @Test func commandsWithSameNameInDifferentMenusStayDistinct() {
        let nodes = ["File", "Window"].map {
            MenuCommandNode(title: $0, children: [MenuCommandNode(title: "Close", canPress: true)])
        }
        let commands = MenuCommandNode.commands(in: nodes)
        #expect(commands.count == 2)
        #expect(commands[0].id != commands[1].id)
    }

    @Test func selectedCommandRoundTripsWithoutTypedKeys() throws {
        let action = TriggerAction(kind: .appMenu, application: "com.apple.TextEdit", applicationName: "TextEdit",
                                   menuPath: ["File", "New"])
        #expect(action.value.isEmpty)
        #expect(action.validationError == nil)
        #expect(action.needsAccessibility)
        #expect(action.displayName == "TextEdit: New")
        let saved = try JSONDecoder().decode(TriggerAction.self, from: JSONEncoder().encode(action))
        #expect(saved == action)
    }

    @Test func requiresBothAnAppAndACompleteCommandPath() {
        #expect(TriggerAction(kind: .appMenu, menuPath: ["File", "New"]).validationError != nil)
        #expect(TriggerAction(kind: .appMenu, application: "com.apple.TextEdit").validationError != nil)
        #expect(TriggerAction(kind: .appMenu, application: "com.apple.TextEdit", menuPath: ["File"]).validationError != nil)
        #expect(TriggerAction(kind: .appMenu, application: "com.apple.TextEdit", menuPath: ["File", ""]).validationError != nil)
    }

    @Test func commandTitlesPreservePunctuationAndUnicode() {
        let command = AppMenuCommand(path: ["Format", "Police", "Plus grand…"])
        #expect(command.title == "Police › Plus grand…")
        #expect(command.group == "Format")
    }

    @Test func excludesSystemMenusAndUnnamedRows() {
        let nodes = [
            MenuCommandNode(title: "Apple", children: [MenuCommandNode(title: "Shut Down", canPress: true)]),
            MenuCommandNode(title: "Edit", children: [MenuCommandNode(title: "Find", children: [
                MenuCommandNode(title: "", canPress: true), MenuCommandNode(title: "Find…", canPress: true)
            ])])
        ]
        #expect(MenuCommandNode.commands(in: nodes).map(\.path) == [["Edit", "Find", "Find…"]])
    }
}
