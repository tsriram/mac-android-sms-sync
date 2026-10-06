import SwiftUI

struct MessageSearchView: View {
    let open: (SMSDatabase.SearchHit) -> Bool
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var database = SMSDatabase.shared
    @State private var query = ""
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
            TextField("Message text or phone number", text: Binding(get: { query }, set: {
                query = String($0.prefix(256))
                cursors.removeAll()
                hits = []
                next = nil
            }))
                .textFieldStyle(.roundedBorder)
                .focused($queryFocused)
                .accessibilityLabel("Search message text or phone number")
            Text("Searches all messages saved on this Mac, including archived phones. Contact names are available in the conversation filter.")
                .font(.caption).foregroundStyle(.secondary)
            if !database.isReady {
                Text("Local history is unavailable. Close search and use the storage recovery controls.")
            } else if let error {
                HStack { Text(error); Button("Retry") { retry += 1 } }
            } else if loading {
                ProgressView("Searching saved history…")
            } else if needle.isEmpty {
                Text("Enter text or a number to search your saved history.").foregroundStyle(.secondary)
            } else if hits.isEmpty {
                Text("No matching messages on this page. Try another search or return to the previous page.")
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(hits) { hit in
                        Button {
                            if open(hit) { dismiss() }
                            else { error = "This conversation is no longer available. Retry the search." }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(hit.address).font(.headline)
                                    Spacer()
                                    Text(hit.cursor.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                }
                                Text(hit.snippet).lineLimit(4).multilineTextAlignment(.leading)
                                Text(hit.cursor.deviceID.hasPrefix("archive:") ? "Archived history" : "Phone \(hit.cursor.deviceID.prefix(10))…")
                                    .font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        }
                        .buttonStyle(.plain)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityHint("Open the matching message in its conversation")
                        .disabled(loading || !database.isReady)
                    }
                }
            }
            HStack {
                Button("Previous Results") { if !cursors.isEmpty { cursors.removeLast() } }
                    .disabled(cursors.isEmpty || loading)
                Text("Page \(cursors.count + 1) · \(hits.count) matches").font(.caption)
                Spacer()
                Button("Next Results") { if let next { cursors.append(next) } }
                    .disabled(next == nil || loading)
            }
        }
        .padding(20)
        .frame(width: 620, height: 540)
        .onAppear { queryFocused = true }
        .onChange(of: database.contentRevision) { _ in cursors.removeAll(); hits = []; next = nil }
        .task(id: Key(query: needle, cursor: cursors.last, revision: database.contentRevision, ready: database.isReady, retry: retry)) {
            hits = []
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
}
