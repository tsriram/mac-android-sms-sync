import Combine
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
            try await run()
            UserDefaults.standard.removePersistentDomain(forName: "smsync-coordinator-tests")
            print("All sync coordinator tests passed.")
            exit(0)
        } catch {
            fputs("FAIL: \(error)\nstate: \(model.connectionState)\n", stderr)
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
    }

    @discardableResult
    static func phone(_ command: [String: Any]) async throws -> (requests: [String], live: Int) {
        var request = URLRequest(url: control)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: command)
        let (data, _) = try await URLSession.shared.data(for: request)
        let reply = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return (reply["requests"] as! [String], reply["live"] as! Int)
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

    static func run() async throws {
        try await wait("storage") { database.isReady && !model.maintenanceBlocked }
        try await phone(["add": Array(1...1000)])
        model.connectManually(to: "127.0.0.1:\(port)")
        try await wait("pairing") { model.showPairingSheet }
        model.completePairing(code: "SMSYNC1:\(fingerprint):123456")
        try await wait("first import") { live && saved() == 1000 }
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

        try await phone(["remove": [5], "changed": true, "hint": true])
        try await wait("a deletion", 5) { saved() == 1000 }
        try await Task.sleep(nanoseconds: 700_000_000) // The row goes with page one of five.
        let pages = syncs(try await phone(["forget": true]).requests)
        try check(pages == 5, "A deletion needs exactly one full pass, not \(pages) pages")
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
        // Fail a few times so the next retry is far away.
        try await Task.sleep(nanoseconds: 7_000_000_000)
        try await phone(["start": "phone"])
        let returned = Date()
        model.phonesDiscovered([.init(name: "Fake phone", hostName: "127.0.0.1", port: port,
                                      fingerprint: fingerprint, serviceID: "test")])
        try await wait("reconnection", 2) { live }
        try check(database.alertBaseline(deviceID: fingerprint) != nil, "Texts missed while disconnected would not alert")
        print("PASS: reconnected \(String(format: "%.1f", Date().timeIntervalSince(returned)))s after the phone reappeared")

        model.phonesDiscovered([])
        try await phone(["stop": true, "start": "replacement"])
        try await wait("the changed phone", 20) { model.repairCandidate != nil }
        try check(model.pairedDeviceID == fingerprint, "A changed phone must not discard the saved pairing")
        print("PASS: a changed phone offers pairing again and keeps the old pairing")

        try await phone(["stop": true])
        model.unpair(expectedDeviceID: fingerprint)
        try await wait("the failed unpair", 30) { model.pendingMaintenance?.phase == .revoke && model.maintenanceError != nil }
        try await wait("the choice", 5) { !model.isRevokingAccess }
        model.forgetPhoneWithoutConfirmation()
        try await wait("forgetting") { model.pairedDeviceID == nil && model.pendingMaintenance == nil }
        try check(try database.latestMessageCount() == 1001, "Forgetting a phone deleted messages")
        print("PASS: a lost phone can be forgotten without deleting messages")
    }
}
