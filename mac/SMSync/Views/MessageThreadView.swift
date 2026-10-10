import SwiftUI

struct MessageThreadView: View {
    let conversation: Conversation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var searchTarget: SMSDatabase.SearchHit? = nil
    @State private var showingSearchResult = true
    private var through: SMSDatabase.MessageCursor? {
        showingSearchResult && cursors.isEmpty ? searchTarget?.messageCursor : nil
    }

    @State private var showDetails = false
    @State private var markReadTask: Task<Void, Never>?
    @State private var readError: String?
    @ObservedObject private var contacts = ContactResolver.shared

    @ObservedObject private var database = SMSDatabase.shared
    @State private var messages: [SMSMessage] = []
    @State private var cursors: [SMSDatabase.MessageCursor] = []
    @State private var older: SMSDatabase.MessageCursor?
    @State private var loading = false
    @State private var loadError: String?
    @State private var retry = 0
    @State private var pageID = UUID()
    @State private var followingLatest = true
    @State private var pendingPage: SMSDatabase.MessagePage?
    @State private var scrollRevision = 0
    @State private var loadedBefore: SMSDatabase.MessageCursor?
    @State private var loadedThrough: SMSDatabase.MessageCursor?
    private var before: SMSDatabase.MessageCursor? { cursors.last }
    private struct LoadKey: Hashable { let cursor: SMSDatabase.MessageCursor?; let through: SMSDatabase.MessageCursor?; let revision: Int; let retry: Int }

    private var contactName: String {
        let name = ContactResolver.shared.displayName(for: conversation.contactName, deviceID: conversation.deviceID)
        return conversation.isLegacyArchive ? name + " (Archived)" : name
    }

    private var friendlyNumber: String {
        ContactResolver.shared.friendlyPhoneNumber(conversation.contactName)
    }

