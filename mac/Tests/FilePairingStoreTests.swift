import Foundation

@main
private struct FilePairingStoreTests {
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("smsync-pairing-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let url = root.appendingPathComponent("private/credentials.json")
        let credential = PairingCredential(deviceToken: String(repeating: "a", count: 64),
                                           fingerprint: String(repeating: "b", count: 64))
        let store = FilePairingStore(url: url)
        try require(store.load() == nil, "Missing file must mean unpaired")
        try store.remove()
        require(!files.fileExists(atPath: root.path), "Read/remove must not create storage")
        try store.save(credential)
        try require(FilePairingStore(url: url).load() == credential, "New instances must restore the saved pairing")
        let directoryMode = try files.attributesOfItem(atPath: url.deletingLastPathComponent().path)[.posixPermissions] as? NSNumber
        let fileMode = try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        require(directoryMode?.intValue == 0o700 && fileMode?.intValue == 0o600, "Pairing must have owner-only permissions")
        do {
            try store.save(PairingCredential(deviceToken: "invalid", fingerprint: credential.fingerprint))
            fatalError("Invalid credentials were accepted")
        } catch SecureConnectionError.invalidCredential {}
        try require(store.load() == credential, "Failed validation must preserve the old pairing")
        let replacement = PairingCredential(deviceToken: String(repeating: "c", count: 64), fingerprint: credential.fingerprint)
        try store.save(replacement)
        try require(FilePairingStore(url: url).load() == replacement, "Replacement must persist")
        try require(files.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) == ["credentials.json"],
                    "Atomic saves must not leave credential copies")
        try Data("broken".utf8).write(to: url)
        do { _ = try store.load(); fatalError("Corrupt data was accepted") }
        catch SecureConnectionError.invalidCredential {}
        try store.remove()
        try require(store.load() == nil, "Unpair must delete saved credentials")
        try store.remove()
        let target = root.appendingPathComponent("unrelated.txt")
        try Data("untouched".utf8).write(to: target)
        try files.createSymbolicLink(at: url, withDestinationURL: target)
        do { _ = try store.load(); fatalError("Followed a credential symlink") }
        catch let error as NSError { require(error.domain == "SMSync.PairingFile", "Unexpected symlink failure") }
        do { try store.save(credential); fatalError("Saved through a credential symlink") }
        catch let error as NSError { require(error.domain == "SMSync.PairingFile", "Unexpected symlink failure") }
        try require(String(contentsOf: target, encoding: .utf8) == "untouched", "Modified an unrelated file")
        #if DEBUG
        require(PairingStoreFactory.make(environment: [:]) is FilePairingStore, "Debug must skip Keychain")
        #else
        require(PairingStoreFactory.make(environment: [:]) is KeychainPairingStore, "Release must retain Keychain")
        #endif
        require(PairingStoreFactory.make(environment: ["SMSYNC_USE_KEYCHAIN": "1"]) is KeychainPairingStore,
                "Explicit opt-in must select Keychain")
        print("PASS: persistence, replacement, permissions, validation, deletion, symlink rejection, and store selection")
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }
}
