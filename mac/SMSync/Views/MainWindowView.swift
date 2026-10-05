import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    @State private var selectedThreadHash: String?

    private var selectedConversation: Conversation? {
        guard let hash = selectedThreadHash else { return nil }
        return database.conversations.first { $0.id == hash }
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                ConversationListView(selectedThreadHash: $selectedThreadHash, viewModel: viewModel)
            }
            .frame(minWidth: 280, idealWidth: 320)
            .background(.bar)
        } detail: {
            if let conversation = selectedConversation {
                MessageThreadView(conversation: conversation)
                    .id(conversation.id)
            } else {
                EmptyConversationView()
            }
        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: 0) {
                StorageStatusView(viewModel: viewModel).padding(.horizontal)
                ConnectionBanner(viewModel: viewModel)
            }
        }
        .frame(minWidth: 800, minHeight: 500)
    }
}

struct EmptyConversationView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "message.fill")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("No Conversation Selected")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(
                colors: [Color(nsColor: .textBackgroundColor),
                         Color(nsColor: .windowBackgroundColor)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

struct ConnectionBanner: View {
    @ObservedObject private var contacts = ContactResolver.shared
    @ObservedObject var viewModel: SyncViewModel

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(viewModel.statusColor).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.statusTitle).font(.caption.weight(.medium))
                Text(viewModel.connectionStateMessage).font(.caption).foregroundStyle(.secondary)
                if let notice = viewModel.networkNotice {
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                }
                if let warning = contacts.storageWarning {
                    Text(warning).font(.caption).foregroundStyle(.secondary)
                }
                if let warning = viewModel.contactWarning {
                    Text(warning).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if viewModel.isWorking { ProgressView().controlSize(.small) }
            Button("Sync Now") { viewModel.syncNow() }
                .disabled(!viewModel.canSync)
                .controlSize(.small)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

extension SyncViewModel {
    var statusColor: Color {
        switch connectionState {
        case .connected: return .green
        case .syncing, .connecting, .clearing, .revoking: return .blue
        case .discovering, .polling, .recovering, .pairing: return .orange
        case .disconnected: return .gray
        case .error: return .red
        }
    }
}