    var body: some View {
        GeometryReader { geometry in
            let compactDetails = geometry.size.width < 780
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if showingSearchResult, cursors.isEmpty, let searchTarget {
                        Text(!loading && !messages.contains(where: { $0.id == searchTarget.cursor.messageID })
                            ? "This result changed or was removed. Search again, or choose Jump to Latest."
                            : "Search result highlighted below. Choose Jump to Latest to return to recent messages.")
                            .font(.caption).foregroundStyle(.secondary).padding(8)
                    }
                    if let readError {
                        HStack {
                            Text(readError).font(.caption)
                            Button("Dismiss") { self.readError = nil }
                        }.padding(8)
                    }
                    if let error = loadError {
                        HStack { Text(error).font(.caption); Button("Retry") { retry += 1 } }.padding(8)
                    }
                    if pendingPage != nil {
                        HStack {
                            Text("This conversation has updates. Your reading position is preserved.")
                                .font(.caption)
                            Spacer()
                            Button("Show Updates") { showPendingPage() }
                                .disabled(loading || before != loadedBefore)
                        }.padding(8)
                    }
                    if loading && messages.isEmpty { ProgressView("Loading messages…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                    else {
                        MessageScrollView(messages: messages, threadID: conversation.id, highlightedID: through?.id,
                                          scrollRevision: scrollRevision, onBottomChanged: { atBottom in
                            followingLatest = atBottom
                            if atBottom && before == nil && through == nil && pendingPage != nil { showPendingPage() }
                        }, historyControls: {
                            if older != nil || !cursors.isEmpty {
                                ViewThatFits(in: .horizontal) {
                                    HStack { historyButtons }.fixedSize(horizontal: true, vertical: false)
                                    VStack(spacing: 8) { historyButtons }
                                }
                                .padding(.vertical, 12)
                            }
                        }).id(pageID)
                            .overlay(alignment: .topTrailing) {
                                if loading { ProgressView().controlSize(.small).padding(8) }
                            }
                    }
                    if through != nil || !cursors.isEmpty || !followingLatest || pendingPage != nil {
                        HStack {
                            Text("Reading saved history").font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Button("Jump to Latest") { jumpToLatest() }.disabled(loading)
                        }
                        .padding(12)
                        .background(.bar)
                    }
                }

                .disabled(showDetails && compactDetails)
                .allowsHitTesting(!showDetails || !compactDetails)
                .accessibilityHidden(showDetails && compactDetails)

                if showDetails && !compactDetails {
                    detailsPanel.frame(width: 300)
                        .transition(detailsTransition)
                }
            }
            .overlay(alignment: .trailing) {
                if showDetails && compactDetails {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.18)
                            .contentShape(Rectangle())
                            .onTapGesture { toggleDetails() }
                            .accessibilityHidden(true)
                        detailsPanel.frame(width: min(340, geometry.size.width))
                            .background(.background)
                    }
                    .transition(detailsTransition)
                }
            }
        }
        .task(id: LoadKey(cursor: before, through: through, revision: database.threadRevisions[conversation.id] ?? 0, retry: retry)) {
            loading = true
            loadError = nil
            do {
                let page = try await database.messagePage(thread: conversation.id, before: before, through: through)
                try Task.checkCancellation()
                let changedPage = before != loadedBefore || through != loadedThrough || messages.isEmpty
                if changedPage {
                    pendingPage = nil
                    followingLatest = true
                    pageID = UUID()
                    loadedBefore = before
                    loadedThrough = through
                    messages = page.messages
                    older = page.older
                } else if page.messages == messages {
                    pendingPage = nil
                    older = page.older
                } else if before == nil && through == nil && followingLatest {
                    pendingPage = nil
                    messages = page.messages
                    older = page.older
                    scrollRevision += 1
                } else {
                    // Keep one bounded replacement snapshot. Do not evict visible rows or
                    // change group heights while the reader is away from the live edge.
                    pendingPage = page
                }
            } catch is CancellationError { return }
            catch { loadError = error.localizedDescription }
            loading = false
        }
        .onDisappear { markReadTask?.cancel(); markReadTask = nil }
        .toolbar {
            ToolbarItem {
                Button("Mark Read on Mac") {
                    readError = nil
                    markReadTask = Task {
                        defer { markReadTask = nil }
                        do { try await database.markConversationRead(thread: conversation.id) }
                        catch is CancellationError { return }
                        catch { readError = error.localizedDescription }
                    }
                }
                .disabled(conversation.unreadCount == 0 || markReadTask != nil || !database.isReady)
                .help("Mark all saved incoming messages in this conversation as read on this Mac. Your phone is unchanged.")
            }
            ToolbarItem(placement: .principal) {
                ConversationHeader(
                    name: contactName,
                    phone: friendlyNumber,
                    detailsActive: showDetails,
                    onToggleDetails: toggleDetails
                )
            }
        }
        .toolbarBackground(.visible, for: .windowToolbar)
    }

    private var detailsTransition: AnyTransition {
        reduceMotion ? .identity : .move(edge: .trailing).combined(with: .opacity)
    }

    private func toggleDetails() {
        if reduceMotion { showDetails.toggle() }
        else { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showDetails.toggle() } }
    }

    private var detailsPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Conversation details").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Close") { toggleDetails() }
                    .fixedSize()
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close conversation details")
            }.padding(12)
            Divider()
            ThreadDetailsPanel(name: contactName, phone: friendlyNumber,
                messageCount: conversation.messageCount, lastMessageDate: conversation.lastMessageDate)
        }
    }

    @ViewBuilder private var historyButtons: some View {
        if older != nil {
            Button("Load Older Messages") { loadOlder() }.disabled(loading)
        }
        if !cursors.isEmpty {
            Button("Newer Messages") { pendingPage = nil; cursors.removeLast() }.disabled(loading)
        }
    }

    private func loadOlder() {
        guard let older else { return }
        pendingPage = nil
        cursors.append(older)
    }

    private func jumpToLatest() {
        if through != nil || !cursors.isEmpty {
            showingSearchResult = false
            pendingPage = nil
            cursors.removeAll()
        } else { showPendingPage() }
    }

    private func showPendingPage() {
        if let page = pendingPage {
            messages = page.messages
            older = page.older
            pendingPage = nil
        }
        followingLatest = true
        scrollRevision += 1
    }
}
