import SwiftUI

/// Routine connection activity belongs in the footer. Only actionable notices interrupt reading.
struct ConnectionAttentionView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var contacts = ContactResolver.shared
    @State private var confirmRemove = false
    @AppStorage("codes.dismissedDevice") private var codesDismissedFor = ""

    private var connectionProblem: String? {
        switch viewModel.connectionState {
        case .error, .recovering: return viewModel.connectionStateMessage
        default: return nil
        }
    }

    var body: some View {
        if let removal = viewModel.pendingRemoval {
            removalNotice(removal)
        } else if connectionProblem != nil || viewModel.networkNotice != nil || contacts.storageWarning != nil
                    || viewModel.contactWarning != nil || viewModel.repairCandidate != nil {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if let problem = connectionProblem { Text(problem) }
                    if let phone = viewModel.repairCandidate {
                        Text("SMSync answered on \(phone.name), but it isn’t the phone you paired. If you reset that phone or reinstalled SMSync, pair again. Your saved messages are kept.")
                        Button("Pair Again…") {
                            viewModel.pairAgain()
                            MainWindowController.shared.show()
                        }
                    }
                    if let notice = viewModel.networkNotice { Text(notice) }
                    if let warning = contacts.storageWarning { Text(warning) }
                    if let warning = viewModel.contactWarning { Text(warning) }
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Retry Sync") { viewModel.syncNow() }.disabled(!viewModel.canSync)
            }
            .padding(12)
            .background(.bar)
        }
        if viewModel.codesDelayed, let phone = viewModel.pairedDeviceID, codesDismissedFor != phone {
            CodeAccessView(viewModel: viewModel) { codesDismissedFor = phone }
                .padding(12)
                .background(.bar)
        }
    }

    private func removalNotice(_ removal: SyncViewModel.PendingRemoval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Many messages are missing from your phone", systemImage: "exclamationmark.triangle")
                .font(.headline)
            Text("At least \(removal.removed.formatted()) of \(removal.saved.formatted()) saved messages are no longer listed by your phone. If you didn’t delete them, the phone may be having a temporary problem. Sync is paused and these messages are still on this Mac.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack { removalButtons }
                VStack(alignment: .leading) { removalButtons }
            }
            .disabled(!viewModel.canSync)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .alert("Remove these messages from this Mac?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { viewModel.resolveRemoval(keepOnMac: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every saved message that this phone no longer lists will be permanently removed from this Mac.")
        }
    }

    @ViewBuilder private var removalButtons: some View {
        Button("Check Again") { viewModel.syncNow() }
        Button("Keep as Archive") { viewModel.resolveRemoval(keepOnMac: true) }
            .help("Keep these messages on this Mac as archived conversations and continue syncing")
        Button("Remove from Mac…", role: .destructive) { confirmRemove = true }
    }
}
