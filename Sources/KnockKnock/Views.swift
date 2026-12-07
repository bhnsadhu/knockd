import SwiftUI
import KnockCore

// Everything lives in the menu bar popover. Separate windows from a
// menu-bar-only app don't reliably take clicks over full-screen apps on
// macOS 26, while the popover always does.

extension AppModel.Health {
    var color: Color {
        switch self {
        case .ok: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}

/// Live knock strength on a log scale, with the trigger threshold marked.
struct LevelMeter: View {
    var level: Double
    var threshold: Double

    private static let low = log10(0.002)
    private static let high = log10(1.0)

    private func position(_ value: Double) -> Double {
        min(max((log10(max(value, 0.002)) - Self.low) / (Self.high - Self.low), 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(level > threshold ? Color.accentColor : Color.secondary.opacity(0.6))
                    .frame(width: max(geo.size.width * position(level), 4))
                Rectangle()
                    .fill(.red)
                    .frame(width: 2, height: geo.size.height + 4)
                    .offset(x: geo.size.width * position(threshold) - 1)
            }
        }
        .frame(height: 6)
        .accessibilityLabel("Knock strength")
        .accessibilityValue(String(format: "%.3f g, threshold %.3f g", level, threshold))
    }
}

/// The only views that read the 10 Hz sensor status, so nothing else redraws with it.
struct LiveMeter: View {
    let model: AppModel

    var body: some View {
        LevelMeter(level: model.status?.level ?? 0, threshold: model.status?.threshold ?? model.config.threshold)
    }
}

struct LiveStatus: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(model.health.color).frame(width: 7, height: 7)
            Text(model.statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }
}

// MARK: - Popover

struct MenuView: View {
    @Bindable var model: AppModel
    @State private var editingSlot: TriggerSlot?
    @State private var showsSettings = false

    private var needsAccessibility: Bool {
        !model.accessibilityTrusted && TriggerSlot.allCases.contains {
            let a = model.config.action(for: $0)
            return a.isOn && a.needsAccessibility
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("KnockKnock").font(.headline)
                    LiveStatus(model: model)
                }
                Spacer()
                Toggle("Enabled", isOn: $model.config.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
            }

            if let slot = editingSlot {
                AppCommandEditor(slot: slot, model: model, initial: model.config.action(for: slot)) { action in
                    if let action { model.config.triggers[slot.rawValue] = action }
                    editingSlot = nil
                }
            } else if model.calibration != nil {
                CalibrationView(model: model)
            } else if showsSettings {
                SettingsPage(model: model)
            } else {
                if model.config.sideModel == nil {
                    WelcomeCard(enabled: model.connected) { model.startCalibration() }
                } else if let side = model.config.sideModel, side.accuracy < AppModel.minSideConfidence {
                    Banner(symbol: "hand.raised", text: "Your left and right knocks look alike, so some won’t run.",
                           button: "Teach Again") { model.startCalibration() }
                    .disabled(!model.connected)
                }
                if needsAccessibility {
                    Banner(symbol: "lock", text: "Key presses need Accessibility permission.", button: "Allow…") {
                        model.requestAccessibility()
                    }
                }

                TriggersPage(model: model) { editingSlot = $0 }
                if let entry = model.log.last {
                    Text(entry.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }

            Divider()

            HStack {
                if editingSlot == nil && model.calibration == nil {
                    Button(showsSettings ? "Back" : "Settings…") { showsSettings.toggle() }
                        .controlSize(.small)
                }
                Spacer()
                if model.config.sideModel != nil && editingSlot == nil && model.calibration == nil {
                    Button("Teach My Knock") { model.startCalibration() }.controlSize(.small)
                }
                Button("Quit") { NSApp.terminate(nil) }.controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 380)
        .onChange(of: editingSlot) { _, slot in
            model.isEditingAppCommand = slot != nil
        }
    }
}

/// A short inline notice with one action, like the callouts in System Settings.
struct Banner: View {
    var symbol = "exclamationmark.triangle"
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(button, action: action).controlSize(.small)
        }
        .padding(10)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// First run: one clear step before anything else, like a setup screen.
struct WelcomeCard: View {
    let enabled: Bool
    let start: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "hand.tap")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("Teach KnockKnock Your Knock").font(.headline)
            Text("Knock a few patterns on each side. It learns how you knock, so it answers to you. About a minute.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Get Started", action: start)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!enabled)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Rows in a rounded inset group with hairline dividers, like a grouped form.
struct GroupedRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let row: (Item) -> Row

