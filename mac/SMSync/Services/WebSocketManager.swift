import Foundation
import Combine

@MainActor
class WebSocketManager: ObservableObject {
    @Published private(set) var isConnected = false
    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var pingDeadline: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var generation = UUID()
    private var reconnectAttempt = 0
    private var onMessageReceived: ((SMSSyncClient.SMSMessageJSON) -> Void)?
    private var onReconnected: (() -> Void)?
    private var onSyncRequired: (() -> Void)?
    private var deviceToken: String?
    private var fingerprint: String?
    private(set) var host: String?
    private(set) var port: Int?

    func connect(host: String, port: Int, deviceToken: String, fingerprint: String,
                 onMessage: @escaping (SMSSyncClient.SMSMessageJSON) -> Void,
                 onReconnected: (() -> Void)? = nil,
                 onSyncRequired: (() -> Void)? = nil) {
        disconnect()
        self.host = host
        self.port = port
        self.deviceToken = deviceToken
        self.fingerprint = fingerprint
        onMessageReceived = onMessage
        self.onReconnected = onReconnected
        self.onSyncRequired = onSyncRequired
        openSocket()
    }

    private func openSocket() {
        closeTransport()
        guard let host, let port, let deviceToken, let fingerprint,
              PhoneIdentity.validFingerprint(fingerprint) else { return }
        guard let url = PhoneEndpoint.url(scheme: "wss", host: host, port: port, path: "/ws") else { return }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")
        let session = PinnedSessionDelegate.webSocketSession(fingerprint: fingerprint)
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 64 * 1024
        self.session = session
        socket = task
        let ticket = generation
        task.resume()
        receiveTask = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let message = try await task.receive()
                    guard let self, self.isCurrent(task, ticket) else { return }
                    self.confirmConnection()
                    switch message {
                    case .string(let text): self.handleMessage(Data(text.utf8))
                    case .data(let data): self.handleMessage(data)
                    @unknown default: break
                    }
                }
            } catch {
                guard let self, self.isCurrent(task, ticket), !Task.isCancelled else { return }
                self.connectionFailed()
            }
        }
        pingTask = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    self?.pingDeadline = Task { [weak self] in
                        do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
                        guard let self, self.isCurrent(task, ticket) else { return }
                        self.connectionFailed()
                    }
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        task.sendPing { error in
                            if let error { continuation.resume(throwing: error) }
                            else { continuation.resume() }
                        }
                    }
                    guard let self, self.isCurrent(task, ticket) else { return }
                    self.pingDeadline?.cancel(); self.pingDeadline = nil
                    self.confirmConnection()
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                }
            } catch {
                guard let self, self.isCurrent(task, ticket), !Task.isCancelled else { return }
                self.connectionFailed()
            }
        }
    }

    private func isCurrent(_ task: URLSessionWebSocketTask, _ ticket: UUID) -> Bool {
        generation == ticket && socket === task
    }

    private func confirmConnection() {
        guard !isConnected else { return }
        reconnectAttempt = 0
        isConnected = true
        onReconnected?()
    }

    private func connectionFailed() {
        closeTransport()
        guard host != nil else { return }
        let ticket = generation
        let delay = min(60.0, 2.0 * pow(2.0, Double(min(reconnectAttempt, 5)))) * Double.random(in: 0.8...1.0)
        reconnectAttempt = min(reconnectAttempt + 1, 6)
        reconnectTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            guard let self, self.generation == ticket, !Task.isCancelled else { return }
            self.reconnectTask = nil
            self.openSocket()
        }
    }

    private func closeTransport() {
        generation = UUID()
        receiveTask?.cancel(); receiveTask = nil
        pingTask?.cancel(); pingTask = nil
        pingDeadline?.cancel(); pingDeadline = nil
        reconnectTask?.cancel(); reconnectTask = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        session?.invalidateAndCancel(); session = nil
        isConnected = false
    }

    func disconnect() {
        reconnectAttempt = 0
        closeTransport()
        host = nil; port = nil
        deviceToken = nil; fingerprint = nil
        onMessageReceived = nil; onReconnected = nil; onSyncRequired = nil
    }

    private func handleMessage(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = json["event"] as? String else { return }
        if event == "sync_required" { onSyncRequired?(); return }
        if event == "new_sms", let value = json["data"],
           let bytes = try? JSONSerialization.data(withJSONObject: value),
           let message = try? JSONDecoder().decode(SMSSyncClient.SMSMessageJSON.self, from: bytes) {
            onMessageReceived?(message)
        }
    }
}
