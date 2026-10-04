import Foundation
import CommonCrypto
import CoreData

@MainActor
class SMSDatabase: ObservableObject {
    static let shared = SMSDatabase()

    private var container: NSPersistentContainer?
    private var syncContext: NSManagedObjectContext?
    @Published private(set) var isOpening = false
    @Published private(set) var isReady = false
    @Published private(set) var storageError: String?
    @Published var conversations: [Conversation] = []

    struct StorageFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    init() { Task { await retryOpen() } }

    func retryOpen() async {
        guard !isOpening else { return }
        isOpening = true
        isReady = false
        defer { isOpening = false }
        do {
            if container == nil {
                let loaded = try await Task.detached(priority: .userInitiated) { try Self.openStore() }.value
                container = loaded
                syncContext = loaded.newBackgroundContext()
                // Conflicts must fail the whole transaction, including its checkpoint.
                syncContext?.mergePolicy = NSErrorMergePolicy
                loaded.viewContext.automaticallyMergesChangesFromParent = true
            }
            container?.viewContext.reset()
            conversations = try fetchConversations()
            storageError = nil
            isReady = true
        } catch {
            reportFailure(error, operation: "open")
        }
    }

    private func writer() throws -> NSManagedObjectContext {
        guard isReady, let context = syncContext else {
            throw StorageFailure(message: storageError ?? "Local history is still opening. Please wait.")
        }
        return context
    }

    private func reportFailure(_ error: Error, operation: String) {
        isReady = false
        storageError = (error as? StorageFailure)?.message ??
            "Could not \(operation) local history. Check disk space and access to the data folder, then retry."
    }

