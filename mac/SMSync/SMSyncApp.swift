import Combine
import SwiftUI

@main
struct SMSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup("SMSync") {
            ContentView()
                .environmentObject(SyncViewModel.shared)
        }
        .commands {
            AppCommands(viewModel: .shared, reader: .shared, thread: ReaderState.shared.thread)
        }
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    private let statusMenu = StatusMenu(viewModel: .shared)
    private var unread: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSWindow.allowsAutomaticWindowTabbing = false // One reader window, so no tab commands.
        _ = MessageNotifications.shared
        setupMenuBar()
        MainWindowController.shared.appDidLaunch()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindowController.shared.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { SyncViewModel.shared.disconnect() }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem?.button {
            button.image = AppMark.menuBarImage()
        }
        statusItem?.menu = statusMenu.menu
        unread = SMSDatabase.shared.$conversations.combineLatest(
            UserDefaults.standard.publisher(for: \.menuBarUnread)).receive(on: RunLoop.main)
            .sink { [weak self] conversations, shown in
                let count = shown ? conversations.unread(from: SyncViewModel.shared.pairedDeviceID) : 0
                guard let button = self?.statusItem?.button else { return }
                button.title = count == 0 ? "" : count > 99 ? " 99+" : " \(count)"
                button.imagePosition = count == 0 ? .imageOnly : .imageLeading
                button.setAccessibilityLabel(count == 0 ? "SMSync" : "SMSync, \(count) unread")
            }
    }
}

extension UserDefaults {
    @objc dynamic var menuBarUnread: Bool { object(forKey: "menuBarUnread") as? Bool ?? true }
}
