import SwiftUI

struct MaintenanceStatusView: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var retryAddress = ""
    @State private var confirmForget = false

    var body: some View {
        if let error = viewModel.maintenanceError {
            VStack(alignment: .leading, spacing: 8) {
                Label("Local data operation needs attention", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(error).font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("Retry Operation") { viewModel.retryMaintenance() }
                    .disabled(viewModel.isClearingHistory || viewModel.isRevokingAccess)
                if viewModel.maintenanceUnreadable {
                    Button("Discard Unfinished Operation") { viewModel.discardUnreadableMaintenance() }
                }
                if viewModel.pendingMaintenance?.phase == .revoke {
                    HStack {
                        Button("Forget Anyway…", role: .destructive) { confirmForget = true }
                        Button("Keep Phone") { viewModel.cancelUnpair() }
                    }
                    .disabled(viewModel.isRevokingAccess)
                    DisclosureGroup("Phone address changed?") {
                        TextField("Address shown on your phone", text: $retryAddress)
                            .textFieldStyle(.roundedBorder)
                        Button("Retry at Address") { viewModel.retryMaintenance(at: retryAddress) }
                            .disabled(retryAddress.isEmpty || viewModel.isRevokingAccess)
                    }
                }
            }
            .padding(10)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .alert("Forget this phone without its confirmation?", isPresented: $confirmForget) {
                Button("Forget Phone", role: .destructive) { viewModel.forgetPhoneWithoutConfirmation() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This Mac deletes its pairing credential"
                    + (viewModel.pendingMaintenance?.deleteLocal == true ? " and this phone’s local data" : "")
                    + ". The phone still lists this Mac as paired until you choose Remove All Paired Macs in its SMSync app.")
            }
        } else if viewModel.pendingMaintenance != nil {
            HStack {
                ProgressView().controlSize(.small)
                Text("Finishing your local data operation…").font(.callout)
            }
        } else if let notice = viewModel.maintenanceNotice {
            Text(notice).font(.callout).foregroundStyle(.secondary)
        }
    }
}