    init(_ items: [Item], @ViewBuilder row: @escaping (Item) -> Row) {
        self.items = items
        self.row = row
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider().padding(.leading, 10) }
                row(item)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 36)
            }
        }
        .background(.quinary, in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Triggers

struct TriggersPage: View {
    @Bindable var model: AppModel
    let editAppCommand: (TriggerSlot) -> Void

    private func action(_ slot: TriggerSlot) -> Binding<TriggerAction> {
        let accessors = model.binding(for: slot)
        return Binding(get: accessors.get, set: accessors.set)
    }

    var body: some View {
        GroupedRows(TriggerSlot.allCases) { slot in
            TriggerRow(slot: slot, action: action(slot), shortcuts: model.shortcutNames,
                       highlighted: model.flash && model.lastSlot == slot,
                       running: !model.runningSlots.isEmpty,
                       editAppCommand: { editAppCommand(slot) }) {
                model.test(slot)
            }
        }
        .onAppear { model.reloadShortcuts() }
    }
}

private struct ActionPicker<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(width: 200, height: 22)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(title)
    }
}

/// One trigger: a switch, and once it's on, a menu to pick what it does.
struct TriggerRow: View {
    let slot: TriggerSlot
    @Binding var action: TriggerAction
    let shortcuts: [String]
    let highlighted: Bool
    let running: Bool
    let editAppCommand: () -> Void
    let test: () -> Void

    private var isOn: Binding<Bool> {
        Binding(get: { action.isOn }, set: { on in
            if on && action.kind == .none {
                action = TriggerAction(kind: slot.defaultPreset.kind, value: slot.defaultPreset.value)
            } else {
                action.enabled = on
            }
        })
    }

    private func choose(_ kind: ActionKind, _ value: String) {
        action = TriggerAction(kind: kind, value: value)
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            choose(.open, url.path)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(slot.title)
                .foregroundStyle(highlighted ? Color.accentColor : .primary)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 0)
            if action.isOn {
                ActionPicker(action.displayName) {
                    Button("Try It Now", action: test)
                        .disabled(running || action.validationError != nil)
                    Divider()
                    Section("Media") {
                        ForEach(Preset.media) { p in Button(p.title) { choose(p.kind, p.value) } }
                    }
                    Section("System") {
                        ForEach(Preset.system) { p in Button(p.title) { choose(p.kind, p.value) } }
                    }
                    Divider()
                    Button("App Command…", action: editAppCommand)
                    if !shortcuts.isEmpty {
                        Menu("Shortcuts") {
                            ForEach(shortcuts, id: \.self) { name in Button(name) { choose(.shortcut, name) } }
                        }
                    }
                    Button("Open an App…") { chooseApp() }
                }
            } else {
                Text("Off").foregroundStyle(.secondary)
            }
            Toggle("", isOn: isOn)
                .accessibilityLabel(slot.title)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }
}

struct AppCommandEditor: View {
    let slot: TriggerSlot
    let model: AppModel
    @State private var draft: TriggerAction
    @State private var loadState = CommandLoadState.idle
    @State private var requestID = UUID()
    @State private var applications: [CommandApplication] = []
    let finish: (TriggerAction?) -> Void

    private enum CommandLoadState {
        case idle, loading, loaded([AppMenuCommand]), needsOpen, failed(String)
    }

    init(slot: TriggerSlot, model: AppModel, initial: TriggerAction, finish: @escaping (TriggerAction?) -> Void) {
        self.slot = slot
        self.model = model
        self.finish = finish
        _draft = State(initialValue: initial.kind == .appKeystroke || initial.kind == .appMenu
                       ? initial : TriggerAction(kind: .appMenu))
    }

    private var commands: [AppMenuCommand] {
        if case .loaded(let commands) = loadState { return commands }
        return []
    }

