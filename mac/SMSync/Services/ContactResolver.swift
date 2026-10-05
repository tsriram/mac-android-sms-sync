import Foundation

@MainActor
class ContactResolver: ObservableObject {
    static let shared = ContactResolver()

    @Published private var caches: [String: [String: String]] = [:]
    @Published private(set) var storageWarning: String?
    private let disk = ContactCacheDisk()
    private var revision = 0
    private var loadTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var pendingSave: [String: [String: String]]?
    private var refreshedAt: [String: TimeInterval] = [:]
    private var isClearing = false

    init() {
        loadTask = Task { [weak self, disk] in
            let result = await disk.load()
            guard let self else { return }
            defer { self.loadTask = nil }
            guard self.revision == 0 else { return }
            self.caches = result.cache
            self.storageWarning = result.failed ? "Saved contact names could not be opened or old contact data could not be removed. Sync can fetch names again; Clear Local Data can retry removal." : nil
        }
    }

    func waitUntilLoaded() async { await loadTask?.value }

    func contactCount(deviceID: String?) -> Int {
        guard let deviceID else { return 0 }
        return caches[deviceID]?.count ?? 0
    }

    func needsRefresh(deviceID: String) -> Bool {
        guard let last = refreshedAt[deviceID] else { return true }
        return ProcessInfo.processInfo.systemUptime - last >= 300
    }

    func requestRefresh(deviceID: String?) {
        if let deviceID { refreshedAt.removeValue(forKey: deviceID) }
    }

    /// Called only after startup loading and a connection-generation check.
    func setPhoneContacts(_ contacts: [SMSSyncClient.ContactJSON], deviceID: String) {
        guard !isClearing else { return }
        var cache: [String: String] = [:]
        var ambiguous = Set<String>()
        for contact in contacts {
            guard let key = phoneKey(contact.number), !contact.name.isEmpty else { continue }
            if let previous = cache[key], previous != contact.name { ambiguous.insert(key) }
            cache[key] = contact.name
        }
        for key in ambiguous { cache.removeValue(forKey: key) }
        revision += 1
        // An empty successful response is authoritative, including deletions.
        caches[deviceID] = cache
        refreshedAt[deviceID] = ProcessInfo.processInfo.systemUptime
        enqueueSave()
    }

    func displayName(for phoneNumber: String?, deviceID: String?) -> String {
        guard let phoneNumber else { return "Unknown" }
        if let deviceID, let key = phoneKey(phoneNumber), let name = caches[deviceID]?[key] {
            return name
        }
        return friendlyPhoneNumber(phoneNumber)
    }

    func friendlyPhoneNumber(_ number: String) -> String { number }

    /// Match complete numbers only. Preserve '+' and reject sender IDs/extensions;
    /// region-based aliases require explicit country metadata in a later protocol change.
    private func phoneKey(_ number: String) -> String? {
        let value = number.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "+0123456789 ()-.")
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let digits = value.filter { $0 >= "0" && $0 <= "9" }
        guard !digits.isEmpty else { return nil }
        let plusCount = value.filter { $0 == "+" }.count
        guard plusCount == 0 || (plusCount == 1 && value.hasPrefix("+")) else { return nil }
        return (plusCount == 1 ? "+" : "") + digits
    }

    /// Finish every admitted write before deleting, so queued saves cannot restore data.
    func clearCache() async throws {
        isClearing = true
        defer { isClearing = false }
        revision += 1
        pendingSave = nil
        await loadTask?.value
        await saveTask?.value
        do {
            try await disk.clear()
            caches = [:]
            refreshedAt = [:]
            storageWarning = nil
        } catch {
            storageWarning = "Contact data could not be removed. Choose Clear Local Data to retry."
            throw ContactStorageError.cannotClear
        }
    }

    private func enqueueSave() {
        pendingSave = caches
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            guard let self else { return }
            while let snapshot = self.pendingSave {
                self.pendingSave = nil
                let savedRevision = self.revision
                let saved = await self.disk.save(snapshot)
                if savedRevision == self.revision {
                    self.storageWarning = saved ? nil : "Contact names are available now but could not be saved for the next launch."
                }
            }
            self.saveTask = nil
        }
    }
}

private enum ContactStorageError: LocalizedError {
    case cannotClear
    var errorDescription: String? { "Contact data could not be removed. Local data clearing is incomplete; choose Clear Local Data to retry." }
}

/// File I/O is serialized off the UI executor. Unscoped legacy names are never imported.
private actor ContactCacheDisk {
    private func directory() throws -> URL {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let dir = base.appendingPathComponent("SMSync", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func removeIfPresent(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }

    func save(_ cache: [String: [String: String]]) -> Bool {
        do {
            let dir = try directory()
            try removeIfPresent(dir.appendingPathComponent("contact-cache.json"))
            try JSONEncoder().encode(cache).write(to: dir.appendingPathComponent("contacts-by-device.json"), options: .atomic)
            return true
        } catch { return false }
    }

    func load() -> (cache: [String: [String: String]], failed: Bool) {
        do {
            let dir = try directory()
            try removeIfPresent(dir.appendingPathComponent("contact-cache.json"))
            let url = dir.appendingPathComponent("contacts-by-device.json")
            guard FileManager.default.fileExists(atPath: url.path) else { return ([:], false) }
            return (try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: url)), false)
        } catch { return ([:], true) }
    }

    func clear() throws {
        let dir = try directory()
        try removeIfPresent(dir.appendingPathComponent("contact-cache.json"))
        try removeIfPresent(dir.appendingPathComponent("contacts-by-device.json"))
    }
}
