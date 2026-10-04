import Foundation
import Combine

@MainActor
class SyncViewModel: ObservableObject {
    static let shared = SyncViewModel()

    @Published var connectionState: ConnectionState = .disconnected
    @Published var deviceName: String?
    @Published var lastSyncDate: Date?
    @Published var messagesSynced: Int = 0
    @Published var showPairingSheet = false
    @Published var generatedPin: String?
    @Published var pairingError: String?
    @Published var errorMessage: String?

    enum ConnectionState {
        case disconnected
        case discovering
        case discovered(BonjourDiscovery.DiscoveredDevice)
        case pairing
        case connected
        case syncing
        case error(String)
    }

    private let discovery = BonjourDiscovery()
    private let syncClient = SMSSyncClient()
    private let webSocketManager = WebSocketManager()
    private let pairingManager = PairingManager()
    private let database = SMSDatabase.shared
    private var cancellables = Set<AnyCancellable>()

    private var currentDevice: BonjourDiscovery.DiscoveredDevice?
    private var pollTimer: Timer?
    private var wantsConnection = true
    private var pairingTask: Task<Void, Never>?
    private var pairingClient: SMSSyncClient?
    private var cleanupTasks: [UUID: Task<Void, Never>] = [:]
    private var clearTask: Task<Void, Never>?
    private var storageRetryTask: Task<Void, Never>?
    private var revocationTask: Task<Void, Never>?
    private var syncTask: Task<Void, Never>?
    private var socketRevision: UUID?
    private var writeSession = SMSDatabase.SyncSession()
    private var retryWorkItem: DispatchWorkItem?
    private var connectionRevision = UUID()
    @Published var isPairingInProgress = false
    @Published private(set) var isRevokingAccess = false
    @Published private(set) var isClearingHistory = false

    var isConnected: Bool {
        if case .connected = connectionState { return true }
        if case .syncing = connectionState { return true }
        if case .pairing = connectionState { return true }
        return false
    }

    init() {
        do { try pairingManager.checkPairingStatus() }
        catch { errorMessage = error.localizedDescription }
        syncClient.configureSecurity(fingerprint: pairingManager.fingerprint, deviceToken: pairingManager.deviceToken)

        database.$storageError.compactMap { $0 }.sink { [weak self] message in
            guard let self else { return }
            self.disconnect()
            self.connectionState = .error(message)
        }.store(in: &cancellables)
        database.$isReady.filter { $0 }.prefix(1).sink { [weak self] _ in
            // Defer until @Published has stored the new value.
            guard let self else { return }
            let revision = self.connectionRevision
            Task { @MainActor [weak self] in
                guard let self, self.wantsConnection, self.connectionRevision == revision else { return }
                self.startDiscovery()
            }
        }.store(in: &cancellables)

        discovery.$discoveredDevice
            .compactMap { $0 }
            .sink { [weak self] device in
                self?.handleDeviceDiscovered(device)
            }
            .store(in: &cancellables)
    }

    func startDiscovery() {
        wantsConnection = true
        guard !isRevokingAccess, !isClearingHistory, database.isReady else { return }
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
        guard currentDevice == nil,
              let host = pairingManager.lastKnownHost else { return }

        let device = BonjourDiscovery.DiscoveredDevice(
            name: pairingManager.pairedDeviceName ?? "Android Phone",
            hostName: host,
            port: pairingManager.lastKnownPort
        )
        connectToDevice(device)
    }

    private func connectToDevice(_ device: BonjourDiscovery.DiscoveredDevice) {
        guard !isRevokingAccess, !isClearingHistory, database.isReady else { return }
        disconnectSyncWork()
        currentDevice = device
        syncClient.configureSecurity(fingerprint: pairingManager.fingerprint, deviceToken: pairingManager.deviceToken)
        connectionState = .discovered(device)
        deviceName = device.name
        syncClient.configure(host: device.hostName, port: device.port)

        if pairingManager.isPaired {
            connectAndSync()
        } else {
            startPairing()
        }
    }

    func stopDiscovery() {
        discovery.stopDiscovery()
    }

    func connectManually(to host: String) {
        guard !host.isEmpty else { return }
        wantsConnection = true
        let device = BonjourDiscovery.DiscoveredDevice(
            name: "Android Phone",
            hostName: host,
            port: 8484
        )
        stopDiscovery()
        handleDeviceDiscovered(device)
    }

    private func handleDeviceDiscovered(_ device: BonjourDiscovery.DiscoveredDevice) {
        guard wantsConnection,
              currentDevice == nil || currentDevice?.hostName != device.hostName || currentDevice?.port != device.port else { return }
        connectToDevice(device)
    }

    func startPairing() {
        guard currentDevice != nil else { return }
        disconnectSyncWork()
        isPairingInProgress = false
        connectionState = .pairing
        pairingError = nil
        showPairingSheet = true
    }

