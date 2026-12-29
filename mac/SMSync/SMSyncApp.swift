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
            CommandGroup(replacing: .newItem) {
                Button("Open SMSync") { MainWindowController.shared.show() }
                    .keyboardShortcut("n", modifiers: .command)
            }
        }
        Settings {
            SettingsView(viewModel: SyncViewModel.shared)
        }
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    var popover = NSPopover()
    var viewModel: SyncViewModel?
    private var unread: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        _ = MessageNotifications.shared
        setupMenuBar()
        MainWindowController.shared.appDidLaunch()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindowController.shared.show()
        return false
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "message.fill", accessibilityDescription: "SMSync")
            button.action = #selector(togglePopover)
            button.target = self
        }

        viewModel = SyncViewModel.shared
        // The coordinator starts only after storage and pending deletion recovery are ready.
        popover.contentViewController = NSHostingController(rootView: MenuBarView(viewModel: viewModel!))
        popover.behavior = .transient
        unread = SMSDatabase.shared.$conversations.combineLatest(
            UserDefaults.standard.publisher(for: \.menuBarUnread)).receive(on: RunLoop.main)
            .sink { [weak self] conversations, shown in
                let count = shown ? conversations.unread(from: SyncViewModel.shared.pairedDeviceID) : 0
                guard let button = self?.statusItem?.button else { return }
                button.title = count == 0 ? "" : count > 99 ? " 99+" : " \(count)"
                button.imagePosition = count == 0 ? .imageOnly : .imageLeading
                button.setAccessibilityLabel(count == 0 ? "SMSync" : "SMSync, \(count) unread")
            }
        MainWindowController.shared.closePopover = { [weak self] in self?.popover.performClose(nil) }
    }

    @objc func togglePopover() {
        guard let button = statusItem?.button else { return }

        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

extension UserDefaults {
    @objc dynamic var menuBarUnread: Bool { object(forKey: "menuBarUnread") as? Bool ?? true }
}
