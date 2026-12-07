import AppKit
import ApplicationServices

struct CommandError: LocalizedError {
    let message: String
    var requiresOpenApplication = false
    var canRetryMenuRead = false
    init(_ message: String, requiresOpenApplication: Bool = false, canRetryMenuRead: Bool = false) {
        self.message = message
        self.requiresOpenApplication = requiresOpenApplication
        self.canRetryMenuRead = canRetryMenuRead
    }
    var errorDescription: String? { message }
}

struct AppMenuCommand: Identifiable, Equatable, Sendable {
    let path: [String]
    var id: [String] { path }
    var group: String { path.first ?? "Commands" }
    var title: String { path.dropFirst().joined(separator: " › ") }
}

struct CommandApplication: Identifiable {
    let url: URL
    let identifier: String
    let name: String
    var id: String { url.path }

    static func available() -> [Self] {
        let manager = FileManager.default
        let folders = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                       manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        var urls = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleURL))
        func scan(_ folder: URL, depth: Int) {
            guard let children = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                                 options: [.skipsHiddenFiles]) else { return }
            for url in children {
                if url.pathExtension == "app" { urls.insert(url) }
                else if depth > 0, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    scan(url, depth: depth - 1)
                }
            }
        }
        for folder in folders { scan(folder, depth: 1) }
        return urls.compactMap { url -> Self? in
            guard let bundle = Bundle(url: url), bundle.bundleIdentifier != Bundle.main.bundleIdentifier,
                  bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true,
                  !url.path.contains("/Contents/") else { return nil }
            return Self(url: url, identifier: bundle.bundleIdentifier ?? url.path,
                        name: manager.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// A value snapshot keeps menu traversal testable without controlling another app.
struct MenuCommandNode: Sendable {
    var title: String
    var canPress = false
    var children: [MenuCommandNode] = []

    static func commands(in nodes: [Self]) -> [AppMenuCommand] {
        var result: [AppMenuCommand] = []
        var seen = Set<[String]>()
        func visit(_ node: Self, path: [String]) {
            let path = node.title.isEmpty ? path : path + [node.title]
            if !node.title.isEmpty, node.children.isEmpty, node.canPress, path.count >= 2, seen.insert(path).inserted {
                result.append(AppMenuCommand(path: path))
            }
            for child in node.children { visit(child, path: path) }
        }
        for node in nodes where node.title != "Apple" { visit(node, path: []) }
        return result
    }
}

enum AppMenuCommands {
    /// Discovery is read-only: choosing or refreshing an app must never launch or reopen it.
    static func load(application identifier: String,
                     isTrusted: () -> Bool = { AXIsProcessTrusted() },
                     findRunningApplication: (String) -> NSRunningApplication? = ActionRunner.runningApplication,
                     completion: @escaping (Result<[AppMenuCommand], CommandError>) -> Void) {
        guard isTrusted() else {
            completion(.failure(CommandError("Allow Accessibility to see this app’s menu commands.")))
            return
        }
        guard let app = findRunningApplication(identifier), !app.isTerminated else {
            completion(.failure(CommandError("Open this app to read its menu commands.", requiresOpenApplication: true)))
            return
        }
        readWhenReady(app, deadline: .now() + 5, completion: completion)
    }

    /// Called only by the explicit Open button, never by selection, refresh, or view appearance.
    static func openForBrowsing(application identifier: String,
                                completion: @escaping (Result<[AppMenuCommand], CommandError>) -> Void) {
        guard AXIsProcessTrusted() else {
            completion(.failure(CommandError("Allow Accessibility to see this app’s menu commands.")))
            return
        }
        if let app = ActionRunner.runningApplication(identifier), !app.isTerminated {
            readWhenReady(app, deadline: .now() + 5, completion: completion)
            return
        }
        guard let url = ActionRunner.applicationURL(identifier), FileManager.default.fileExists(atPath: url.path) else {
            completion(.failure(CommandError("This app is unavailable. Choose it again.")))
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.allowsRunningApplicationSubstitution = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            DispatchQueue.main.async {
                guard let app, error == nil else {
                    completion(.failure(CommandError(error?.localizedDescription ?? "Could not open the app.")))
                    return
                }
                readWhenReady(app, deadline: .now() + 5, completion: completion)
            }
        }
    }

    private static func readWhenReady(_ app: NSRunningApplication, deadline: DispatchTime,
                                      completion: @escaping (Result<[AppMenuCommand], CommandError>) -> Void) {
        guard !app.isTerminated, DispatchTime.now() < deadline else {
            completion(.failure(CommandError("Open the app, then refresh its commands.")))
            return
        }
        guard app.isFinishedLaunching else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                readWhenReady(app, deadline: deadline, completion: completion)
            }
            return
        }
        let pid = app.processIdentifier
        // Accessibility calls are synchronous IPC. A slow app must not freeze this menu.
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<[AppMenuCommand], CommandError>
            do {
                let reader = MenuReader(pid: pid, deadline: deadline)
                let menu = try reader.menuBar()
                let appMenus = try reader.children(menu).filter { try reader.title($0) != "Apple" }
                let nodes = try appMenus.map { try reader.snapshot($0) }
                result = .success(MenuCommandNode.commands(in: nodes))
            } catch let error as CommandError {
                result = .failure(error)
            } catch {
                result = .failure(CommandError(error.localizedDescription))
            }
            DispatchQueue.main.async {
                // Launch completion can arrive before the app publishes its menus.
                // Only retry read-only discovery; command execution is never retried.
                if case .failure(let error) = result, error.canRetryMenuRead,
                   !app.isTerminated, DispatchTime.now() < deadline {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        readWhenReady(app, deadline: deadline, completion: completion)
                    }
                } else {
                    completion(result)
                }
            }
        }
    }

    static func perform(path: [String], in pid: pid_t, completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let error: String?
            do {
                let reader = MenuReader(pid: pid)
                var items = try reader.children(reader.menuBar())
                var target: AXUIElement?
                for (index, title) in path.enumerated() {
                    let matches = try items.filter { try reader.title($0) == title }
                    guard matches.count == 1, let match = matches.first else {
                        throw CommandError("The command “\(path.last ?? "")” is no longer available. Choose it again.")
                    }
                    target = match
                    if index < path.count - 1 {
                        items = try reader.menuItems(below: match)
                    }
                }
                guard let target, try reader.attribute(target, kAXEnabledAttribute) as? Bool == true else {
                    throw CommandError("“\(path.last ?? "Command")” is unavailable in the app’s current window.")
                }
                let status = AXUIElementPerformAction(target, kAXPressAction as CFString)
                if status == .cannotComplete {
                    // A modal command can time out after running. Never retry automatically.
                    throw CommandError("The app did not confirm the command. Check its window before trying again.")
                }
                guard status == .success else {
                    throw CommandError("The app could not run this menu command. Open it and try again.")
                }
                error = nil
            } catch let failure {
                error = failure.localizedDescription
            }
            DispatchQueue.main.async { completion(error) }
        }
    }
}

