import SwiftUI
import Combine

struct SettingsView: View {
    @ObservedObject var viewModel: SyncViewModel

    var body: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem { Label("General", systemImage: "gearshape") }

            ConnectionSettingsTab(viewModel: viewModel)
                .tabItem { Label("Connection", systemImage: "wifi") }

            DeviceSettingsTab(viewModel: viewModel)
                .tabItem { Label("Devices", systemImage: "iphone") }

            SyncSettingsTab(viewModel: viewModel)
                .tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }

            NotificationSettingsTab()
                .tabItem { Label("Privacy", systemImage: "hand.raised") }

            AboutTab()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 440, idealHeight: 520)
        .background(SettingsWindowRegistration())
        .onAppear {
            MainWindowController.shared.closePopover?()
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

struct GeneralSettingsTab: View {
    @ObservedObject private var loginItem = LoginItemManager.shared

    private var status: String {
        switch loginItem.state {
        case .unregistered: return "Off. SMSync will not start automatically when you sign in."
        case .enabled: return "Enabled in macOS Login Items."
        case .approvalRequired: return "Approval required. Allow SMSync in System Settings → General → Login Items before it can start automatically."
        case .notFound: return "macOS could not find this login item. Open the installed SMSync app and try again."
        case .unavailable: return "Launch at login is available in the installed SMSync app."
        case .unknown: return "macOS returned an unrecognized login-item status. Check Login Items in System Settings."
        }
    }

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch SMSync at login", isOn: Binding(
                    get: { loginItem.requested }, set: loginItem.setEnabled
                ))
                .disabled(loginItem.busy || !loginItem.isAppBundle || loginItem.state == .unknown)
                Text("Starts SMSync when you sign in. Your saved sync pause is preserved.")
                    .font(.caption).foregroundStyle(.secondary)
                if loginItem.busy {
                    ProgressView("Checking macOS login-item status…").controlSize(.small)
                } else {
                    Text(status).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if let error = loginItem.errorMessage {
                    Text(error).font(.callout).foregroundStyle(.red)
                    Button("Dismiss Error") { loginItem.dismissError() }
                }
                if loginItem.isAppBundle {
                    Button("Open Login Items Settings…") { loginItem.openSystemSettings() }
                    Button("Refresh Status") { loginItem.refresh() }.disabled(loginItem.busy)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { loginItem.refresh() }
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
                Text("Read Android SMS and copy verification codes on your Mac over local Wi-Fi. Sending messages, MMS messages (including attachments), and RCS are not supported.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Messages sync directly from your paired phone and are saved on this Mac for offline reading. Links you open are handled by your browser; copied text is handled by the system clipboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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
