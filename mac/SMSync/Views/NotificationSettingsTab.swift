import SwiftUI
import UserNotifications

struct NotificationSettingsTab: View {
    @ObservedObject private var notifications = MessageNotifications.shared
    @State private var settingsError = false

    private var status: String {
        guard notifications.available else { return "Notifications require the installed SMSync app." }
        switch notifications.authorization {
        case .notDetermined: return "Permission has not been requested. Enable notifications to ask macOS."
        case .denied: return "Blocked by macOS. Allow SMSync in System Settings → Notifications."
        case .authorized: return "Allowed by macOS. Focus and system alert settings can still silence notifications."
        case .provisional: return "macOS allows quiet delivery. Review alert settings in System Settings."
        case .ephemeral: return "macOS has granted temporary notification permission."
        @unknown default: return "Check SMSync’s notification permission in System Settings."
        }
    }

    var body: some View {
        Form {
            Section("Notifications") {
                Toggle("Notify me about newly saved messages", isOn: Binding(
                    get: { notifications.enabled }, set: notifications.setEnabled
                )).disabled(!notifications.available || notifications.busy)
                Toggle("Play a sound", isOn: Binding(get: { notifications.sound }, set: notifications.setSound))
                    .disabled(!notifications.available || !notifications.enabled)
                Toggle("Offer to copy verification codes", isOn: Binding(get: { notifications.offersCode }, set: notifications.setOffersCode))
                    .disabled(!notifications.available || !notifications.enabled)
                if notifications.busy { ProgressView("Checking permission…").controlSize(.small) }
                Text(status).font(.caption).foregroundStyle(.secondary)
                if notifications.enabled && notifications.authorization == .notDetermined {
                    Button("Request Permission") { notifications.setEnabled(true) }.disabled(notifications.busy)
                }
                if let error = notifications.errorMessage { Text(error).font(.caption).foregroundStyle(.red) }
                Button("Open System Settings…") {
                    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences"),
                          NSWorkspace.shared.open(url) else { settingsError = true; return }
                }
                Button("Refresh Permission") { notifications.refresh() }
                    .disabled(!notifications.available || notifications.busy)
            }
            Section("Notification Privacy") {
                Text("Alerts never include sender names, phone numbers, message text, or verification codes. Open SMSync to read your messages. If you turn on copying, an alert for a message with a code has a Copy Code button; the code itself is never shown.")
                Text("Initial imports and old history are silent. Alerts appear when new, unread messages are saved while SMSync is in the background, including texts that arrived while your phone was out of reach.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Clear SMSync Notifications") { notifications.clearNotifications() }
                    .disabled(!notifications.available)
                Text("Disabling alerts or pausing sync also clears SMSync alerts. Saved messages and pairing are unchanged. Use Storage settings to remove local data.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { notifications.refresh() }
        .alert("Could Not Open System Settings", isPresented: $settingsError) {
            Button("OK") {}
        } message: { Text("Open System Settings from the Apple menu, then choose Notifications → SMSync.") }
    }
}
