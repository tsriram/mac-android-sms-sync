import SwiftUI

struct MessageSearchView: View {
    @Binding var query: String
    let pairedDeviceID: String?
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
        let revision: Int
        let ready: Bool
        let retry: Int
    }
    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if !database.isReady {
                    searchState("Saved history is unavailable", symbol: "exclamationmark.triangle",
                        detail: "Use the storage recovery controls above to reopen your history.")
                } else if let error {
                    VStack(spacing: 12) {
                        searchState("Search needs attention", symbol: "exclamationmark.triangle", detail: error)
                        Button("Retry Search") { retry += 1 }
                    }
                } else if loading {
                    ProgressView("Searching saved history…")
                } else if needle.isEmpty {
                    searchState("Find a saved message", symbol: "magnifyingglass",
                        detail: "Enter a phrase, verification code, or phone number. You can search while your phone is offline.")
                } else if hits.isEmpty {
                    searchState("No matching messages", symbol: "magnifyingglass",
                        detail: cursors.isEmpty
                            ? "Try a shorter phrase or part of a phone number. Only SMS already saved on this Mac can appear."
                            : "There are no matches on this page. Go back to the previous results or change your search.")
                } else {
                    List(selection: $selectedHitID) {
                        ForEach(hits) { hit in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(contacts.displayName(for: hit.address, deviceID: hit.cursor.deviceID)).font(.headline)
                                Text(hit.cursor.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(hit.snippet).lineLimit(4).multilineTextAlignment(.leading)
                                Text(hit.cursor.deviceID.hasPrefix("archive:") ? "Archived history" : hit.cursor.deviceID == pairedDeviceID ? "Paired phone" : "Previously paired phone")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                            .tag(hit.id)
                            .onTapGesture(count: 2) { openResult(hit) }
                            .accessibilityElement(children: .combine)
                            .accessibilityHint("Select to read this result in its conversation")
                            .accessibilityAction(named: Text("Open Message")) { openResult(hit) }
                        }
                    }
                    .listStyle(.inset)
                    .accessibilityLabel("Matching messages")
                    .onChange(of: selectedHitID) { id in
                        if let hit = hits.first(where: { $0.id == id }) { openResult(hit) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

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
        .onChange(of: database.contentRevision) { _ in resetResults() }
        .task(id: Key(query: needle, cursor: cursors.last, revision: database.contentRevision, ready: database.isReady, retry: retry)) {
            hits = []
            selectedHitID = nil
            next = nil
            error = nil
            loading = true
            guard !needle.isEmpty, database.isReady else { loading = false; return }
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                let page = try await database.searchMessages(needle, after: cursors.last)
                try Task.checkCancellation()
                hits = page.hits
                next = page.next
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                self.error = "Could not search saved history. Try again."
            }
            loading = false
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
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
        }.padding(16)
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
             : "\(hits.count.formatted()) matching messages")
            .font(.caption).foregroundStyle(.secondary)
    }

}
