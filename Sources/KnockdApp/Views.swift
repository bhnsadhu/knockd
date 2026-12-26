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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Knockd").font(.headline)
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
            } else {
                if model.config.sideModel == nil {
                    Banner(text: "Teach it your knock first. Takes about a minute.", button: "Start") {
                        model.startCalibration()
                    }
                    .disabled(!model.canTeach)
                } else if let side = model.config.sideModel, side.accuracy < AppModel.minSideConfidence {
                    Banner(text: "Your left and right knocks look alike, so some won’t run.", button: "Teach again") {
                        model.startCalibration()
                    }
                    .disabled(!model.canTeach)
                }
                if !model.accessibilityTrusted {
                    Banner(text: "Needs Accessibility permission.", button: "Allow…") { model.requestAccessibility() }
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
                Button("Feedback") { Feedback.compose() }.controlSize(.small)
                Spacer()
                if model.config.sideModel != nil && editingSlot == nil && model.calibration == nil {
                    Button("Teach my knock") { model.startCalibration() }
                        .controlSize(.small)
                        .disabled(!model.canTeach)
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

struct Banner: View {
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack {
            Text(text).font(.caption)
            Spacer()
            Button(button, action: action).controlSize(.small)
        }
        .padding(8)
        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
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
        VStack(alignment: .leading, spacing: 10) {
            ForEach(TriggerSlot.allCases) { slot in
                TriggerRow(slot: slot, action: action(slot), shortcuts: model.shortcutNames,
                           highlighted: model.flash && model.lastSlot == slot,
                           running: !model.runningSlots.isEmpty,
                           editAppCommand: { editAppCommand(slot) }) {
                    model.test(slot)
                }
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
            .frame(width: 190, height: 22)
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
        HStack(spacing: 8) {
            // As wide as the widest name, so the switches line up and no name runs into its switch.
            ZStack(alignment: .leading) {
                ForEach(TriggerSlot.allCases) { Text($0.title).hidden() }
                Text(slot.title).foregroundStyle(highlighted ? Color.accentColor : .primary)
            }
            .lineLimit(1)
            .fixedSize()
            Toggle("", isOn: isOn)
                .accessibilityLabel("Enable \(slot.title)")
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            Spacer(minLength: 0)
            if action.isOn {
                ActionPicker(action.displayName) {
                    Section("Media") {
                        ForEach(Preset.media) { p in Button(p.title) { choose(p.kind, p.value) } }
                    }
                    Section("System") {
                        ForEach(Preset.system) { p in Button(p.title) { choose(p.kind, p.value) } }
                    }
                    Divider()
                    Button("App command…", action: editAppCommand)
                    if !shortcuts.isEmpty {
                        Menu("My Shortcuts") {
                            ForEach(shortcuts, id: \.self) { name in Button(name) { choose(.shortcut, name) } }
                        }
                    }
                    Button("Open an app…") { chooseApp() }
                }
                Button(action: test) { Image(systemName: "play.fill") }
                    .buttonStyle(.borderless)
                    .disabled(running || action.validationError != nil)
                    .accessibilityLabel("Test \(slot.title)")
                    .help("Try it now")
            }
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
        let total = max(session.total, 1)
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
                switch session.feedback {
                case .wrongCount(let heard, let wanted)?:
                    Text("Heard \(heard) knock\(heard == 1 ? "" : "s"). Knock \(wanted == 2 ? "twice" : "three times"), at your normal pace.")
                        .foregroundStyle(.orange)
                case .wrongSide(let wanted)?:
                    Text("That looked like the \(wanted == .left ? "right" : "left") side. Keep every knock on the \(wanted.rawValue).")
                        .foregroundStyle(.orange)
                case .redo(let count)?:
                    Text("\(count == 1 ? "One pattern" : "\(count) patterns") had a knock from the other side. Let’s redo \(count == 1 ? "it" : "them").")
                        .foregroundStyle(.orange)
                default:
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
        let hasTrigger = TriggerSlot.allCases.contains { model.config.action(for: $0).isOn }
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
                     ? "Your left and right knocks look clearly different. " + (hasTrigger ? "Knock away." : "Now pick what each one does.")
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
