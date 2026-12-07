import Foundation
import KnockCore

enum ActionKind: String, Codable, CaseIterable, Identifiable {
    case none, shortcut, shell, keystroke, open, appKeystroke, appMenu

    var id: String { rawValue }
}

struct TriggerAction: Codable, Equatable {
    var kind: ActionKind = .none
    var value = ""
    /// Switched off keeps the choice, so turning it back on restores it.
    var enabled = true
    var application: String?
    var applicationName: String?
    var menuPath: [String]?

    init(kind: ActionKind = .none, value: String = "", enabled: Bool = true,
         application: String? = nil, applicationName: String? = nil, menuPath: [String]? = nil) {
        self.kind = kind
        self.value = value
        self.enabled = enabled
        self.application = application
        self.applicationName = applicationName
        self.menuPath = menuPath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(ActionKind.self, forKey: .kind) ?? .none
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        application = try c.decodeIfPresent(String.self, forKey: .application)
        applicationName = try c.decodeIfPresent(String.self, forKey: .applicationName)
        menuPath = try c.decodeIfPresent([String].self, forKey: .menuPath)
    }

    var isOn: Bool { enabled && kind != .none }
    var needsAccessibility: Bool { kind == .keystroke || kind == .appKeystroke || kind == .appMenu }
    var targetName: String { applicationName ?? application ?? "Choose an app" }

    var summary: String {
        let v = value.trimmingCharacters(in: .whitespaces)
        switch kind {
        case .none: return "—"
        case .shortcut: return v.isEmpty ? "Shortcut" : "Shortcut: \(v)"
        case .shell: return "$ \(v)"
        case .keystroke: return "⌨ \(v)"
        case .open: return "Open \(v)"
        case .appKeystroke: return "\(targetName): \(v)"
        case .appMenu: return "\(targetName): \((menuPath ?? []).joined(separator: " › "))"
        }
    }

    /// What the dropdown shows for the current choice.
    var displayName: String {
        let v = value.trimmingCharacters(in: .whitespaces)
        if let preset = Preset.match(self) { return preset.title }
        switch kind {
        case .none: return "Pick…"
        case .shortcut: return v.isEmpty ? "Shortcut" : v
        case .open where v.hasSuffix(".app"): return ((v as NSString).lastPathComponent as NSString).deletingPathExtension
        case .open: return "Open \(v)"
        case .shell: return "Command"
        case .keystroke: return "Keys \(v)"
        case .appKeystroke:
            let command = AppCommandPreset.forApplication(application).first { $0.keys == v }?.title ?? v
            return "\(targetName): \(command)"
        case .appMenu: return "\(targetName): \(menuPath?.last ?? "Choose command…")"
        }
    }
}

struct AppCommandPreset: Identifiable {
    let title: String
    let keys: String
    var id: String { keys }

    static func forApplication(_ identifier: String?) -> [Self] {
        switch identifier {
        case "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders":
            return [.init(title: "Command Palette", keys: "cmd+shift+p"),
                    .init(title: "Toggle terminal", keys: "ctrl+grave"),
                    .init(title: "Quick Open", keys: "cmd+p")]
        case "us.zoom.xos":
            return [.init(title: "Mute / unmute microphone", keys: "cmd+shift+a"),
                    .init(title: "Start / stop video", keys: "cmd+shift+v")]
        case "com.spotify.client":
            return [.init(title: "Play / pause", keys: "space"),
                    .init(title: "Search", keys: "cmd+k"),
                    .init(title: "Go to queue", keys: "opt+shift+q")]
        default:
            return []
        }
    }
}

/// Ready-made actions, so nobody has to type anything.
struct Preset: Identifiable {
    let title: String
    let kind: ActionKind
    let value: String
    var id: String { title }

    static let media: [Preset] = [
        Preset(title: "Play / Pause", kind: .keystroke, value: "playpause"),
        Preset(title: "Next track", kind: .keystroke, value: "next"),
        Preset(title: "Previous track", kind: .keystroke, value: "previous"),
        Preset(title: "Mute", kind: .keystroke, value: "mute"),
        Preset(title: "Volume up", kind: .keystroke, value: "volumeup"),
        Preset(title: "Volume down", kind: .keystroke, value: "volumedown"),
    ]

    static let system: [Preset] = [
        Preset(title: "Screenshot: whole screen", kind: .keystroke, value: "cmd+shift+3"),
        Preset(title: "Screenshot: pick an area", kind: .keystroke, value: "cmd+shift+4"),
        Preset(title: "Lock screen", kind: .keystroke, value: "ctrl+cmd+q"),
    ]

