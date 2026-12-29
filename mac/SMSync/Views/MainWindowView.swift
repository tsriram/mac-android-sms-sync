import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    @State private var selectedThreadHash: String?
    @State private var query = ""
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @FocusState private var searchFocused: Bool
    @State private var searchTarget: SMSDatabase.SearchHit?
    @State private var searchNavigation = UUID()
    @State private var showDetails = false
    @State private var markReadTask: Task<Void, Never>?
    @State private var readError: String?
    @ObservedObject private var contacts = ContactResolver.shared

    private var senderName: String {
        guard let conversation = selectedConversation else { return "Messages" }
        let name = contacts.displayName(for: conversation.contactName, deviceID: conversation.deviceID)
        return conversation.isLegacyArchive ? name + " (Archived)" : name
    }

    private var selectedConversation: Conversation? {
        guard let hash = selectedThreadHash else { return nil }
        return database.conversations.first { $0.id == hash }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            VStack(spacing: 0) {
                searchField

                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    MessageSearchView(query: $query, pairedDeviceID: viewModel.pairedDeviceID, openConversation: { conversation in
                        selectedThreadHash = conversation.id
                        searchTarget = nil
                        searchNavigation = UUID()
                    }) { hit in
                        guard database.conversations.contains(where: { $0.id == hit.thread }) else { return false }
                        selectedThreadHash = hit.thread
                        searchTarget = hit
                        searchNavigation = UUID()
                        return true
                    }
                } else {
                    ConversationListView(selectedThreadHash: Binding(get: { selectedThreadHash }, set: {
                        guard selectedThreadHash != $0 || searchTarget != nil else { return }
                        selectedThreadHash = $0
                        searchTarget = nil
                        searchNavigation = UUID()
                    }), searchText: $query, pairedDeviceID: viewModel.pairedDeviceID)
                }
            }
            .toolbar {
                ToolbarItem {
                    Button {
                        columnVisibility = .all
                        searchFocused = true
                    } label: { Label("Search", systemImage: "magnifyingglass") }
                    .keyboardShortcut("f", modifiers: .command)
                    .help("Search conversations or saved messages (⌘F)")
                }
            }
            .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 420)
            .background(ReaderTheme.sidebar)
        } detail: {
            VStack(spacing: 0) {
                if let conversation = selectedConversation {
                    MessageThreadView(conversation: conversation, searchTarget: searchTarget, showDetails: $showDetails)
                        .id(conversation.id + searchNavigation.uuidString)
                } else {
                    EmptyConversationView(viewModel: viewModel, hasConversations: !database.conversations.isEmpty)
                }
            }
            .toolbar {
                ToolbarItem(id: "sender", placement: .navigation) {
                    ConversationHeader(name: senderName)
                        .frame(width: 120, alignment: .leading)
                        .help(senderName)
                }
                ToolbarItem(id: "phoneStatus") {
                    PhoneToolbarStatus(viewModel: viewModel).frame(width: 100)
                }
                ToolbarItem(id: "settings") { AppSettingsButton() }
                ToolbarItem(id: "conversationDetails") {
                    Button { showDetails.toggle() } label: {
                        Label("Conversation details", systemImage: "sidebar.right")
                    }
                    .disabled(selectedConversation == nil)
                    .help("Conversation details")
                    .accessibilityValue(showDetails ? "Expanded" : "Collapsed")
                }
                ToolbarItem(id: "markRead") {
                    Button(action: markRead) {
                        Label("Mark read on Mac", systemImage: "checkmark.message")
                    }
                    .disabled(selectedConversation == nil || selectedConversation?.unreadCount == 0 || markReadTask != nil || !database.isReady)
                    .help("Mark read on this Mac. Your phone is unchanged.")
                }
            }

        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: 0) {
                StorageStatusView(viewModel: viewModel).padding(.horizontal)
                PairingSuccessView(viewModel: viewModel).padding(.horizontal)
                ConnectionAttentionView(viewModel: viewModel)
            }
        }
        .navigationTitle("")

        .onChange(of: selectedThreadHash) { _ in showDetails = false }
        .onDisappear { markReadTask?.cancel(); markReadTask = nil }
        .alert("Could Not Mark Read", isPresented: Binding(get: { readError != nil }, set: { if !$0 { readError = nil } })) {
            Button("OK") { readError = nil }
        } message: { Text(readError ?? "") }
        .tint(ReaderTheme.accent)
        .frame(minWidth: 800, minHeight: 540)
    }

    private func markRead() {
        guard let conversation = selectedConversation, markReadTask == nil else { return }
        markReadTask = Task {
            defer { markReadTask = nil }
            do { try await database.markConversationRead(thread: conversation.id) }
            catch is CancellationError { return }
            catch { readError = error.localizedDescription }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search people and messages", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .accessibilityLabel("Search")
                .onChange(of: query) { value in
                    if value.count > 256 { query = String(value.prefix(256)) }
                }
            if !query.isEmpty {
                Button { query = ""; searchFocused = true } label: {
                    Label("Clear search", systemImage: "xmark.circle.fill")
                }
                .fixedSize()
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(ReaderTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(searchFocused ? ReaderTheme.accent : ReaderTheme.border, lineWidth: searchFocused ? 1.5 : 0.5))
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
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
            BrandMark(size: 76).padding(.bottom, 12)
            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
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
        // Accept the split view’s proposed size even when there is no selected thread.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(ReaderTheme.canvas)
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
