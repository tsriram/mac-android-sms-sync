import AppKit
import Combine
import ServiceManagement

/// One app-owned, serialized operation survives Settings closing. No preference
/// duplicates macOS's registration state, and refresh never registers the app.
@MainActor
final class LoginItemManager: ObservableObject {
    static let shared = LoginItemManager()

    enum State {
        case unregistered, enabled, approvalRequired, notFound, unavailable, unknown
    }
    private enum Action { case refresh, enable, disable }
    @Published private(set) var state: State = .unavailable
    @Published private(set) var busy = false
    @Published private(set) var errorMessage: String?
    private let worker = DispatchQueue(label: "com.smsync.login-item", qos: .userInitiated)
    private var activation: AnyCancellable?
    private var refreshPending = false
    let isAppBundle = Bundle.main.bundleURL.pathExtension.lowercased() == "app"
        && Bundle.main.bundleIdentifier == "com.smsync.mac"

    var requested: Bool { state == .enabled || state == .approvalRequired }

    private init() {
        activation = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    func refresh() {
        guard isAppBundle else { return }
        if busy { refreshPending = true; return }
        perform(.refresh)
    }

    func setEnabled(_ enabled: Bool) {
        guard isAppBundle, !busy else { return }
        errorMessage = nil
        perform(enabled ? .enable : .disable)
    }

    func dismissError() { errorMessage = nil }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }

    private func perform(_ action: Action) {
        busy = true
        worker.async { [self] in
            let service = SMAppService.mainApp
            var failed = false
            do {
                switch action {
                case .refresh: break
                case .enable:
                    if service.status != .enabled && service.status != .requiresApproval {
                        try service.register()
                    }
                case .disable:
                    if service.status != .notRegistered { try service.unregister() }
                }
            } catch { failed = true }
            let status = service.status
            let mapped: State
            switch status {
            case .notRegistered: mapped = .unregistered
            case .enabled: mapped = .enabled
            case .requiresApproval: mapped = .approvalRequired
            case .notFound: mapped = .notFound
            @unknown default: mapped = .unknown
            }
            let didFail = failed
            Task { @MainActor in
                if state != mapped { errorMessage = nil }
                state = mapped
                busy = false
                if didFail {
                    errorMessage = "macOS could not change this login item. Check Login Items in System Settings and try again from the installed SMSync app."
                }
                if refreshPending {
                    refreshPending = false
                    refresh()
                }
            }
        }
    }
}
