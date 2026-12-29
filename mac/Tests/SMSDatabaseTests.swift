import Foundation
import CoreData
import SQLite3

@main struct SMSDatabaseTests {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
    }

    static func hasThreadIndex(at url: URL) -> Bool {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return false }
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        let sql = "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = 'Z_SMSMessageEntity_message_thread_date_id'"
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW && sqlite3_column_int(statement, 0) == 1
    }

    @MainActor static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("smsync-database-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let device = String(repeating: "a", count: 64)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        for version in [5, 6] {
            let url = folder.appendingPathComponent("v\(version).sqlite")
            let old = try SMSDatabase.testStore(at: url, version: version)
            let context = old.newBackgroundContext()
            try context.performAndWait {
                for index in 1...123 {
                    let row = SMSMessageEntity(entity: NSEntityDescription.entity(forEntityName: "SMSMessageEntity", in: context)!, insertInto: context)
                    row.deviceID = device; row.id = Int64(index)
                    row.address = "Sender"; row.body = "Message \(index)"
                    row.threadHash = device + ":sender"
                    // Equal dates must retain the greatest message ID as the preview.
                    row.date = stamp.addingTimeInterval(Double(index / 3))
                    row.type = index % 3 == 0 ? 2 : 1
                    row.read = index % 5 == 0; row.localRead = index % 7 == 0
                }
                for index in 124...125 {
                    let row = SMSMessageEntity(entity: NSEntityDescription.entity(forEntityName: "SMSMessageEntity", in: context)!, insertInto: context)
                    row.deviceID = device; row.id = Int64(index)
                    row.address = "Archive"; row.body = "Archive \(index)"
                    row.threadHash = index == 124 ? nil : "unknown"
                    row.date = stamp; row.type = 1; row.read = false; row.localRead = false
                }
                let state = SyncStateEntity(entity: NSEntityDescription.entity(forEntityName: "SyncStateEntity", in: context)!, insertInto: context)
                state.deviceID = device; state.totalSynced = 125
                state.checkpoint = try JSONEncoder().encode(SMSDatabase.Checkpoint(after: 125, upper: 500))
                state.lastSyncTimestamp = stamp
                try context.save()
            }
            try SMSDatabase.closeTestStore(old)
            require(hasThreadIndex(at: url) == (version >= 6), "Fixture reproduces v5 missing index")
            let database = SMSDatabase(storeURL: url, automaticallyOpen: false)
            await database.retryOpen()
            require(database.isReady, "Store must open or migrate")
            require(hasThreadIndex(at: url), "Migration creates the physical thread index")
            let count = try database.latestMessageCount()
            require(count == 125, "Migration preserves rows")
            require(database.conversations.count == 2, "Nil and unknown thread keys coalesce")
            let sender = database.conversations.first { $0.id == device + ":sender" }!
            require(sender.messageCount == 123 && sender.preview == "Message 123", "Grouped count and latest preview")
            let unread = (1...123).filter { $0 % 3 != 0 && $0 % 5 != 0 && $0 % 7 != 0 }.count
            require(sender.unreadCount == unread, "Incoming, phone-read and local-read semantics")
            let archive = database.conversations.first { $0.id == "unknown" }!
            require(archive.messageCount == 2 && archive.unreadCount == 2 && archive.preview == "Archive 125", "Legacy grouping and tied timestamps")
            let checkpoint = try await database.checkpoint(for: device, session: SMSDatabase.SyncSession())
            require(checkpoint?.after == 125 && checkpoint?.upper == 500, "Migration preserves sync progress")
            var ids: [Int64] = []
            var cursor: SMSDatabase.MessageCursor?
            repeat {
                let page = try await database.messagePage(thread: sender.id, before: cursor)
                require(page.messages.count <= 50, "Bounded navigation page")
                require(page.messages.map(\.id) == page.messages.map(\.id).sorted(), "Chronological page ordering")
                ids += page.messages.map(\.id)
                cursor = page.older
            } while cursor != nil
            require(ids.count == 123 && Set(ids) == Set((1...123).map(Int64.init)), "Paging has no gaps or duplicates")
            let target = SMSDatabase.MessageCursor(date: stamp.addingTimeInterval(10), id: 31)
            let targeted = try await database.messagePage(thread: sender.id, before: nil, through: target)
            require(targeted.messages.last?.id == 31, "Search target is included")
            let task = Task { try await database.messagePage(thread: sender.id, before: nil) }
            task.cancel()
            do { _ = try await task.value; fatalError("Canceled load returned") }
            catch is CancellationError { }
            require(database.isReady && database.storageError == nil, "Navigation cancellation is not a storage failure")
            try await database.markConversationRead(thread: sender.id)
            try await Task.sleep(nanoseconds: 400_000_000)
            require(database.conversations.first { $0.id == sender.id }?.unreadCount == 0, "Incremental grouped refresh")
            let reloaded = SMSDatabase(storeURL: url, automaticallyOpen: false)
            await reloaded.retryOpen()
            require(reloaded.conversations.first { $0.id == sender.id }?.unreadCount == 0, "Local read status persists across reopen")
            print("PASS database v\(version): migration, summaries, pagination, search target, cancellation, read persistence")
        }
        try await removalTests(in: folder)
        try await freshStartTests(in: folder)
        try await conversationTests(in: folder)
    }

    /// One person, one conversation; plus alert counting, read state and pages around a search result.
    @MainActor static func conversationTests(in folder: URL) async throws {
        let device = String(repeating: "d", count: 64), session = SMSDatabase.SyncSession()
        let database = SMSDatabase(storeURL: folder.appendingPathComponent("conversations.sqlite"), automaticallyOpen: false)
        await database.retryOpen()
        let now = Date(), spellings = ["6502530000", "+16502530000", "(650) 253-0000"]
        func message(_ id: Int, _ address: String, key: String? = nil, type: Int = 1, age: Double = 0, body: String = "hello") -> SMSSyncClient.SMSMessageJSON {
            .init(id: Int64(id), address: address, body: body, date: Int64((now.timeIntervalSince1970 - age) * 1000), type: type, read: false, key: key)
        }
        func save(_ messages: [SMSSyncClient.SMSMessageJSON]) async throws -> SMSDatabase.Arrivals {
            let upper = messages.last!.id
            let result = try await database.applySyncPage(Page(protocol: 2, after: 0, upper: upper, next: upper, hasMore: false, messages: messages),
                deviceID: device, session: session, notifyAfter: database.alertBaseline(deviceID: device))
            try await Task.sleep(nanoseconds: 600_000_000)
            return result
        }
        // An older phone app sends no keys: separate conversations, as before.
        var history = spellings.enumerated().map { message($0.offset + 1, $0.element, age: 9000) } + [message(4, "AX-BANK", age: 9000)]
        do { let saved = try await save(history); require(saved.count == 0, "A first import is silent") }
        require(database.conversations.count == 4, "Without keys each spelling stands alone")
        try await database.markAllRead(deviceID: device)
        try await Task.sleep(nanoseconds: 600_000_000)
        require(database.conversations.unread(from: device) == 0, "Mark all read")

        history = spellings.enumerated().map { message($0.offset + 1, $0.element, key: "+16502530000", age: 9000) } + [message(4, "AX-BANK", age: 9000)]
        do { let saved = try await save(history); require(saved.count == 0, "Regrouping is not an arrival") }
        require(database.conversations.count == 2 && database.conversations.contains { $0.messageCount == 3 }, "Spellings of one number join; senders stay apart")
        require(database.conversations.unread(from: device) == 0, "Regrouping keeps read state")

        // Old history found late stays silent; texts since the last completed pass alert.
        history += [message(5, "AX-BANK", age: 5000), message(6, "AX-BANK", age: 5, body: "first"),
                    message(7, "AX-BANK", body: "latest"), message(8, "AX-BANK", type: 2)]
        let arrivals = try await save(history)
        require(arrivals.count == 2 && arrivals.latest == "latest", "Missed texts alert once, with the newest text")
        do { let saved = try await save(history); require(saved.count == 0, "Saved texts never alert again") }
        require(database.conversations.unread(from: device) == 3 && database.conversations.unread(from: nil) == 0, "Unread total")

        // A result in the middle of 200 messages.
        let many = Page(protocol: 2, after: 0, upper: 200, next: 200, hasMore: false, messages: rows(Array(1...200)))
        let other = String(repeating: "e", count: 64)
        _ = try await database.applySyncPage(many, deviceID: other, session: session)
        try await Task.sleep(nanoseconds: 600_000_000)
        let thread = database.conversations.first { $0.deviceID == other }!.id
        let hit = SMSDatabase.MessageCursor(date: Date(timeIntervalSince1970: 100), id: 100)
        let around = try await database.messagePage(thread: thread, before: nil, through: hit, following: 24)
        require(around.messages.map(\.id) == Array(75...124) && around.newer?.id == 124, "Messages on both sides of a result")
        let next = try await database.messagePage(thread: thread, before: nil, through: around.newer, following: 49)
        require(next.messages.map(\.id) == Array(124...173) && next.newer?.id == 173, "Newer pages continue without a gap")
        let end = try await database.messagePage(thread: thread, before: nil, through: next.newer, following: 49)
        require(end.messages.last?.id == 200 && end.newer == nil, "The last page says so")

        let types = [1, 2, 3, 4, 5, 6].map { SMSMessage(id: Int64($0), address: "", body: "", date: 0, type: $0, read: true) }
        require(types.map(\.isOutgoing) == [false, true, true, true, true, true] && types[4].statusLabel == "Not sent", "Unsent messages never look received")
        print("PASS conversations: grouping, arrivals, read state, pages around a result, message states")
    }

    typealias Page = SMSSyncClient.SyncPage
    static func rows(_ ids: [Int]) -> [SMSSyncClient.SMSMessageJSON] {
        ids.map { .init(id: Int64($0), address: "555", body: "m\($0)", date: Int64($0) * 1000, type: 1, read: true) }
    }

    @MainActor static func removalTests(in folder: URL) async throws {
        let device = String(repeating: "b", count: 64), session = SMSDatabase.SyncSession()
        let database = SMSDatabase(storeURL: folder.appendingPathComponent("removal.sqlite"), automaticallyOpen: false)
        await database.retryOpen()
        let full = Page(protocol: 2, after: 0, upper: 200, next: 200, hasMore: false, messages: rows(Array(1...200)))
        let empty = Page(protocol: 2, after: 0, upper: 0, next: 0, hasMore: false, messages: [])
        func apply(_ page: Page, _ policy: SMSDatabase.RemovalPolicy = .ask) async throws {
            _ = try await database.applySyncPage(page, deviceID: device, session: session, removal: policy)
        }
        func count() throws -> Int { try database.latestMessageCount(deviceID: device) }
        try await apply(full)
        // Ordinary clean-up mirrors without a question.
        try await apply(Page(protocol: 2, after: 0, upper: 200, next: 200, hasMore: false, messages: rows(Array(11...200))))
        require(try! count() == 190, "Small deletions mirror")
        do { try await apply(empty); fatalError("Empty provider wiped history") }
        catch let error as SMSDatabase.LargeRemoval { require(error.removed == 190 && error.saved == 190, "Removal counts") }
        require(try! count() == 190 && database.isReady && database.storageError == nil, "Refusal keeps history and storage healthy")

        // Losses spread over pages accumulate: 15 per page is small, the third is not.
        var asked = false
        for page in 0..<4 {
            let after = page * 50
            let kept = rows(Array((after + 1)...(after + 50)).filter { $0 > 10 && ($0 - after > 15 || page == 0) })
            do {
                try await apply(Page(protocol: 2, after: Int64(after), upper: 200, next: Int64(after + 50), hasMore: page < 3, messages: kept))
            } catch is SMSDatabase.LargeRemoval { asked = true; break }
        }
        require(asked, "Losses across pages accumulate")
        let progress = try await database.checkpoint(for: device, session: session)
        require(progress?.removed ?? 0 >= 15, "Removal total survives in the checkpoint")

        let last = Page(protocol: 2, after: progress!.after, upper: 200, next: 200, hasMore: false, messages: [])
        let before = try database.latestMessageCount()
        try await apply(last, .archive)
        require(try! database.latestMessageCount() == before, "Archiving preserves every row")
        try await apply(empty, .archive)
        require(try! count() == 0 && database.latestMessageCount() == before, "Archived rows leave the phone's history")
        try await Task.sleep(nanoseconds: 600_000_000)
        require(database.conversations.count == 1 && database.conversations[0].isLegacyArchive, "Archived rows form one archived conversation")
        try await apply(full)
        try await apply(empty, .archive) // Same message IDs archived twice.
        try await Task.sleep(nanoseconds: 600_000_000)
        for conversation in database.conversations {
            let ids = try await database.messagePage(thread: conversation.id, before: nil).messages.map(\.id)
            require(Set(ids).count == ids.count, "Archived conversations never repeat an ID")
        }
        try await apply(full)
        try await apply(empty, .remove)
        require(try! count() == 0, "Approved removal is applied")
        // Hidden codes: recent absences are kept while the phone reports a delay, then reconciled.
        try await apply(Page(protocol: 2, after: 0, upper: 3, next: 3, hasMore: false, messages: rows([1, 2, 3])))
        let partial = Page(protocol: 2, after: 0, upper: 1, next: 1, hasMore: false, messages: rows([1]))
        _ = try await database.applySyncPage(partial, deviceID: device, session: session,
                                             keepMissingAfter: Date(timeIntervalSince1970: 2.5))
        require(try! count() == 2, "Only the older missing row is removed while codes are hidden")
        try await apply(partial)
        require(try! count() == 1, "Kept rows reconcile once codes are visible")
        print("PASS large removals: ask, accumulate across pages, archive, approve")
    }

    @MainActor static func freshStartTests(in folder: URL) async throws {
        let home = folder.appendingPathComponent("fresh")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let url = home.appendingPathComponent("SMSync.sqlite"), damaged = Data("not a database".utf8)
        try damaged.write(to: url)
        let database = SMSDatabase(storeURL: url, automaticallyOpen: false)
        await database.retryOpen()
        require(!database.isReady && database.storageError != nil, "Damaged history is reported")
        await database.backUpAndStartFresh()
        require(database.isReady && database.storageError == nil, "Fresh history opens")
        func backups() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("backup-") }
        }
        require(try! Data(contentsOf: backups()[0].appendingPathComponent("SMSync.sqlite")) == damaged, "Original bytes are backed up")
        let device = String(repeating: "c", count: 64)
        _ = try await database.applySyncPage(Page(protocol: 2, after: 0, upper: 3, next: 3, hasMore: false, messages: rows([1, 2, 3])),
                                             deviceID: device, session: SMSDatabase.SyncSession())
        await database.backUpAndStartFresh() // Also works for a store that is currently open.
        require(try! database.isReady && database.latestMessageCount() == 0 && backups().count == 2, "Open store is backed up too")
        print("PASS fresh start: damaged and open stores are backed up, never deleted")
    }
}
