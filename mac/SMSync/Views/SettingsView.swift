import SwiftUI
import Combine

struct SettingsView: View {
    @ObservedObject var viewModel: SyncViewModel

    var body: some View {
        TabView {
            ConnectionSettingsTab(viewModel: viewModel)
                .tabItem { Label("Connection", systemImage: "wifi") }

            SyncSettingsTab(viewModel: viewModel)
                .tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }

            AboutTab()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 520, height: 440)
        .background(SettingsWindowRegistration())
        .onAppear {
            MainWindowController.shared.closePopover?()
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

struct ConnectionSettingsTab: View {
    @ObservedObject var viewModel: SyncViewModel

    var body: some View {
        Form {
            StorageStatusView(viewModel: viewModel)
            Section("Status") {
                LabeledContent("State", value: viewModel.statusTitle)
                Text(viewModel.connectionStateMessage).font(.caption).foregroundStyle(.secondary)
                if let name = viewModel.deviceName {
                    LabeledContent("Device", value: name)
                }
            }

            Section("Actions") {
                if viewModel.canPause {
                    Button("Pause Sync") { viewModel.pauseSync() }
                    Text("Pausing keeps saved messages and pairing. Sync stays paused after reopening SMSync until you resume it.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Resume Sync") {
                        viewModel.syncNow()
                    }.disabled(!viewModel.canSync)
                }
                Button("Open Saved Messages") { MainWindowController.shared.show() }
                Button("Set Up Phone…") {
                    viewModel.beginSetup()
                    MainWindowController.shared.show()
                }
            }
        }
        .formStyle(.grouped)
    }

}

struct SyncSettingsTab: View {
    @ObservedObject var viewModel: SyncViewModel

    var body: some View {
        Form {
            Section("Sync Status") {
                LabeledContent("Last Completed Sync", value: viewModel.lastSyncDate?.formatted() ?? "Never")
                LabeledContent("Saved SMS for This Phone", value: "\(viewModel.messagesSynced)")
                Button("Sync Now") {
                    viewModel.syncNow()
                }
                .disabled(!viewModel.canSync)
            }
        }
        .formStyle(.grouped)
    }
}

struct AboutTab: View {
    var body: some View {
        Form {
            Section("About SMSync") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development build")
                Text("Read Android SMS and copy verification codes on your Mac over local Wi-Fi. Sending messages, MMS attachments, and RCS are not supported.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Messages sync directly from your paired phone and are saved on this Mac for offline reading. Links you open are handled by your browser; copied text is handled by the system clipboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }
}

/// SettingsLink activates the native Settings scene on macOS 14+. The responder
/// action is retained only for the app's macOS 13 minimum deployment target.
struct AppSettingsButton: View {
    var body: some View {
        if #available(macOS 14.0, *) {
            SettingsLink { Label("Settings…", systemImage: "gearshape") }
        } else {
            Button {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            } label: { Label("Settings…", systemImage: "gearshape") }
        }
    }
}

/// Also closes the popover when an already-created Settings window is reopened.
private struct SettingsWindowRegistration: NSViewRepresentable {
    final class Anchor: NSView {
        private var keyObservation: AnyCancellable?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            keyObservation = nil
            guard let window else { return }
            keyObservation = NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification, object: window)
                .sink { _ in MainWindowController.shared.closePopover?() }
        }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ nsView: Anchor, context: Context) {}
}
