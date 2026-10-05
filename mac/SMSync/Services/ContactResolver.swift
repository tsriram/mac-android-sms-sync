import Foundation

@MainActor
class ContactResolver: ObservableObject {
    static let shared = ContactResolver()

    @Published private(set) var phoneContactCache: [String: String] = [:]
    @Published private(set) var phoneContactCount = 0

    @Published private(set) var storageWarning: String?
    private let disk = ContactCacheDisk()
    private var revision = 0
    private var loadTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var pendingSave: [String: String]?

    init() {
        loadTask = Task { [weak self, disk] in
            let result = await disk.load()
            guard let self else { return }
            defer { self.loadTask = nil }
            guard self.revision == 0 else { return }
            self.phoneContactCache = result.cache
            self.phoneContactCount = result.cache.count
            self.storageWarning = result.failed ? "Saved contact names could not be opened. Sync can fetch them again." : nil
        }
    }

    func setPhoneContacts(_ contacts: [SMSSyncClient.ContactJSON]) {
        if contacts.isEmpty { return }
        var cache: [String: String] = [:]
        for contact in contacts {
            let normalized = normalizePhoneNumber(contact.number)
            if !normalized.isEmpty && !contact.name.isEmpty {
                cache[normalized] = contact.name
            }
        }
        revision += 1
        phoneContactCache = cache
        phoneContactCount = cache.count
        enqueueSave(cache)
    }

    func lookupName(for phoneNumber: String) -> String? {
        let normalized = normalizePhoneNumber(phoneNumber)
        return phoneContactCache[normalized]
    }

    func displayName(for phoneNumber: String?) -> String {
        guard let phoneNumber else { return "Unknown" }
        return lookupName(for: phoneNumber) ?? friendlyPhoneNumber(phoneNumber)
    }

    func friendlyPhoneNumber(_ number: String) -> String {
        let digits = number.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        guard !digits.isEmpty else { return number }

        if digits.count == 10 {
            return String(format: "(%@) %@-%@",
                          String(digits.prefix(3)),
                          String(digits.dropFirst(3).prefix(3)),
                          String(digits.dropFirst(6)))
        }
        if digits.count == 12 && digits.hasPrefix("91") {
            return "+91 " + String(format: "%@ %@ %@",
                                   String(digits.dropFirst(2).prefix(3)),
                                   String(digits.dropFirst(5).prefix(3)),
                                   String(digits.dropFirst(8).prefix(4)))
        }
        return number
    }

    private func normalizePhoneNumber(_ number: String) -> String {
        let digits = number.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        if digits.count >= 10 {
            return String(digits.suffix(10))
        }
        return digits
    }

    private func enqueueSave(_ cache: [String: String]) {
        pendingSave = cache
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            guard let self else { return }
            while let snapshot = self.pendingSave {
                self.pendingSave = nil
                let saved = await self.disk.save(snapshot)
                self.storageWarning = saved ? nil : "Contact names are available now but could not be saved for the next launch."
            }
            self.saveTask = nil
        }
    }
}

/// Synchronous file operations are isolated from the UI executor and serialized here.
private actor ContactCacheDisk {
    private func cacheURL() throws -> URL {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let dir = base.appendingPathComponent("SMSync", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("contact-cache.json")
    }

    func save(_ cache: [String: String]) -> Bool {
        do {
            let data = try JSONEncoder().encode(cache)
            try data.write(to: cacheURL(), options: .atomic)
            return true
        } catch { return false }
    }

    func load() -> (cache: [String: String], failed: Bool) {
        do {
            let url = try cacheURL()
            guard FileManager.default.fileExists(atPath: url.path) else { return ([:], false) }
            return (try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url)), false)
        } catch { return ([:], true) }
    }
}
