import AppKit
import Observation
import SwiftUI

/// Menu bar icon + popover, built with AppKit.
///
/// SwiftUI's MenuBarExtra on macOS 26 opened its popup for an Accessibility
/// press but ignored real clicks on the icon, so we use NSStatusItem directly.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private let item: NSStatusItem
    private let popover = NSPopover()

    /// Where macOS keeps the icon's place, as points from the right edge of the screen.
    static let positionKey = "NSStatusItem Preferred Position Item-0"
    /// A new icon goes to the left of the others, which on a crowded menu bar
    /// is behind the notch, where it can't be seen or clicked. Start it next to
    /// the system icons instead. Once you ⌘-drag it, macOS keeps your place.
    static let startingPosition = 260.0

    init(model: AppModel) {
        self.model = model
        if UserDefaults.standard.object(forKey: Self.positionKey) == nil {
            UserDefaults.standard.set(Self.startingPosition, forKey: Self.positionKey)
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        let hosting = NSHostingController(rootView: MenuView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Knockd"
        }
        updateIcon()
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            show()
        }
    }

    func show() {
        guard let button = item.button else { return }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverWillShow(_ notification: Notification) {
        model.isPopoverOpen = true
    }

    func popoverDidClose(_ notification: Notification) {
        model.isPopoverOpen = false
    }

    /// Keeps the icon in step with the model (connected, flashing on a trigger).
    private func updateIcon() {
        let symbol = withObservationTracking {
            model.menuSymbol
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.updateIcon() }
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Knockd")
        image?.isTemplate = true
        item.button?.image = image
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = StatusItemController(model: AppModel.shared)
    }

    /// Opening the app again (Finder, Spotlight) opens the popup.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        statusItem?.show()
        return false
    }
}
