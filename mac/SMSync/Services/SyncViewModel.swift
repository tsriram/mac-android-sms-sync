import Foundation
import Combine
import AppKit
import Network

@MainActor
class SyncViewModel: ObservableObject {
    static let shared = SyncViewModel()

    @Published private(set) var connectionState: ConnectionState = .disconnected
    @Published var deviceName: String?
    @Published private(set) var showSetup = false

    func beginSetup() {
        showSetup = true
        if !pairingManager.isPaired { offerPairing() }
    }

    /// Leaves setup. Without a connected phone this is "later", and nothing keeps running.
    func leaveSetup() {
        stopPairing()
        UserDefaults.standard.set(true, forKey: "onboarding.dismissed")
        showSetup = false
        updateAdvertising(approving: false)
    }

    @Published private(set) var lastSyncDate: Date?
    /// A conversation chosen in the menu, for the main window to open.
    @Published var requestedConversation: String?
    @Published private(set) var messagesSynced: Int = 0
    @Published private(set) var isSyncInProgress = false
    @Published private(set) var syncProgress = 0
    /// How many messages the phone has, while its history is copied for the first time.
    @Published private(set) var phoneTotal: Int?
    var importProgress: Double? {
        guard lastSyncDate == nil, pairedDeviceID != nil, let phoneTotal, phoneTotal > 0 else { return nil }
        return min(1, Double(messagesSynced + syncProgress) / Double(phoneTotal))
    }
    @Published private(set) var contactWarning: String?
    @Published private(set) var discoveredPhones: [BonjourDiscovery.DiscoveredDevice] = []
    @Published private(set) var networkNotice: String?
    @Published private(set) var manualAddressError: String?
    private let pathMonitor = NWPathMonitor()
    private var pathSignature: String?
    @Published private var networkAvailable = true
    @Published private var sleeping = false
    private var reconnectAttempt = 0
    private var candidateIndex = 0
    private var verifiedHistoryRevision: String?
    private var connectedSince: TimeInterval?
    /// Set when the user asks to read everything again.
    private var needsFullPass = false
    /// Which phone and country the saved conversations are grouped for. Survives a restart, like the messages.
    private static let groupingKey = "sync.verifiedGrouping"
    private func grouping(_ region: String?) -> String { (pairingManager.fingerprint ?? "") + ":" + (region ?? "") }
    /// The code on screen. While it is set, this Mac asks nearby phones whether they scanned it.
    @Published private(set) var pairingOffer: PairingOffer?
    @Published private(set) var pairingError: String?
    @Published private(set) var checkingAddress = false
    private var previousOffer: PairingOffer?
    private var typedPhone: BonjourDiscovery.DiscoveredDevice?
    private var answeringPhones: [String: String] = [:]
    /// The phone removed this Mac, so it has to be connected again.
    @Published private(set) var removedByPhone = false
    /// Reconnecting has failed more than once, so it is worth mentioning.
    @Published private(set) var phoneUnreachable = false

    @Published var errorMessage: String?

    enum ConnectionState {
        case disconnected
        case discovering
        case connecting
        case polling
        case recovering(String)
        case revoking
        case clearing
        case pairing
        case connected
        case syncing
        case error(String)

        /// Settled states: nothing is wrong and nothing needs showing while a routine check runs.
        var isLive: Bool {
            switch self {
            case .connected, .polling: return true
            default: return false
            }
        }
    }

    private let discovery = BonjourDiscovery()
    private let syncClient = SMSSyncClient()
    private let webSocketManager = WebSocketManager()
    private let pairingManager = PairingManager()
    var pairingUsesFileStorage: Bool { pairingManager.usesFileStorage }
    var pairedDeviceID: String? { pairingManager.fingerprint }
    struct PairedPhoneSummary: Identifiable {
        let id: String
        let name: String
        let lastKnownHost: String?
        let port: Int
    }
    var pairedPhone: PairedPhoneSummary? {
        guard let identity = pairingManager.fingerprint else { return nil }
        return PairedPhoneSummary(id: identity, name: pairingManager.pairedDeviceName ?? "Paired phone",
            lastKnownHost: pairingManager.lastKnownHost, port: pairingManager.lastKnownPort)
    }
    var canUnpair: Bool {
        pairedDeviceID != nil && !maintenanceBlocked && !isRevokingAccess && !isClearingHistory && pairingOffer == nil
    }
    private let database = SMSDatabase.shared

    struct PendingRemoval { let deviceID: String; let removed: Int; let saved: Int }
    /// Sync is stopped until the user decides what a large disappearance on the phone means.
    @Published private(set) var pendingRemoval: PendingRemoval?
    /// Applies until one full pass completes, so one answer covers every page of that pass.
    private var removalPolicy = SMSDatabase.RemovalPolicy.ask
    /// An unverified device that may be the user's reset phone. Pairing still needs its code.
    @Published private(set) var repairCandidate: BonjourDiscovery.DiscoveredDevice?

    func resolveRemoval(keepOnMac: Bool) {
        guard canSync, let pending = pendingRemoval, pending.deviceID == pairedDeviceID else { return }
        removalPolicy = keepOnMac ? .archive : .remove
        syncNow()
    }

    /// Keeps the saved pairing until a new one succeeds; canceling loses nothing.
    func pairAgain() {
        guard repairCandidate != nil, !maintenanceBlocked, !isClearingHistory, !isRevokingAccess,
              database.isReady else { return }
        repairCandidate = nil
        showSetup = true
        offerPairing()
    }

    /// The phone app cannot yet see recent texts with codes. Cleared once the phone allows this Mac.
    @Published private(set) var codesDelayed = false
    let companionAdvertiser = CompanionAdvertiser()

    private func updateCodesDelayed(_ delayed: Bool, approving: Bool = false) {
        if codesDelayed != delayed { codesDelayed = delayed }
        updateAdvertising(approving: approving)
    }

