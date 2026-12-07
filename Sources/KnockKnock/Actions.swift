import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Runs trigger actions as the logged-in user.
enum ActionRunner {
    /// `completion` gets nil on success or an error message, on the main queue.
    static func run(_ action: TriggerAction, completion: @escaping (String?) -> Void) {
        let value = action.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = action.validationError {
            completion(error)
            return
        }
        switch action.kind {
        case .none:
            completion(nil)
        case .shortcut:
            runProcess("/usr/bin/shortcuts", ["run", value], completion: completion)
        case .shell:
            runProcess("/bin/zsh", ["-lc", value], completion: completion)
        case .keystroke:
            guard let combo = KeyCombo(value) else {
                completion("unknown key combo “\(value)”")
                return
            }
            guard AXIsProcessTrusted() else {
                completion("keystrokes need Accessibility permission")
                return
            }
            combo.post()
            completion(nil)
        case .open:
            open(value, completion: completion)
        case .appKeystroke:
            runAppCommand(action, completion: completion)
        case .appMenu:
            withActiveApplication(action) { result in
                switch result {
                case .failure(let error): completion(error.localizedDescription)
                case .success(let app):
                    AppMenuCommands.perform(path: action.menuPath ?? [], in: app.processIdentifier,
                                            completion: completion)
                }
            }
        }
    }

    private static func runAppCommand(_ action: TriggerAction, completion: @escaping (String?) -> Void) {
        guard AXIsProcessTrusted() else {
            completion("Allow Accessibility in Settings to send app commands.")
            return
        }
        guard let combo = KeyCombo(action.value),
              combo.supportsApplicationTarget else {
            completion("Choose an app and command.")
            return
        }
        withActiveApplication(action) { result in
            switch result {
            case .failure(let error): completion(error.localizedDescription)
            case .success(let app):
                combo.post(to: app.processIdentifier)
                completion(nil)
            }
        }
    }

    static func applicationURL(_ identifier: String) -> URL? {
        identifier.hasPrefix("/") ? URL(fileURLWithPath: identifier)
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
    }

    static func runningApplication(_ identifier: String) -> NSRunningApplication? {
        guard let url = applicationURL(identifier)?.resolvingSymlinksInPath().standardizedFileURL else { return nil }
        return NSWorkspace.shared.runningApplications.first {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == url
        }
    }

    /// Brings a running app forward without a reopen event, so it never opens
    /// an extra window. A background app's own `activate()` is often refused
    /// since macOS 14, so with Accessibility it also asks the app to be frontmost.
    static func bringToFront(_ app: NSRunningApplication) {
        guard !app.isTerminated, !app.isActive else { return }
        NSApp?.yieldActivation(to: app)
        _ = app.activate()
        if AXIsProcessTrusted() {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.5)
            AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }

