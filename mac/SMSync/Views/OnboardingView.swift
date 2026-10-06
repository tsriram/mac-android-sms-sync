import SwiftUI

struct OnboardingView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    @State private var address = ""

    private var savedCount: Int {
        database.conversations.filter { $0.deviceID == viewModel.pairedDeviceID }
            .reduce(0) { $0 + $1.messageCount }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Label("SMSync", systemImage: "message.fill").font(.title2.bold())
                    Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    StorageStatusView(viewModel: viewModel)
                    PairingSuccessView(viewModel: viewModel)
                    if viewModel.pairedDeviceID != nil {
                        importStatus
                    } else if viewModel.setupSearchStarted {
                        phoneSelection
                    } else {
                        introduction
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(32)
                .frame(maxWidth: .infinity)
            }
            Divider()
            HStack {
                Text("Saved messages are available without your phone.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(database.conversations.isEmpty ? "Set Up Later" : "Read Saved Messages Offline") {
                    viewModel.leaveSetup(pauseSync: true)
                }
                .disabled(viewModel.isClearingHistory || viewModel.isRevokingAccess)
            }.padding(20)
        }
        .frame(minWidth: 800, minHeight: 540)
    }

    private var title: String {
        if viewModel.pairedDeviceID != nil {
            return viewModel.lastSyncDate == nil ? "Bring your messages to your Mac" : "Your saved history is ready"
        }
        return viewModel.setupSearchStarted ? "Choose your Android phone" : "Read your SMS on your Mac"
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Read SMS and verification codes from your Android phone over an encrypted local connection. SMSync does not send messages or sync MMS messages (including attachments) or RCS.")
                .font(.body).foregroundStyle(.secondary)
            step("1", title: "Prepare your phone", detail: "Open SMSync on Android and allow SMS access. Contact names and status notifications are optional.")
            step("2", title: "Connect on the same Wi-Fi", detail: "Tap Start sync on your phone. If macOS asks for Local Network access, allow it so SMSync can find your phone.")
            step("3", title: "Verify the phone you choose", detail: "Use the complete pairing code displayed on your phone. Saved messages and contact names stay on this Mac until you delete them in Manage Local Data.")
            Button("Find My Phone") { viewModel.findSetupPhone() }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.canSync)
        }
    }

    private func step(_ number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(number).font(.headline).frame(width: 30, height: 30)
                .background(Color.accentColor.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var phoneSelection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Keep SMSync running on your phone on the same Wi-Fi. Select it below, then enter the complete code from Show Pairing Code on that phone.")
            Text("Nearby names are not proof of identity. The pairing code verifies the phone you choose.")
                .font(.caption).foregroundStyle(.secondary)
            status
            if viewModel.discoveredPhones.isEmpty {
                Label("No phone found yet", systemImage: "wifi")
                Text("Check that sync is started on Android. Guest Wi-Fi or a VPN can block discovery. Check SMSync’s Local Network access in System Settings if available, or enter the address shown on your phone below.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.discoveredPhones) { phone in
                    Button { viewModel.selectPhone(phone) } label: {
                        HStack {
                            Image(systemName: "iphone")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(phone.name).font(.headline)
                                Text("\(phone.hostName) · Port \(phone.port)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("Choose")
                        }.padding(10).contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .disabled(!viewModel.canSync)
                }
            }
            Button("Search Again") { viewModel.findSetupPhone() }.disabled(!viewModel.canSync)
            DisclosureGroup("Connect with an address") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Phone address or hostname", text: $address).textFieldStyle(.roundedBorder)
                        .onSubmit { connectManually() }
                    Text("Use the address shown by SMSync on Android, such as phone.local:8484 or [IPv6]:8484.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let error = viewModel.manualAddressError { Text(error).foregroundStyle(.red) }
                    Button("Connect") { connectManually() }.disabled(address.isEmpty || !viewModel.canSync)
                }.padding(.top, 8)
            }
        }
    }

    private func connectManually() {
        guard viewModel.canSync else { return }
        viewModel.connectManually(to: address)
    }

    private var importStatus: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let name = viewModel.deviceName { Label(name, systemImage: "iphone").font(.headline) }
            status
            if viewModel.isSyncInProgress {
                ProgressView().progressViewStyle(.linear)
                Text("\(viewModel.syncProgress.formatted()) messages checked this pass. Recent messages may appear before the full history finishes.")
            }
            Text("\(savedCount.formatted()) messages saved for this phone").font(.headline)
            if let completed = viewModel.lastSyncDate {
                Text("Last completed sync: \(completed.formatted())").foregroundStyle(.secondary)
                if savedCount == 0 {
                    Text("No SMS messages were found in the completed sync. Messages from RCS chats and MMS messages (including attachments) are not included.")
                }
            } else {
                Text("Keep both devices on the same Wi-Fi for the first sync. You can read saved messages now and resume an interrupted import later.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Open Messages") { viewModel.leaveSetup(pauseSync: false) }
                    .buttonStyle(.borderedProminent)
                Button("Sync Now") { viewModel.syncNow() }.disabled(!viewModel.canSync)
            }
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(viewModel.statusTitle, systemImage: "antenna.radiowaves.left.and.right")
                .font(.headline)
            Text(viewModel.connectionStateMessage).foregroundStyle(.secondary)
            if let notice = viewModel.networkNotice { Text(notice).font(.caption).foregroundStyle(.secondary) }
            if let warning = viewModel.contactWarning { Text(warning).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