    private var commandGroups: [String] {
        commands.reduce(into: []) { groups, command in
            if !groups.contains(command.group) { groups.append(command.group) }
        }
    }

    private var commandTitle: String {
        if draft.kind == .appMenu, let path = draft.menuPath { return path.dropFirst().joined(separator: " › ") }
        if draft.kind == .appKeystroke, !draft.value.isEmpty {
            return AppCommandPreset.forApplication(draft.application).first { $0.keys == draft.value }?.title ?? "Saved command"
        }
        return "Choose Command…"
    }

    private var isLoading: Bool {
        if case .loading = loadState { return true }
        return false
    }

    private func reloadCommands(openApp: Bool = false) {
        guard let application = draft.application else { return }
        let request = UUID()
        requestID = request
        loadState = .loading
        let complete: (Result<[AppMenuCommand], CommandError>) -> Void = { result in
            guard requestID == request else { return }
            switch result {
            case .success(let commands): loadState = .loaded(commands)
            case .failure(let error):
                loadState = error.requiresOpenApplication ? .needsOpen : .failed(error.localizedDescription)
            }
        }
        if openApp {
            AppMenuCommands.openForBrowsing(application: application, completion: complete)
        } else {
            AppMenuCommands.load(application: application, completion: complete)
        }
    }

    private func chooseApp(_ app: CommandApplication) {
        draft = TriggerAction(kind: .appMenu, application: app.identifier, applicationName: app.name)
        reloadCommands()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(slot.title): App Command").font(.headline)
            Text("Choose an app, then pick what a knock should do.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 5) {
                Text("Application").font(.caption)
                ActionPicker(draft.targetName) {
                    ForEach(applications) { app in
                        Button(app.name) { chooseApp(app) }
                    }
                }
                .accessibilityLabel("Application")
                .accessibilityValue(draft.targetName)
            }
            let presets = AppCommandPreset.forApplication(draft.application)
            if draft.application != nil {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Command").font(.caption)
                    ActionPicker(commandTitle) {
                        if !presets.isEmpty {
                            Section("Common Commands") {
                                ForEach(presets) { preset in
                                    Button(preset.title) {
                                        draft.kind = .appKeystroke
                                        draft.value = preset.keys
                                        draft.menuPath = nil
                                    }
                                }
                            }
                        }
                        ForEach(commandGroups, id: \.self) { group in
                            Menu(group) {
                                ForEach(commands.filter { $0.group == group }) { command in
                                    Button(command.title) {
                                        draft.kind = .appMenu
                                        draft.value = ""
                                        draft.menuPath = command.path
                                    }
                                }
                            }
                        }
                    }
                    .disabled(commands.isEmpty && presets.isEmpty)
                    .accessibilityLabel("Command")
                    .accessibilityValue(commandTitle)
                }
                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Reading app commands…").font(.caption)
                    }
                } else {
                    if case .needsOpen = loadState {
                        Text("Open \(draft.targetName) to read its menu commands.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if case .failed(let message) = loadState {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if commands.isEmpty && presets.isEmpty {
                        Text("No menu commands found. Open the app’s main window, then refresh.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        if !model.accessibilityTrusted {
                            Button("Allow Accessibility…") { model.requestAccessibility() }
                        }
                        if case .needsOpen = loadState {
                            Button("Open App") { reloadCommands(openApp: true) }
                        }
                        Button("Refresh") { reloadCommands() }
                    }
                    .controlSize(.small)
                }
                Text("The app comes forward when the command runs. Some commands need a document or meeting open.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel") { finish(nil) }
                Spacer()
                Button("Save") {
                    draft.enabled = true
                    finish(draft)
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.validationError != nil)
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
        .onAppear {
            applications = CommandApplication.available()
            reloadCommands()
        }
        .onDisappear { requestID = UUID() }
        .onChange(of: model.accessibilityTrusted) { _, trusted in
            if trusted { reloadCommands() }
        }
    }
}

struct SettingsPage: View {
    @Bindable var model: AppModel

