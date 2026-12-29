import SwiftUI

struct LocalDataView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    @ObservedObject private var contacts = ContactResolver.shared
    @Environment(\.dismiss) private var dismiss
    @State private var target: SavedPhone?
    @State private var confirmDelete = false

    private struct SavedPhone: Identifiable {
        let id: String
        let title: String
        let messageCount: Int
        let contactCount: Int
        let lastMessage: Date?
    }

    private var phones: [SavedPhone] {
        let grouped = Dictionary(grouping: database.conversations.filter { $0.deviceID != nil }, by: { $0.deviceID! })
        var ids = contacts.deviceIDs.union(grouped.keys).union(database.savedDeviceIDs)
        if let paired = viewModel.pairedDeviceID { ids.insert(paired) }
        return ids.filter { $0.count == 64 && $0.allSatisfy({ $0.isHexDigit }) }.sorted().map { id in
            let conversations = grouped[id] ?? []
            return SavedPhone(id: id,
                title: id == viewModel.pairedDeviceID ? (viewModel.deviceName ?? "Paired phone") : "Previously paired phone",
                messageCount: conversations.reduce(0) { $0 + $1.messageCount },
                contactCount: contacts.contactCount(deviceID: id),
                lastMessage: conversations.map(\.lastMessageDate).max())
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Local Data").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Remove saved data for a phone without changing its pairing or the messages on the phone. Sync pauses after deletion.")
                .foregroundStyle(.secondary)
            MaintenanceStatusView(viewModel: viewModel)
            if phones.isEmpty {
                Text("No saved phone data.").foregroundStyle(.secondary)
                Spacer()
            } else {
                List(phones) { phone in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(phone.title).font(.headline)
                            Text("Identity: \(phone.id.prefix(12))…")
                                .font(.caption.monospaced()).textSelection(.enabled)
                                .help(phone.id)
                            Text("\(phone.messageCount.formatted()) messages · \(phone.contactCount.formatted()) contact numbers")
                                .font(.caption)
                            if let date = phone.lastMessage {
                                Text("Latest message: \(date.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Delete…", role: .destructive) {
                            target = phone
                            confirmDelete = true
                        }
                        .disabled(!viewModel.canManageLocalData)
                        .accessibilityLabel("Delete saved data for \(phone.title), identity \(phone.id.prefix(12))")
                    }.padding(.vertical, 6)
                }
            }
            Text("Legacy archives and migration recovery copies can contain data from multiple phones. Use Clear All Local Data in Settings → Storage to remove them along with all saved phone data.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(minWidth: 420, idealWidth: 550, maxWidth: 760, minHeight: 360, idealHeight: 470, maxHeight: 620)
        .alert("Delete this phone’s local data?", isPresented: $confirmDelete, presenting: target) { phone in
            Button("Delete Data", role: .destructive) { viewModel.clearLocalHistory(deviceID: phone.id) }
            Button("Cancel", role: .cancel) {}
        } message: { phone in
            Text("Remove \(phone.messageCount.formatted()) saved messages, contact names, and sync progress for \(phone.title) (\(phone.id.prefix(12))…). Other phones, legacy archives, and recovery copies are kept. Pairing is kept. Sync Now can download this phone’s data again.")
        }
    }
}

struct MaintenanceStatusView: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var retryAddress = ""
    @State private var confirmForget = false

    var body: some View {
        if let error = viewModel.maintenanceError {
            VStack(alignment: .leading, spacing: 8) {
                Label("Local data operation needs attention", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(error).font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("Retry Operation") { viewModel.retryMaintenance() }
                    .disabled(viewModel.isClearingHistory || viewModel.isRevokingAccess)
                if viewModel.maintenanceUnreadable {
                    Button("Discard Unfinished Operation") { viewModel.discardUnreadableMaintenance() }
                }
                if viewModel.pendingMaintenance?.phase == .revoke {
                    HStack {
                        Button("Forget Anyway…", role: .destructive) { confirmForget = true }
                        Button("Keep Pairing") { viewModel.cancelUnpair() }
                    }
                    .disabled(viewModel.isRevokingAccess)
                    DisclosureGroup("Phone address changed?") {
                        TextField("Address shown on your phone", text: $retryAddress)
                            .textFieldStyle(.roundedBorder)
                        Button("Retry at Address") { viewModel.retryMaintenance(at: retryAddress) }
                            .disabled(retryAddress.isEmpty || viewModel.isRevokingAccess)
                    }
                }
            }
            .padding(10)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .alert("Forget this phone without its confirmation?", isPresented: $confirmForget) {
                Button("Forget Phone", role: .destructive) { viewModel.forgetPhoneWithoutConfirmation() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This Mac deletes its pairing credential"
                    + (viewModel.pendingMaintenance?.deleteLocal == true ? " and this phone’s local data" : "")
                    + ". The phone still lists this Mac as paired until you choose Remove All Paired Macs in its SMSync app.")
            }
        } else if viewModel.pendingMaintenance != nil {
            HStack {
                ProgressView().controlSize(.small)
                Text("Finishing your local data operation…").font(.callout)
            }
        } else if let notice = viewModel.maintenanceNotice {
            Text(notice).font(.callout).foregroundStyle(.secondary)
        }
    }
}
