import CoreData
import SwiftUI

/// The reader window against a temporary history: rows, paging, search, and keeping one's place.
@main struct ReaderTests {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
        guard condition() else { print("FAILED line \(line): \(message)"); exit(1) }
    }
    @MainActor static func wait(_ message: String, line: Int = #line, _ done: () -> Bool) async {
        let limit = Date() + 10
        while !done() {
            require(Date() < limit, "Timed out: " + message, line: line)
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { rows(); names(); try await reader(); print("Reader tests passed"); exit(0) }
            catch { print("FAILED: \(error)"); exit(1) }
        }
        NSApplication.shared.run()
    }

    static func rows() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_767_182_400) // 2025-12-31 12:00 UTC
        func message(_ id: Int64, _ minutesAgo: Double, _ type: Int = 1, _ body: String = "Hi") -> SMSMessage {
            SMSMessage(id: id, address: "A", body: body, date: Int64((now.timeIntervalSince1970 - minutesAgo * 60) * 1000), type: type, read: true)
        }
        func build(_ messages: [SMSMessage]) -> [MessageRow] {
            MessageRow.build(from: messages, reusing: [:], fontSize: 14, calendar: calendar, now: now)
        }
        let day = 24.0 * 60
        let labels = build([message(1, 40 * day), message(2, 3 * day), message(3, day), message(4, 1)]).filter { $0.messageID == nil }.map(\.caption)
        require(labels == ["Nov 21, 2025", "Sunday", "Yesterday", "Today"], "Day names: \(labels)")

        let grouped = build([message(1, 60), message(2, 59), message(3, 30), message(4, 29, 2), message(5, 28, 5), message(6, 27, 4)]).dropFirst()
        require(grouped.map { $0.caption != nil } == [false, true, true, true, true, true], "One time per group")
        require(grouped.map(\.isOutgoing) == [false, false, false, true, true, true], "Direction")
        require(grouped.first { $0.failed }?.caption?.hasPrefix("Not sent, ") == true, "A failed message says so")

        let rich = build([message(1, 1, 1, "Your code is 482913. See https://example.com/a or ftp://example.com/b, **bold**")])[1].content!
        require(rich.code == "482913", "Code")
        require(rich.links.map(\.absoluteString) == ["https://example.com/a"], "Only web links")
        require(rich.text.string.contains("**bold**"), "Text is shown as written")
        require(!WebLink.allows(URL(string: "https://user:pass@example.com")!), "No hidden credentials")

        let plain = build([message(1, 1)])[1], coded = build([message(1, 1, 1, "Your code is 482913.")])[1]
        require(MessageLayout(row: coded, textWidth: 400).height > MessageLayout(row: plain, textWidth: 400).height + 30, "Room for the code")
        let long = build([message(1, 1, 1, String(repeating: "word ", count: 80))])[1]
        require(MessageLayout(row: long, textWidth: 150).height > MessageLayout(row: long, textWidth: 400).height * 2, "Narrow text is taller")
    }

    @MainActor static func names() {
        let contacts = ContactResolver.shared
        for (raw, shown) in [("+14155550184", "+1 (415) 555-0184"), ("+919876543210", "+91 98765 43210"), ("+4915112345678", "+4915112345678"),
                             ("NORTHSTAR", "NORTHSTAR"), ("57575", "57575"), ("+1415555018", "+1415555018"), ("", "")] {
            require(contacts.friendlyPhoneNumber(raw) == shown, "Number \(raw)")
        }
        require(AvatarBadge.initials("Maya Chen") == "MC" && AvatarBadge.initials("+1 (415)") == nil && AvatarBadge.initials("Ben") == "BE", "Initials")
    }

    static func add(_ rows: [(id: Int64, sender: String, body: String, time: Double)], to store: NSPersistentContainer, device: String) throws {
        let context = store.newBackgroundContext()
        try context.performAndWait {
            for item in rows {
                let row = SMSMessageEntity(entity: NSEntityDescription.entity(forEntityName: "SMSMessageEntity", in: context)!, insertInto: context)
                row.deviceID = device; row.id = item.id
                row.address = item.sender; row.body = item.body
                row.threadHash = device + ":" + item.sender
                row.date = Date(timeIntervalSince1970: item.time)
                row.type = item.id % 4 == 0 ? 2 : 1
                row.read = true; row.localRead = true
            }
            try context.save()
        }
    }

    @MainActor static func reader() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("smsync-reader-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let device = String(repeating: "a", count: 64), url = folder.appendingPathComponent("history.sqlite")
        let store = try SMSDatabase.testStore(at: url, version: 6)
        let start = 1_700_000_000.0
        var seed: [(id: Int64, sender: String, body: String, time: Double)] = []
        for index in 1...400 { seed.append((Int64(index), "Long", "Message \(index) " + String(repeating: "text ", count: index % 30), start + Double(index) * 600)) }
        for index in 401...600 { seed.append((Int64(index), "Sender\(index)", index == 500 ? "A needle here" : "Other", start + Double(index))) }
        try add(seed, to: store, device: device)
        let database = SMSDatabase(storeURL: url, automaticallyOpen: false)
        await database.retryOpen()
        require(database.isReady, "Opens")
        let reader = ReaderState(database: database), model = reader.thread
        await wait("conversations") { reader.items.count == 201 }

        // An off-screen window, so the real table lays out and scrolls.
        let host = NSHostingView(rootView: MessageList(model: model).frame(width: 700, height: 500))
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        func find(_ view: NSView) -> NSScrollView? { (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first }
        func settle() async { for _ in 0..<12 { host.layoutSubtreeIfNeeded(); try? await Task.sleep(nanoseconds: 10_000_000) } }
        func ids() -> [Int64] { model.rows.compactMap(\.messageID) }

        reader.open(device + ":Long")
        await wait("newest messages") { ids().last == 400 }
        await settle()
        let scroll = find(host)!, table = scroll.documentView as! NSTableView
        func position(_ id: Int64) -> CGFloat? {
            model.rows.firstIndex { $0.messageID == id }.map { table.rect(ofRow: $0).minY - scroll.contentView.bounds.minY }
        }
        func scrollTo(_ y: CGFloat) { scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView) }
        require(ids() == Array(351...400), "The newest page opens")
        require(model.atBottom && scroll.contentView.bounds.maxY >= table.frame.height - 2, "At the newest message")

        // Older messages appear above without moving what is being read.
        scrollTo(200)
        let reading = model.rows[table.row(at: NSPoint(x: 5, y: 260))].messageID ?? 355, before = position(reading)!
        await wait("older messages") { ids().first == 301 }
        await settle()
        require(abs(position(reading)! - before) < 1, "Reading position after older messages")
        require(!model.atBottom, "Away from the end")

        // So does a new message below.
        try add([(1001, "Long", "New arrival", start + 500_000)], to: store, device: device)
        let held = position(reading)!
        database.refreshConversations(threads: [device + ":Long"])
        await wait("arrival") { ids().last == 1001 }
        await settle()
        require(abs(position(reading)! - held) < 1, "Reading position after an arrival")
        require(ids().first! <= 301, "Loaded history is kept")

        // At the end, the list follows new messages, also after a resize.
        model.jumpToLatest()
        await wait("the end") { model.atBottom }
        host.setFrameSize(NSSize(width: 700, height: 380))
        await settle()
        require(model.atBottom, "A resize does not leave the end")
        try add([(1002, "Long", "Another", start + 500_100)], to: store, device: device)
        database.refreshConversations(threads: [device + ":Long"])
        await wait("second arrival") { ids().last == 1002 }
        await settle()
        require(model.atBottom && scroll.contentView.bounds.maxY >= table.frame.height - 2, "Follows the newest message")

        // Search finds the message, opens around it, and reaches the end by scrolling.
        reader.query = "needle"
        await wait("result") { reader.items.count == 2 }
        reader.query = "Message 100 "
        await wait("old result") { reader.items.contains { if case .message(let hit) = $0 { return hit.cursor.messageID == 100 } else { return false } } }
        reader.chooseAdjacent(0)
        await wait("the found message") { model.placement.messageID == 100 && ids().contains(100) }
        await settle()
        let found = position(100)!
        require(found > 0 && found < scroll.contentView.bounds.height, "The result is on screen")
        require(!model.reachesLatest, "Newer messages remain")
        for _ in 0..<40 where !model.reachesLatest { scrollTo(table.frame.height); await settle() }
        require(model.reachesLatest && ids().last == 1002 && ids() == ids().sorted(), "Scrolling reaches the newest message, in order")
        reader.query = "zzzz"
        await wait("no results") { reader.items == [.note("No results for “zzzz”")] }
        reader.query = ""
        require(reader.items.count == 201 && reader.selection == "conversation:" + device + ":Long", "Leaving search returns to the list")

        // Quick changes of mind end on the last choice.
        for id in 401...420 { reader.open(device + ":Sender\(id)") }
        reader.open(device + ":Sender500")
        await wait("last choice") { ids() == [500] }
        await settle()
        require(ids() == [500] && model.thread == device + ":Sender500", "The last choice stays")

        // Deleted elsewhere: the window lets go of it.
        try await database.clearCache()
        await wait("removal") { reader.conversationID == nil && model.rows.isEmpty && reader.items.isEmpty }
        window.contentView = nil
    }
}
