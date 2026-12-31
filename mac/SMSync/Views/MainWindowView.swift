import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject var reader = ReaderState.shared
    @ObservedObject private var database = SMSDatabase.shared
    @ObservedObject private var contacts = ContactResolver.shared

    var body: some View {
        let conversation = reader.conversation
        let name = conversation.map { reader.name(of: $0) }
        NavigationSplitView {
            VStack(spacing: 0) {
                SidebarSearch(reader: reader).padding(.horizontal, 10).padding(.bottom, 8)
                SidebarList(reader: reader, pairedDeviceID: viewModel.pairedDeviceID)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { SidebarNotice(viewModel: viewModel) }
            .navigationSplitViewColumnWidth(min: 240, ideal: 290, max: 400)
        } detail: {
            Group {
                if let conversation { ThreadView(reader: reader, model: reader.thread, conversation: conversation) }
                else { EmptyConversationView(viewModel: viewModel, hasConversations: !database.conversations.isEmpty) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ReaderTheme.canvas)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { reader.showsDetails.toggle() } label: { Label("Details", systemImage: "info.circle") }
                        .disabled(conversation == nil)
                        .help("Show details (⌘I)")
                        .popover(isPresented: $reader.showsDetails, arrowEdge: .bottom) {
                            if let conversation, let name { ConversationDetails(name: name, conversation: conversation) }
                        }
                }
            }
        }
        .navigationTitle(name ?? "Messages")
        .navigationSubtitle(subtitle(conversation, name))
        .onReceive(viewModel.$requestedConversation.compactMap { $0 }) { thread in
            reader.query = ""
            reader.open(thread)
            DispatchQueue.main.async { viewModel.requestedConversation = nil }
        }
        .alert("Couldn’t mark this conversation as read", isPresented: Binding(get: { reader.failure != nil }, set: { if !$0 { reader.failure = nil } })) {
            Button("OK") { reader.failure = nil }
        } message: { Text(reader.failure ?? "") }
        .tint(ReaderTheme.accent)
        .frame(minWidth: 680, minHeight: 440)
    }

    private func subtitle(_ conversation: Conversation?, _ name: String?) -> String {
        guard let conversation else { return "" }
        if conversation.isLegacyArchive { return "Archived" }
        let number = contacts.friendlyPhoneNumber(conversation.contactName)
        return number == name ? "" : number
    }
}

struct EmptyConversationView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    let hasConversations: Bool

    private var title: String {
        if database.storageError != nil { return "Saved messages need attention" }
        if !database.isReady { return "Opening your messages…" }
        if hasConversations { return "Choose a conversation" }
        if viewModel.pairedDeviceID == nil { return "Connect your phone" }
        if viewModel.lastSyncDate == nil { return "Copying your messages" }
        return "No messages yet"
    }

    private var detail: String {
        if database.storageError != nil { return "See the notice above." }
        if !database.isReady { return "" }
        if hasConversations { return "Your saved messages are here even when your phone isn’t." }
        if viewModel.pairedDeviceID == nil { return "Read your texts and copy login codes on this Mac." }
        if viewModel.lastSyncDate == nil { return "They appear here as they arrive." }
        return "No SMS found on your phone. Picture messages and RCS chats aren’t included."
    }

    var body: some View {
        VStack(spacing: 14) {
            BrandMark(size: 64).padding(.bottom, 6)
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 380).fixedSize(horizontal: false, vertical: true)
            if !hasConversations && database.isReady {
                if viewModel.pairedDeviceID == nil {
                    Button("Connect Phone") { viewModel.beginSetup() }.buttonStyle(.borderedProminent).controlSize(.large)
                } else if viewModel.lastSyncDate == nil { ProgressView().controlSize(.small) }
            }
        }
        .padding(24)
        // Accept the split view’s proposed size even when there is no selected thread.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(ReaderTheme.canvas)
    }
}

/// Nothing while all is well. Otherwise the one thing worth knowing, at the foot of the list.
struct SidebarNotice: View {
    @ObservedObject var viewModel: SyncViewModel

    var body: some View {
        VStack(spacing: 0) {
            StorageStatusView(viewModel: viewModel).padding(10)
            ProblemBanner(viewModel: viewModel, compact: true)
            if viewModel.problem == nil, let progress = viewModel.importProgress {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Copying older messages…").font(.callout).foregroundStyle(.secondary)
                    ProgressView(value: progress).progressViewStyle(.linear).accessibilityLabel("Older messages copied")
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PhoneMenuItems: View {
    @ObservedObject var viewModel: SyncViewModel
    @Binding var showsHelp: Bool
    var body: some View {
        if viewModel.pairedDeviceID == nil {
            Button("Connect Phone…") { viewModel.beginSetup(); MainWindowController.shared.show() }
        } else if viewModel.canPause {
            Button("Check for New Texts") { viewModel.syncNow() }.disabled(!viewModel.canSync)
            Button("Pause") { viewModel.pauseSync() }
            Divider()
            Button("Can’t Reach Your Phone?") { showsHelp = true }
        } else {
            Button("Resume") { viewModel.syncNow() }.disabled(!viewModel.canSync)
        }
    }
}
