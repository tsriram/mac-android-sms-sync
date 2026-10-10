import SwiftUI

/// Routine connection activity belongs in the footer. Only actionable notices interrupt reading.
struct ConnectionAttentionView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var contacts = ContactResolver.shared

    private var connectionProblem: String? {
        switch viewModel.connectionState {
        case .error, .recovering: return viewModel.connectionStateMessage
        default: return nil
        }
    }

    var body: some View {
        if connectionProblem != nil || viewModel.networkNotice != nil || contacts.storageWarning != nil || viewModel.contactWarning != nil {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if let problem = connectionProblem { Text(problem) }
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
    }
}
