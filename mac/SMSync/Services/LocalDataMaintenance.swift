import Foundation

struct LocalDataRequest: Codable {
    enum Phase: String, Codable { case revoke, clear, forget }
    let deviceID: String?
    let unpair: Bool
    let deleteLocal: Bool
    let host: String?
    let port: Int?
    var phase: Phase

    var isValid: Bool {
        if let deviceID, deviceID.count != 64 || !deviceID.allSatisfy({ $0.isHexDigit }) { return false }
        if unpair {
            // The address may be unknown; the user can enter one or forget the phone locally.
            return deviceID != nil && host?.isEmpty != true && (1...65535).contains(port ?? 8484)
                && (deleteLocal || phase != .clear)
        }
        return deleteLocal && phase == .clear
    }
}

/// A small durable intent record makes revocation and two-store deletion retryable.
/// It contains routing/identity metadata, never credentials or message contents.
actor LocalDataMaintenance {
    private func directory() throws -> URL {
        guard let url = SMSDatabase.storeURL?.deletingLastPathComponent() else {
            throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func load() throws -> LocalDataRequest? {
        let url = try directory().appendingPathComponent("pending-local-data.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 8192 else { throw CocoaError(.fileReadCorruptFile) }
        let request = try JSONDecoder().decode(LocalDataRequest.self, from: Data(contentsOf: url))
        guard request.isValid else { throw CocoaError(.fileReadCorruptFile) }
        return request
    }

    func save(_ request: LocalDataRequest) throws {
        guard request.isValid else { throw CocoaError(.fileWriteUnknown) }
        try JSONEncoder().encode(request).write(to: directory().appendingPathComponent("pending-local-data.json"), options: .atomic)
    }

    func finish() throws {
        do { try FileManager.default.removeItem(at: directory().appendingPathComponent("pending-local-data.json")) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }

    /// Only after the database has opened: migration is no longer using these directories.
    /// Per-phone deletion retains mixed-phone recovery copies; all-data deletion removes them.
    func clearMigrationCopies() throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory(), includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        for file in files {
            let name = file.lastPathComponent
            guard let prefix = ["migration-", "backup-"].first(where: name.hasPrefix),
                  UUID(uuidString: String(name.dropFirst(prefix.count))) != nil else { continue }
            let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values.isSymbolicLink != true, values.isDirectory == true else { continue }
            try FileManager.default.removeItem(at: file)
        }
    }
}
