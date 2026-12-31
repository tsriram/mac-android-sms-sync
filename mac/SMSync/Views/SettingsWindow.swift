import Combine
import SwiftUI

/// Opened from both menus. SwiftUI's own Settings scene cannot be opened from an AppKit menu.
@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()
    private(set) var window: NSWindow?
    private var closing: AnyCancellable?

    func show() {
        if window == nil {
            let created = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(viewModel: .shared)))
            created.title = "SMSync Settings"
            created.styleMask = [.titled, .closable]
            created.isReleasedWhenClosed = false
            created.center()
            window = created
            closing = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: created)
                .sink { _ in MainWindowController.shared.windowClosed() }
        }
        MainWindowController.shared.present(window!)
    }
}