    static func match(_ action: TriggerAction) -> Preset? {
        (media + system).first { $0.kind == action.kind && $0.value == action.value }
    }
}

enum TriggerSlot: String, Codable, CaseIterable, Identifiable {
    case left2, left3, right2, right3

    var id: String { rawValue }
    var side: Side { self == .left2 || self == .left3 ? .left : .right }
    var count: Int { self == .left2 || self == .right2 ? 2 : 3 }
    var title: String { "\(side == .left ? "Left" : "Right") ×\(count)" }

    /// What a fresh switch-on picks, so it works straight away.
    var defaultPreset: Preset { count == 2 ? Preset.media[0] : Preset.media[1] }

    static func slot(side: Side, count: Int) -> TriggerSlot? {
        allCases.first { $0.side == side && $0.count == count }
    }
}

/// Bounds for the knock threshold that teaching picks, in g.
enum Sensitivity {
    static let firm = 0.5
    static let light = 0.01
}

struct AppConfig: Codable, Equatable {
    var enabled = true
    var threshold = 0.05
    var maxGap = 0.6
    var suppressWhileTyping = true
    var playSound = true
    var triggers: [String: TriggerAction] = [:]
    var sideModel: SideModel?
    /// Calibration knock features, kept so an improved classifier can retrain
    /// without asking you to knock again.
    var calibrationLeft: [[Double]]?
    var calibrationRight: [[Double]]?
    /// Open at login is turned on once, on first launch. If it's later removed
    /// in System Settings, it stays removed.
    var loginItemSetUp = false
    /// How bursts become knock counts for this person, learned in teaching.
    var countRule: CountRule?
    /// How hard this person knocks: the median taught knock, in g.
    var knockStrength: Double?

    /// Your usual knock, in g. Until teaching has saved one, it's estimated
    /// from the threshold, which teaching sets to 40% of a soft-ish knock.
    var usualKnock: Double { knockStrength ?? threshold / 0.4 }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? d.threshold
        maxGap = try c.decodeIfPresent(Double.self, forKey: .maxGap) ?? d.maxGap
        threshold = threshold.isFinite ? min(max(threshold, Sensitivity.light), Sensitivity.firm) : d.threshold
        maxGap = maxGap.isFinite ? min(max(maxGap, 0.2), 1.2) : d.maxGap
        suppressWhileTyping = try c.decodeIfPresent(Bool.self, forKey: .suppressWhileTyping) ?? d.suppressWhileTyping
        playSound = try c.decodeIfPresent(Bool.self, forKey: .playSound) ?? d.playSound
        triggers = try c.decodeIfPresent([String: TriggerAction].self, forKey: .triggers) ?? d.triggers
        sideModel = try? c.decodeIfPresent(SideModel.self, forKey: .sideModel)
        if sideModel?.isValid == false { sideModel = nil }
        calibrationLeft = try? c.decodeIfPresent([[Double]].self, forKey: .calibrationLeft)
        calibrationRight = try? c.decodeIfPresent([[Double]].self, forKey: .calibrationRight)
        loginItemSetUp = try c.decodeIfPresent(Bool.self, forKey: .loginItemSetUp) ?? d.loginItemSetUp
        countRule = try? c.decodeIfPresent(CountRule.self, forKey: .countRule)
        if countRule?.isValid == false { countRule = nil }
        knockStrength = try? c.decodeIfPresent(Double.self, forKey: .knockStrength)
        if let k = knockStrength, !(k.isFinite && k > 0) { knockStrength = nil }
    }

    func action(for slot: TriggerSlot) -> TriggerAction {
        triggers[slot.rawValue] ?? TriggerAction()
    }

    private static var supportFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var fileURL: URL { supportFolder.appendingPathComponent("Knockd/config.json") }
    /// Where the app kept its settings when it was called KnockKnock.
    static var legacyFileURL: URL { supportFolder.appendingPathComponent("KnockKnock/config.json") }

    static func load() -> AppConfig {
        if let data = try? Data(contentsOf: fileURL),
           let config = try? JSONDecoder().decode(AppConfig.self, from: data) {
            return config
        }
        guard let data = try? Data(contentsOf: legacyFileURL),
              var config = try? JSONDecoder().decode(AppConfig.self, from: data) else { return AppConfig() }
        // Keep triggers and teaching; the renamed app is a new login item.
        config.loginItemSetUp = false
        config.save()
        return config
    }

    func save() {
        try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(self).write(to: Self.fileURL, options: .atomic)
    }
}
