import SwiftUI

struct MessageSearchView: View {
    @Binding var query: String
    let pairedDeviceID: String?
    let openConversation: (Conversation) -> Void
    let open: (SMSDatabase.SearchHit) -> Bool
    @ObservedObject private var database = SMSDatabase.shared
    @ObservedObject private var contacts = ContactResolver.shared
    @State private var selectedHitID: String?
    @State private var hits: [SMSDatabase.SearchHit] = []
    @State private var cursors: [SMSDatabase.SearchCursor] = []
    @State private var next: SMSDatabase.SearchCursor?
    @State private var loading = false
    @State private var error: String?
    @State private var retry = 0
    private struct Key: Hashable {
        let query: String
        let cursor: SMSDatabase.SearchCursor?
        let ready: Bool
        let retry: Int
    }
    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            List(selection: $selectedHitID) {
                if !matchingConversations.isEmpty {
                    Section("People & numbers") {
                        ForEach(matchingConversations) { conversation in
                            HStack(spacing: 8) {
                                AvatarView(name: contacts.displayName(for: conversation.contactName, deviceID: conversation.deviceID), size: 28)
                                Text(contacts.displayName(for: conversation.contactName, deviceID: conversation.deviceID))
                                    .font(.headline).lineLimit(1)
                            }
                            .padding(.vertical, 6)
                            .tag("conversation:" + conversation.id)
                            .accessibilityHint("Select to open this conversation")
                        }
                    }
                }
                Section("Messages") {
                    if !database.isReady {
                        searchState("Saved history is unavailable", symbol: "exclamationmark.triangle",
                            detail: "Use the storage recovery controls to reopen your history.")
                    } else if let error {
                        VStack(spacing: 8) {
                            Text(error).font(.callout)
                            Button("Retry Search") { retry += 1 }
                        }.padding(.vertical, 8)
                    } else if loading {
                        ProgressView("Searching saved history…").controlSize(.small).padding(.vertical, 8)
                    } else if hits.isEmpty {
                        searchState("No matching messages", symbol: "magnifyingglass",
                            detail: "Try another phrase, number, or verification code.")
                    } else {
                        ForEach(hits) { hit in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(contacts.displayName(for: hit.address, deviceID: hit.cursor.deviceID)).font(.headline)
                                Text(hit.cursor.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(hit.snippet).lineLimit(3).multilineTextAlignment(.leading)
                                if hit.cursor.deviceID != pairedDeviceID {
                                    Text(hit.cursor.deviceID.hasPrefix("archive:") ? "Archived history" : "Previously paired phone")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                            .tag("message:" + hit.id)
                            .onTapGesture(count: 2) { openResult(hit) }
                            .accessibilityElement(children: .combine)
                            .accessibilityHint("Select to read this result in its conversation")
                            .accessibilityAction(named: Text("Open Message")) { openResult(hit) }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(ReaderTheme.sidebar)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .accessibilityLabel("Search results")
            .onChange(of: selectedHitID) { id in
                if let conversation = matchingConversations.first(where: { "conversation:" + $0.id == id }) {
                    openConversation(conversation)
                } else if let hit = hits.first(where: { "message:" + $0.id == id }) {
                    openResult(hit)
                }
            }

            if !hits.isEmpty || showPagination {
                Divider()
                if showPagination {
                    HStack {
                        previousButton
                        Spacer()
                        nextButton
                    }
                    .padding(.horizontal, 12)
                }
                pageSummary
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
        .onChange(of: needle) { _ in resetResults() }
        .task(id: Key(query: needle, cursor: cursors.last, ready: database.isReady, retry: retry)) {
            hits = []
            selectedHitID = nil
            next = nil
            error = nil
            loading = true
            guard !needle.isEmpty, database.isReady else { loading = false; return }
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                while true {
                    let revision = database.contentRevision
                    let page = try await database.searchMessages(needle, after: cursors.last)
                    try Task.checkCancellation()
                    // Saves replace the results in place, so an import never blanks the list.
                    hits = page.hits
                    next = page.next
                    loading = false
                    repeat { try await Task.sleep(nanoseconds: 1_000_000_000) } while database.contentRevision == revision
                }
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                self.error = "Could not search saved history. Try again."
            }
            loading = false
        }
    }

    private var matchingConversations: [Conversation] {
        guard !needle.isEmpty else { return [] }
        return database.conversations.filter {
            contacts.displayName(for: $0.contactName, deviceID: $0.deviceID)
                .localizedCaseInsensitiveContains(needle)
                || $0.contactName.localizedCaseInsensitiveContains(needle)
        }
    }

    private func resetResults() {
        cursors.removeAll()
        hits = []
        selectedHitID = nil
        next = nil
        error = nil
    }

    private func openResult(_ hit: SMSDatabase.SearchHit) {
        guard !loading, database.isReady, hits.contains(where: { $0.id == hit.id }) else { return }
        if !open(hit) { error = "This conversation is no longer available. Retry the search." }
    }

    private func searchState(_ title: String, symbol: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.body).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
        }.padding(.vertical, 8)
    }

    private var showPagination: Bool {
        !needle.isEmpty && database.isReady && error == nil && (next != nil || !cursors.isEmpty)
    }

    private var previousButton: some View {
        Button("Previous") { if !cursors.isEmpty { cursors.removeLast() } }
            .disabled(cursors.isEmpty || loading)
    }

    private var nextButton: some View {
        Button("Next") { if let next { cursors.append(next) } }
            .disabled(next == nil || loading)
    }

    private var pageSummary: some View {
        Text(loading ? "Loading results…" : showPagination
             ? "Page \((cursors.count + 1).formatted()) · \(hits.count.formatted()) on this page"
             : hits.count == 1 ? "1 matching message" : "\(hits.count.formatted()) matching messages")
            .font(.caption).foregroundStyle(.secondary)
    }

}