    func cancelPairing() { disconnect() }

    func completePairing(code rawCode: String) {
        guard wantsConnection, !isRevokingAccess, !isClearingHistory, database.isReady,
              !isPairingInProgress, let device = currentDevice else { return }
        let code: PairingCode
        do { code = try PairingCode(rawCode) }
        catch { pairingError = error.localizedDescription; return }
        isPairingInProgress = true
        pairingError = nil
        let revision = connectionRevision
        let client = SMSSyncClient()
        client.configure(host: device.hostName, port: device.port)
        client.configureSecurity(fingerprint: code.fingerprint, deviceToken: nil)
        pairingClient = client
        pairingTask = Task {
            var issuedToken: String?
            defer {
                client.cancel()
                if connectionRevision == revision { pairingTask = nil; pairingClient = nil }
            }
            do {
                let response = try await client.initPairing(pin: code.pin)
                guard response.paired, let token = response.deviceToken,
                      PairingCredential(deviceToken: token, fingerprint: code.fingerprint).isValid else {
                    throw PairingFailure(message: response.error ?? "Pairing was rejected. Generate a new code on your phone.")
                }
                issuedToken = token
                try await MainActor.run {
                    try Task.checkCancellation()
                    guard self.connectionRevision == revision, self.wantsConnection else { throw CancellationError() }
                    try self.pairingManager.completePairing(deviceToken: token, fingerprint: code.fingerprint, deviceName: device.name)
                    self.syncClient.configureSecurity(fingerprint: code.fingerprint, deviceToken: token)
                    self.isPairingInProgress = false
                    self.showPairingSheet = false
                    self.connectAndSync()
                }
            } catch {
                // Best-effort cleanup when a canceled UI or failed Keychain write abandons a known token.
                if let token = issuedToken {
                    revokeAbandonedToken(token, fingerprint: code.fingerprint, device: device)
                }
                await MainActor.run {
                    guard self.connectionRevision == revision, !Task.isCancelled else { return }
                    self.isPairingInProgress = false
                    self.pairingError = "Pairing failed: \(error.localizedDescription)"
                    self.showPairingSheet = true
                }
            }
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

    private struct PairingFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func connectAndSync() {
        guard wantsConnection, !isRevokingAccess, !isClearingHistory, database.isReady, pairingManager.isPaired, syncTask == nil,
              let device = currentDevice, let identity = pairingManager.fingerprint else { return }
        let revision = connectionRevision
        if !isConnected { connectionState = .syncing }
        if pollTimer == nil { startReconnectPoll() }
        let writer = writeSession
        syncTask = Task {
            defer { if connectionRevision == revision { syncTask = nil } }
            do {
                let info = try await syncClient.fetchDeviceInfo()
                try Task.checkCancellation()
                guard connectionRevision == revision else { return }
                guard info.syncProtocol == 2 else { throw SMSSyncClient.SyncError.incompatibleProtocol }
                deviceName = info.deviceName
                if socketRevision != revision {
                    connectWebSocket(host: device.hostName, port: device.port)
                    socketRevision = revision
                }
                let checkpoint = try await database.checkpoint(for: identity, session: writer)
                var after = checkpoint?.after ?? 0
                var upper = checkpoint?.upper
                while true {
                    try Task.checkCancellation()
                    guard connectionRevision == revision else { return }
                    let page = try await syncClient.fetchSyncPage(after: after, upper: upper)
                    try Task.checkCancellation()
                    guard connectionRevision == revision else { return }
                    try await database.applySyncPage(page, deviceID: identity, session: writer)
                    guard connectionRevision == revision else { return }
                    messagesSynced = try database.latestMessageCount(deviceID: identity)
                    if !page.hasMore { break }
                    after = page.next
                    upper = page.upper
                }
                try Task.checkCancellation()
                guard connectionRevision == revision else { return }
                retryWorkItem?.cancel()
                retryWorkItem = nil
                lastSyncDate = Date()
                connectionState = .connected
                pairingManager.saveLastKnown(host: device.hostName, port: device.port)
                await fetchContactsIfNeeded(revision: revision)
            } catch is CancellationError {
                // A committed page keeps its checkpoint; an unfinished page is retried.
            } catch let error as SMSDatabase.StorageFailure {
                if connectionRevision == revision { disconnect(); connectionState = .error(error.localizedDescription) }
            } catch SMSSyncClient.SyncError.unauthorized {
                if connectionRevision == revision { requirePairing() }
            } catch SMSSyncClient.SyncError.incompatibleProtocol {
                guard connectionRevision == revision else { return }
                stopReconnectPoll()
                connectionState = .error(SMSSyncClient.SyncError.incompatibleProtocol.localizedDescription)
            } catch {
                guard connectionRevision == revision else { return }
                connectionState = .error("Sync interrupted: \(error.localizedDescription) Saved progress will resume.")
                scheduleReconnectRetry()
            }
        }
    }

    private func scheduleReconnectRetry() {
        retryWorkItem?.cancel()
        let revision = connectionRevision
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.connectionRevision == revision, self.wantsConnection,
                  self.pairingManager.isPaired else { return }
            self.currentDevice = nil
            self.startDiscovery()
        }
        retryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: workItem)
    }

