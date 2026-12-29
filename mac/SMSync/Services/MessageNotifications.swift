import AppKit
import Combine
import UserNotifications

@MainActor
final class MessageNotifications: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = MessageNotifications()
    struct Eligibility { let date: Date; let revision: UUID }
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "notifications.enabled")
    @Published private(set) var sound = UserDefaults.standard.bool(forKey: "notifications.sound")
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    @Published private(set) var busy = false
    @Published private(set) var errorMessage: String?
    let available = Bundle.main.bundleURL.pathExtension.lowercased() == "app"
        && Bundle.main.bundleIdentifier == "com.smsync.mac"
    private let identifier = "smsync.saved-messages"
    private var center: UNUserNotificationCenter?
    private var activated: AnyCancellable?
    private var settingsTask: Task<Void, Never>?
    private var deliveryTask: Task<Void, Never>?
    private var pending = 0
    private var revision = UUID()
    private var enabledSince = Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: "notifications.enabledSince"))
    @Published private(set) var offersCode = UserDefaults.standard.bool(forKey: "notifications.offerCode")
    // Kept only in memory: the notification itself never contains the code.
    private var code: (value: String, expires: Date)?
    private static let codeCategory = "smsync.code"
    private nonisolated static let copyAction = "smsync.copy-code"

    private override init() {
        super.init()
        guard available else { return }
        center = UNUserNotificationCenter.current()
        center?.delegate = self
        center?.setNotificationCategories([UNNotificationCategory(identifier: Self.codeCategory, actions: [
            // Requires an unlocked Mac, so a code cannot be copied from the lock screen.
            UNNotificationAction(identifier: Self.copyAction, title: "Copy Code", options: [.authenticationRequired])
        ], intentIdentifiers: [])])
        activated = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.clearNotifications(); self?.refresh() }
        refresh()
    }

    func refresh() {
        guard let center, settingsTask == nil else { return }
        busy = true
        settingsTask = Task {
            defer { busy = false; settingsTask = nil }
            authorization = await center.notificationSettings().authorizationStatus
        }
    }

    func setEnabled(_ value: Bool) {
        guard let center, !busy else { return }
        clearNotifications()
        enabledSince = Date()
        UserDefaults.standard.set(enabledSince.timeIntervalSince1970, forKey: "notifications.enabledSince")
        enabled = value
        UserDefaults.standard.set(value, forKey: "notifications.enabled")
        errorMessage = nil
        guard value else { return }
        busy = true
        settingsTask = Task {
            defer { busy = false; settingsTask = nil }
            do {
                if await center.notificationSettings().authorizationStatus == .notDetermined {
                    _ = try await center.requestAuthorization(options: [.alert, .sound])
                }
                authorization = await center.notificationSettings().authorizationStatus
            } catch {
                errorMessage = "Could not request notification permission. Check SMSync in System Settings → Notifications."
            }
        }
    }

    func setSound(_ value: Bool) {
        sound = value
        UserDefaults.standard.set(value, forKey: "notifications.sound")
    }

    func setOffersCode(_ value: Bool) {
        offersCode = value
        code = nil
        UserDefaults.standard.set(value, forKey: "notifications.offerCode")
    }

    func eligibility(since baseline: Date?) -> Eligibility? {
        guard enabled, available, let baseline, !NSApp.isActive else { return nil }
        return Eligibility(date: max(baseline, enabledSince), revision: revision)
    }

    func recordSaved(_ arrivals: SMSDatabase.Arrivals, eligibility: Eligibility) {
        guard arrivals.count > 0, enabled, revision == eligibility.revision, !NSApp.isActive else { return }
        pending = min(99, pending + arrivals.count)
        if offersCode, let found = arrivals.latest.flatMap(OTPDetector.otp) {
            code = (found, Date().addingTimeInterval(600))
        }
        scheduleDelivery()
    }

    private func scheduleDelivery() {
        guard deliveryTask == nil, pending > 0, enabled, let center else { return }
        let ticket = revision
        deliveryTask = Task {
            defer {
                deliveryTask = nil
                if pending > 0 { scheduleDelivery() }
            }
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                guard ticket == revision, enabled, !NSApp.isActive else { pending = 0; return }
                pending = 0
                let settings = await center.notificationSettings()
                try Task.checkCancellation()
                guard ticket == revision, enabled, !NSApp.isActive else { return }
                authorization = settings.authorizationStatus
                guard authorization == .authorized || authorization == .provisional else { return }
                let content = UNMutableNotificationContent()
                content.title = "SMSync"
                content.body = "New messages are saved on your Mac. Open SMSync to read them."
                if sound { content.sound = .default }
                if let code, code.expires > Date() { content.categoryIdentifier = Self.codeCategory }
                // The notification payload contains no sender, address, body, code, count, or device identity.
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
                if ticket != revision || !enabled || NSApp.isActive || Task.isCancelled {
                    center.removeDeliveredNotifications(withIdentifiers: [identifier])
                }
            } catch is CancellationError { }
            catch {
                if ticket == revision { errorMessage = "Could not show a notification. Your messages remain saved in SMSync." }
            }
        }
    }

    func clearNotifications() {
        revision = UUID()
        pending = 0
        code = nil
        deliveryTask?.cancel()
        center?.removePendingNotificationRequests(withIdentifiers: [identifier])
        center?.removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == Self.copyAction {
            Task { @MainActor in
                if let code, code.expires > Date() {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code.value, forType: .string)
                } else { MainWindowController.shared.show() } // Expired, or SMSync was restarted.
                clearNotifications()
                completionHandler()
            }
            return
        }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              response.notification.request.identifier == "smsync.saved-messages" else { completionHandler(); return }
        Task { @MainActor in
            MainWindowController.shared.show()
            clearNotifications()
            completionHandler()
        }
    }
}
