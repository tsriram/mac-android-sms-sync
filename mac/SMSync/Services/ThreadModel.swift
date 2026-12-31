import AppKit
import Combine

/// The messages of the open conversation. Pages are added at either end, so reading never jumps.
@MainActor
final class ThreadModel: ObservableObject {
    /// Where the list should be after a conversation is opened. A new value means "go there".
    struct Placement: Equatable { let generation: Int; let messageID: Int64? }

    @Published private(set) var rows: [MessageRow] = []
    @Published private(set) var placement = Placement(generation: 0, messageID: nil)
    @Published private(set) var thread: String?
    @Published private(set) var errorMessage: String?
    /// The message a search found has since been removed or changed.
    @Published private(set) var resultMissing = false
    @Published var atBottom = true

    /// Nothing newer is saved than what is loaded.
    var reachesLatest: Bool { newer == nil && !rows.isEmpty }

    static let sizes: ClosedRange<Double> = 11...22
    static let defaultSize = 14.0
    @Published private(set) var fontSize = UserDefaults.standard.object(forKey: "messageTextSize") as? Double ?? defaultSize

    private let database: SMSDatabase
    private var messages: [SMSMessage] = []
    private var older: SMSDatabase.MessageCursor?
    private var newer: SMSDatabase.MessageCursor?
    private var work: Task<Void, Never>?
    private var needsReload = false
    private var generation = 0
    private var observations: Set<AnyCancellable> = []
    private static let page = 50

    init(database: SMSDatabase) {
        self.database = database
        database.$threadRevisions.sink { [weak self] revisions in
            guard let self, let thread = self.thread, revisions[thread] != self.seenRevision else { return }
            self.seenRevision = revisions[thread]
            self.reload()
        }.store(in: &observations)
        let center = NotificationCenter.default
        Publishers.MergeMany([Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, NSLocale.currentLocaleDidChangeNotification]
            .map { center.publisher(for: $0) })
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DayLabel.reset(); self?.reload() }.store(in: &observations)
    }
    private var seenRevision: Int?

    func open(_ thread: String?, at hit: SMSDatabase.SearchHit? = nil) {
        generation += 1
        work?.cancel()
        work = nil
        needsReload = false
        self.thread = thread
        errorMessage = nil
        resultMissing = false
        guard let thread else { clear(); return }
        seenRevision = database.threadRevisions[thread]
        let ticket = generation
        // The previous conversation stays for the few milliseconds a read takes, instead of flashing empty.
        Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            if ticket == generation, placement.generation != ticket { clear() }
        }
        run { [self] in
            let page = try await database.messagePage(thread: thread, before: nil, through: hit?.messageCursor, following: hit == nil ? 0 : 25)
            let rows = await Self.rows(page.messages, reusing: [], size: fontSize)
            guard ticket == generation else { return }
            messages = page.messages
            older = page.older
            newer = page.newer
            let target = hit?.cursor.messageID
            resultMissing = target != nil && !messages.contains { $0.id == target }
            self.rows = rows
            placement = Placement(generation: ticket, messageID: resultMissing ? nil : target)
        }
    }

    func jumpToLatest() {
        if newer == nil {
            generation += 1
            placement = Placement(generation: generation, messageID: nil)
        } else { open(thread) }
    }

    func loadOlder() {
        guard work == nil, let older, let thread else { return }
        run { [self] in
            let page = try await database.messagePage(thread: thread, before: older)
            await show(page.messages + messages, older: page.older, newer: newer)
        }
    }

    func loadNewer() {
        guard work == nil, let newer, let thread else { return }
        run { [self] in
            let page = try await database.messagePage(thread: thread, before: nil, through: newer, following: Self.page - 1)
            let known = Set(messages.map(\.id))
            await show(messages + page.messages.filter { !known.contains($0.id) }, older: older, newer: page.newer)
        }
    }

    func retry() { if rows.isEmpty { open(thread) } else { reload() } }

    func setFontSize(_ size: Double) {
        fontSize = min(Self.sizes.upperBound, max(Self.sizes.lowerBound, size))
        UserDefaults.standard.set(fontSize, forKey: "messageTextSize")
        reload()
    }

    /// Reads the loaded range again after messages arrived, changed, or were removed.
    private func reload() {
        guard let thread else { return }
        guard work == nil else { needsReload = true; return }
        guard placement.generation == generation else { open(thread); return } // It never opened.
        run { [self] in
            // Away from the end, read further back too, so new arrivals do not push out what is on screen.
            let count = max(Self.page, messages.count) + (atBottom || newer != nil ? 0 : Self.page)
            let page = try await database.messagePage(thread: thread, before: nil, through: newer, limit: count)
            await show(page.messages, older: page.older, newer: newer)
        }
    }

    private func show(_ updated: [SMSMessage], older: SMSDatabase.MessageCursor?, newer: SMSDatabase.MessageCursor?) async {
        let ticket = generation
        let rows = await Self.rows(updated, reusing: self.rows, size: fontSize)
        guard ticket == generation, !Task.isCancelled else { return }
        messages = updated
        self.older = older
        self.newer = newer
        if rows != self.rows { self.rows = rows }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        work = Task {
            do {
                try await operation()
                if !Task.isCancelled { errorMessage = nil }
            } catch is CancellationError {}
            catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
            guard !Task.isCancelled else { return } // A newer request owns the state now.
            work = nil
            if needsReload { needsReload = false; reload() }
        }
    }

    private func clear() {
        messages = []
        rows = []
        older = nil
        newer = nil
    }

    private static func rows(_ messages: [SMSMessage], reusing rows: [MessageRow], size: Double) async -> [MessageRow] {
        await Task.detached(priority: .userInitiated) {
            let known = Dictionary(rows.compactMap { row in row.messageID.flatMap { id in row.content.map { (id, $0) } } }, uniquingKeysWith: { a, _ in a })
            return MessageRow.build(from: messages, reusing: known, fontSize: size, calendar: .current, now: Date())
        }.value
    }
}
