import SwiftUI
import UserNotifications

/// One page. Everything here is a lasting choice; everyday actions are in the menus.
struct SettingsView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    @ObservedObject private var contacts = ContactResolver.shared
    @ObservedObject private var login = LoginItemManager.shared
    @ObservedObject private var notifications = MessageNotifications.shared
    @AppStorage("menuBarUnread") private var showsCount = true
    @State private var unpairTarget: SyncViewModel.PairedPhoneSummary?
    @State private var deletion: Deletion?

    private struct Deletion: Identifiable {
        /// Nil deletes everything, including archives and backups.
        let device: String?
        let name: String
        let count: Int
        var id: String { device ?? "everything" }
    }

    /// Every phone with something saved here.
    private var saved: [Deletion] {
        var counts: [String: Int] = [:]
        for conversation in database.conversations { if let id = conversation.deviceID { counts[id, default: 0] += conversation.messageCount } }
        let ids = contacts.deviceIDs.union(counts.keys).union(database.savedDeviceIDs).filter { $0.count == 64 && $0.allSatisfy(\.isHexDigit) }
        return ids.sorted { ($0 == viewModel.pairedDeviceID ? 0 : 1, $0) < ($1 == viewModel.pairedDeviceID ? 0 : 1, $1) }.map {
            Deletion(device: $0, name: $0 == viewModel.pairedDeviceID ? viewModel.phoneName : "An earlier phone (\($0.prefix(4)))", count: counts[$0] ?? 0)
        }
    }

    var body: some View {
        Form {
            Section { phone }
            Section {
                Toggle("Open at login", isOn: Binding(get: { login.requested }, set: login.setEnabled))
                    .disabled(!login.isAppBundle || login.busy)
                if login.state == .approvalRequired {
                    advice("macOS needs you to allow this.", "Open Login Items…") { login.openSystemSettings() }
                }
                if let error = login.errorMessage { Text(error).font(.callout).foregroundStyle(.secondary) }
                Toggle("Show unread count in the menu bar", isOn: $showsCount)
            }
            Section {
                Toggle(isOn: Binding(get: { notifications.enabled }, set: notifications.setEnabled)) {
                    Text("Notify me about new texts")
                    Text("Notifications never show the sender or the message.")
                }
                .disabled(!notifications.available || notifications.busy)
                if notifications.enabled, notifications.authorization == .denied {
                    advice("macOS is blocking notifications.", "Open Notification Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.smsync.mac") { NSWorkspace.shared.open(url) }
                    }
                }
                if let error = notifications.errorMessage { Text(error).font(.callout).foregroundStyle(.secondary) }
                Toggle("Add a Copy Code button to notifications", isOn: Binding(get: { notifications.offersCode }, set: notifications.setOffersCode))
                    .disabled(!notifications.available || !notifications.enabled)
            }
            Section { messages }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 480)
        .tint(ReaderTheme.outgoing)
        .onAppear { login.refresh(); notifications.refresh() }
        .unpairConfirmation(viewModel: viewModel, target: $unpairTarget)
        .alert(deletion.map { $0.device == nil ? "Delete all messages from this Mac?" : "Delete messages from \($0.name)?" } ?? "",
               isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { target in
            Button("Delete", role: .destructive) { viewModel.clearLocalHistory(deviceID: target.device) }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            Text((target.device == nil ? "This also deletes contact names, archived messages, and backups." : "This also deletes the contact names from that phone.")
                 + " Your phone isn’t changed. SMSync pauses, so nothing downloads again until you choose Resume.")
        }
    }

    @ViewBuilder private var phone: some View {
        StorageStatusView(viewModel: viewModel)
        if let paired = viewModel.pairedPhone {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.statusLine)
                    if let date = viewModel.lastSyncDate {
                        Text("Last checked \(date.formatted(.relative(presentation: .named)))").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(viewModel.canPause ? "Pause" : "Resume") {
                    if viewModel.canPause { viewModel.pauseSync() } else { viewModel.syncNow() }
                }
                .disabled(!viewModel.canPause && !viewModel.canSync)
                Button("Remove…") { unpairTarget = paired }.disabled(!viewModel.canUnpair)
                    .help("To use a different phone, remove this one first")
            }
        } else {
            HStack {
                Text("No phone connected")
                Spacer()
                Button("Connect Phone…") { viewModel.beginSetup(); MainWindowController.shared.show() }.disabled(viewModel.maintenanceBlocked)
            }
        }
    }

    @ViewBuilder private var messages: some View {
        let saved = saved, total = database.conversations.reduce(0) { $0 + $1.messageCount }
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Messages on this Mac")
                Text(total == 1 ? "1 message" : "\(total.formatted()) messages").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Group {
                if saved.count > 1 {
                    Menu("Delete") {
                        ForEach(saved) { item in Button("From \(item.name)…") { deletion = item } }
                        Divider()
                        Button("Everything…") { deletion = Deletion(device: nil, name: "", count: total) }
                    }.fixedSize()
                } else { Button("Delete…") { deletion = Deletion(device: nil, name: "", count: total) } }
            }
            .disabled(!viewModel.canManageLocalData)
        }
        if let warning = viewModel.contactWarning { Text(warning).font(.callout).foregroundStyle(.secondary) }
    }

    private func advice(_ text: String, _ button: String, action: @escaping () -> Void) -> some View {
        HStack {
            Label(text, systemImage: "exclamationmark.triangle").font(.callout)
            Spacer()
            Button(button, action: action)
        }
    }
}

private struct UnpairConfirmation: ViewModifier {
    @ObservedObject var viewModel: SyncViewModel
    @Binding var target: SyncViewModel.PairedPhoneSummary?

    func body(content: Content) -> some View {
        content.confirmationDialog("Remove \(target?.name ?? "this phone")?", isPresented: Binding(
            get: { target != nil }, set: { if !$0 { target = nil } }
        ), presenting: target) { phone in
            Button("Remove and Keep Messages") { viewModel.unpair(expectedDeviceID: phone.id) }
            Button("Remove and Delete Its Messages", role: .destructive) { viewModel.unpair(expectedDeviceID: phone.id, deleteLocalData: true) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("New texts stop coming to this Mac. Your phone needs to be on this Wi-Fi. Messages on the phone don’t change.")
        }
    }
}

extension View {
    func unpairConfirmation(viewModel: SyncViewModel, target: Binding<SyncViewModel.PairedPhoneSummary?>) -> some View {
        modifier(UnpairConfirmation(viewModel: viewModel, target: target))
    }
}
