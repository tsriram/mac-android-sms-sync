import Foundation
import CryptoKit
import Security

private struct Failure: Error, CustomStringConvertible { let description: String }
private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(description: message) }
}

@main
@MainActor
private struct SecurityTests {
    static func main() async {
        do { try await run() }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }

    static func run() async throws {
        let port = Int(CommandLine.arguments[1])!
        let fingerprint = CommandLine.arguments[2]
        let eventsURL = URL(fileURLWithPath: CommandLine.arguments[3])
        let token = String(repeating: "a", count: 64)
        let code = try PairingCode("SMSYNC1:\(fingerprint.uppercased()):123456\n")
        try check(code.fingerprint == fingerprint && code.pin == "123456", "Pairing code changed identity")
        for invalid in ["123456", "SMSYNC1:1234:123456", "SMSYNC1:\(fingerprint):１２３４５６", "SMSYNC2:\(fingerprint):123456"] {
            try check((try? PairingCode(invalid)) == nil, "Accepted malformed pairing code")
        }
        print("PASS: complete out-of-band identity required")

        let defaultsName = "com.smsync.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        defaults.set(token, forKey: "pairing.deviceToken")
        let memory = MemoryStore()
        let pairing = PairingManager(defaults: defaults, store: memory)
        try pairing.checkPairingStatus()
        try check(!pairing.isPaired && defaults.string(forKey: "pairing.deviceToken") == nil, "Legacy credential trusted")
        memory.fail = true
        do {
            try pairing.completePairing(deviceToken: token, fingerprint: fingerprint, deviceName: "Phone")
            throw Failure(description: "Pairing succeeded despite storage failure")
        } catch SecureConnectionError.keychain {}
        try check(!pairing.isPaired, "Failed save changed pairing state")
        memory.fail = false
        try pairing.completePairing(deviceToken: token, fingerprint: fingerprint, deviceName: "Phone")
        let restored = PairingManager(defaults: defaults, store: memory)
        try restored.checkPairingStatus()
        try check(restored.fingerprint == fingerprint && restored.deviceToken == token, "Lost pinned pairing")
        memory.fail = true
        do { try restored.unpair(); throw Failure(description: "Ignored Keychain delete failure") }
        catch SecureConnectionError.keychain {}
        try check(restored.isPaired, "Claimed unpair success after failed delete")
        memory.fail = false
        try restored.unpair()
        print("PASS: pairing storage failures and legacy migration fail closed")

        // Only create/read/delete this run's test-owned record, never a user's pairing.
        let keychain = KeychainPairingStore(service: defaultsName)
        defer { try? keychain.remove() }
        let credential = PairingCredential(deviceToken: token, fingerprint: fingerprint)
        try keychain.save(credential)
        try check(try keychain.load() == credential, "Keychain round trip failed")
        try keychain.save(PairingCredential(deviceToken: String(repeating: "b", count: 64), fingerprint: fingerprint))
        try check(try keychain.load()?.deviceToken == String(repeating: "b", count: 64), "Keychain update failed")
        try keychain.remove()
        try check(try keychain.load() == nil, "Keychain removal failed")
        print("PASS: real Keychain save, load, update, and removal")

        let client = SMSSyncClient()
        defer { client.cancel() }
        client.configure(host: "127.0.0.1", port: port)
        client.configureSecurity(fingerprint: fingerprint, deviceToken: nil)
        let paired = try await client.initPairing(pin: "123456")
        try check(paired.paired && paired.deviceToken == token, "TLS pairing failed")
        client.configureSecurity(fingerprint: fingerprint, deviceToken: token)
        let info = try await client.fetchDeviceInfo()
        try check(info.deviceName == "TLS fixture", "Pinned TLS request failed")
        print("PASS: real HTTPS handshake with self-signed pinned identity")

        let beforeMismatch = try String(contentsOf: eventsURL, encoding: .utf8)
        client.configureSecurity(fingerprint: String(repeating: "0", count: 64), deviceToken: token)
        do { _ = try await client.fetchDeviceInfo(); throw Failure(description: "Accepted wrong certificate") }
        catch SMSSyncClient.SyncError.identityChanged {}
        try check(try String(contentsOf: eventsURL, encoding: .utf8) == beforeMismatch, "Credentials sent before certificate verification")
        print("PASS: wrong certificate rejected before HTTP credential delivery")

        client.configure(host: "127.0.0.1", port: 1)
        client.configureSecurity(fingerprint: fingerprint, deviceToken: token)
        do { _ = try await client.fetchDeviceInfo(); throw Failure(description: "Closed port answered") }
        catch is URLError {}
        print("PASS: an unreachable phone is not reported as a changed identity")

        client.configure(host: "127.0.0.1", port: port)
        client.configureSecurity(fingerprint: fingerprint, deviceToken: token)
        do { _ = try await client.fetchAllSMS(); throw Failure(description: "Followed redirect") }
        catch SMSSyncClient.SyncError.httpStatus(let status) { try check(status == 302, "Unexpected redirect result") }
        try check(!(try String(contentsOf: eventsURL, encoding: .utf8)).contains("/leak"), "Redirect leaked credentials")
        print("PASS: authenticated HTTP redirects rejected")

        var request = URLRequest(url: URL(string: "wss://127.0.0.1:\(port)/ws")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let wsSession = PinnedSessionDelegate.session(fingerprint: fingerprint)
        defer { wsSession.invalidateAndCancel() }
        let socket = wsSession.webSocketTask(with: request)
        socket.resume()
        let message = try await socket.receive()
        guard case .string(let text) = message else { throw Failure(description: "No WSS message") }
        try check(text == "secure event", "Wrong WSS payload")
        socket.cancel(with: .normalClosure, reason: nil)
        let beforeBadWS = try String(contentsOf: eventsURL, encoding: .utf8)
        let badSession = PinnedSessionDelegate.session(fingerprint: String(repeating: "0", count: 64))
        defer { badSession.invalidateAndCancel() }
        let badSocket = badSession.webSocketTask(with: request)
        badSocket.resume()
        do { _ = try await badSocket.receive(); throw Failure(description: "WSS accepted wrong certificate") }
        catch is URLError {}
        try check(try String(contentsOf: eventsURL, encoding: .utf8) == beforeBadWS, "WSS credentials sent to wrong identity")
        print("PASS: real WSS transport pins the same identity and rejects impostors")
        try await client.revokePairing()
        print("PASS: revocation uses authenticated pinned HTTPS")
    }
}

private final class MemoryStore: PairingCredentialStoring {
    var value: PairingCredential?
    var fail = false
    func load() throws -> PairingCredential? { value }
    func save(_ credential: PairingCredential) throws {
        if fail { throw SecureConnectionError.keychain(errSecInteractionNotAllowed) }
        value = credential
    }
    func remove() throws {
        if fail { throw SecureConnectionError.keychain(errSecInteractionNotAllowed) }
        value = nil
    }
}