    /// Findable only while setup is on screen or the user is approving this Mac on the phone.
    private func updateAdvertising(approving: Bool) {
        let wanted = codesDelayed && (approving || showSetup)
        guard wanted else { companionAdvertiser.stop(); return }
        switch companionAdvertiser.state {
        case .starting, .visible: break
        case .idle: companionAdvertiser.start()
        case .failed: if approving { companionAdvertiser.start() } // The user is trying again.
        }
    }

    private var cancellables = Set<AnyCancellable>()

    private var currentDevice: BonjourDiscovery.DiscoveredDevice?
    private var pollTimer: Timer?
    @Published private var wantsConnection = true
    private var pairingTask: Task<Void, Never>?
    private var cleanupTasks: [UUID: Task<Void, Never>] = [:]
    private let maintenanceDisk = LocalDataMaintenance()
    private var maintenanceTask: Task<Void, Never>?
    private var maintenanceChecked = false
    @Published private(set) var pendingMaintenance: LocalDataRequest?
    @Published private(set) var maintenanceError: String?
    @Published private(set) var maintenanceNotice: String?
    var maintenanceBlocked: Bool { !maintenanceChecked || pendingMaintenance != nil }
    var canManageLocalData: Bool {
        !maintenanceBlocked && !isClearingHistory && !isRevokingAccess && database.isReady
    }
    private var storageRetryTask: Task<Void, Never>?
    private var syncTask: Task<Void, Never>?
    private var socketRevision: UUID?
    private var writeSession = SMSDatabase.SyncSession()
    private var retryWorkItem: DispatchWorkItem?
    private var connectionRevision = UUID()
    @Published private(set) var isRevokingAccess = false
    @Published private(set) var isClearingHistory = false

    var isConnected: Bool {
        if case .connected = connectionState { return true }
        if case .syncing = connectionState { return true }
        return false
    }

    var canPause: Bool { wantsConnection && !isClearingHistory && !isRevokingAccess }

    var canSync: Bool {
        !maintenanceBlocked && database.isReady && !sleeping && networkAvailable && !isClearingHistory && !isRevokingAccess && !isSyncInProgress && pairingOffer == nil
    }

    var isWorking: Bool {
        switch connectionState {
        case .connecting, .discovering, .syncing, .revoking, .clearing: return true
        default: return false
        }
    }

    func syncNow() {
        guard canSync else { return }
        guard pairingManager.isPaired else { beginSetup(); return }
        maintenanceNotice = nil
        UserDefaults.standard.set(false, forKey: "syncPausedAfterMaintenance")
        UserDefaults.standard.set(false, forKey: "onboarding.paused")
        ContactResolver.shared.requestRefresh(deviceID: pairingManager.fingerprint)
        verifiedHistoryRevision = nil
        reconnectAttempt = 0
        retryWorkItem?.cancel(); retryWorkItem = nil
        if currentDevice != nil {
            wantsConnection = true
            // A requested sync shows progress and rereads everything, even if a routine check is running.
            syncRequested = true
            needsFullPass = true
            repeatSync = syncTask != nil
            connectAndSync()
        } else { startDiscovery() }
    }

    private func restoreSyncSummary() {
        guard database.isReady else { return }
        guard let identity = pairingManager.fingerprint else {
            messagesSynced = 0; lastSyncDate = nil
            return
        }
        do {
            let summary = try database.syncSummary(deviceID: identity)
            messagesSynced = summary.count
            lastSyncDate = summary.completedAt
        } catch {
            // Database failures are presented by the shared storage notice.
        }
    }

