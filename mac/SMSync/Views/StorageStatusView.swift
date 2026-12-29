import SwiftUI

struct StorageStatusView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    @State private var confirmFresh = false

    var body: some View {
        MaintenanceStatusView(viewModel: viewModel)
        if database.isOpening {
            HStack {
                ProgressView().controlSize(.small)
                Text("Opening local history…").font(.callout)
            }.padding(.vertical, 8)
        } else if let error = database.storageError {
            VStack(alignment: .leading, spacing: 8) {
                Label("Local history needs attention", systemImage: "externaldrive.badge.exclamationmark")
                    .font(.headline)
                Text(error).font(.callout).fixedSize(horizontal: false, vertical: true)
                Text("Sync is paused. Your phone’s messages are unchanged.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Retry") { viewModel.retryStorage() }
                        .disabled(viewModel.isClearingHistory || viewModel.isRevokingAccess)
                    Button("Start Fresh…") { confirmFresh = true }
                        .disabled(viewModel.isClearingHistory || viewModel.isRevokingAccess)
                    if let url = SMSDatabase.storeURL {
                        Button("Show Data Folder") {
                            NSWorkspace.shared.open(url.deletingLastPathComponent())
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .alert("Back up this history and start fresh?", isPresented: $confirmFresh) {
                Button("Back Up and Start Fresh", role: .destructive) { viewModel.retryStorage(startFresh: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Try Retry first. The current history moves to a backup folder inside SMSync’s data folder, and an empty history opens. Your paired phone’s messages download again. Archived messages, and messages no longer on the phone, stay only in the backup. Clear All Local Data also deletes the backup.")
            }
        }
    }
}
