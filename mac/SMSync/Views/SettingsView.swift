import SwiftUI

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
        .frame(width: 450, height: 300)
    }
}

struct ConnectionSettingsTab: View {
    @ObservedObject var viewModel: SyncViewModel

    var body: some View {
        Form {
            Section("Status") {
                LabeledContent("State", value: viewModel.statusTitle)
                Text(viewModel.connectionStateMessage).font(.caption).foregroundStyle(.secondary)
                if let name = viewModel.deviceName {
                    LabeledContent("Device", value: name)
                }
            }

            Section("Actions") {
                if viewModel.canPause {
                    Button("Disconnect") {
                        viewModel.disconnect()
                    }
                    .foregroundColor(.red)
                } else {
                    Button("Connect") {
                        viewModel.syncNow()
                    }.disabled(!viewModel.canSync)
                }
            }
        }
        .padding()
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
        .padding()
    }
}

struct AboutTab: View {
    var body: some View {
        Form {
            Section("About SMSync") {
                LabeledContent("Version", value: "1.0")
                Text("Syncs SMS from your Android phone to your Mac over local WiFi.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("All data stays on your local network. No cloud services.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }
}