    nonisolated static var storeURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SMSync", isDirectory: true).appendingPathComponent("SMSync.sqlite")
    }

    private nonisolated static func openStore() throws -> NSPersistentContainer {
        guard let url = storeURL else { throw StorageFailure(message: "The local data folder is unavailable.") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let model = makeModel(version: 3)
        try migrateStore(at: url, to: model)
        return try loadStore(at: url, model: model)
    }

    private nonisolated static func loadStore(at url: URL, model: NSManagedObjectModel) throws -> NSPersistentContainer {
        let container = NSPersistentContainer(name: "SMSync", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: url)
        description.shouldAddStoreAsynchronously = false
        description.shouldMigrateStoreAutomatically = false
        description.shouldInferMappingModelAutomatically = false
        container.persistentStoreDescriptions = [description]
        var failure: Error?
        container.loadPersistentStores { _, error in failure = error }
        if let failure { throw failure }
        return container
    }

    private nonisolated static func detach(_ container: NSPersistentContainer) throws {
        for store in container.persistentStoreCoordinator.persistentStores {
            try container.persistentStoreCoordinator.remove(store)
        }
    }

    // Keep exact v1/v2 programmatic models; they cannot be discovered in a .mom bundle.
    private nonisolated static func migrateStore(at url: URL, to destination: NSManagedObjectModel) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(ofType: NSSQLiteStoreType, at: url)
        if destination.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) { return }
        guard let source = [makeModel(version: 1), makeModel(version: 2)].first(where: {
            $0.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
        }) else { throw StorageFailure(message: "This history uses an unsupported format. Use a compatible SMSync version. Your history has not been reset.") }

        let work = url.deletingLastPathComponent().appendingPathComponent("migration-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        // This directory contains only this attempt's temporary stores, never the live history.
        defer { try? FileManager.default.removeItem(at: work) }
        let stageURL = work.appendingPathComponent("stage.sqlite")
        let finalURL = work.appendingPathComponent("ready.sqlite")
        let stageModel = makeModel(version: 2)
        if stageModel.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) {
            try NSPersistentStoreCoordinator(managedObjectModel: stageModel).replacePersistentStore(
                at: stageURL, destinationOptions: nil, withPersistentStoreFrom: url,
                sourceOptions: nil, ofType: NSSQLiteStoreType)
        } else {
            try migrate(from: url, source: source, to: stageURL, destination: stageModel)
        }
        let stage = try loadStore(at: stageURL, model: stageModel)
        let context = stage.newBackgroundContext()
        var count = 0
        do {
            try context.performAndWait {
                let request = SMSMessageEntity.fetchRequest()
                let rows = try context.fetch(request).sorted { $0.objectID.uriRepresentation().absoluteString < $1.objectID.uriRepresentation().absoluteString }
                count = rows.count
                var seen = Set<String>()
                var archivedIDs = Set<String>()
                for row in rows {
                    let identity = row.deviceID
                    let key = (identity ?? "") + ":" + String(row.id)
                    if identity == nil || identity?.isEmpty == true || !seen.insert(key).inserted {
                        // No original phone identity, or conflicting copies: preserve as an archive.
                        row.deviceID = "archive:" + UUID().uuidString
                        let thread = (row.address ?? "").sha256()
                        let duplicateInThread = !archivedIDs.insert(thread + ":" + String(row.id)).inserted
                        row.threadHash = duplicateInThread ? thread + "-copy-" + UUID().uuidString : thread
                    }
                }
                var devices = Set<String>()
                for state in try context.fetch(SyncStateEntity.fetchRequest()).sorted(by: {
                    $0.objectID.uriRepresentation().absoluteString < $1.objectID.uriRepresentation().absoluteString
                }) {
                    guard let device = state.deviceID, !device.isEmpty, devices.insert(device).inserted else {
                        context.delete(state); continue
                    }
                    // Duplicate/old progress is not authoritative. Reconcile again without losing messages.
                    state.checkpoint = nil
                }
                try context.save()
                context.reset()
            }
            try detach(stage)
        } catch { try? detach(stage); throw error }
        try migrate(from: stageURL, source: stageModel, to: finalURL, destination: destination)
        let ready = try loadStore(at: finalURL, model: destination)
        do {
            let context = ready.newBackgroundContext()
            try context.performAndWait {
                guard try context.count(for: SMSMessageEntity.fetchRequest()) == count else {
                    throw StorageFailure(message: "History migration could not preserve every message. The original history has not been replaced.")
                }
            }
            try detach(ready)
        } catch { try? detach(ready); throw error }
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: destination)
        try coordinator.replacePersistentStore(at: url, destinationOptions: nil,
            withPersistentStoreFrom: finalURL, sourceOptions: nil, ofType: NSSQLiteStoreType)
    }

    private nonisolated static func migrate(from sourceURL: URL, source: NSManagedObjectModel,
                                            to destinationURL: URL, destination: NSManagedObjectModel) throws {
        let mapping = try NSMappingModel.inferredMappingModel(forSourceModel: source, destinationModel: destination)
        let manager = NSMigrationManager(sourceModel: source, destinationModel: destination)
        try manager.migrateStore(from: sourceURL, sourceType: NSSQLiteStoreType, options: nil, with: mapping,
            toDestinationURL: destinationURL, destinationType: NSSQLiteStoreType, destinationOptions: nil)
    }

    private nonisolated static func makeModel(version: Int) -> NSManagedObjectModel {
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

        if version >= 2 {
            messageEntity.properties.append(NSAttributeDescription(name: "deviceID", type: .stringAttributeType, optional: true))
            syncStateEntity.properties.append(NSAttributeDescription(name: "checkpoint", type: .binaryDataAttributeType, optional: true))
        }
        if version >= 3 {
            for entity in [messageEntity, syncStateEntity] {
                let identity = entity.properties.first { $0.name == "deviceID" } as! NSAttributeDescription
                identity.isOptional = false
                identity.defaultValue = ""
            }
            messageEntity.uniquenessConstraints = [["deviceID", "id"]]
            syncStateEntity.uniquenessConstraints = [["deviceID"]]
        }
        let model = NSManagedObjectModel()
        model.entities = [messageEntity, syncStateEntity]
        return model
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

    private func storageOperation<T>(session: SyncSession, _ operation: () async throws -> T) async throws -> T {
        do {
            let result = try await operation()
            try session.withActive {}
            return result
        } catch {
            // Obsolete reads/failures must not pause a replacement connection or repaint cleared history.
            try session.withActive {}
            if error is CancellationError { throw CancellationError() }
            if let protocolError = error as? SMSSyncClient.SyncError { throw protocolError }
            reportFailure(error, operation: "save or read")
            throw StorageFailure(message: storageError!)
        }
    }

    func checkpoint(for deviceID: String, session: SyncSession) async throws -> Checkpoint? {
        guard PairingCode.validFingerprint(deviceID) else { throw SMSSyncClient.SyncError.invalidResponse }
        let context = try writer()
        return try await storageOperation(session: session) {
            try await context.perform {
                do {
                    try session.withActive {}
                    let request = SyncStateEntity.fetchRequest()
                    request.predicate = NSPredicate(format: "deviceID == %@", deviceID)
                    request.fetchLimit = 1
                    guard let state = try context.fetch(request).first, let data = state.checkpoint else { return nil }
                    // Corrupt progress is disposable; history is not. Safely restart reconciliation.
                    if let value = try? JSONDecoder().decode(Checkpoint.self, from: data),
                       value.after >= 0, value.upper > value.after { return value }
                    state.checkpoint = nil
                    try session.withActive { try context.save() }
                    return nil
                } catch { context.rollback(); throw error }
            }
        }
    }

    /// The range, upserts, deletions, and cursor are committed together, or all rolled back.
    func applySyncPage(_ page: SMSSyncClient.SyncPage, deviceID: String, session: SyncSession) async throws {
        guard PairingCode.validFingerprint(deviceID) else { throw SMSSyncClient.SyncError.invalidResponse }
        let context = try writer()
        try await storageOperation(session: session) {
            try await context.perform {
                do {
                    try session.withActive {}
                    let stateRequest = SyncStateEntity.fetchRequest()
                    stateRequest.predicate = NSPredicate(format: "deviceID == %@", deviceID)
                    let state = try context.fetch(stateRequest).first ?? SyncStateEntity(entity: NSEntityDescription.entity(forEntityName: "SyncStateEntity", in: context)!, insertInto: context)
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
                        guard byID[row.id] == nil else {
                            throw StorageFailure(message: "Local history contains conflicting message identities. Sync is paused to preserve both copies.")
                        }
                        byID[row.id] = row
                    }
                    let incoming = Set(page.messages.map(\.id))
                    for row in byID.values where !incoming.contains(row.id) { context.delete(row) }
                    for message in page.messages {
                        let row = byID[message.id] ?? SMSMessageEntity(entity: NSEntityDescription.entity(forEntityName: "SMSMessageEntity", in: context)!, insertInto: context)
                        row.deviceID = deviceID
                        row.id = message.id
                        row.address = message.address
                        row.body = message.body
                        row.date = Date(timeIntervalSince1970: Double(message.date) / 1000.0)
                        row.type = Int16(message.type)
                        row.read = message.read
                        row.threadHash = deviceID + ":" + Self.computeThreadHash(addresses: [message.address])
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
        }
        container?.viewContext.refreshAllObjects()
        refreshConversations()
        if !isReady { throw StorageFailure(message: storageError ?? "Local history is unavailable.") }
    }

    func syncSummary(deviceID: String) throws -> (count: Int, completedAt: Date?) {
        let count = try latestMessageCount(deviceID: deviceID)
        guard let context = container?.viewContext else { throw StorageFailure(message: "Local history is unavailable.") }
        let request = SyncStateEntity.fetchRequest()
        request.predicate = NSPredicate(format: "deviceID == %@", deviceID)
        request.fetchLimit = 1
        do { return (count, try context.fetch(request).first?.lastSyncTimestamp) }
        catch { reportFailure(error, operation: "read"); throw StorageFailure(message: storageError!) }
    }

    func latestMessageCount(deviceID: String? = nil) throws -> Int {
        guard isReady, let context = container?.viewContext else { throw StorageFailure(message: storageError ?? "Local history is unavailable.") }
        let request = SMSMessageEntity.fetchRequest()
        if let deviceID { request.predicate = NSPredicate(format: "deviceID == %@", deviceID) }
        do { return try context.count(for: request) }
        catch { reportFailure(error, operation: "read"); throw StorageFailure(message: storageError!) }
    }

    private func fetchConversations() throws -> [Conversation] {
        guard let viewContext = container?.viewContext else { throw StorageFailure(message: "Local history is unavailable.") }
        let fetchRequest: NSFetchRequest<SMSMessageEntity> = SMSMessageEntity.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]

        let entities = try viewContext.fetch(fetchRequest)

        var threadMap: [String: [SMSMessageEntity]] = [:]
        for entity in entities {
            let hash = entity.threadHash ?? "unknown"
            if threadMap[hash] == nil {
                threadMap[hash] = []
            }
            threadMap[hash]?.append(entity)
        }

        return try threadMap.map { hash, messages in
            Conversation(
                id: hash,
                contactName: messages.first?.address ?? "Unknown",
                messages: try messages.map { entity in
                    let milliseconds = ((entity.date?.timeIntervalSince1970 ?? 0) * 1000).rounded()
                    guard milliseconds.isFinite, milliseconds >= -62_135_596_800_000,
                          milliseconds <= 253_402_300_799_999 else {
                        throw StorageFailure(message: "Local history contains an invalid message date. It has not been reset.")
                    }
                    return SMSMessage(
                        id: entity.id,
                        address: entity.address ?? "",
                        body: entity.body ?? "",
                        date: Int64(milliseconds),
                        type: Int(entity.type),
                        read: entity.read
                    )
                }
            )
        }.sorted { $0.lastMessageDate > $1.lastMessageDate }
    }

    func refreshConversations() {
        guard isReady else { return }
        do { conversations = try fetchConversations() }
        catch { reportFailure(error, operation: "read") }
    }

    func clearCache() async throws {
        let context = try writer()
        do {
            try await context.perform {
                do {
                    // A single save removes history and checkpoints atomically. Batch deletes
                    // are immediate SQL operations and cannot form this two-entity transaction.
                    for name in ["SMSMessageEntity", "SyncStateEntity"] {
                        let request = NSFetchRequest<NSManagedObject>(entityName: name)
                        request.includesPropertyValues = false
                        for row in try context.fetch(request) { context.delete(row) }
                    }
                    try context.save()
                    context.reset()
                } catch { context.rollback(); throw error }
            }
            container?.viewContext.reset()
            conversations = []
        } catch {
            reportFailure(error, operation: "clear")
            throw StorageFailure(message: storageError!)
        }
    }

    private nonisolated static func computeThreadHash(addresses: [String]) -> String {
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
