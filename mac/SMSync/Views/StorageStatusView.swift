import SwiftUI

struct StorageStatusView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared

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
        }
    }
}