    private var sensitivity: Binding<Double> {
        Binding(get: { Sensitivity.value(for: model.config.threshold) },
                set: { model.config.threshold = Sensitivity.threshold(for: $0) })
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
            VStack(alignment: .leading, spacing: 0) { content() }
                .background(.quinary, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 36)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("Detection") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Knock strength, live").font(.caption).foregroundStyle(.secondary)
                    LiveMeter(model: model)
                    Slider(value: sensitivity) { Text("Sensitivity") }
                    HStack {
                        Text("Firmer knocks")
                        Spacer()
                        Text("Lighter knocks")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .padding(10)
                Divider().padding(.leading, 10)
                switchRow("Ignore knocks while typing or clicking", isOn: $model.config.suppressWhileTyping)
            }
            if model.config.suppressWhileTyping && !model.accessibilityTrusted {
                Banner(symbol: "lock", text: "Noticing typing needs Accessibility permission.", button: "Allow…") {
                    model.requestAccessibility()
                }
            }
            section("General") {
                switchRow("Play a sound when a trigger runs", isOn: $model.config.playSound)
                Divider().padding(.leading, 10)
                switchRow("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
            }
            HStack {
                Button(model.loadingShortcuts ? "Refreshing…" : "Refresh Shortcuts") { model.reloadShortcuts() }
                    .disabled(model.loadingShortcuts)
                Spacer()
                Button("Open Knock Log") { NSWorkspace.shared.open(KnockLog.url) }
            }
            .controlSize(.small)
            if let last = model.lastPattern {
                Text("Last: \(last)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Calibration

struct CalibrationView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            if let session = model.calibration {
                if session.isDone { result(session) } else { collecting(session) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func collecting(_ session: CalibrationSession) -> some View {
        let total = CalibrationSession.prompts.count
        let gotIt = session.feedback == .accepted
        VStack(spacing: 12) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: Double(session.index) / Double(total))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: gotIt ? "checkmark"
                      : session.prompt?.side == .left ? "arrow.left" : "arrow.right")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(gotIt ? Color.green : Color.primary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 84, height: 84)
            .animation(.snappy(duration: 0.3), value: session.index)
            .accessibilityElement()
            .accessibilityLabel("Step \(min(session.index + 1, total)) of \(total)")

            Text(gotIt ? "Got it" : session.prompt?.title ?? "")
                .font(.headline)

            HStack(spacing: 10) {
                ForEach(0..<(session.prompt?.count ?? 0), id: \.self) { i in
                    Circle()
                        .fill(!gotIt && i < session.heard.count ? Color.accentColor : Color.secondary.opacity(0.25))
                        .frame(width: 14, height: 14)
                }
            }
            .opacity(gotIt ? 0 : 1)
            .animation(.snappy(duration: 0.15), value: session.heard.count)
            .accessibilityElement()
            .accessibilityLabel("\(session.heard.count) of \(session.prompt?.count ?? 0) knocks heard")

            Group {
                if case .wrongCount(let heard, let wanted)? = session.feedback {
                    Text("Heard \(heard) knock\(heard == 1 ? "" : "s"). Knock \(wanted == 2 ? "twice" : "three times"), at your normal pace.")
                        .foregroundStyle(.orange)
                } else {
                    Text("\(session.index) of \(total). It learns how you knock, so it answers to you.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            Button("Cancel") { model.cancelCalibration() }
                .controlSize(.small)
        }
    }

    @ViewBuilder
    private func result(_ session: CalibrationSession) -> some View {
        let distinct = (session.result?.accuracy ?? 0) >= AppModel.minSideConfidence
        VStack(spacing: 12) {
            ZStack {
                Circle().stroke(distinct ? Color.green : Color.orange, lineWidth: 6)
                Image(systemName: distinct ? "checkmark" : "exclamationmark")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(distinct ? Color.green : Color.orange)
            }
            .frame(width: 84, height: 84)
            .accessibilityHidden(true)
            if session.result != nil {
                Text(distinct ? "Learned Your Knock" : "Almost There").font(.headline)
                Text(distinct
                     ? "Your left and right knocks look clearly different. Knock away."
                     : "Your left and right knocks look alike, so some won’t run. Knock nearer the outer edges and try again.")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Not enough knocks to tell the sides apart.").font(.headline)
            }
            HStack {
                Button("Try Again") { model.startCalibration() }
                Button("Done") { model.finishCalibration() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
    }
}
