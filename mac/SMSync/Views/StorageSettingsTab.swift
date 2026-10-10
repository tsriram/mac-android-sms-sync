import SwiftUI

struct StorageSettingsTab: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var showLocalData = false
    @State private var confirmClear = false

    var body: some View {
        Form {
            StorageStatusView(viewModel: viewModel)
            Section("Saved on This Mac") {
                Text("Your saved messages and contact names remain available when your phone is offline.")
                    .foregroundStyle(.secondary)
                Button("Manage Data by Phone…") { showLocalData = true }
                Text("Remove one phone’s saved messages and contacts without changing pairing or the messages on your phone.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Clear Local History") {
                Button("Clear All Local Data…", role: .destructive) { confirmClear = true }
                    .disabled(!viewModel.canManageLocalData)
                Text("Removes all saved messages, contacts, legacy archives, and recovery copies from this Mac. Pairing is kept and sync pauses.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showLocalData) { LocalDataView(viewModel: viewModel) }
        .alert("Clear All Local Data?", isPresented: $confirmClear) {
            Button("Clear Data", role: .destructive) { viewModel.clearLocalHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All saved messages, sync progress, contact names, legacy archives, and SMSync migration recovery copies will be removed from this Mac. Sync will pause. Pairing is kept, and Sync Now will download data again. Your phone is untouched.")
        }
    }
}
