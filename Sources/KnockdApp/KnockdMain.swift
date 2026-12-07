import SwiftUI

@main
struct KnockdMain: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The UI is an AppKit status item + popover (see StatusItem.swift).
        // SwiftUI needs one scene; an empty Settings scene never shows on its own.
        Settings {
            EmptyView()
        }
    }
}
