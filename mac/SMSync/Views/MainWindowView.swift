import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    @State private var selectedThreadHash: String?
    @State private var showSearch = false
    @State private var searchTarget: SMSDatabase.SearchHit?
    @State private var searchNavigation = UUID()

    private var selectedConversation: Conversation? {
        guard let hash = selectedThreadHash else { return nil }
        return database.conversations.first { $0.id == hash }
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                ConversationListView(selectedThreadHash: Binding(get: { selectedThreadHash }, set: {
                    selectedThreadHash = $0
                    searchTarget = nil
                    searchNavigation = UUID()
                }), viewModel: viewModel)
            }
            .frame(minWidth: 280, idealWidth: 320)
            .background(.bar)
        } detail: {
            if let conversation = selectedConversation {
                MessageThreadView(conversation: conversation, searchTarget: searchTarget)
                    .id(conversation.id + searchNavigation.uuidString)
            } else {
                EmptyConversationView(viewModel: viewModel, hasConversations: !database.conversations.isEmpty)
            }
        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: 0) {
                StorageStatusView(viewModel: viewModel).padding(.horizontal)
                PairingSuccessView(viewModel: viewModel).padding(.horizontal)
                ConnectionBanner(viewModel: viewModel)
            }
        }
        .sheet(isPresented: $showSearch) {
            MessageSearchView { hit in
                guard database.conversations.contains(where: { $0.id == hit.thread }) else { return false }
                selectedThreadHash = hit.thread
                searchTarget = hit
                searchNavigation = UUID()
                return true
            }
        }
        .toolbar {
            AppSettingsButton()
            Button { showSearch = true } label: { Label("Search Messages", systemImage: "magnifyingglass") }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(!database.isReady || viewModel.showPairingSheet)
            Button("Set Up Phone") { viewModel.beginSetup() }
        }
        .frame(minWidth: 800, minHeight: 500)
    }
}

struct EmptyConversationView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    let hasConversations: Bool

    private var title: String {
        if database.storageError != nil { return "Saved history needs attention" }
        if !database.isReady { return "Opening saved history" }
        if hasConversations { return "Choose a conversation" }
        if viewModel.isSyncInProgress { return "Fetching your messages" }
        return "No saved messages yet"
    }

    private var detail: String {
        if database.storageError != nil { return "Saved history needs attention. Use the storage recovery controls above." }
        if !database.isReady { return "Your saved messages will appear when local history is ready." }
        if hasConversations { return "Select a conversation in the sidebar. Saved messages are readable even when your phone is offline." }
        if viewModel.isSyncInProgress { return "Messages will appear as they are saved. You can pause and resume without starting over." }
        if viewModel.lastSyncDate != nil { return "No SMS messages are saved from the last completed sync. RCS chats and MMS messages (including attachments) are not included." }
        return "Set up your Android phone to read SMS here. If you have already paired, choose Sync Now when your phone is available." }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "message.fill").font(.system(size: 48)).foregroundStyle(.secondary)
            Text(title).font(.title2).accessibilityAddTraits(.isHeader)
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 380).fixedSize(horizontal: false, vertical: true)
            if viewModel.isSyncInProgress {
                ProgressView()
                Text("\(viewModel.syncProgress.formatted()) messages checked this pass").font(.caption)
            }
            if !hasConversations && database.isReady {
                HStack {
                    Button("Set Up Phone") { viewModel.beginSetup() }
                    if viewModel.pairedDeviceID != nil {
                        Button("Sync Now") { viewModel.syncNow() }.disabled(!viewModel.canSync)
                    }
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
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