    private func fetchContactsIfNeeded(revision: UUID) async {
        guard ContactResolver.shared.phoneContactCount == 0 else { return }
        do {
            let contacts = try await syncClient.fetchContacts()
            try Task.checkCancellation()
            guard connectionRevision == revision, wantsConnection else { return }
            ContactResolver.shared.setPhoneContacts(contacts.contacts)
        } catch {
            // Contact loading is optional. A canceled response must never repopulate the cache.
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
                self.connectAndSync()
            }, onReconnected: { [weak self] in
                guard let self, self.connectionRevision == revision else { return }
                self.connectAndSync()
            }, onSyncRequired: { [weak self] in
                guard let self, self.connectionRevision == revision else { return }
                self.connectAndSync()
            })
    }

    private func startReconnectPoll() {
        stopReconnectPoll()
        let revision = connectionRevision
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                guard self.connectionRevision == revision, self.wantsConnection else { return }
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
        connectionRevision = UUID()
        retryWorkItem?.cancel(); retryWorkItem = nil
        storageRetryTask?.cancel(); storageRetryTask = nil
        pairingTask?.cancel(); pairingTask = nil
        pairingClient?.cancel(); pairingClient = nil
        syncClient.cancel()
        isPairingInProgress = false
        writeSession.invalidate()
        writeSession = SMSDatabase.SyncSession()
        syncTask?.cancel()
        syncTask = nil
        socketRevision = nil
        webSocketManager.disconnect()
        stopReconnectPoll()
    }

    func disconnect() {
        wantsConnection = false
        disconnectSyncWork()
        showPairingSheet = false
        pairingError = nil
        discovery.stopDiscovery()
        currentDevice = nil
        connectionState = .disconnected
    }

    func clearLocalHistory() {
        guard !isClearingHistory, !isRevokingAccess, database.isReady else { return }
        disconnect()
        isClearingHistory = true
        let revision = connectionRevision
        clearTask = Task {
            defer { isClearingHistory = false; clearTask = nil }
            do {
                try await database.clearCache()
                messagesSynced = 0
                lastSyncDate = nil
            } catch {
                if connectionRevision == revision { connectionState = .error(error.localizedDescription) }
            }
        }
    }

    func retryStorage() {
        guard !isClearingHistory, !isRevokingAccess, !database.isOpening else { return }
        disconnect()
        wantsConnection = true
        let revision = connectionRevision
        storageRetryTask = Task {
            defer { if connectionRevision == revision { storageRetryTask = nil } }
            // Store migration/opening belongs to the database and finishes safely even if we disconnect.
            await database.retryOpen()
            guard !Task.isCancelled, connectionRevision == revision, wantsConnection else { return }
            if database.isReady { startDiscovery() }
        }
    }

    private func requirePairing() {
        disconnectSyncWork()
        syncClient.configureSecurity(fingerprint: nil, deviceToken: nil)
        do { try pairingManager.unpair() }
        catch { connectionState = .error(error.localizedDescription); return }
        startPairing()
        pairingError = "This Mac is no longer authorized. Show a new pairing code on your phone."
    }

    func unpair() {
        guard !isRevokingAccess, !isClearingHistory else { return }
        guard let credential = pairingManager.credential,
              let host = currentDevice?.hostName ?? pairingManager.lastKnownHost else { return }
        let client = SMSSyncClient()
        client.configure(host: host, port: currentDevice?.port ?? pairingManager.lastKnownPort)
        client.configureSecurity(fingerprint: credential.fingerprint, deviceToken: credential.deviceToken)
        disconnect()
        isRevokingAccess = true
        connectionState = .error("Revoking this Mac’s access…")
        let revision = connectionRevision
        revocationTask = Task {
            defer { client.cancel(); revocationTask = nil; isRevokingAccess = false }
            do {
                try await client.revokePairing()
                try await MainActor.run {
                    guard self.pairingManager.credential == credential else { throw CancellationError() }
                    try self.pairingManager.unpair()
                    self.syncClient.configureSecurity(fingerprint: nil, deviceToken: nil)
                    self.deviceName = nil
                    if self.connectionRevision == revision { self.connectionState = .disconnected }
                }
            } catch {
                await MainActor.run {
                    guard self.connectionRevision == revision else { return }
                    self.connectionState = .error("Could not finish unpairing. Keep your phone online and retry, or remove all Macs on the phone.")
                    self.errorMessage = self.connectionStateMessage
                }
            }
        }
    }

    var connectionStateMessage: String {
        if case .error(let message) = connectionState { return message }
        return ""
    }
}
