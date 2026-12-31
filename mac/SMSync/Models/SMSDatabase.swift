import Foundation
import CommonCrypto
import CoreData

@MainActor
class SMSDatabase: ObservableObject {
    static let shared = SMSDatabase()

    private var container: NSPersistentContainer?
    private var readContext: NSManagedObjectContext?
    private var threadContext: NSManagedObjectContext?
    private var searchContext: NSManagedObjectContext?
    private var refreshTask: Task<Void, Never>?
    private var pendingThreads = Set<String>()
    private var readGeneration = UUID()
    @Published private(set) var contentRevision = 0
    @Published private(set) var threadRevisions: [String: Int] = [:]
    private var syncContext: NSManagedObjectContext?
    @Published private(set) var isOpening = false
    @Published private(set) var isReady = false
    @Published private(set) var storageError: String?
    @Published private(set) var conversations: [Conversation] = []
    @Published private(set) var savedDeviceIDs = Set<String>()

    struct StorageFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The phone no longer lists a large share of saved history. An empty or partial
    /// provider response looks identical to real deletion, so a person must decide.
    struct LargeRemoval: Error {
        let removed: Int
        let saved: Int
    }
    enum RemovalPolicy { case ask, remove, archive }

    private let databaseURL: URL?

    init(storeURL: URL? = SMSDatabase.storeURL, automaticallyOpen: Bool = true) {
        databaseURL = storeURL
        if automaticallyOpen { Task { await retryOpen() } }
    }

