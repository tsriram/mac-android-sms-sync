import Foundation
import Darwin

/// Development-only persistence, isolated from the release app's Keychain record.
final class FilePairingStore: PairingCredentialStoring {
    let url: URL
    private let files = FileManager.default

    init(url: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/SMSync/DevelopmentPairing/credentials.json")) {
        self.url = url
    }

    func load() throws -> PairingCredential? {
        guard try prepareDirectory(create: false), try validateFile() else { return nil }
        let data = try Data(contentsOf: url)
        guard let credential = try? JSONDecoder().decode(PairingCredential.self, from: data), credential.isValid else {
            throw SecureConnectionError.invalidCredential
        }
        return credential
    }

    func save(_ credential: PairingCredential) throws {
        guard credential.isValid else { throw SecureConnectionError.invalidCredential }
        let data = try JSONEncoder().encode(credential)
        _ = try prepareDirectory(create: true)
        _ = try validateFile()
        let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".tmp")
        guard files.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw storageError
        }
        defer { try? files.removeItem(at: temporary) }
        // Rename within the private directory atomically replaces the previous credential.
        guard rename(temporary.path, url.path) == 0 else { throw storageError }
    }

    func remove() throws {
        guard try prepareDirectory(create: false), try validateFile() else { return }
        try files.removeItem(at: url)
    }

    private func prepareDirectory(create: Bool) throws -> Bool {
        let directory = url.deletingLastPathComponent()
        if create {
            try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
        }
        guard let attributes = try attributesIfPresent(directory) else { return false }
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { throw storageError }
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        return true
    }

    private func validateFile() throws -> Bool {
        guard let attributes = try attributesIfPresent(url) else { return false }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { throw storageError }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }

    private func attributesIfPresent(_ url: URL) throws -> [FileAttributeKey: Any]? {
        do { return try files.attributesOfItem(atPath: url.path) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return nil }
    }

    private var storageError: NSError {
        NSError(domain: "SMSync.PairingFile", code: 1, userInfo: [NSLocalizedDescriptionKey:
            "Could not access the development pairing file. Check access to SMSync’s Application Support folder and try again."])
    }
}
