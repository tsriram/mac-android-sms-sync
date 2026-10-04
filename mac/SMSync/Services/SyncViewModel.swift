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
    private var isPolling = false
    private var retryWorkItem: DispatchWorkItem?
    private var connectionRevision = UUID()
    @Published var isPairingInProgress = false
    @Published private(set) var isRevokingAccess = false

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

        discovery.$discoveredDevice
            .compactMap { $0 }
            .removeDuplicates { lhs, rhs in
                lhs.hostName == rhs.hostName && lhs.port == rhs.port
            }
            .sink { [weak self] device in
                self?.handleDeviceDiscovered(device)
            }
            .store(in: &cancellables)
    }

    func startDiscovery() {
        guard !isRevokingAccess else { return }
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
        guard !isRevokingAccess else { return }
        connectionRevision = UUID()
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
        let device = BonjourDiscovery.DiscoveredDevice(
            name: "Android Phone",
            hostName: host,
            port: 8484
        )
        stopDiscovery()
        handleDeviceDiscovered(device)
    }

    private func handleDeviceDiscovered(_ device: BonjourDiscovery.DiscoveredDevice) {
        guard currentDevice == nil || currentDevice?.hostName != device.hostName else { return }
        connectToDevice(device)
    }

    func startPairing() {
        guard currentDevice != nil else { return }
        connectionRevision = UUID()
        isPairingInProgress = false
        connectionState = .pairing
        pairingError = nil
        showPairingSheet = true
    }

    func cancelPairing() {
        connectionRevision = UUID()
        isPairingInProgress = false
        showPairingSheet = false
        pairingError = nil
        currentDevice = nil
        connectionState = .discovering
        startDiscovery()
    }

    func completePairing(code rawCode: String) {
        guard !isRevokingAccess, !isPairingInProgress, let device = currentDevice else { return }
        let code: PairingCode
        do { code = try PairingCode(rawCode) }
        catch { pairingError = error.localizedDescription; return }
        isPairingInProgress = true
        pairingError = nil
        let revision = connectionRevision
        let client = SMSSyncClient()
        client.configure(host: device.hostName, port: device.port)
        client.configureSecurity(fingerprint: code.fingerprint, deviceToken: nil)
        Task {
            var issuedToken: String?
            defer { client.cancel() }
            do {
                let response = try await client.initPairing(pin: code.pin)
                guard response.paired, let token = response.deviceToken,
                      PairingCredential(deviceToken: token, fingerprint: code.fingerprint).isValid else {
                    throw PairingFailure(message: response.error ?? "Pairing was rejected. Generate a new code on your phone.")
                }
                issuedToken = token
                try await MainActor.run {
                    guard self.connectionRevision == revision else { throw CancellationError() }
                    try self.pairingManager.completePairing(deviceToken: token, fingerprint: code.fingerprint, deviceName: device.name)
                    self.syncClient.configureSecurity(fingerprint: code.fingerprint, deviceToken: token)
                    self.isPairingInProgress = false
                    self.showPairingSheet = false
                    self.connectAndSync()
                }
            } catch {
                // A canceled UI or failed Keychain write must not leave a newly issued credential active.
                if let token = issuedToken {
                    client.configureSecurity(fingerprint: code.fingerprint, deviceToken: token)
                    try? await client.revokePairing()
                }
                await MainActor.run {
                    guard self.connectionRevision == revision else { return }
                    self.isPairingInProgress = false
                    self.pairingError = "Pairing failed: \(error.localizedDescription)"
                    self.showPairingSheet = true
                }
            }
        }
    }

    private struct PairingFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func connectAndSync() {
        guard !isRevokingAccess, pairingManager.isPaired else { return }
        guard let device = currentDevice else { return }
        connectionState = .syncing
        let revision = connectionRevision

        Task {
            do {
                let info = try await syncClient.fetchDeviceInfo()
                guard self.connectionRevision == revision else { return }
                await MainActor.run {
                    self.deviceName = info.deviceName
                }

                var allMessages: [SMSSyncClient.SMSMessageJSON] = []
                var offset = 0
                let limit = 500
                var hasMore = true

                while hasMore {
                    let response = try await syncClient.fetchAllSMS(offset: offset, limit: limit)
                    guard self.connectionRevision == revision else { return }
                    allMessages.append(contentsOf: response.messages)
                    hasMore = response.hasMore
                    offset += limit
                }

                guard self.connectionRevision == revision else { return }
                let count = allMessages.count
                await database.insertMessages(allMessages)
                guard self.connectionRevision == revision else { return }

                await MainActor.run {
                    self.messagesSynced = count
                    self.lastSyncDate = Date()
                    self.connectionState = .connected
                    self.pairingManager.saveLastKnown(host: device.hostName, port: device.port)
                }
                connectWebSocket(host: device.hostName, port: device.port)
                startReconnectPoll()
                await fetchContactsIfNeeded()
            } catch SMSSyncClient.SyncError.unauthorized {
                await MainActor.run { if self.connectionRevision == revision { self.requirePairing() } }
            } catch {
                guard self.connectionRevision == revision else { return }
                await MainActor.run {
                    self.connectionState = .error("Sync failed: \(error.localizedDescription)")
                }
                self.scheduleReconnectRetry()
            }
        }
    }

    private func scheduleReconnectRetry() {
        retryWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.pairingManager.isPaired else { return }
            self.currentDevice = nil
            self.startDiscovery()
        }
        retryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: workItem)
    }

    private func fetchContactsIfNeeded() async {
        guard ContactResolver.shared.phoneContactCount == 0 else { return }
        do {
            let contacts = try await syncClient.fetchContacts()
            await MainActor.run {
                ContactResolver.shared.setPhoneContacts(contacts.contacts)
            }
        } catch {
            print("Contact fetch failed: \(error.localizedDescription)")
        }
    }

    private func connectWebSocket(host: String, port: Int) {
        guard let token = pairingManager.deviceToken, let fingerprint = pairingManager.fingerprint else {
            requirePairing()
            return
        }
        let revision = connectionRevision
        webSocketManager.connect(host: host, port: port, deviceToken: token, fingerprint: fingerprint, onMessage: { [weak self] message in
            Task {
                guard let self, self.connectionRevision == revision else { return }
                await self.database.insertMessages([message])
                await MainActor.run {
                    if self.connectionRevision == revision { self.messagesSynced += 1 }
                }
            }
        }, onReconnected: { [weak self] in
            guard let self, self.connectionRevision == revision else { return }
            Task {
                let since = self.database.latestMessageDate()
                do {
                    let response = try await self.syncClient.fetchSMSSince(timestamp: since)
                    guard self.connectionRevision == revision, !response.messages.isEmpty else { return }
                    await self.database.insertMessages(response.messages)
                    await MainActor.run {
                        self.messagesSynced += response.messages.count
                    }
                } catch {
                    print("Reconnect catch-up failed: \(error.localizedDescription)")
                }
            }
        })
    }

    private func startReconnectPoll() {
        stopReconnectPoll()
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { await self.pollForNewMessages() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopReconnectPoll() {
        pollTimer?.invalidate()
        pollTimer = nil
        isPolling = false
    }

    private func pollForNewMessages() async {
        guard !isPolling, currentDevice != nil else { return }
        isPolling = true
        let revision = connectionRevision
        defer { if connectionRevision == revision { isPolling = false } }

        let since = database.latestMessageDate()
        do {
            let response = try await syncClient.fetchSMSSince(timestamp: since)
            guard self.connectionRevision == revision else { return }
            await MainActor.run {
                self.lastSyncDate = Date()
                // A successful poll proves the link is alive — reflect that.
                if case .connected = self.connectionState {
                    // already connected
                } else if case .syncing = self.connectionState {
                    // mid-sync, leave it alone
                } else {
                    self.connectionState = .connected
                }
            }
            if !response.messages.isEmpty {
                await database.insertMessages(response.messages)
                await MainActor.run {
                    self.messagesSynced = self.database.latestMessageCount()
                }
            }
        } catch SMSSyncClient.SyncError.unauthorized {
            await MainActor.run { if self.connectionRevision == revision { self.requirePairing() } }
        } catch {
            print("Poll failed: \(error.localizedDescription)")
        }
    }

    func disconnect() {
        connectionRevision = UUID()
        syncClient.cancel()
        isPairingInProgress = false
        retryWorkItem?.cancel()
        retryWorkItem = nil
        webSocketManager.disconnect()
        stopReconnectPoll()
        discovery.stopDiscovery()
        currentDevice = nil
        connectionState = .disconnected
    }

    func resetAfterCacheClear() {
        retryWorkItem?.cancel()
        retryWorkItem = nil
        messagesSynced = 0
        lastSyncDate = nil
        connectionState = .disconnected
        currentDevice = nil
        webSocketManager.disconnect()
        stopReconnectPoll()
        discovery.stopDiscovery()
        SMSDatabase.shared.refreshConversations()
    }

    private func requirePairing() {
        connectionRevision = UUID()
        retryWorkItem?.cancel()
        retryWorkItem = nil
        webSocketManager.disconnect()
        stopReconnectPoll()
        syncClient.configureSecurity(fingerprint: nil, deviceToken: nil)
        do { try pairingManager.unpair() }
        catch { connectionState = .error(error.localizedDescription); return }
        startPairing()
        pairingError = "This Mac is no longer authorized. Show a new pairing code on your phone."
    }

    func unpair() {
        guard !isRevokingAccess else { return }
        guard let credential = pairingManager.credential,
              let host = currentDevice?.hostName ?? pairingManager.lastKnownHost else { return }
        let client = SMSSyncClient()
        client.configure(host: host, port: currentDevice?.port ?? pairingManager.lastKnownPort)
        client.configureSecurity(fingerprint: credential.fingerprint, deviceToken: credential.deviceToken)
        disconnect()
        isRevokingAccess = true
        connectionState = .error("Revoking this Mac’s access…")
        Task {
            defer { client.cancel() }
            do {
                try await client.revokePairing()
                try await MainActor.run {
                    try self.pairingManager.unpair()
                    self.syncClient.configureSecurity(fingerprint: nil, deviceToken: nil)
                    self.deviceName = nil
                    self.isRevokingAccess = false
                    self.connectionState = .disconnected
                }
            } catch {
                await MainActor.run {
                    self.isRevokingAccess = false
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
