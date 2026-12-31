import SwiftUI
import Combine

/// Own a reusable window so closing it does not strand setup or saved history.
@MainActor
final class MainWindowController {
    static let shared = MainWindowController()
    private var window: NSWindow?
    private var closeObservation: AnyCancellable?
    private var appReady = false
    private var initialPresentationDone = false

    func register(_ candidate: NSWindow) {
        guard window !== candidate else { return }
        // A late SwiftUI scene can arrive after the explicit fallback was opened.
        // Keep one reader window and its selection/setup state.
        if window != nil {
            candidate.orderOut(nil)
            return
        }
        window = candidate
        closeObservation = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: candidate)
            .sink { _ in
                SyncViewModel.shared.stopPairing() // The code must not stay valid out of sight.
                MainWindowController.shared.windowClosed()
            }
        candidate.isReleasedWhenClosed = false
        candidate.contentMinSize = NSSize(width: 680, height: 500)
        presentInitiallyIfReady()
    }

    func appDidLaunch() {
        appReady = true
        presentInitiallyIfReady()
    }

    private func presentInitiallyIfReady() {
        guard appReady, !initialPresentationDone, let window else { return }
        initialPresentationDone = true
        if SyncViewModel.shared.showSetup {
            present(window)
        } else { window.orderOut(nil) }
    }

    func show() {
        initialPresentationDone = true
        if window == nil {
            let created = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
                                   styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                   backing: .buffered, defer: false)
            created.title = "SMSync"
            created.isReleasedWhenClosed = false
            created.contentMinSize = NSSize(width: 680, height: 500)
            created.contentViewController = NSHostingController(rootView: ContentView().environmentObject(SyncViewModel.shared))
            created.center()
            register(created)
        }
        SyncViewModel.shared.setupShown()
        if let window { present(window) }
    }

    /// With a window open, SMSync is an ordinary app with menus, a Dock icon, and a place in ⌘-Tab.
    func present(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Without one, it is only in the menu bar.
    func windowClosed() {
        DispatchQueue.main.async { [self] in
            let open = [window, SettingsWindow.shared.window].contains { $0.map { $0.isVisible || $0.isMiniaturized } ?? false }
            if !open { NSApp.setActivationPolicy(.accessory) }
        }
    }
}

struct MainWindowRegistration: NSViewRepresentable {
    final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let window = self?.window else { return }
                MainWindowController.shared.register(window)
            }
        }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ nsView: Anchor, context: Context) {}
}