/// Each reader belongs to one worker and has a bounded IPC budget.
private final class MenuReader {
    private let app: AXUIElement
    private let deadline: DispatchTime
    private var remainingNodes = 800

    init(pid: pid_t, deadline: DispatchTime = .now() + 5) {
        app = AXUIElementCreateApplication(pid)
        self.deadline = deadline
    }

    func attribute(_ element: AXUIElement, _ name: String) throws -> CFTypeRef? {
        guard DispatchTime.now() < deadline else {
            throw CommandError("Reading commands took too long. Open the app and refresh.")
        }
        AXUIElementSetMessagingTimeout(element, 0.3)
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        if result == .cannotComplete {
            throw CommandError("This app’s menus aren’t ready. Open its main window, then refresh.", canRetryMenuRead: true)
        }
        if result == .apiDisabled {
            throw CommandError("Cannot read this app’s menus. Check Accessibility permission, then refresh.")
        }
        return result == .success ? value : nil
    }

    func menuBar() throws -> AXUIElement {
        guard let value = try attribute(app, kAXMenuBarAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            throw CommandError("This app does not expose menu commands. Open its main window, then refresh.", canRetryMenuRead: true)
        }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    func title(_ element: AXUIElement) throws -> String {
        try attribute(element, kAXTitleAttribute) as? String ?? ""
    }

    func children(_ element: AXUIElement) throws -> [AXUIElement] {
        try attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    func menuItems(below element: AXUIElement) throws -> [AXUIElement] {
        var result: [AXUIElement] = []
        for child in try children(element) {
            if try attribute(child, kAXRoleAttribute) as? String == kAXMenuRole {
                result += try children(child)
            }
        }
        return result
    }

    func snapshot(_ element: AXUIElement, depth: Int = 0) throws -> MenuCommandNode {
        guard depth < 16, remainingNodes > 0 else {
            throw CommandError("This app has too many menu items to read. Close extra windows and refresh.")
        }
        remainingNodes -= 1
        let name = try title(element)
        let role = try attribute(element, kAXRoleAttribute) as? String
        guard role == kAXMenuBarItemRole || role == kAXMenuItemRole || role == kAXMenuRole else {
            return MenuCommandNode(title: "")
        }
        let nodes = try children(element).map { try snapshot($0, depth: depth + 1) }
        var actions: CFArray?
        AXUIElementSetMessagingTimeout(element, 0.3)
        AXUIElementCopyActionNames(element, &actions)
        let enabled = try attribute(element, kAXEnabledAttribute) as? Bool == true
        let canPress = enabled && (actions as? [String])?.contains(kAXPressAction) == true
        return MenuCommandNode(title: role == kAXMenuRole ? "" : name, canPress: canPress, children: nodes)
    }
}
