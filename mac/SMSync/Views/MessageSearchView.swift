import SwiftUI

struct MessageSearchView: View {
    let open: (SMSDatabase.SearchHit) -> Bool
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var database = SMSDatabase.shared
    @State private var query = ""
    @State private var selectedHitID: String?
    @State private var hits: [SMSDatabase.SearchHit] = []
    @State private var cursors: [SMSDatabase.SearchCursor] = []
    @State private var next: SMSDatabase.SearchCursor?
    @State private var loading = false
    @State private var error: String?
    @State private var retry = 0
    @FocusState private var queryFocused: Bool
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
            HStack {
                Text("Search Saved Messages").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Message text or phone number", text: Binding(get: { query }, set: updateQuery))
                    .textFieldStyle(.plain)
                    .focused($queryFocused)
                    .accessibilityLabel("Search message text or phone number")
                if !query.isEmpty {
                    Button {
                        updateQuery("")
                        queryFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(minWidth: 28, minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear message search")
                    .help("Clear search")
                }
            }
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.3)))
            Text("Searches all SMS saved on this Mac, including archived phones. To find a contact by name, use the conversation filter.")
                .font(.caption).foregroundStyle(.secondary)

            Group {
                if !database.isReady {
                    searchState("Saved history is unavailable", symbol: "exclamationmark.triangle",
                        detail: "Close search and use the storage recovery controls.")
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
                                Text(hit.address).font(.headline)
                                Text(hit.cursor.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(hit.snippet).lineLimit(4).multilineTextAlignment(.leading)
                                Text(hit.cursor.deviceID.hasPrefix("archive:") ? "Archived history" : "Phone \(hit.cursor.deviceID.prefix(10))…")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                            .tag(hit.id)
                            .onTapGesture(count: 2) { openResult(hit) }
                            .accessibilityElement(children: .combine)
                            .accessibilityHint("Select, then choose Open Message to read this result in its conversation")
                            .accessibilityAction(named: Text("Open Message")) { openResult(hit) }
                        }
                    }
                    .listStyle(.inset)
                    .accessibilityLabel("Matching messages")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { resultPageButtons; Spacer(minLength: 12); openButton }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 10) {
                    if showPagination { HStack { previousButton; nextButton } }
                    HStack {
                        if showPagination { pageSummary }
                        Spacer()
                        openButton
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(minWidth: 420, idealWidth: 620, maxWidth: 760, minHeight: 400, idealHeight: 540, maxHeight: 620)
        .onAppear { queryFocused = true }
        .onChange(of: database.contentRevision) { _ in cursors.removeAll(); hits = []; selectedHitID = nil; next = nil }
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
                selectedHitID = page.hits.first?.id
                next = page.next
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                self.error = "Could not search saved history. Try again."
            }
            loading = false
        }
    }

    private func updateQuery(_ value: String) {
        let bounded = String(value.prefix(256))
        let changed = bounded.trimmingCharacters(in: .whitespacesAndNewlines) != needle
        query = bounded
        // Whitespace edits that keep the same task key must not erase its results.
        if changed {
            cursors.removeAll()
            hits = []
            selectedHitID = nil
            next = nil
            error = nil
        }
    }

    private func openResult(_ hit: SMSDatabase.SearchHit) {
        guard !loading, database.isReady, hits.contains(where: { $0.id == hit.id }) else { return }
        if open(hit) { dismiss() }
        else { error = "This conversation is no longer available. Retry the search." }
    }

    private var openButton: some View {
        Button("Open Message") {
            if let hit = hits.first(where: { $0.id == selectedHitID }) { openResult(hit) }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(loading || !database.isReady || error != nil || selectedHitID == nil)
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
        !needle.isEmpty && database.isReady && error == nil && (!hits.isEmpty || !cursors.isEmpty)
    }

    private var previousButton: some View {
        Button("Previous Results") { if !cursors.isEmpty { cursors.removeLast() } }
            .disabled(cursors.isEmpty || loading)
    }

    private var nextButton: some View {
        Button("Next Results") { if let next { cursors.append(next) } }
            .disabled(next == nil || loading)
    }

    private var pageSummary: some View {
        Text(loading ? "Loading results…" : "Page \((cursors.count + 1).formatted()) · \(hits.count.formatted()) on this page")
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var resultPageButtons: some View {
        if showPagination {
            previousButton
            pageSummary
            nextButton
        }
    }
}