    /// Waits until `app` is active, up to `timeout`. Calls back once, with whether it got there.
    static func waitUntilActive(_ app: NSRunningApplication, timeout: Double,
                                completion: @escaping (Bool) -> Void) {
        let deadline = DispatchTime.now() + timeout
        func check() {
            if app.isTerminated { return completion(false) }
            if app.isFinishedLaunching && app.isActive { return completion(true) }
            if DispatchTime.now() >= deadline { return completion(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: check)
        }
        check()
    }

    private static func openApplication(at url: URL, completion: @escaping (String?) -> Void) {
        if let app = runningApplication(url.path) {
            bringToFront(app)
            waitUntilActive(app, timeout: 1.5) { active in
                guard !active else { return completion(nil) }
                // Last resort: Launch Services can always activate, at the cost of a reopen event.
                launch(url, completion: completion)
            }
            return
        }
        launch(url, completion: completion)
    }

    private static func launch(_ url: URL, completion: @escaping (String?) -> Void) {
        if let bundleID = Bundle(url: url)?.bundleIdentifier {
            NSApp?.yieldActivation(toApplicationWithBundleIdentifier: bundleID)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.allowsRunningApplicationSubstitution = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            DispatchQueue.main.async {
                completion(error?.localizedDescription ?? (app == nil ? "Could not open the app." : nil))
            }
        }
    }

    private static func withActiveApplication(_ action: TriggerAction,
                                              completion: @escaping (Result<NSRunningApplication, CommandError>) -> Void) {
        guard AXIsProcessTrusted() else {
            completion(.failure(CommandError("Allow Accessibility in Settings to run app commands.")))
            return
        }
        guard let identifier = action.application else {
            completion(.failure(CommandError("Choose an app first.")))
            return
        }
        let url = applicationURL(identifier)
        guard let url, FileManager.default.fileExists(atPath: url.path) else {
            completion(.failure(CommandError("\(action.targetName) is unavailable. Choose the app again.")))
            return
        }
        if let bundleID = Bundle(url: url)?.bundleIdentifier {
            NSApp?.yieldActivation(toApplicationWithBundleIdentifier: bundleID)
        }
        if let app = runningApplication(identifier) {
            // Activate the existing instance without a reopen event creating another window.
            bringToFront(app)
            waitForApplication(app, completion: completion)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.allowsRunningApplicationSubstitution = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            DispatchQueue.main.async {
                guard let app, error == nil else {
                    completion(.failure(CommandError(error?.localizedDescription ?? "Could not open \(action.targetName).")))
                    return
                }
                // Opening is asynchronous; a fixed delay can send keys before a window is ready.
                waitForApplication(app, completion: completion)
            }
        }
    }

    /// The command goes to this app's own process either way, so it can never
    /// land in whatever app happened to be in front. Coming forward first is
    /// only for show: if the app is slow to activate, the command still runs
    /// once rather than failing and tempting a second knock.
    private static func waitForApplication(_ app: NSRunningApplication,
                                           completion: @escaping (Result<NSRunningApplication, CommandError>) -> Void) {
        waitUntilLaunched(app, deadline: .now() + 5) { launched in
            guard launched else {
                completion(.failure(CommandError("The app did not finish opening. Try again.")))
                return
            }
            bringToFront(app)
            waitUntilActive(app, timeout: 1.5) { active in
                // Let a freshly activated window become key before the command arrives.
                DispatchQueue.main.asyncAfter(deadline: .now() + (active ? 0.15 : 0)) {
                    guard !app.isTerminated, AXIsProcessTrusted() else {
                        completion(.failure(CommandError("The app quit or Accessibility permission was removed.")))
                        return
                    }
                    completion(.success(app))
                }
            }
        }
    }

    private static func waitUntilLaunched(_ app: NSRunningApplication, deadline: DispatchTime,
                                          completion: @escaping (Bool) -> Void) {
        if app.isTerminated { return completion(false) }
        if app.isFinishedLaunching { return completion(true) }
        if DispatchTime.now() >= deadline { return completion(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            waitUntilLaunched(app, deadline: deadline, completion: completion)
        }
    }

    private static func open(_ value: String, completion: @escaping (String?) -> Void) {
        if !value.hasPrefix("/") && !value.hasPrefix("~"), let url = URL(string: value), url.scheme != nil {
            if url.isFileURL && url.pathExtension.lowercased() == "app" {
                openApplication(at: url, completion: completion)
                return
            }
            completion(NSWorkspace.shared.open(url) ? nil : "could not open \(value)")
            return
        }
        let path = (value as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            if url.pathExtension.lowercased() == "app" {
                openApplication(at: url, completion: completion)
            } else {
                completion(NSWorkspace.shared.open(url) ? nil : "could not open \(path)")
            }
            return
        }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: value) {
            openApplication(at: appURL, completion: completion)
            return
        }
        runProcess("/usr/bin/open", ["-a", value], completion: completion)
    }

    static func runProcess(_ path: String, _ arguments: [String], completion: @escaping (String?) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        do {
            try process.run()
        } catch {
            completion(error.localizedDescription)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let status = process.terminationStatus
            let message = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines).prefix(200) ?? ""
            DispatchQueue.main.async {
                completion(status == 0 ? nil : "exit \(status)" + (message.isEmpty ? "" : ": \(message)"))
            }
        }
    }

    /// Lists the user's Shortcuts by name.
    static func listShortcuts(completion: @escaping ([String]) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let names = process.terminationStatus == 0 ? String(data: data, encoding: .utf8)?
                .split(separator: "\n").map(String.init).filter { !$0.isEmpty }.sorted() ?? []
                : []
            DispatchQueue.main.async { completion(names) }
        }
    }
}

