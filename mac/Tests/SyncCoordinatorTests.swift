import Combine
import CryptoKit
import Foundation

private struct Failure: Error, CustomStringConvertible { let description: String }

@main
@MainActor
struct SyncCoordinatorTests {
    static let port = Int(CommandLine.arguments[1])!
    static let control = URL(string: "http://127.0.0.1:\(CommandLine.arguments[2])/")!
    static let fingerprint = CommandLine.arguments[3]
    static let model = SyncViewModel.shared
    static let database = SMSDatabase.shared

    static func main() async {
        do {
            try isolation()
            if CommandLine.arguments.count > 5 { try await largeHistory(Int(CommandLine.arguments[5])!) } else { try await run() }
            clearPreferences()
            print("All sync coordinator tests passed.")
            exit(0)
        } catch {
            fputs("FAIL: \(error)\nstate: \(model.connectionState)\n", stderr)
            clearPreferences()
            exit(1)
        }
    }

    static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(description: message) }
    }

    /// Runs before any shared object exists. These tests delete data and must never see the real app's.
    static func isolation() throws {
        let home = URL(fileURLWithPath: CommandLine.arguments[4]).resolvingSymlinksInPath().path
        for url in FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            + [FileManager.default.homeDirectoryForCurrentUser] {
            try check(url.resolvingSymlinksInPath().path.hasPrefix(home), "Refusing to run against \(url.path)")
        }
        BonjourDiscovery.browsesNetwork = false
        try check(Bundle.main.bundleIdentifier == nil, "Refusing to share the app's preferences")
        try check(PairingStoreFactory.make() is FilePairingStore, "Refusing to use the Keychain")
        clearPreferences() // An interrupted run leaves its own behind.
    }

    /// macOS keeps preferences by program name, outside the temporary home folder.
    static func clearPreferences() { UserDefaults.standard.removePersistentDomain(forName: "smsync-coordinator-tests") }

    @discardableResult
    static func phone(_ command: [String: Any]) async throws -> (requests: [String], live: Int, digest: String) {
        var request = URLRequest(url: control)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: command)
        let (data, _) = try await URLSession.shared.data(for: request)
        let reply = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return (reply["requests"] as! [String], reply["live"] as! Int, reply["digest"] as! String)
    }

    static func wait(_ what: String, _ seconds: Double = 10, until condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > end { throw Failure(description: "Timed out waiting for " + what) }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    static func saved() -> Int { (try? database.latestMessageCount(deviceID: fingerprint)) ?? -1 }
    static var live: Bool { if case .connected = model.connectionState { return !model.isSyncInProgress }; return false }
    static func syncs(_ requests: [String]) -> Int { requests.filter { $0.hasPrefix("/api/sync") }.count }

    /// Reads every message back the way the app does: conversation by conversation, page by page.
    static func savedDigest() async throws -> String {
        var lines: [Int64: String] = [:]
        for conversation in database.conversations {
            var before: SMSDatabase.MessageCursor?
            repeat {
                let page = try await database.messagePage(thread: conversation.id, before: before)
                for message in page.messages {
                    try check(lines.updateValue("\(message.id)|\(message.address)|\(message.body)", forKey: message.id) == nil,
                              "Message \(message.id) was shown twice")
                }
                before = page.older
            } while before != nil
        }
        let text = lines.keys.sorted().map { lines[$0]! }.joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func matchesPhone(_ what: String) async throws {
        let expected = try await phone(["digest": true]).digest
        let end = Date().addingTimeInterval(10) // The sidebar follows a save by about 250 ms.
        while try await savedDigest() != expected {
            if Date() > end { throw Failure(description: "Saved messages differ from the phone after \(what)") }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    /// Limits are several times what a normal Mac needs; they catch runaway growth, not small slowdowns.
    static func largeHistory(_ count: Int) async throws {
        try await wait("storage") { database.isReady && !model.maintenanceBlocked }
        try await phone(["senders": 2000, "fill": count])
        var stall = 0.0
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                let start = Date()
                try? await Task.sleep(nanoseconds: 10_000_000)
                stall = max(stall, Date().timeIntervalSince(start) - 0.01)
            }
        }
        let started = Date()
        try await pair()
        try await wait("the first tenth", 60) { saved() > count / 10 }
        let newest = Int64(count + 1)
        func hasNewest() async throws -> Bool {
            try await database.searchMessages("message \(newest) ", after: nil).hits.contains { $0.cursor.messageID == newest }
        }
        // One edit and one deletion behind the import, and one of each ahead of it.
        try await phone(["add": [count + 1], "edit": [10, count - 1000], "remove": [20] + Array((count - 2010)...(count - 2001)),
                         "changed": true, "hint": true])
        let sent = Date()
        while !(try await hasNewest()) {
            try check(Date().timeIntervalSince(sent) < 10, "A new text waited for the import")
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let arrival = Date().timeIntervalSince(sent)
        try check(model.isSyncInProgress, "The import finished before the new text could interrupt it")

        // Lose the phone part-way. The import must continue, not start over.
        try await wait("the halfway point", 60) { saved() > count / 2 }
        try await phone(["stop": true, "forget": true])
        try await wait("the lost phone", 20) { if case .recovering = model.connectionState { return true }; return false }
        try await phone(["start": "phone", "forget": true])
        model.phonesDiscovered([.init(name: "Fake phone", hostName: "127.0.0.1", port: port, fingerprint: fingerprint, serviceID: "test")])
        try await wait("the import", 120) { live && saved() == count - 10 }
        let took = Date().timeIntervalSince(started)
        let resumed = try await phone([:]).requests.first { $0.hasPrefix("/api/sync") } ?? ""
        try check(!resumed.contains("after=0&") && !resumed.hasSuffix("after=0"), "The import started over: \(resumed)")
        try await matchesPhone("the import")
        print("PASS: \(count) messages imported and matched in \(String(format: "%.0f", took))s; a new text arrived in \(String(format: "%.1f", arrival))s")

        try await phone(["add": [count + 2], "changed": true, "hint": true])
        try await wait("a later text", 10) { saved() == count - 9 }
        try await wait("idle") { live }
        try await phone(["edit": [30], "remove": [40], "changed": true, "hint": true])
        try await wait("a later deletion", 60) { live && saved() == count - 10 }
        try await matchesPhone("later changes")
        print("PASS: later arrivals, edits and deletions match")
        heartbeat.cancel()
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let memory = Int(usage.ru_maxrss) / 1_048_576
        print("Longest pause of the interface: \(Int(stall * 1000)) ms. Peak memory: \(memory) MB.")
        try check(took < 120 && memory < 700 && stall < 2, "Large histories use too much time or memory")
        print("PASS: time, memory and responsiveness limits")
    }

    /// Shows a code, points the Mac at the fake phone, and has the phone "scan" it.
    static func pair() async throws {
        model.beginSetup()
        if model.pairingOffer == nil { model.offerPairing() }
        try await wait("the setup code") { model.pairingOffer != nil }
        model.connectManually(to: "127.0.0.1:\(port)")
        try await phone(["code": model.pairingOffer!.code])
        try await wait("pairing") { model.pairedDeviceID == fingerprint && model.pairingOffer == nil }
    }

    static func run() async throws {
        try await wait("storage") { database.isReady && !model.maintenanceBlocked }
        try await phone(["add": Array(1...1000)])
        try await wait("the setup code") { model.showSetup && model.pairingOffer != nil }
        model.connectManually(to: "127.0.0.1:1")
        try await wait("the address error") { model.manualAddressError != nil }

        // An unscanned phone is asked again and again, and an impostor's claim is worthless.
        model.connectManually(to: "127.0.0.1:\(port)")
        try await wait("questions to the phone") { model.manualAddressError == nil && !model.checkingAddress }
        try await phone(["impostor": true, "forget": true])
        try await Task.sleep(nanoseconds: 2_500_000_000)
        let asked = try await phone(["impostor": false]).requests
        try check(asked.contains("/api/pair") && asked.allSatisfy { $0 == "/api/pair" }, "Unexpected requests while pairing: \(asked)")
        try check(model.pairedDeviceID == nil && model.pairingOffer != nil, "Paired with an impostor")

        // Closing the window ends the code; reopening shows a new one.
        let shown = model.pairingOffer!.code
        model.stopPairing()
        try await phone(["code": shown, "forget": true])
        try await Task.sleep(nanoseconds: 1_500_000_000)
        try check(try await phone([:]).requests.isEmpty, "Kept asking after setup was closed")
        model.setupShown()
        try check(model.pairingOffer.map { $0.code != shown } == true, "A closed code was shown again")
        print("PASS: a phone must prove it scanned the code on screen")

        try await pair()
        try await wait("first import") { live && saved() == 1000 }
        try check(model.showSetup && model.pairingOffer == nil && model.phoneName == "Fake phone", "Setup did not move on")
        try check(model.phoneTotal == 1000 && model.importProgress == nil && model.problem == nil, "Wrong import progress")
        model.leaveSetup()
        print("PASS: pairing and first import")

        // Let the checks triggered by connecting settle, then watch for unprompted activity.
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try await phone(["forget": true])
        var states = 0
        let watch = model.$connectionState.dropFirst().sink { _ in states += 1 }
        try await Task.sleep(nanoseconds: 11_000_000_000)
        try check(try await phone([:]).requests.isEmpty, "Polled the phone while live updates worked")

        try await phone(["add": [1001], "changed": true, "hint": true])
        try await wait("a new message", 2) { saved() == 1001 }
        try await Task.sleep(nanoseconds: 300_000_000)
        try check(syncs(try await phone([:]).requests) == 0, "One new message reread the whole history")
        try check(states == 0, "Routine checks changed the visible status")
        watch.cancel()
        print("PASS: live updates need no polling, full reread, or status change")

        try await phone(["remove": [990], "changed": true, "hint": true])
        try await wait("a recent deletion", 2) { saved() == 1000 }
        try await Task.sleep(nanoseconds: 500_000_000)
        let quick = syncs(try await phone(["add": [990], "changed": true, "hint": true, "forget": true]).requests)
        try check(quick == 1, "A recent deletion needs one page, not \(quick)")
        try await wait("a restored text", 5) { saved() == 1001 }
        try await phone(["forget": true])
        print("PASS: a text deleted on the phone goes at once")

        try await phone(["remove": [5], "changed": true, "hint": true])
        try await wait("a deletion", 5) { saved() == 1000 }
        try await Task.sleep(nanoseconds: 700_000_000) // Searched from the newest back.
        let pages = syncs(try await phone(["forget": true]).requests)
        try check(pages == 5, "The oldest deletion needs five pages, not \(pages)")
        print("PASS: deletions still reconcile")

        try await wait("idle") { model.canSync }
        try await phone(["delay": 0.5])
        model.syncNow()
        try await wait("a visible sync") { model.isSyncInProgress }
        try await Task.sleep(nanoseconds: 600_000_000)
        try await phone(["add": [1002], "changed": true, "hint": true])
        try await wait("a message during a sync", 1.5) { saved() == 1001 }
        try check(model.isSyncInProgress, "The sync ended before the message could interrupt it")
        try await phone(["delay": 0.0])
        try await wait("sync to finish") { live }
        print("PASS: a new message does not wait for a running sync")

        try await phone(["codesDelayed": true, "changed": true, "hint": true])
        try await wait("the code delay notice") { model.codesDelayed }
        try await phone(["codesDelayed": false, "changed": true, "hint": true])
        try await wait("the notice to clear") { !model.codesDelayed }
        print("PASS: code delay notice follows the phone")

        // The phone removes this Mac: messages stay, and one scan connects it again.
        try await phone(["revoked": true, "changed": true, "hint": true])
        try await wait("the removal") { model.removedByPhone }
        try check(model.pairedDeviceID == nil && model.problem?.fix == .connect, "No way back after the phone removed this Mac")
        try check(saved() == 1001, "Messages were lost with the pairing")
        try await pair()
        try await wait("the renewed connection") { live && !model.removedByPhone && model.problem == nil }
        model.leaveSetup()
        print("PASS: a Mac removed on the phone can connect again")

        try check(database.conversations.count == 7, "Expected one conversation per sender")
        try check(database.alertBaseline(deviceID: fingerprint) != nil, "Alerts need a completed import")
        try await phone(["region": "US", "changed": true, "hint": true])
        try await wait("regrouping") { live && database.conversations.count == 1 }
        print("PASS: a country change on the phone regroups saved conversations")

        try await phone(["clear": true, "changed": true, "hint": true])
        try await wait("the removal question") { model.pendingRemoval != nil }
        try check(saved() == 1001, "Messages were removed before the user answered")
        try await phone(["add": Array(1...4) + Array(6...1002), "changed": true])
        model.syncNow()
        try await wait("recovery") { live && model.pendingRemoval == nil && saved() == 1001 }
        try await phone(["remove": Array(1...500), "changed": true, "hint": true])
        try await wait("the second question") { model.pendingRemoval != nil }
        model.resolveRemoval(keepOnMac: true)
        try await wait("archiving") { live && saved() == 502 }
        try check(try database.latestMessageCount() == 1001, "Archiving lost messages")
        print("PASS: an emptied phone asks first; archiving keeps every message")

        try await phone(["stop": true])
        try await wait("the lost phone", 20) { if case .recovering = model.connectionState { return true }; return false }
        try check(model.repairCandidate == nil, "An unreachable phone is not a changed phone")
        try check(model.problem == nil, "One failed attempt is not worth a warning")
        // Fail a few times so the next retry is far away.
        try await Task.sleep(nanoseconds: 7_000_000_000)
        try check(model.problem?.fix == .help, "A phone that stays away needs a notice")
        // Meanwhile two texts arrived, one was deleted, and an old one was edited.
        try await phone(["add": [1003, 1004], "remove": [1000], "edit": [600], "changed": true, "forget": true, "start": "phone"])
        let returned = Date()
        model.phonesDiscovered([.init(name: "Fake phone", hostName: "127.0.0.1", port: port,
                                      fingerprint: fingerprint, serviceID: "test")])
        try await wait("reconnection", 2) { live && saved() == 503 }
        try check(database.alertBaseline(deviceID: fingerprint) != nil, "Texts missed while disconnected would not alert")
        print("PASS: reconnected \(String(format: "%.1f", Date().timeIntervalSince(returned)))s after the phone reappeared")
        let caughtUp = try await phone(["forget": true]).requests
        try check(syncs(caughtUp) == 1, "Catching up needs one page, not \(syncs(caughtUp))")
        try await wait("idle") { model.canSync && live }
        try await phone(["delay": 0.2]) // Otherwise it can finish before this test looks.
        model.syncNow()
        try await wait("the requested sync") { model.isSyncInProgress }
        try await wait("the requested sync to finish") { live }
        try check(syncs(try await phone([:]).requests) == 3, "A requested sync must read everything")
        try check(try await database.searchMessages("edited 600", after: nil).hits.count == 1, "A full pass missed an old edit")
        // Interrupted after one or two of its three pages, a pass reads only the rest, once.
        try await wait("idle") { model.canSync && live }
        try await phone(["delay": 0.5])
        model.syncNow()
        try await wait("the first page") { model.syncProgress > 0 }
        try await phone(["stop": true])
        try await wait("the interruption", 20) { if case .recovering = model.connectionState { return true }; return false }
        try await phone(["delay": 0.0, "remove": [1001], "changed": true, "forget": true, "start": "phone"])
        model.phonesDiscovered([])
        model.phonesDiscovered([.init(name: "Fake phone", hostName: "127.0.0.1", port: port, fingerprint: fingerprint, serviceID: "test")])
        try await wait("the rest", 10) { live && saved() == 502 }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let rest = try await phone(["forget": true]).requests.filter { $0.hasPrefix("/api/sync") }
        try check((1...2).contains(rest.count) && !rest.contains { $0.contains("after=0&") || $0.hasSuffix("after=0") }, "An interrupted pass started over: \(rest)")
        print("PASS: an interrupted pass continues without a second one")

        let now = Date()
        func due(_ age: TimeInterval?, _ connected: TimeInterval) -> Bool {
            SyncViewModel.fullPassDue(lastFull: age.map { now.addingTimeInterval(-$0) }, now: now, connectedFor: connected)
        }
        try check(due(nil, 0) && due(90_000, 0) && due(-60, 0) && due(3_700, 3_700), "A full pass was skipped")
        try check(!due(3_700, 60) && !due(60, 3_700), "A full pass ran too soon")
        print("PASS: reconnecting reads only what changed; a requested sync reads everything")

        model.phonesDiscovered([])
        try await phone(["stop": true, "start": "replacement"])
        try await wait("the changed phone", 20) { model.repairCandidate != nil }
        try check(model.pairedDeviceID == fingerprint, "A changed phone must not discard the saved pairing")
        try check(model.problem?.fix == .connect, "A changed phone needs a way to connect again")
        model.pairAgain()
        try check(model.pairingOffer != nil && model.pairedDeviceID == fingerprint, "Offering a new code dropped the saved pairing")
        model.stopPairing()
        try check(model.pairedDeviceID == fingerprint, "Backing out dropped the saved pairing")
        model.leaveSetup()
        print("PASS: a changed phone offers pairing again and keeps the old pairing")

        try await phone(["stop": true])
        model.unpair(expectedDeviceID: fingerprint)
        try await wait("the failed unpair", 30) { model.pendingMaintenance?.phase == .revoke && model.maintenanceError != nil }
        try await wait("the choice", 5) { !model.isRevokingAccess }
        model.forgetPhoneWithoutConfirmation()
        try await wait("forgetting") { model.pairedDeviceID == nil && model.pendingMaintenance == nil }
        try check(try database.latestMessageCount() == 1001, "Forgetting a phone deleted messages")
        try check(model.problem?.fix == .connect && model.problem?.isProblem == false, "Saved messages without a phone need a visible way to connect")
        print("PASS: a lost phone can be forgotten without deleting messages")
    }
}
