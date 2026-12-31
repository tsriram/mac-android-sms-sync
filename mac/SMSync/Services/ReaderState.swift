import AppKit
import Combine

/// What the reader window shows. Shared with the menu bar commands.
@MainActor
final class ReaderState: ObservableObject {
    static let shared = ReaderState()

    enum Item: Equatable, Identifiable {
        case header(String)
        case conversation(Conversation)
        case message(SMSDatabase.SearchHit)
        case note(String)

        var id: String {
            switch self {
            case .header(let title): return "header:" + title
            case .conversation(let conversation): return "conversation:" + conversation.id
            case .message(let hit): return "message:" + hit.id
            case .note: return "note"
            }
        }
        var isSelectable: Bool {
            switch self { case .conversation, .message: return true; default: return false }
        }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var selection: String?
    /// The open conversation, however it was chosen.
    @Published private(set) var conversationID: String?
    @Published var query = "" {
        didSet {
            if query.count > 256 { query = String(query.prefix(256)) }
            if query != oldValue { queryChanged(from: oldValue) }
        }
    }
    @Published var showsDetails = false
    @Published var showsHelp = false
    @Published var failure: String?

    let thread: ThreadModel
    weak var searchField: NSSearchField?
    weak var list: NSTableView?

    private let database: SMSDatabase
    private let contacts: ContactResolver
    private var hits: [SMSDatabase.SearchHit] = []
    private var next: SMSDatabase.SearchCursor?
    private var searching: Task<Void, Never>?
    private var searchFailed = false
    private var searched = ""
    private var observations: Set<AnyCancellable> = []

    init(database: SMSDatabase? = nil, contacts: ContactResolver? = nil) {
        let database = database ?? .shared, contacts = contacts ?? .shared
        self.database = database
        self.contacts = contacts
        thread = ThreadModel(database: database)
        // Delivered after the value is stored.
        database.$conversations.receive(on: RunLoop.main).sink { [weak self] _ in self?.conversationsChanged() }.store(in: &observations)
        contacts.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.rebuild() }.store(in: &observations)
    }

    var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var conversation: Conversation? { conversationID.flatMap { id in database.conversations.first { $0.id == id } } }

    func name(of conversation: Conversation) -> String {
        contacts.displayName(for: conversation.contactName, deviceID: conversation.deviceID)
    }

    // MARK: Choosing

    func choose(_ id: String?) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        switch item {
        case .conversation(let conversation): open(conversation.id)
        case .message(let hit):
            guard database.conversations.contains(where: { $0.id == hit.thread }) else { return }
            selection = item.id
            conversationID = hit.thread
            showsDetails = false
            thread.open(hit.thread, at: hit)
        default: break
        }
    }

    func open(_ conversation: String?) {
        let item = conversation.map { "conversation:" + $0 }
        if selection != item { selection = item }
        guard conversationID != conversation || thread.placement.messageID != nil else { return }
        conversationID = conversation
        showsDetails = false
        thread.open(conversation)
    }

    func chooseAdjacent(_ step: Int) {
        let choices = items.filter(\.isSelectable)
        guard !choices.isEmpty else { return }
        let index = choices.firstIndex { $0.id == selection }.map { $0 + step } ?? 0
        if choices.indices.contains(index) { choose(choices[index].id) }
    }

    func focusSearch() {
        // The window may still be appearing.
        DispatchQueue.main.async { [self] in searchField?.window?.makeFirstResponder(searchField) }
    }

    func showHelp() {
        MainWindowController.shared.show()
        showsHelp = true
    }

    func markRead(_ conversation: Conversation) {
        Task {
            do { try await database.markConversationRead(thread: conversation.id) }
            catch is CancellationError {}
            catch { failure = error.localizedDescription }
        }
    }

    // MARK: Searching

    private func queryChanged(from old: String) {
        guard needle != old.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        searching?.cancel()
        searching = nil
        next = nil
        searchFailed = false
        if needle.isEmpty {
            hits = []
            searched = ""
            selection = conversationID.map { "conversation:" + $0 }
            rebuild()
        } else {
            rebuild() // Names match at once; messages follow.
            search(after: nil)
        }
    }

    func loadMoreResults() {
        guard searching == nil, let next else { return }
        search(after: next)
    }

    private func search(after cursor: SMSDatabase.SearchCursor?) {
        let needle = needle
        guard !needle.isEmpty, database.isReady else { return }
        searching = Task {
            do {
                if cursor == nil { try await Task.sleep(nanoseconds: 40_000_000) } // One search for fast typing.
                let page = try await database.searchMessages(needle, after: cursor)
                try Task.checkCancellation()
                if cursor == nil { hits = page.hits } else {
                    let known = Set(hits.map(\.id))
                    hits += page.hits.filter { !known.contains($0.id) }
                }
                next = page.next
                searched = needle
                searchFailed = false
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                searchFailed = true
            }
            searching = nil
            rebuild()
        }
    }

    private func conversationsChanged() {
        if conversationID != nil, database.isReady, conversation == nil {
            conversationID = nil
            selection = nil
            showsDetails = false
            thread.open(nil)
        }
        rebuild()
        // Keep the first results current. Later pages stay as they were while someone reads them.
        if !needle.isEmpty, searching == nil, hits.count <= 50 { search(after: nil) }
    }

    private func rebuild() {
        let needle = needle
        var updated: [Item] = []
        if needle.isEmpty {
            updated = database.conversations.map(Item.conversation)
        } else {
            let people = database.conversations.filter {
                name(of: $0).localizedCaseInsensitiveContains(needle) || $0.contactName.localizedCaseInsensitiveContains(needle)
            }.prefix(30)
            if !people.isEmpty { updated = [.header("Conversations")] + people.map(Item.conversation) }
            if !hits.isEmpty { updated += [.header("Messages")] + hits.map(Item.message) }
            if searchFailed { updated.append(.note("Search didn’t work. Type again to retry.")) }
            else if updated.isEmpty { updated = searched == needle ? [.note("No results for “\(needle)”")] : items.filter { $0.isSelectable == false && $0.id == "note" } }
        }
        if updated != items { items = updated }
    }
}