extension TriggerAction {
    var validationError: String? {
        guard kind != .none else { return nil }
        if kind == .appMenu {
            guard let application, !application.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return "Choose an app first."
            }
            guard let menuPath, menuPath.count >= 2, menuPath.allSatisfy({ !$0.isEmpty }) else {
                return "Choose a command."
            }
            return nil
        }
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return kind == .appKeystroke ? "Enter a keyboard shortcut, such as cmd+shift+p." : "Enter an action first."
        }
        if needsAccessibility {
            guard let combo = KeyCombo(value) else { return "Use a key combo such as cmd+shift+p or ctrl+grave." }
            if kind == .appKeystroke {
                guard let application, !application.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return "Choose the app that should receive this command."
                }
                if !combo.supportsApplicationTarget {
                    return "Media keys control the system. Use the app’s own keyboard shortcut here."
                }
            }
        }
        return nil
    }
}

/// Parses and posts key combos like "cmd+shift+4", "ctrl+opt+right" or "playpause".
struct KeyCombo {
    enum Key {
        case code(CGKeyCode)
        case media(Int32)
    }

    let key: Key
    let flags: CGEventFlags

    init?(_ text: String) {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let keyName = parts.last, !keyName.isEmpty else { return nil }
        var flags: CGEventFlags = []
        for modifier in parts.dropLast() {
            switch modifier {
            case "cmd", "command", "⌘": flags.insert(.maskCommand)
            case "shift", "⇧": flags.insert(.maskShift)
            case "opt", "option", "alt", "⌥": flags.insert(.maskAlternate)
            case "ctrl", "control", "⌃": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default: return nil
            }
        }
        if let media = Self.mediaKeys[keyName], flags.isEmpty {
            key = .media(media)
        } else if let code = Self.keyCodes[keyName] {
            key = .code(CGKeyCode(code))
        } else {
            return nil
        }
        self.flags = flags
    }

    var supportsApplicationTarget: Bool {
        if case .code = key { return true }
        return false
    }

    func post(to processID: pid_t? = nil) {
        switch key {
        case .code(let code):
            let source = CGEventSource(stateID: .hidSystemState)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
                event?.flags = flags
                if let processID {
                    event?.postToPid(processID)
                } else {
                    event?.post(tap: .cghidEventTap)
                }
            }
        case .media(let media):
            guard processID == nil else { return }
            for down in [true, false] {
                let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
                let data1 = Int((media << 16) | ((down ? 0xA : 0xB) << 8))
                let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags,
                                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                               data1: data1, data2: -1)
                event?.cgEvent?.post(tap: .cghidEventTap)
            }
        }
    }

    // NX_KEYTYPE_* values from IOKit/hidsystem/ev_keymap.h
    private static let mediaKeys: [String: Int32] = [
        "playpause": 16, "play": 16, "pause": 16,
        "next": 17, "previous": 18, "prev": 18,
        "volumeup": 0, "volumedown": 1, "mute": 7,
        "brightnessup": 2, "brightnessdown": 3,
    ]

    private static let keyCodes: [String: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
        "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
        "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
        "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
        "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
        "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
        "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12,
        "space": kVK_Space, "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab,
        "esc": kVK_Escape, "escape": kVK_Escape, "delete": kVK_Delete, "backspace": kVK_Delete,
        "forwarddelete": kVK_ForwardDelete,
        "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow,
        "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
        "minus": kVK_ANSI_Minus, "-": kVK_ANSI_Minus, "equal": kVK_ANSI_Equal, "=": kVK_ANSI_Equal,
        "comma": kVK_ANSI_Comma, ",": kVK_ANSI_Comma, "period": kVK_ANSI_Period, ".": kVK_ANSI_Period,
        "slash": kVK_ANSI_Slash, "/": kVK_ANSI_Slash, "semicolon": kVK_ANSI_Semicolon, ";": kVK_ANSI_Semicolon,
        "quote": kVK_ANSI_Quote, "'": kVK_ANSI_Quote, "backslash": kVK_ANSI_Backslash, "\\": kVK_ANSI_Backslash,
        "leftbracket": kVK_ANSI_LeftBracket, "[": kVK_ANSI_LeftBracket,
        "rightbracket": kVK_ANSI_RightBracket, "]": kVK_ANSI_RightBracket,
        "grave": kVK_ANSI_Grave, "`": kVK_ANSI_Grave,
    ]
}