    init() {
        wantsConnection = !UserDefaults.standard.bool(forKey: "syncPausedAfterMaintenance")
            && !UserDefaults.standard.bool(forKey: "onboarding.paused")
        do { try pairingManager.checkPairingStatus() }
        catch { errorMessage = error.localizedDescription }
        deviceName = pairingManager.pairedDeviceName
        showSetup = !pairingManager.isPaired && !UserDefaults.standard.bool(forKey: "onboarding.dismissed")
        if showSetup { wantsConnection = false }
        syncClient.configureSecurity(fingerprint: pairingManager.fingerprint, deviceToken: pairingManager.deviceToken)

        webSocketManager.$isConnected.removeDuplicates().sink { [weak self] connected in
            guard let self, self.wantsConnection else { return }
            switch self.connectionState {
            case .connected, .polling:
                self.connectionState = connected ? .connected : .polling
            default: break
            }
        }.store(in: &cancellables)

        database.$storageError.compactMap { $0 }.sink { [weak self] message in
            guard let self else { return }
            self.disconnect()
            self.connectionState = .error(message)
        }.store(in: &cancellables)
        database.$isReady.filter { $0 }.prefix(1).sink { [weak self] _ in
            // Defer until @Published has stored the new value.
            guard let self else { return }
            Task { @MainActor [weak self] in
                guard let self, self.database.isReady else { return }
                self.restoreSyncSummary()
                self.resumeStartupAfterMaintenanceCheck()
            }
        }.store(in: &cancellables)

        loadMaintenanceIntent()

        discovery.$devices.sink { [weak self] in self?.phonesDiscovered($0) }.store(in: &cancellables)
        discovery.$notice.sink { [weak self] notice in
            self?.networkNotice = notice
        }.store(in: &cancellables)

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification).receive(on: RunLoop.main).sink { [weak self] _ in
            self?.suspendForSleep()
        }.store(in: &cancellables)
        workspace.publisher(for: NSWorkspace.didWakeNotification).receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            self.sleeping = false
            self.resumeAfterNetworkChange()
        }.store(in: &cancellables)
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            let signature = "\(available)|" + path.availableInterfaces.map { "\($0.name):\($0.index)" }.sorted().joined(separator: ",")
            Task { @MainActor [weak self] in
                guard let self else { return }
                let changed = self.pathSignature != nil && self.pathSignature != signature
                self.pathSignature = signature
                self.networkAvailable = available
                guard changed || !available else { return }
                self.resumeAfterNetworkChange()
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "smsync-network-path"))
    }

    /// TXT identity only routes the connection; TLS decides whether this is the paired phone.
    func phonesDiscovered(_ devices: [BonjourDiscovery.DiscoveredDevice]) {
        let known = Set(discoveredPhones.map(\.id))
        discoveredPhones = devices
        // TXT identity is only a routing hint. TLS still checks the saved certificate.
        guard wantsConnection, pairingOffer == nil, let identity = pairingManager.fingerprint else { return }
        let matches = devices.filter { $0.fingerprint == identity }
        let device: BonjourDiscovery.DiscoveredDevice
        if currentDevice == nil, let match = matches.first { device = match }
        else if retryWorkItem != nil, let match = matches.first(where: { !known.contains($0.id) }) {
            // The phone just came back, so do not wait out the retry delay.
            reconnectAttempt = 0
            device = match
        } else { return }
        connectToDevice(device)
    }

    private func suspendForSleep() {
        sleeping = true
        guard wantsConnection else { return }
        disconnectSyncWork()
        discovery.stopDiscovery()
        currentDevice = nil
        connectionState = pairingOffer == nil ? .recovering("This Mac is asleep.") : .pairing
    }

    private func resumeAfterNetworkChange() {
        guard !maintenanceBlocked else { return }
        guard wantsConnection, !sleeping, !isClearingHistory, !isRevokingAccess else { return }
        disconnectSyncWork()
        discovery.stopDiscovery()
        currentDevice = nil
        reconnectAttempt = 0
        if pairingOffer != nil { offerPairing() }
        else if networkAvailable { startDiscovery() }
        else { connectionState = .recovering("This Mac isn’t on a network.") }
    }

    func startDiscovery() {
        guard !maintenanceBlocked, pairingOffer == nil else { return }
        wantsConnection = true
        guard !sleeping, networkAvailable, !isRevokingAccess, !isClearingHistory, database.isReady else { return }
        // Keep the current status if we already have a device and an active
        // connection; "searching" should only appear when nothing is connected.
        if currentDevice != nil {
            discovery.startDiscovery()
            return
        }
        connectionState = .discovering
        discovery.startDiscovery()
        tryConnectLastKnownDevice()
    }

    private func tryConnectLastKnownDevice() {
        guard pairingManager.isPaired, currentDevice == nil,
              let host = pairingManager.lastKnownHost else { return }

        let device = BonjourDiscovery.DiscoveredDevice(
            name: pairingManager.pairedDeviceName ?? "Android Phone",
            hostName: host,
            port: pairingManager.lastKnownPort
        )
        guard let endpoint = try? PhoneEndpoint(host.contains(":") ? "[\(host)]:\(device.port)" : "\(host):\(device.port)") else { return }
        connectToDevice(.init(name: device.name, hostName: endpoint.host, port: endpoint.port))
    }

    private func connectToDevice(_ device: BonjourDiscovery.DiscoveredDevice) {
        guard !maintenanceBlocked, pairingManager.isPaired else { return }
        guard !sleeping, networkAvailable, !isRevokingAccess, !isClearingHistory, database.isReady else { return }
        disconnectSyncWork()
        currentDevice = device
        if !discovery.isScanning { discovery.startDiscovery() }
        syncClient.configureSecurity(fingerprint: pairingManager.fingerprint, deviceToken: pairingManager.deviceToken)
        connectionState = .connecting
        contactWarning = nil
        restoreSyncSummary()
        guard wantsConnection, database.isReady else { return }
        deviceName = pairingManager.pairedDeviceName ?? device.name
        syncClient.configure(host: device.hostName, port: device.port)

        connectAndSync()
    }

    func stopDiscovery() {
        discovery.stopDiscovery()
    }

    func connectManually(to address: String) {
        guard !maintenanceBlocked else { return }
        guard networkAvailable else { manualAddressError = "Connect this Mac to the same Wi-Fi as your phone first."; return }
        guard !isRevokingAccess, !isClearingHistory, !sleeping, database.isReady else { return }
        do {
            let endpoint = try PhoneEndpoint(address)
            manualAddressError = nil
            maintenanceNotice = nil
            UserDefaults.standard.set(false, forKey: "syncPausedAfterMaintenance")
            UserDefaults.standard.set(false, forKey: "onboarding.paused")
            guard pairingManager.isPaired, pairingOffer == nil else { offerPairing(to: endpoint); return }
            wantsConnection = true
            reconnectAttempt = 0
            connectToDevice(.init(name: pairingManager.pairedDeviceName ?? "Android Phone", hostName: endpoint.host, port: endpoint.port))
        } catch { manualAddressError = error.localizedDescription }
    }

    /// Shows a code and waits for a phone that knows it. A saved pairing is kept until a new one succeeds.
    func offerPairing() {
        guard !maintenanceBlocked, !isRevokingAccess, !isClearingHistory, database.isReady else { return }
        if pairingOffer == nil {
            pairingOffer = PairingOffer()
            previousOffer = nil; typedPhone = nil; answeringPhones = [:]
            pairingError = nil; manualAddressError = nil
        }
        wantsConnection = true
        UserDefaults.standard.set(false, forKey: "onboarding.paused")
        UserDefaults.standard.set(false, forKey: "syncPausedAfterMaintenance")
        disconnectSyncWork()
        currentDevice = nil
        connectionState = .pairing
        guard networkAvailable, !sleeping else { return }
        if !discovery.isScanning { discovery.startDiscovery() }
        let revision = connectionRevision
        pairingTask = Task {
            while !Task.isCancelled, connectionRevision == revision, pairingOffer != nil {
                renewOffer()
                for phone in pairingCandidates() {
                    if await tryPairing(with: phone, revision: revision) { return }
                    guard !Task.isCancelled, connectionRevision == revision else { return }
                }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
        }
    }

    /// Setup is no longer on screen, so its code must not stay valid.
    func stopPairing() {
        guard pairingOffer != nil else { return }
        pairingOffer = nil
        if pairingManager.isPaired { disconnectSyncWork(); currentDevice = nil; startDiscovery() } else { disconnect() }
    }

    private func renewOffer() {
        guard let offer = pairingOffer else { return }
        if Date().timeIntervalSince(offer.created) > PairingOffer.lifetime {
            previousOffer = offer
            pairingOffer = PairingOffer()
        } else if let previous = previousOffer,
                  Date().timeIntervalSince(previous.created) > PairingOffer.lifetime + PairingOffer.grace { previousOffer = nil }
    }

    /// One address per phone once it answered; before that, every address it announced.
    private func pairingCandidates() -> [BonjourDiscovery.DiscoveredDevice] {
        let found = discoveredPhones.filter { phone in
            guard let identity = phone.fingerprint else { return false }
            return answeringPhones[identity].map { $0 == phone.id } ?? true
        }.sorted { !$0.hostName.contains(":") && $1.hostName.contains(":") }
        return Array(((typedPhone.map { [$0] } ?? []) + found).prefix(24))
    }

    private func tryPairing(with phone: BonjourDiscovery.DiscoveredDevice, revision: UUID) async -> Bool {
        guard let fingerprint = phone.fingerprint else { return false }
        let client = SMSSyncClient()
        client.configure(host: phone.hostName, port: phone.port)
        // Pinning to a hint is safe: only the phone that owns this certificate can answer the proof.
        client.configureSecurity(fingerprint: fingerprint, deviceToken: nil)
        defer { client.cancel() }
        for offer in [pairingOffer, previousOffer].compactMap({ $0 }) {
            let paired: SMSSyncClient.PairedPhone?
            do { paired = try await client.pair(offer) }
            catch { answeringPhones[fingerprint] = nil; return false }
            guard !Task.isCancelled, connectionRevision == revision, pairingOffer != nil else {
                if let paired { revokeAbandonedToken(paired.deviceToken, fingerprint: fingerprint, device: phone) }
                return false
            }
            answeringPhones[fingerprint] = phone.id
            guard let paired else { continue }
            do {
                try pairingManager.completePairing(deviceToken: paired.deviceToken, fingerprint: fingerprint,
                                                   deviceName: paired.name ?? phone.name)
            } catch {
                revokeAbandonedToken(paired.deviceToken, fingerprint: fingerprint, device: phone)
                pairingError = error.localizedDescription + " Then scan the new code."
                pairingOffer = PairingOffer()
                return false
            }
            // Known before the first import finishes, so unpairing always has an address.
            pairingManager.saveLastKnown(host: phone.hostName, port: phone.port)
            pairingOffer = nil; previousOffer = nil; pairingTask = nil
            removedByPhone = false; phoneUnreachable = false; repairCandidate = nil
            pendingRemoval = nil; removalPolicy = .ask
            phoneTotal = nil
            reconnectAttempt = 0
            connectToDevice(phone)
            return true
        }
        return false
    }

    /// For networks where phones cannot be discovered: the address the phone shows, checked like any other.
    private func offerPairing(to endpoint: PhoneEndpoint) {
        guard !checkingAddress else { return }
        checkingAddress = true
        Task {
            defer { checkingAddress = false }
            guard let fingerprint = await PhoneIdentityProbe.fingerprint(host: endpoint.host, port: endpoint.port) else {
                manualAddressError = "No phone answered at that address. Check it on your phone, and that both are on the same Wi-Fi."
                return
            }
            if pairingOffer == nil { showSetup = true; offerPairing() }
            typedPhone = .init(name: "Android phone", hostName: endpoint.host, port: endpoint.port, fingerprint: fingerprint)
        }
    }

    // Cleanup gets its own owned task: canceling the pairing task must not cancel revocation.
    private func revokeAbandonedToken(_ token: String, fingerprint: String, device: BonjourDiscovery.DiscoveredDevice) {
        let id = UUID()
        let client = SMSSyncClient()
        client.configure(host: device.hostName, port: device.port)
        client.configureSecurity(fingerprint: fingerprint, deviceToken: token)
        cleanupTasks[id] = Task {
            defer { client.cancel(); cleanupTasks[id] = nil }
            try? await client.revokePairing()
        }
    }

    /// The phone changed. A pass already running picks this up before its next page.
    private func phoneChanged() {
        if syncTask != nil { recentHint = true; repeatSync = true }
        else { connectAndSync() }
    }

    private var recentHint = false
    private var repeatSync = false
    private var syncRequested = false
    private var lastCheck: TimeInterval = 0
    private static let fullPassInterval: TimeInterval = 3600
    private static let fullPassLimit: TimeInterval = 86_400

    /// After reconnecting, a quick check comes first and the full pass waits for an hour of connection,
    /// but never longer than a day. A clock set back counts as due.
    static func fullPassDue(lastFull: Date?, now: Date, connectedFor: TimeInterval) -> Bool {
        guard let age = lastFull.map({ now.timeIntervalSince($0) }), age >= 0, age < fullPassLimit else { return true }
        return age >= fullPassInterval && connectedFor >= fullPassInterval
    }

    private static let liveCheckInterval: TimeInterval = 300

    /// Save the newest messages now. Never deletes or moves a checkpoint, so it is safe mid-pass.
    private func saveRecent(identity: String, writer: SMSDatabase.SyncSession, revision: UUID) async throws -> Bool {
        do {
            let preview = try await syncClient.fetchRecentPreview()
            try Task.checkCancellation()
            guard connectionRevision == revision else { throw CancellationError() }
            let eligibility = MessageNotifications.shared.eligibility(since: database.alertBaseline(deviceID: identity))
            let added = try await database.applySyncPage(preview, deviceID: identity, session: writer,
                previewOnly: true, notifyAfter: eligibility?.date)
            guard connectionRevision == revision else { throw CancellationError() }
            if let eligibility { MessageNotifications.shared.recordSaved(added, eligibility: eligibility) }
            return true
        } catch is CancellationError { throw CancellationError() }
        catch let error as SMSDatabase.StorageFailure { throw error }
        catch SMSSyncClient.SyncError.unauthorized { throw SMSSyncClient.SyncError.unauthorized }
        catch { return false /* Optional; authoritative pages still reconcile history. */ }
    }

    /// Looks for deleted messages from the newest back, and stops as soon as the counts agree.
    /// A full pass reads oldest first, so a text deleted a moment ago would be the last to go.
    private func removeRecentlyDeleted(total: Int, identity: String, writer: SMSDatabase.SyncSession,
                                       revision: UUID, keepMissingAfter: Date?) async throws {
        let before = try database.latestMessageCount(deviceID: identity)
        // A large loss must ask before anything goes, which the full pass does.
        guard !SMSDatabase.isLargeRemoval(before - total, of: before) else { return }
        var upper = Int64.max
        for _ in 0..<10 { // Older deletions are left to the full pass.
            let saved = try database.latestMessageCount(deviceID: identity)
            guard saved > total,
                  let range = try await database.newestRange(deviceID: identity, upTo: upper, session: writer) else { return }
            let page = try await syncClient.fetchSyncPage(after: range.after, upper: range.upper)
            try Task.checkCancellation()
            guard connectionRevision == revision else { throw CancellationError() }
            try await database.applySyncPage(page, deviceID: identity, session: writer,
                keepMissingAfter: keepMissingAfter, outsidePass: max(0, before - saved))
            guard connectionRevision == revision else { throw CancellationError() }
            guard range.after > 0 else { return }
            upper = range.after
        }
    }

    private func showLiveState() {
        switch (connectionState, webSocketManager.isConnected) {
        case (.connected, true), (.polling, false): break
        case (_, let live): connectionState = live ? .connected : .polling
        }
    }

    func connectAndSync() {
        guard !maintenanceBlocked else { return }
        guard wantsConnection, !sleeping, networkAvailable, retryWorkItem == nil, !isRevokingAccess, !isClearingHistory, database.isReady, pairingManager.isPaired, syncTask == nil,
              let device = currentDevice, let identity = pairingManager.fingerprint else { return }
        let revision = connectionRevision
        retryWorkItem?.cancel(); retryWorkItem = nil
        // Routine checks keep the settled status on screen; only a first or requested sync shows progress.
        let quiet = connectionState.isLive && !syncRequested
        syncRequested = false
        // A request made while this check runs belongs to the next one, which shows progress.
        let fullPass = needsFullPass
        if !quiet { connectionState = .connecting; isSyncInProgress = true }
        if pendingRemoval != nil { pendingRemoval = nil }
        if syncProgress != 0 { syncProgress = 0 }
        lastCheck = ProcessInfo.processInfo.systemUptime
        recentHint = false
        repeatSync = false
        if pollTimer == nil { startReconnectPoll() }
        let writer = writeSession
        syncTask = Task {
            defer {
                if connectionRevision == revision {
                    syncTask = nil
                    if isSyncInProgress { isSyncInProgress = false }
                    if repeatSync { connectAndSync() }
                }
            }
            do {
                let info = try await syncClient.fetchDeviceInfo()
                try Task.checkCancellation()
                guard connectionRevision == revision else { return }
                guard info.syncProtocol == 2 else { throw SMSSyncClient.SyncError.incompatibleProtocol }
                if !quiet { connectionState = .syncing }
                if repairCandidate != nil { repairCandidate = nil }
                if phoneUnreachable { phoneUnreachable = false }
                if deviceName != info.deviceName { deviceName = info.deviceName }
                updateCodesDelayed(info.codesDelayed == true, approving: info.approvingCodes == true)
                if socketRevision != revision {
                    connectWebSocket(host: device.hostName, port: device.port)
                    socketRevision = revision
                }
                let checkpoint = try await database.checkpoint(for: identity, session: writer)
                let uptime = ProcessInfo.processInfo.systemUptime
                let since = connectedSince ?? uptime
                connectedSince = since
                let lastFull = try database.syncSummary(deviceID: identity).completedAt
                // A complete copy only needs its changes until the next scheduled full pass, also after
                // the phone was away or this app was closed.
                let verified = checkpoint == nil && info.historyRevision != nil && !fullPass
                    && UserDefaults.standard.string(forKey: Self.groupingKey) == grouping(info.numberRegion)
                    && !Self.fullPassDue(lastFull: lastFull, now: Date(), connectedFor: uptime - since)
                if verified, info.historyRevision == verifiedHistoryRevision {
                    showLiveState()
                    await fetchContactsIfNeeded(revision: revision)
                    return
                }
                var savedRecent = false
                if info.recentPreview == true {
                    savedRecent = try await saveRecent(identity: identity, writer: writer, revision: revision)
                }
                // Equal counts mean the newest messages were the whole difference. Fewer on the phone
                // means deletions, usually recent ones. Anything still unequal needs a full pass.
                if verified, savedRecent,
                   let total = try await syncClient.fetchDeviceInfo(totals: true).totalSMS {
                    try Task.checkCancellation()
                    guard connectionRevision == revision else { return }
                    try await removeRecentlyDeleted(total: total, identity: identity, writer: writer, revision: revision,
                        keepMissingAfter: info.codesDelayed == true ? Date(timeIntervalSinceNow: -4 * 3600) : nil)
                    guard connectionRevision == revision else { return }
                    if total == (try database.latestMessageCount(deviceID: identity)) {
                        if verifiedHistoryRevision == nil {
                            pairingManager.saveLastKnown(host: device.hostName, port: device.port)
                            candidateIndex = 0
                        }
                        verifiedHistoryRevision = info.historyRevision
                        restoreSyncSummary()
                        lastSyncDate = Date()
                        reconnectAttempt = 0
                        showLiveState()
                        await fetchContactsIfNeeded(revision: revision)
                        return
                    }
                }
                if lastSyncDate == nil, phoneTotal == nil {
                    phoneTotal = try? await syncClient.fetchDeviceInfo(totals: true).totalSMS
                    try Task.checkCancellation()
                    guard connectionRevision == revision else { return }
                }
                if fullPass { needsFullPass = false }
                var after = checkpoint?.after ?? 0
                var upper = checkpoint?.upper
                while true {
                    try Task.checkCancellation()
                    guard connectionRevision == revision else { return }
                    let page = try await syncClient.fetchSyncPage(after: after, upper: upper)
                    try Task.checkCancellation()
                    guard connectionRevision == revision else { return }
                    let eligibility = MessageNotifications.shared.eligibility(since: database.alertBaseline(deviceID: identity))
                    let added = try await database.applySyncPage(page, deviceID: identity, session: writer,
                        notifyAfter: eligibility?.date, removal: removalPolicy,
                        keepMissingAfter: info.codesDelayed == true ? Date(timeIntervalSinceNow: -4 * 3600) : nil)
                    guard connectionRevision == revision else { return }
                    if let eligibility { MessageNotifications.shared.recordSaved(added, eligibility: eligibility) }
                    syncProgress += page.messages.count
                    if !page.hasMore { break }
                    if recentHint, info.recentPreview == true {
                        // A long import must not hold back a text that just arrived.
                        recentHint = false
                        _ = try await saveRecent(identity: identity, writer: writer, revision: revision)
                    }
                    after = page.next
                    upper = page.upper
                }
                try Task.checkCancellation()
                guard connectionRevision == revision else { return }
                retryWorkItem?.cancel()
                retryWorkItem = nil
                removalPolicy = .ask
                restoreSyncSummary()
                guard connectionRevision == revision else { return }
                showLiveState()
                // A resumed pass can miss changes made during the break: the next check compares counts,
                // and an edit waits for the scheduled pass.
                verifiedHistoryRevision = checkpoint == nil ? info.historyRevision : nil
                UserDefaults.standard.set(grouping(info.numberRegion), forKey: Self.groupingKey)
                reconnectAttempt = 0
                candidateIndex = 0
                pairingManager.saveLastKnown(host: device.hostName, port: device.port)
                await fetchContactsIfNeeded(revision: revision)
            } catch is CancellationError {
                // A committed page keeps its checkpoint; an unfinished page is retried.
            } catch let removal as SMSDatabase.LargeRemoval {
                guard connectionRevision == revision else { return }
                disconnect()
                pendingRemoval = PendingRemoval(deviceID: identity, removed: removal.removed, saved: removal.saved)
                connectionState = .error("SMSync paused so your saved messages aren’t removed by mistake.")
            } catch let error as SMSDatabase.StorageFailure {
                if connectionRevision == revision { disconnect(); connectionState = .error(error.localizedDescription) }
            } catch SMSSyncClient.SyncError.unauthorized {
                if connectionRevision == revision { requirePairing() }
            } catch SMSSyncClient.SyncError.incompatibleProtocol {
                guard connectionRevision == revision else { return }
                disconnect()
                connectionState = .error(SMSSyncClient.SyncError.incompatibleProtocol.localizedDescription)
            } catch let error as SMSSyncClient.SyncError {
                guard connectionRevision == revision else { return }
                switch error {
                case .permissionDenied, .responseTooLarge, .invalidResponse, .invalidURL:
                    disconnect()
                    connectionState = .error(error.localizedDescription)
                case .identityChanged: scheduleReconnectRetry(identityChanged: true)
                default: scheduleReconnectRetry()
                }
            } catch {
                guard connectionRevision == revision else { return }
                scheduleReconnectRetry()
            }
        }
    }

    /// Suggest pairing again only when the paired phone itself is not being advertised.
    private func findRepairCandidate(identityChanged: Bool) -> BonjourDiscovery.DiscoveredDevice? {
        let identity = pairingManager.fingerprint
        guard !discoveredPhones.contains(where: { $0.fingerprint == identity }) else { return nil }
        if identityChanged { return currentDevice }
        let others = discoveredPhones.filter { $0.fingerprint != nil }
        return others.first { !$0.hostName.contains(":") } ?? others.first
    }

    private func scheduleReconnectRetry(identityChanged: Bool = false) {
        retryWorkItem?.cancel()
        stopReconnectPoll()
        // One failure loop owns retry timing; socket callbacks cannot bypass the delay.
        webSocketManager.disconnect()
        socketRevision = nil
        let delay = min(60.0, 2.0 * pow(2.0, Double(min(reconnectAttempt, 5)))) * Double.random(in: 0.8...1.0)
        reconnectAttempt = min(reconnectAttempt + 1, 6)
        let revision = connectionRevision
        repairCandidate = findRepairCandidate(identityChanged: identityChanged)
        connectionState = .recovering("SMSync keeps trying by itself.")
        phoneUnreachable = reconnectAttempt >= 2
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.connectionRevision == revision, self.wantsConnection,
                  !self.sleeping, self.networkAvailable, self.pairingManager.isPaired else { return }
            self.retryWorkItem = nil
            let candidates = self.discoveredPhones.filter { $0.fingerprint == self.pairingManager.fingerprint }
            if !candidates.isEmpty {
                let device = candidates[self.candidateIndex % candidates.count]
                self.candidateIndex += 1
                self.connectToDevice(device)
            } else if let device = self.currentDevice {
                // Preserve an explicitly entered address even before its first successful sync.
                self.connectToDevice(device)
            } else { self.tryConnectLastKnownDevice() }
        }
        retryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func fetchContactsIfNeeded(revision: UUID) async {
        guard let identity = pairingManager.fingerprint else { return }
        await ContactResolver.shared.waitUntilLoaded()
        guard !Task.isCancelled, connectionRevision == revision, wantsConnection,
              ContactResolver.shared.needsRefresh(deviceID: identity) else { return }
        do {
            let contacts = try await syncClient.fetchContacts()
            try Task.checkCancellation()
            guard connectionRevision == revision, wantsConnection else { return }
            ContactResolver.shared.setPhoneContacts(contacts.contacts, deviceID: identity)
            contactWarning = nil
        } catch SMSSyncClient.SyncError.unauthorized {
            guard !Task.isCancelled, connectionRevision == revision, wantsConnection else { return }
            requirePairing()
        } catch {
            guard !Task.isCancelled, connectionRevision == revision, wantsConnection else { return }
            // Names are optional; a phone that does not share them is not a problem.
            if case SMSSyncClient.SyncError.permissionDenied = error { contactWarning = nil; return }
            contactWarning = "Contact names could not be refreshed. Saved names may be out of date. Check Contacts access on your phone; names will be retried on the next sync."
        }
    }

    private func connectWebSocket(host: String, port: Int) {
        guard let token = pairingManager.deviceToken, let fingerprint = pairingManager.fingerprint else {
            requirePairing()
            return
        }
        let revision = connectionRevision
        webSocketManager.connect(host: host, port: port, deviceToken: token, fingerprint: fingerprint,
            onMessage: { [weak self] _ in
                guard let self, self.connectionRevision == revision else { return }
                // Legacy events are hints too. Only reconciled pages write history.
                self.phoneChanged()
            }, onReconnected: { [weak self] in
                guard let self, self.connectionRevision == revision else { return }
                self.phoneChanged()
            }, onSyncRequired: { [weak self] in
                guard let self, self.connectionRevision == revision else { return }
                self.phoneChanged()
            })
    }

    private func startReconnectPoll() {
        stopReconnectPoll()
        let revision = connectionRevision
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                guard self.connectionRevision == revision, self.wantsConnection else { return }
                // Live updates announce changes; polling is the fallback, plus a rare safety check.
                if self.webSocketManager.isConnected,
                   ProcessInfo.processInfo.systemUptime - self.lastCheck < Self.liveCheckInterval { return }
                self.connectAndSync()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopReconnectPoll() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func disconnectSyncWork() {
        verifiedHistoryRevision = nil
        connectedSince = nil
        connectionRevision = UUID()
        retryWorkItem?.cancel(); retryWorkItem = nil
        storageRetryTask?.cancel(); storageRetryTask = nil
        pairingTask?.cancel(); pairingTask = nil
        syncClient.cancel()
        writeSession.invalidate()
        writeSession = SMSDatabase.SyncSession()
        syncTask?.cancel()
        syncTask = nil
        isSyncInProgress = false
        socketRevision = nil
        webSocketManager.disconnect()
        stopReconnectPoll()
    }

    /// Explicit user pause persists; internal disconnects and Quit do not change this preference.
    func pauseSync() {
        guard canPause else { return }
        removalPolicy = .ask
        MessageNotifications.shared.clearNotifications()
        UserDefaults.standard.set(true, forKey: "onboarding.paused")
        disconnect()
    }

    func disconnect() {
        wantsConnection = false
        disconnectSyncWork()
        pairingOffer = nil
        pairingError = nil
        phoneUnreachable = false
        contactWarning = nil
        repairCandidate = nil
        updateCodesDelayed(false)
        discovery.stopDiscovery()
        currentDevice = nil
        connectionState = .disconnected
    }

    func clearLocalHistory(deviceID: String? = nil) {
        guard canManageLocalData else { return }
        beginMaintenance(LocalDataRequest(deviceID: deviceID, unpair: false, deleteLocal: true,
                                          host: nil, port: nil, phase: .clear))
    }

    private func loadMaintenanceIntent() {
        guard maintenanceTask == nil else { return }
        maintenanceTask = Task {
            do {
                pendingMaintenance = try await maintenanceDisk.load()
                maintenanceChecked = true
                maintenanceError = nil
            } catch {
                disconnect()
                maintenanceError = "Could not read the unfinished local-data operation. Check access to the data folder, then retry. Sync is paused."
            }
            maintenanceTask = nil
            resumeStartupAfterMaintenanceCheck()
        }
    }

    private func resumeStartupAfterMaintenanceCheck() {
        guard maintenanceChecked, database.isReady else { return }
        if pendingMaintenance != nil { retryMaintenance() }
        else if showSetup, !pairingManager.isPaired { offerPairing() }
        else if wantsConnection { startDiscovery() }
    }

    private func beginMaintenance(_ request: LocalDataRequest) {
        guard request.isValid else { return }
        MessageNotifications.shared.clearNotifications()
        disconnect()
        pendingRemoval = nil
        removalPolicy = .ask
        forgettingWithoutPhone = false
        pendingMaintenance = request
        maintenanceNotice = nil
        retryMaintenance()
    }

    func retryMaintenance(at address: String) {
        guard maintenanceTask == nil, let current = pendingMaintenance, current.phase == .revoke else { return }
        do {
            let endpoint = try PhoneEndpoint(address)
            pendingMaintenance = LocalDataRequest(deviceID: current.deviceID, unpair: true,
                deleteLocal: current.deleteLocal, host: endpoint.host, port: endpoint.port, phase: .revoke)
            retryMaintenance()
        } catch { maintenanceError = error.localizedDescription }
    }

    private var forgettingWithoutPhone = false

    /// For a lost, reset, or replaced phone that can never confirm revocation.
    func forgetPhoneWithoutConfirmation() {
        guard maintenanceTask == nil, var request = pendingMaintenance, request.phase == .revoke else { return }
        request.phase = request.deleteLocal ? .clear : .forget
        pendingMaintenance = request
        forgettingWithoutPhone = true
        retryMaintenance()
    }

    /// Abandon an unpair the phone never confirmed. If it did revoke access, it asks to connect again.
    func cancelUnpair() {
        guard maintenanceTask == nil, pendingMaintenance?.phase == .revoke else { return }
        endMaintenance(notice: "Your phone was not removed. Choose Resume when you’re ready.")
    }

    var maintenanceUnreadable: Bool { !maintenanceChecked && maintenanceError != nil }

    /// Only the damaged reminder is removed; messages, names, and pairing are untouched.
    func discardUnreadableMaintenance() {
        guard maintenanceTask == nil, maintenanceUnreadable else { return }
        endMaintenance(notice: "The unfinished operation was discarded. If you were deleting messages or removing a phone, start that again. Choose Resume when you’re ready.")
    }

    private func endMaintenance(notice: String) {
        maintenanceTask = Task {
            defer { maintenanceTask = nil }
            do {
                try await maintenanceDisk.finish()
                maintenanceChecked = true
                pendingMaintenance = nil
                maintenanceError = nil
                maintenanceNotice = notice
                connectionState = .disconnected
            } catch {
                maintenanceError = "Could not update the data folder. Check access to it, then try again."
            }
        }
    }

    func retryMaintenance() {
        guard maintenanceTask == nil else { return }
        guard maintenanceChecked else { loadMaintenanceIntent(); return }
        guard let initial = pendingMaintenance else { return }
        disconnect()
        isRevokingAccess = initial.unpair
        isClearingHistory = !initial.unpair
        maintenanceError = nil
        maintenanceTask = Task {
            defer {
                isRevokingAccess = false
                isClearingHistory = false
                maintenanceTask = nil
            }
            var request = initial
            do {
                // Record intent before any destructive effect. Each step is idempotent.
                try await maintenanceDisk.save(request)
                UserDefaults.standard.set(true, forKey: "syncPausedAfterMaintenance")
                if request.phase == .revoke {
                    connectionState = .revoking
                    guard let credential = pairingManager.credential,
                          credential.fingerprint == request.deviceID,
                          let host = request.host, let port = request.port else {
                        throw SMSDatabase.StorageFailure(message: "The saved connection to your phone can’t be read. Unlock your Mac’s Keychain, then try again.")
                    }
                    let client = SMSSyncClient()
                    client.configure(host: host, port: port)
                    client.configureSecurity(fingerprint: credential.fingerprint, deviceToken: credential.deviceToken)
                    defer { client.cancel() }
                    try await client.revokePairing() // Already-revoked (401) is success too.
                    request.phase = request.deleteLocal ? .clear : .forget
                    try await maintenanceDisk.save(request)
                    pendingMaintenance = request
                }
                if request.phase == .clear {
                    connectionState = .clearing
                    if !database.isReady { await database.retryOpen() }
                    guard database.isReady else {
                        throw SMSDatabase.StorageFailure(message: "Local history must open before deletion can finish. Check the storage notice and retry.")
                    }
                    try await ContactResolver.shared.clearCache(deviceID: request.deviceID)
                    try await database.clearCache(deviceID: request.deviceID)
                    if request.deviceID == nil { try await maintenanceDisk.clearMigrationCopies() }
                    restoreSyncSummary()
                    if request.unpair {
                        request.phase = .forget
                        try await maintenanceDisk.save(request)
                        pendingMaintenance = request
                    }
                }
                if request.phase == .forget {
                    if let credential = pairingManager.credential {
                        guard credential.fingerprint == request.deviceID else {
                            throw SMSDatabase.StorageFailure(message: "The saved pairing changed. The new phone's credential has been kept.")
                        }
                        try pairingManager.unpair()
                    }
                    syncClient.configureSecurity(fingerprint: nil, deviceToken: nil)
                    deviceName = nil
                    messagesSynced = 0
                    lastSyncDate = nil
                }
                try await maintenanceDisk.finish()
                pendingMaintenance = nil
                maintenanceError = nil
                maintenanceNotice = request.unpair && forgettingWithoutPhone
                    ? "Phone removed from this Mac\(request.deleteLocal ? " and its local data removed" : ""). If you still have that phone, remove this Mac in its SMSync settings."
                    : request.unpair
                    ? (request.deleteLocal ? "Phone removed, along with its messages and contact names on this Mac." : "Phone removed. Its saved messages are still here.")
                    : "Local data removed. SMSync is paused until you choose Resume."
                connectionState = .disconnected
            } catch {
                let detail: String
                switch request.phase {
                case .revoke: detail = "Your phone hasn’t confirmed yet. Keep it on this Wi-Fi with SMSync running, then try again. If you no longer have it, or reset it, choose Forget Anyway."
                case .clear: detail = "Local deletion is unfinished. Some data may already be removed. Check disk space and folder access, then retry."
                case .forget: detail = "Your phone removed this Mac, but cleaning up here didn’t finish. Try again."
                }
                maintenanceError = detail
                connectionState = .error(detail)
            }
        }
    }

    func retryStorage(startFresh: Bool = false) {
        guard !isClearingHistory, !isRevokingAccess, !database.isOpening else { return }
        disconnect()
        wantsConnection = !maintenanceBlocked && (!showSetup || pairedDeviceID != nil)
            && !UserDefaults.standard.bool(forKey: "onboarding.paused")
        let revision = connectionRevision
        storageRetryTask = Task {
            defer { if connectionRevision == revision { storageRetryTask = nil } }
            // Store migration/opening belongs to the database and finishes safely even if we disconnect.
            if startFresh { await database.backUpAndStartFresh() } else { await database.retryOpen() }
            guard !Task.isCancelled, connectionRevision == revision else { return }
            if database.isReady {
                restoreSyncSummary()
                if maintenanceBlocked { retryMaintenance() }
                else if showSetup, !pairingManager.isPaired { offerPairing() }
                else if wantsConnection { startDiscovery() }
            }
        }
    }

    /// The phone no longer accepts this Mac. Messages stay; connecting again takes one scan.
    private func requirePairing() {
        removalPolicy = .ask
        do { try pairingManager.unpair() }
        catch { disconnect(); connectionState = .error(error.localizedDescription); return }
        syncClient.configureSecurity(fingerprint: nil, deviceToken: nil)
        restoreSyncSummary()
        disconnect()
        removedByPhone = true
    }

    /// Setup came back on screen, for example after its window was closed.
    func setupShown() {
        if showSetup, pairingOffer == nil, !pairingManager.isPaired { offerPairing() }
    }

    func unpair(expectedDeviceID: String, deleteLocalData: Bool = false) {
        guard pairedDeviceID == expectedDeviceID else {
            maintenanceNotice = "A different phone is connected now, so nothing was removed. Check it and try again."
            return
        }
        guard canUnpair, let credential = pairingManager.credential else { return }
        // Without an address, the unfinished operation offers to enter one or forget the phone.
        let host = currentDevice?.hostName ?? pairingManager.lastKnownHost
        beginMaintenance(LocalDataRequest(deviceID: credential.fingerprint, unpair: true,
            deleteLocal: deleteLocalData, host: host, port: currentDevice?.port ?? pairingManager.lastKnownPort,
            phase: .revoke))
    }
}