    func retryOpen() async {
        guard !isOpening else { return }
        readGeneration = UUID()
        refreshTask?.cancel(); refreshTask = nil
        pendingThreads.removeAll()
        isOpening = true
        isReady = false
        defer { isOpening = false }
        do {
            if container == nil {
                let url = databaseURL
                let loaded = try await Task.detached(priority: .userInitiated) { try Self.openStore(at: url) }.value
                container = loaded
                syncContext = loaded.newBackgroundContext()
                readContext = loaded.newBackgroundContext()
                threadContext = loaded.newBackgroundContext()
                searchContext = loaded.newBackgroundContext()
                // Conflicts must fail the whole transaction, including its checkpoint.
                syncContext?.mergePolicy = NSErrorMergePolicy
                loaded.viewContext.automaticallyMergesChangesFromParent = true
            }
            container?.viewContext.reset()
            guard let reader = readContext else { throw StorageFailure(message: "Local history is unavailable.") }
            let snapshot = try await reader.perform {
                reader.reset()
                let conversations = try Self.fetchConversations(in: reader)
                let request = NSFetchRequest<NSDictionary>(entityName: "SyncStateEntity")
                request.resultType = .dictionaryResultType
                request.propertiesToFetch = ["deviceID"]
                let devices = Set(try reader.fetch(request).compactMap { $0["deviceID"] as? String })
                return (conversations, devices)
            }
            conversations = snapshot.0
            savedDeviceIDs = snapshot.1
            contentRevision += 1
            threadRevisions = Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, contentRevision) })
            storageError = nil
            isReady = true
        } catch {
            reportFailure(error, operation: "open")
        }
    }

    /// Set an unreadable store aside, then open an empty one. Nothing is deleted: the old
    /// files move together to a backup folder, or stay in place if any move fails.
    func backUpAndStartFresh() async {
        guard !isOpening, let url = databaseURL else { return }
        readGeneration = UUID()
        refreshTask?.cancel(); refreshTask = nil
        pendingThreads.removeAll()
        isOpening = true
        isReady = false
        let old = container
        container = nil
        syncContext = nil; readContext = nil; threadContext = nil; searchContext = nil
        do {
            try await Task.detached(priority: .userInitiated) {
                if let old { try Self.detach(old) }
                try Self.moveStoreToBackup(at: url)
            }.value
        } catch {
            isOpening = false
            storageError = "Could not back up the existing history, so nothing was changed. Check disk space and access to the data folder, then try again."
            return
        }
        isOpening = false
        await retryOpen()
    }

    private nonisolated static func moveStoreToBackup(at url: URL) throws {
        let files = FileManager.default
        let present = ["", "-wal", "-shm"].map { URL(fileURLWithPath: url.path + $0) }
            .filter { files.fileExists(atPath: $0.path) }
        guard !present.isEmpty else { return }
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("backup-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: backup, withIntermediateDirectories: false)
        var moved: [URL] = []
        do {
            for file in present {
                try files.moveItem(at: file, to: backup.appendingPathComponent(file.lastPathComponent))
                moved.append(file)
            }
        } catch {
            for file in moved {
                try? files.moveItem(at: backup.appendingPathComponent(file.lastPathComponent), to: file)
            }
            // Remove only an empty folder. If a file could not be restored, keep its copy.
            if (try? files.contentsOfDirectory(atPath: backup.path))?.isEmpty == true {
                try? files.removeItem(at: backup)
            }
            throw error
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

    private nonisolated static func openStore(at storeURL: URL?) throws -> NSPersistentContainer {
        guard let url = storeURL else { throw StorageFailure(message: "The local data folder is unavailable.") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let model = makeModel(version: 6)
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
        guard let source = [makeModel(version: 1), makeModel(version: 2), makeModel(version: 3), makeModel(version: 4), makeModel(version: 5)].first(where: {
            $0.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
        }) else { throw StorageFailure(message: "This history uses an unsupported format. Use a compatible SMSync version. Your history has not been reset.") }

        let work = url.deletingLastPathComponent().appendingPathComponent("migration-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        // This directory contains only this attempt's temporary stores, never the live history.
        defer { try? FileManager.default.removeItem(at: work) }
        let stageURL = work.appendingPathComponent("stage.sqlite")
        let finalURL = work.appendingPathComponent("ready.sqlite")
        let alreadyConstrained = [makeModel(version: 3), makeModel(version: 4), makeModel(version: 5)].contains {
            $0.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
        }
        let stageModel = alreadyConstrained ? source : makeModel(version: 2)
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
                if alreadyConstrained { count = try context.count(for: SMSMessageEntity.fetchRequest()); return }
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
        if version >= 4 {
            messageEntity.versionHashModifier = "indexed-v4"
            messageEntity.indexes = [
                NSFetchIndexDescription(name: "message_device_id", elements: ["deviceID", "id"].map {
                    NSFetchIndexElementDescription(property: messageEntity.propertiesByName[$0]!, collationType: .binary)
                }),
                NSFetchIndexDescription(name: "message_thread_date_id", elements: ["threadHash", "date", "id"].map {
                    NSFetchIndexElementDescription(property: messageEntity.propertiesByName[$0]!, collationType: .binary)
                })
            ]
        }
        if version >= 5 {
            let localRead = NSAttributeDescription(name: "localRead", type: .booleanAttributeType, optional: false)
            localRead.defaultValue = false
            messageEntity.properties.append(localRead)
        }
        if version >= 6 {
            // Assigning entity.properties clears indexes. Declare them only after
            // all attributes have been installed; retain the exact old models above.
            messageEntity.versionHashModifier = "indexed-v6"
            messageEntity.indexes = [
                NSFetchIndexDescription(name: "message_device_id", elements: ["deviceID", "id"].map {
                    NSFetchIndexElementDescription(property: messageEntity.propertiesByName[$0]!, collationType: .binary)
                }),
                NSFetchIndexDescription(name: "message_thread_date_id", elements: ["threadHash", "date", "id"].map {
                    NSFetchIndexElementDescription(property: messageEntity.propertiesByName[$0]!, collationType: .binary)
                })
            ]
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
        // Removals already saved in this pass, so a loss spread over many pages is noticed.
        var removed: Int? = nil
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
            if let removal = error as? LargeRemoval { throw removal }
            reportFailure(error, operation: "save or read")
            throw StorageFailure(message: storageError!)
        }
    }

    func checkpoint(for deviceID: String, session: SyncSession) async throws -> Checkpoint? {
        guard PhoneIdentity.validFingerprint(deviceID) else { throw SMSSyncClient.SyncError.invalidResponse }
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

    /// New unread texts from one save, and the latest one's text in case it holds a code.
    struct Arrivals { var count = 0; var latest: String? }

    /// The ID range holding the newest saved messages at or below `upper`. Nil when none are left.
    func newestRange(deviceID: String, upTo upper: Int64, session: SyncSession) async throws -> (after: Int64, upper: Int64)? {
        let context = try writer()
        return try await storageOperation(session: session) {
            try await context.perform {
                let request = NSFetchRequest<NSDictionary>(entityName: "SMSMessageEntity")
                request.resultType = .dictionaryResultType
                request.propertiesToFetch = ["id"]
                request.predicate = NSPredicate(format: "deviceID == %@ AND id <= %lld", deviceID, upper)
                request.sortDescriptors = [NSSortDescriptor(key: "id", ascending: false)]
                request.fetchLimit = 201
                let ids = try context.fetch(request).compactMap { ($0["id"] as? NSNumber)?.int64Value }
                guard let newest = ids.first else { return nil }
                return (after: ids.count > 200 ? ids[200] : 0, upper: newest)
            }
        }
    }

    /// The range, upserts, deletions, and cursor are committed together, or all rolled back.
    /// With `outsidePass`, the page stands alone: it corrects its own range and moves no checkpoint.
    /// Its value is how many messages the same clean-up already removed.
    @discardableResult
    func applySyncPage(_ page: SMSSyncClient.SyncPage, deviceID: String, session: SyncSession, previewOnly: Bool = false, notifyAfter: Date? = nil, removal: RemovalPolicy = .ask, keepMissingAfter: Date? = nil, outsidePass: Int? = nil) async throws -> Arrivals {
        guard PhoneIdentity.validFingerprint(deviceID) else { throw SMSSyncClient.SyncError.invalidResponse }
        let context = try writer()
        let result: (affected: Set<String>, arrivals: Arrivals) = try await storageOperation(session: session) {
            try await context.perform {
                do {
                    try session.withActive {}
                    var affected = Set<String>()
                    var arrivals = Arrivals()
                    var latestArrival = Date.distantPast
                    let stateRequest = SyncStateEntity.fetchRequest()
                    stateRequest.predicate = NSPredicate(format: "deviceID == %@", deviceID)
                    let state = try context.fetch(stateRequest).first ?? SyncStateEntity(entity: NSEntityDescription.entity(forEntityName: "SyncStateEntity", in: context)!, insertInto: context)
                    let checkpoint = try state.checkpoint.map { try JSONDecoder().decode(Checkpoint.self, from: $0) }
                    try page.validate(after: outsidePass != nil ? page.after : previewOnly ? 0 : checkpoint?.after ?? 0,
                                      upper: outsidePass != nil || previewOnly ? nil : checkpoint?.upper)
                    state.deviceID = deviceID
                    if state.isInserted { state.totalSynced = 0 }

                    let request = SMSMessageEntity.fetchRequest()
                    request.predicate = NSPredicate(format: "deviceID == %@ AND id > %lld AND id <= %lld",
                        deviceID, page.after, page.next)
                    if previewOnly { request.predicate = NSPredicate(format: "deviceID == %@ AND id IN %@", deviceID, page.messages.map { NSNumber(value: $0.id) }) }
                    let existing = try context.fetch(request)
                    var byID: [Int64: SMSMessageEntity] = [:]
                    for row in existing {
                        guard byID[row.id] == nil else {
                            throw StorageFailure(message: "Local history contains conflicting message identities. Sync is paused to preserve both copies.")
                        }
                        byID[row.id] = row
                    }
                    let incoming = Set(page.messages.map(\.id))
                    var missing: [SMSMessageEntity] = []
                    if !previewOnly {
                        missing = byID.values.filter { !incoming.contains($0.id) }
                        if !page.hasMore, outsidePass == nil {
                            // A reset/emptied provider can have a lower maximum ID than our previous pass.
                            // Only this writer imports messages; live events never insert beyond the bound.
                            let tail = SMSMessageEntity.fetchRequest()
                            tail.predicate = NSPredicate(format: "deviceID == %@ AND id > %lld", deviceID, page.upper)
                            missing += try context.fetch(tail)
                        }
                    }
                    if let keepMissingAfter {
                        // The phone is hiding recent texts with codes, so absence proves nothing yet.
                        // A later pass removes any that really were deleted.
                        missing.removeAll { ($0.date ?? .distantPast) > keepMissingAfter }
                    }
                    let removedBefore = outsidePass ?? checkpoint?.removed ?? 0
                    let removed = removedBefore + missing.count
                    if !missing.isEmpty {
                        if removal == .ask {
                            let all = SMSMessageEntity.fetchRequest()
                            all.predicate = NSPredicate(format: "deviceID == %@", deviceID)
                            let saved = try context.count(for: all) + removedBefore
                            if Self.isLargeRemoval(removed, of: saved) { throw LargeRemoval(removed: removed, saved: saved) }
                        }
                        for row in missing { affected.insert(row.threadHash ?? "unknown") }
                        if removal == .archive {
                            affected.formUnion(try Self.archive(missing, deviceID: deviceID, in: context))
                        } else {
                            for row in missing { context.delete(row) }
                        }
                    }
                    for message in page.messages {
                        let row = byID[message.id] ?? SMSMessageEntity(entity: NSEntityDescription.entity(forEntityName: "SMSMessageEntity", in: context)!, insertInto: context)
                        let date = Date(timeIntervalSince1970: Double(message.date) / 1000.0)
                        if row.isInserted, message.type == 1, !message.read,
                           let notifyAfter, date >= notifyAfter, date <= Date().addingTimeInterval(300) {
                            arrivals.count += 1
                            if date >= latestArrival { latestArrival = date; arrivals.latest = message.body }
                        }
                        let thread = deviceID + ":" + Self.computeThreadHash(addresses: [message.key ?? message.address])
                        guard row.isInserted || row.address != message.address || row.body != message.body ||
                              row.date != date || row.type != Int16(message.type) || row.read != message.read || row.threadHash != thread else { continue }
                        if let oldThread = row.threadHash { affected.insert(oldThread) }
                        row.deviceID = deviceID
                        row.id = message.id
                        row.address = message.address
                        row.body = message.body
                        row.date = date
                        row.type = Int16(message.type)
                        row.read = message.read
                        row.threadHash = thread
                        affected.insert(row.threadHash!)
                    }
                    if previewOnly || outsidePass != nil {
                        // Recent messages are immediately readable, but never advance authoritative progress.
                    } else if page.hasMore {
                        state.checkpoint = try JSONEncoder().encode(Checkpoint(after: page.next, upper: page.upper, removed: removed))
                    } else {
                        state.checkpoint = nil
                        state.lastSyncTimestamp = Date()
                    }
                    try session.withActive { try context.save() }
                    context.reset()
                    return (affected, arrivals)
                } catch {
                    context.rollback()
                    throw error
                }
            }
        }
        savedDeviceIDs.insert(deviceID)
        container?.viewContext.refreshAllObjects()
        refreshConversations(threads: result.affected)
        if !isReady { throw StorageFailure(message: storageError ?? "Local history is unavailable.") }
        return result.arrivals
    }

    /// Everyday clean-up is mirrored silently; losing a fifth of saved history is not.
    nonisolated static func isLargeRemoval(_ removed: Int, of saved: Int) -> Bool {
        removed >= 20 && removed * 5 >= saved
    }

    /// Detach rows from the phone's reconciled history. Archived rows are never deleted by sync.
    private nonisolated static func archive(_ rows: [SMSMessageEntity], deviceID: String,
                                            in context: NSManagedObjectContext) throws -> Set<String> {
        let suffix = "-kept-" + deviceID.prefix(16)
        let request = NSFetchRequest<NSDictionary>(entityName: "SMSMessageEntity")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["threadHash", "id"]
        request.predicate = NSPredicate(format: "threadHash ENDSWITH %@", suffix)
        // Message IDs must stay unique within one displayed conversation.
        var used = Set(try context.fetch(request).map { "\($0["threadHash"] ?? ""):\($0["id"] ?? "")" })
        var threads = Set<String>()
        for row in rows {
            var thread = computeThreadHash(addresses: [row.address ?? ""]) + suffix
            if !used.insert("\(thread):\(row.id)").inserted { thread += "-copy-" + UUID().uuidString }
            row.deviceID = "archive:" + UUID().uuidString
            row.threadHash = thread
            threads.insert(thread)
        }
        return threads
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

    /// Texts dated before this are old history. Nil until a first full pass has finished.
    func alertBaseline(deviceID: String) -> Date? {
        // Only messages not yet saved can alert, so a margin for clock differences is harmless.
        (try? syncSummary(deviceID: deviceID))?.completedAt?.addingTimeInterval(-300)
    }

    func latestMessageCount(deviceID: String? = nil) throws -> Int {
        guard isReady, let context = container?.viewContext else { throw StorageFailure(message: storageError ?? "Local history is unavailable.") }
        let request = SMSMessageEntity.fetchRequest()
        if let deviceID { request.predicate = NSPredicate(format: "deviceID == %@", deviceID) }
        do { return try context.count(for: request) }
        catch { reportFailure(error, operation: "read"); throw StorageFailure(message: storageError!) }
    }

    private nonisolated static func threadPredicate(_ id: String) -> NSPredicate {
        id == "unknown" ? NSPredicate(format: "threadHash == nil OR threadHash == %@", id) : NSPredicate(format: "threadHash == %@", id)
    }

    private nonisolated static func fetchConversations(in context: NSManagedObjectContext, threads: Set<String>? = nil) throws -> [Conversation] {
        if let threads, threads.isEmpty { return [] }
        // Two grouped SQL reads replace three queries per sender. Only fetch message
        // bodies for the latest rows, in bounded batches, rather than loading history.
        let filter = threads.map { ids in
            // One list, not a chain of ORs: SQLite rejects expressions more than 1,000 deep.
            ids.contains("unknown") ? NSPredicate(format: "threadHash == nil OR threadHash IN %@", ids)
                : NSPredicate(format: "threadHash IN %@", ids)
        }
        func aggregate(_ name: String, function: String, key: String, type: NSAttributeType) -> NSExpressionDescription {
            let expression = NSExpressionDescription()
            expression.name = name
            expression.expression = NSExpression(forFunction: function, arguments: [NSExpression(forKeyPath: key)])
            expression.expressionResultType = type
            return expression
        }
        let count = aggregate("messageCount", function: "count:", key: "id", type: .integer64AttributeType)
        let latest = aggregate("latestDate", function: "max:", key: "date", type: .dateAttributeType)
        let request = NSFetchRequest<NSDictionary>(entityName: "SMSMessageEntity")
        request.resultType = .dictionaryResultType
        request.propertiesToGroupBy = ["threadHash"]
        request.propertiesToFetch = ["threadHash", count, latest]
        request.predicate = filter
        var totals: [String: (count: Int, date: Date)] = [:]
        for row in try context.fetch(request) {
            let id = row["threadHash"] as? String ?? "unknown"
            let previous = totals[id]
            totals[id] = ((previous?.count ?? 0) + ((row["messageCount"] as? NSNumber)?.intValue ?? 0),
                          max(previous?.date ?? .distantPast, row["latestDate"] as? Date ?? .distantPast))
        }
        request.propertiesToFetch = ["threadHash", count]
        let unreadFilter = NSPredicate(format: "type == 1 AND read == NO AND localRead == NO")
        request.predicate = filter.map { NSCompoundPredicate(andPredicateWithSubpredicates: [$0, unreadFilter]) } ?? unreadFilter
        var unread: [String: Int] = [:]
        for row in try context.fetch(request) {
            unread[row["threadHash"] as? String ?? "unknown", default: 0] += (row["messageCount"] as? NSNumber)?.intValue ?? 0
        }
        let ids = totals.keys.sorted()
        var result: [Conversation] = []
        for start in stride(from: 0, to: ids.count, by: 128) {
            let batch = ids[start..<min(start + 128, ids.count)]
            let messages = SMSMessageEntity.fetchRequest()
            messages.predicate = NSCompoundPredicate(orPredicateWithSubpredicates: batch.map { id in
                NSCompoundPredicate(andPredicateWithSubpredicates: [threadPredicate(id),
                    NSPredicate(format: "date == %@", totals[id]!.date as NSDate)])
            })
            messages.sortDescriptors = [NSSortDescriptor(key: "id", ascending: false)]
            messages.returnsObjectsAsFaults = false
            var seen = Set<String>()
            for row in try context.fetch(messages) {
                let id = row.threadHash ?? "unknown"
                guard seen.insert(id).inserted, let total = totals[id] else { continue }
                result.append(Conversation(id: id, contactName: row.address ?? "Unknown",
                    preview: String((row.body ?? "").prefix(240)), lastMessageDate: total.date,
                    messageCount: total.count, unreadCount: unread[id] ?? 0))
            }
            context.reset()
        }
        return result.sorted { $0.lastMessageDate == $1.lastMessageDate ? $0.id < $1.id : $0.lastMessageDate > $1.lastMessageDate }
    }

    func refreshConversations(threads: Set<String>) {
        pendingThreads.formUnion(threads)
        guard refreshTask == nil, let reader = readContext, isReady else { return }
        let generation = readGeneration
        refreshTask = Task {
            defer { if generation == readGeneration { refreshTask = nil } }
            while !pendingThreads.isEmpty {
                do {
                    try await Task.sleep(nanoseconds: 250_000_000)
                    let ids = pendingThreads
                    pendingThreads.removeAll()
                    let previous = conversations
                    let updated = try await reader.perform {
                        reader.reset()
                        let updates = try Self.fetchConversations(in: reader, threads: ids)
                        return (previous.filter { !ids.contains($0.id) } + updates).sorted {
                            $0.lastMessageDate == $1.lastMessageDate ? $0.id < $1.id : $0.lastMessageDate > $1.lastMessageDate
                        }
                    }
                    guard !Task.isCancelled, generation == readGeneration else { return }
                    conversations = updated
                    contentRevision += 1
                    for id in ids { threadRevisions[id] = contentRevision }
                } catch is CancellationError { return }
                catch {
                    guard generation == readGeneration else { return }
                    reportFailure(error, operation: "read")
                    return
                }
            }
        }
    }

    /// Local acknowledgement only; never writes Android's read status or sync progress.
    func markConversationRead(thread: String) async throws {
        try await markRead(threads: [thread]) { Self.threadPredicate(thread) }
    }

    func markAllRead(deviceID: String) async throws {
        let unread = Set(conversations.filter { $0.deviceID == deviceID && $0.unreadCount > 0 }.map(\.id))
        try await markRead(threads: unread) { NSPredicate(format: "deviceID == %@", deviceID) }
    }

    private func markRead(threads: Set<String>, _ rows: @escaping @Sendable () -> NSPredicate) async throws {
        let context = try writer()
        let generation = readGeneration
        do {
            try Task.checkCancellation()
            try await context.perform {
                try Task.checkCancellation()
                // One SQL update on the same serial writer as sync and deletion. New rows
                // imported after this operation retain the default unread acknowledgement.
                let request = NSBatchUpdateRequest(entityName: "SMSMessageEntity")
                request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                    rows(), NSPredicate(format: "type == 1 AND localRead == NO")
                ])
                request.propertiesToUpdate = ["localRead": true]
                request.resultType = .statusOnlyResultType
                try context.execute(request)
                context.reset()
            }
            guard generation == readGeneration else { return }
            refreshConversations(threads: threads)
        } catch is CancellationError { throw CancellationError() }
        catch {
            guard generation == readGeneration else { throw CancellationError() }
            reportFailure(error, operation: "save read status in")
            throw StorageFailure(message: storageError!)
        }
    }

    struct MessageCursor: Hashable { let date: Date; let id: Int64 }
    struct MessagePage {
        let messages: [SMSMessage]
        let older: MessageCursor?
        /// The end of this page, when saved messages follow it.
        var newer: MessageCursor? = nil
    }

    func messagePage(thread: String, before: MessageCursor?, through: MessageCursor? = nil, following: Int = 0, limit: Int = 50) async throws -> MessagePage {
        guard isReady, let reader = threadContext else { throw StorageFailure(message: "Local history is unavailable.") }
        let generation = readGeneration
        let ticket = SyncSession()
        do {
            let page = try await withTaskCancellationHandler {
                try await reader.perform {
                    try ticket.withActive {}
                    reader.reset()
                    defer { reader.reset() }
                    let request = SMSMessageEntity.fetchRequest()
                    var predicates = [Self.threadPredicate(thread)]
                    if let before {
                        predicates.append(NSPredicate(format: "date < %@ OR (date == %@ AND id < %lld)", before.date as NSDate, before.date as NSDate, before.id))
                    }
                    var newer: MessageCursor?
                    if before == nil, var through {
                        // Include some of what came after, and learn whether there is more.
                        let next = SMSMessageEntity.fetchRequest()
                        next.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [Self.threadPredicate(thread),
                            NSPredicate(format: "date > %@ OR (date == %@ AND id > %lld)", through.date as NSDate, through.date as NSDate, through.id)])
                        next.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true), NSSortDescriptor(key: "id", ascending: true)]
                        next.fetchLimit = following + 1
                        let later = try reader.fetch(next)
                        if following > 0, let last = later.prefix(following).last {
                            through = MessageCursor(date: last.date ?? .distantPast, id: last.id)
                        }
                        if later.count > following { newer = through }
                        predicates.append(NSPredicate(format: "date < %@ OR (date == %@ AND id <= %lld)", through.date as NSDate, through.date as NSDate, through.id))
                    }
                    request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
                    request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false), NSSortDescriptor(key: "id", ascending: false)]
                    request.fetchLimit = limit + 1
                    request.returnsObjectsAsFaults = false
                    let rows = try reader.fetch(request)
                    try ticket.withActive {}
                    let selected = Array(rows.prefix(limit))
                    let older = rows.count > limit ? selected.last.map { MessageCursor(date: $0.date ?? .distantPast, id: $0.id) } : nil
                    let messages = try selected.reversed().map { row -> SMSMessage in
                        let milliseconds = ((row.date?.timeIntervalSince1970 ?? 0) * 1000).rounded()
                        guard milliseconds.isFinite, (-62_135_596_800_000...253_402_300_799_999).contains(milliseconds) else {
                            throw StorageFailure(message: "Local history contains an invalid message date.")
                        }
                        return SMSMessage(id: row.id, address: row.address ?? "", body: row.body ?? "", date: Int64(milliseconds), type: Int(row.type), read: row.read)
                    }
                    return MessagePage(messages: messages, older: older, newer: newer)
                }
            } onCancel: { ticket.invalidate() }
            try Task.checkCancellation()
            guard generation == readGeneration else { throw CancellationError() }
            return page
        } catch is CancellationError { throw CancellationError() }
        catch {
            guard generation == readGeneration else { throw CancellationError() }
            reportFailure(error, operation: "read")
            throw StorageFailure(message: storageError!)
        }
    }

    struct SearchCursor: Hashable {
        let date: Date
        let messageID: Int64
        let deviceID: String
    }
    struct SearchHit: Identifiable, Equatable {
        let id: String
        let thread: String
        let address: String
        let snippet: String
        let cursor: SearchCursor
        var messageCursor: MessageCursor { MessageCursor(date: cursor.date, id: cursor.messageID) }
    }
    struct SearchPage { let hits: [SearchHit]; let next: SearchCursor? }

    func searchMessages(_ query: String, after: SearchCursor?) async throws -> SearchPage {
        guard isReady, let reader = searchContext else { throw StorageFailure(message: "Local history is unavailable.") }
        let needle = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
        guard !needle.isEmpty else { return SearchPage(hits: [], next: nil) }
        let generation = readGeneration
        let ticket = SyncSession()
        let page = try await withTaskCancellationHandler {
            try await reader.perform {
                // Explicit token crosses Core Data's executor; obsolete queued searches
                // skip SQL even when Task cancellation is not inherited by that queue.
                try ticket.withActive {}
                reader.reset()
                defer { reader.reset() }
                let request = SMSMessageEntity.fetchRequest()
                var predicates = [NSPredicate(format: "body CONTAINS[cd] %@ OR address CONTAINS[cd] %@", needle, needle)]
                if let after {
                    predicates.append(NSPredicate(format: "date < %@ OR (date == %@ AND id < %lld) OR (date == %@ AND id == %lld AND deviceID > %@)",
                        after.date as NSDate, after.date as NSDate, after.messageID,
                        after.date as NSDate, after.messageID, after.deviceID))
                }
                request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
                request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false),
                    NSSortDescriptor(key: "id", ascending: false), NSSortDescriptor(key: "deviceID", ascending: true)]
                request.fetchLimit = 51
                let rows = try reader.fetch(request)
                try ticket.withActive {}
                let hits = rows.prefix(50).map { row -> SearchHit in
                    let body = row.body ?? ""
                    let match = body.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive])
                    let start = match.map { body.index($0.lowerBound, offsetBy: -50, limitedBy: body.startIndex) ?? body.startIndex } ?? body.startIndex
                    let excerpt = String(body[start...].prefix(240))
                    return SearchHit(id: row.objectID.uriRepresentation().absoluteString,
                        thread: row.threadHash ?? "unknown", address: row.address ?? "Unknown",
                        snippet: (start == body.startIndex ? "" : "…") + excerpt,
                        cursor: SearchCursor(date: row.date ?? .distantPast, messageID: row.id, deviceID: row.deviceID ?? ""))
                }
                return SearchPage(hits: hits, next: rows.count > 50 ? hits.last?.cursor : nil)
            }
        } onCancel: { ticket.invalidate() }
        try Task.checkCancellation()
        guard generation == readGeneration else { throw CancellationError() }
        return page
    }

    func clearCache(deviceID: String? = nil) async throws {
        let context = try writer()
        readGeneration = UUID()
        refreshTask?.cancel(); refreshTask = nil
        pendingThreads.removeAll()
        do {
            try await context.perform {
                do {
                    // A single save removes history and checkpoints atomically. Batch deletes
                    // are immediate SQL operations and cannot form this two-entity transaction.
                    for name in ["SMSMessageEntity", "SyncStateEntity"] {
                        let request = NSFetchRequest<NSManagedObject>(entityName: name)
                        if let deviceID { request.predicate = NSPredicate(format: "deviceID == %@", deviceID) }
                        request.includesPropertyValues = false
                        for row in try context.fetch(request) { context.delete(row) }
                    }
                    try context.save()
                    context.reset()
                } catch { context.rollback(); throw error }
            }
            if let deviceID { savedDeviceIDs.remove(deviceID) }
            else { savedDeviceIDs = [] }
            container?.viewContext.reset()
            // Re-read remaining summaries off the UI executor, including pending changes
            // to other phones whose coalesced refresh was invalidated above.
            if let reader = readContext, deviceID != nil {
                conversations = try await reader.perform {
                    reader.reset()
                    return try Self.fetchConversations(in: reader)
                }
            } else { conversations = [] }
            contentRevision += 1
            threadRevisions = Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, contentRevision) })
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

#if SMSYNC_DATABASE_TEST
extension SMSDatabase {
    nonisolated static func testStore(at url: URL, version: Int) throws -> NSPersistentContainer {
        try loadStore(at: url, model: makeModel(version: version))
    }
    nonisolated static func closeTestStore(_ container: NSPersistentContainer) throws {
        try detach(container)
    }
}
#endif
