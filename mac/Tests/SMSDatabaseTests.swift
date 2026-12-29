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
    }
}
