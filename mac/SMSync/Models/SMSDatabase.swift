import Foundation
import CommonCrypto
import CoreData

class SMSDatabase: ObservableObject {
    static let shared = SMSDatabase()

    private let container: NSPersistentContainer
    private let syncContext: NSManagedObjectContext

    @Published var conversations: [Conversation] = []

    init() {
        let container = NSPersistentContainer(
            name: "SMSync",
            managedObjectModel: Self.makeModel()
        )

        if let storeURL = SMSDatabase.storeURL {
            do { try Self.migrateLegacyStore(at: storeURL, to: container.managedObjectModel) }
            catch { fatalError("Could not migrate SMS history; original store retained: \(error)") }
            let description = NSPersistentStoreDescription(url: storeURL)
            container.persistentStoreDescriptions = [description]
        }

        container.loadPersistentStores { _, error in
            if let error = error {
                fatalError("Failed to load Core Data stack: \(error)")
            }
        }
        self.container = container
        self.syncContext = container.newBackgroundContext()
        container.viewContext.automaticallyMergesChangesFromParent = true
    }

    // Retain the exact original programmatic model: Core Data cannot discover it in a .mom bundle.
    private static func migrateLegacyStore(at url: URL, to destination: NSManagedObjectModel) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(ofType: NSSQLiteStoreType, at: url)
        if destination.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) { return }
        let source = makeModel(legacy: true)
        guard source.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) else {
            throw NSError(domain: "SMSync.Migration", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Unrecognized history format"])
        }
        let temporary = url.deletingLastPathComponent().appendingPathComponent("migration-" + UUID().uuidString + ".sqlite")
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: destination)
        defer { try? coordinator.destroyPersistentStore(at: temporary, ofType: NSSQLiteStoreType, options: nil) }
        let mapping = try NSMappingModel.inferredMappingModel(forSourceModel: source, destinationModel: destination)
        let manager = NSMigrationManager(sourceModel: source, destinationModel: destination)
        try manager.migrateStore(from: url, sourceType: NSSQLiteStoreType, options: nil, with: mapping,
            toDestinationURL: temporary, destinationType: NSSQLiteStoreType, destinationOptions: nil)
        try coordinator.replacePersistentStore(at: url, destinationOptions: nil,
            withPersistentStoreFrom: temporary, sourceOptions: nil, ofType: NSSQLiteStoreType)
        // Legacy rows keep a nil deviceID and remain separate from verified phone histories.
    }

    static var storeURL: URL? {
        let baseURL = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first
            .map { $0.appendingPathComponent("SMSync", isDirectory: true) }
        guard let baseURL else { return nil }
        try? FileManager.default.createDirectory(
            at: baseURL,
            withIntermediateDirectories: true
        )
        return baseURL.appendingPathComponent("SMSync.sqlite")
    }

    private static func makeModel(legacy: Bool = false) -> NSManagedObjectModel {
        let messageEntity = NSEntityDescription()
        messageEntity.name = "SMSMessageEntity"
        messageEntity.managedObjectClassName = "SMSMessageEntity"
        messageEntity.properties = [
            NSAttributeDescription(name: "id", type: .integer64AttributeType, optional: false),
            NSAttributeDescription(name: "address", type: .stringAttributeType, optional: false),
            NSAttributeDescription(name: "body", type: .stringAttributeType, optional: false),
            NSAttributeDescription(name: "date", type: .dateAttributeType, optional: false),
            NSAttributeDescription(name: "type", type: .integer16AttributeType, optional: false),
            NSAttributeDescription(name: "read", type: .booleanAttributeType, optional: false),
            NSAttributeDescription(name: "contactName", type: .stringAttributeType, optional: true),
            NSAttributeDescription(name: "threadHash", type: .stringAttributeType, optional: true)
        ]

        let syncStateEntity = NSEntityDescription()
        syncStateEntity.name = "SyncStateEntity"
        syncStateEntity.managedObjectClassName = "SyncStateEntity"
        syncStateEntity.properties = [
            NSAttributeDescription(name: "deviceID", type: .stringAttributeType, optional: true),
            NSAttributeDescription(name: "lastSyncTimestamp", type: .dateAttributeType, optional: true),
            NSAttributeDescription(name: "pairedAt", type: .dateAttributeType, optional: true),
            NSAttributeDescription(name: "totalSynced", type: .integer64AttributeType, optional: false)
        ]

        if !legacy {
            messageEntity.properties.append(NSAttributeDescription(name: "deviceID", type: .stringAttributeType, optional: true))
            syncStateEntity.properties.append(NSAttributeDescription(name: "checkpoint", type: .binaryDataAttributeType, optional: true))
        }
        let model = NSManagedObjectModel()
        model.entities = [messageEntity, syncStateEntity]
        return model
    }

    var viewContext: NSManagedObjectContext {
        container.viewContext
    }

    /// Invalidation and the final save share a lock. A canceled session can never
    /// commit a queued page after clear/disconnect, even across executor hops.
    final class SyncSession: @unchecked Sendable {
        private let lock = NSLock()
        private var active = true
        func invalidate() {
            lock.lock(); defer { lock.unlock() }
            active = false
        }
        func withActive<T>(_ operation: () throws -> T) throws -> T {
            lock.lock(); defer { lock.unlock() }
            guard active else { throw CancellationError() }
            return try operation()
        }
    }

    struct Checkpoint: Codable {
        let after: Int64
        let upper: Int64
    }

    func checkpoint(for deviceID: String) async throws -> Checkpoint? {
        let context = syncContext
        return try await context.perform {
            let request = SyncStateEntity.fetchRequest()
            request.predicate = NSPredicate(format: "deviceID == %@", deviceID)
            request.fetchLimit = 1
            guard let data = try context.fetch(request).first?.checkpoint else { return nil }
            let value = try JSONDecoder().decode(Checkpoint.self, from: data)
            guard value.after >= 0, value.upper >= value.after else { throw SMSSyncClient.SyncError.invalidResponse }
            return value
        }
    }

    /// The range, upserts, deletions, and cursor are committed together, or all rolled back.
    func applySyncPage(_ page: SMSSyncClient.SyncPage, deviceID: String, session: SyncSession) async throws {
        let context = syncContext
        try await context.perform {
            do {
                try session.withActive {}
                let stateRequest = SyncStateEntity.fetchRequest()
                stateRequest.predicate = NSPredicate(format: "deviceID == %@", deviceID)
                let state = try context.fetch(stateRequest).first ?? SyncStateEntity(context: context)
                let checkpoint = try state.checkpoint.map { try JSONDecoder().decode(Checkpoint.self, from: $0) }
                try page.validate(after: checkpoint?.after ?? 0, upper: checkpoint?.upper)
                state.deviceID = deviceID
                if state.isInserted { state.totalSynced = 0 }

                let request = SMSMessageEntity.fetchRequest()
                request.predicate = NSPredicate(format: "deviceID == %@ AND id > %lld AND id <= %lld",
                    deviceID, page.after, page.next)
                let existing = try context.fetch(request)
                var byID: [Int64: SMSMessageEntity] = [:]
                for row in existing {
                    if byID[row.id] == nil { byID[row.id] = row } else { context.delete(row) }
                }
                let incoming = Set(page.messages.map(\.id))
                for row in byID.values where !incoming.contains(row.id) { context.delete(row) }
                for message in page.messages {
                    let row = byID[message.id] ?? SMSMessageEntity(context: context)
                    row.deviceID = deviceID
                    row.id = message.id
                    row.address = message.address
                    row.body = message.body
                    row.date = Date(timeIntervalSince1970: Double(message.date) / 1000.0)
                    row.type = Int16(message.type)
                    row.read = message.read
                    row.threadHash = deviceID + ":" + self.computeThreadHash(addresses: [message.address])
                }
                if page.hasMore {
                    state.checkpoint = try JSONEncoder().encode(Checkpoint(after: page.next, upper: page.upper))
                } else {
                    // A reset/emptied provider can have a lower maximum ID than our previous pass.
                    // Only this writer imports messages; live events never insert beyond the bound.
                    let tail = SMSMessageEntity.fetchRequest()
                    tail.predicate = NSPredicate(format: "deviceID == %@ AND id > %lld", deviceID, page.upper)
                    for row in try context.fetch(tail) { context.delete(row) }
                    state.checkpoint = nil
                    state.lastSyncTimestamp = Date()
                }
                try session.withActive { try context.save() }
                context.reset()
            } catch {
                context.rollback()
                throw error
            }
        }
        await MainActor.run {
            viewContext.refreshAllObjects()
            refreshConversations()
        }
    }

    func latestMessageDate() -> Int64 {
        let fetchRequest: NSFetchRequest<SMSMessageEntity> = SMSMessageEntity.fetchRequest()
        fetchRequest.fetchLimit = 1
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        guard let latest = try? viewContext.fetch(fetchRequest).first,
              let date = latest.date else { return 0 }
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    func latestMessageCount(deviceID: String? = nil) -> Int {
        let fetchRequest: NSFetchRequest<SMSMessageEntity> = SMSMessageEntity.fetchRequest()
        if let deviceID { fetchRequest.predicate = NSPredicate(format: "deviceID == %@", deviceID) }
        return (try? viewContext.count(for: fetchRequest)) ?? 0
    }

    func fetchConversations() -> [Conversation] {
        let fetchRequest: NSFetchRequest<SMSMessageEntity> = SMSMessageEntity.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]

        guard let entities = try? viewContext.fetch(fetchRequest) else { return [] }

        var threadMap: [String: [SMSMessageEntity]] = [:]
        for entity in entities {
            let hash = entity.threadHash ?? "unknown"
            if threadMap[hash] == nil {
                threadMap[hash] = []
            }
            threadMap[hash]?.append(entity)
        }

        return threadMap.map { hash, messages in
            Conversation(
                id: hash,
                contactName: messages.first?.address ?? "Unknown",
                messages: messages.map { entity in
                    SMSMessage(
                        id: entity.id,
                        address: entity.address ?? "",
                        body: entity.body ?? "",
                        date: Int64(((entity.date?.timeIntervalSince1970 ?? 0) * 1000).rounded()),
                        type: Int(entity.type),
                        read: entity.read
                    )
                }
            )
        }.sorted { $0.lastMessageDate > $1.lastMessageDate }
    }

    func refreshConversations() {
        conversations = fetchConversations()
    }

    func clearCache() {
        let context = syncContext
        context.performAndWait {
            for entityName in ["SMSMessageEntity", "SyncStateEntity"] {
                let fetchRequest = NSFetchRequest<NSFetchRequestResult>(entityName: entityName)
                let deleteRequest = NSBatchDeleteRequest(fetchRequest: fetchRequest)
                deleteRequest.resultType = .resultTypeObjectIDs
                do {
                    let result = try context.execute(deleteRequest) as? NSBatchDeleteResult
                    if let objectIDs = result?.result as? [NSManagedObjectID] {
                        NSManagedObjectContext.mergeChanges(
                            fromRemoteContextSave: [NSDeletedObjectsKey: objectIDs],
                            into: [container.viewContext]
                        )
                    }
                } catch {
                    print("Failed to clear entity \(entityName): \(error)")
                }
            }
            try? context.save()
            context.reset()
        }
        DispatchQueue.main.async {
            self.conversations = []
        }
    }

    private func computeThreadHash(addresses: [String]) -> String {
        let sorted = addresses.sorted()
        let combined = sorted.joined(separator: ":")
        return combined.sha256()
    }
}

private extension NSAttributeDescription {
    convenience init(name: String, type: NSAttributeType, optional: Bool) {
        self.init()
        self.name = name
        self.attributeType = type
        self.isOptional = optional
    }
}

extension String {
    func sha256() -> String {
        let data = self.data(using: .utf8)!
        let hash = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> [UInt8] in
            var hash = [UInt8](repeating: 0, count: 32)
            CC_SHA256(bytes.baseAddress, CC_LONG(data.count), &hash)
            return hash
        }
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}