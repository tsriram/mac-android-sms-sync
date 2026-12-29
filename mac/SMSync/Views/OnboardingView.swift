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
            HStack(spacing: 0) {
                ScrollView { SetupWelcomePanel() }
                    .frame(width: 280)
                    .background(ReaderTheme.outgoing)
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        Text(stepLabel).font(.callout).foregroundStyle(.secondary)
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
                .background(ReaderTheme.canvas)
            }
            Divider()
            HStack {
                Text("Saved messages are available without your phone.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(database.conversations.isEmpty ? "Set Up Later" : "Read Saved Messages Offline") {
                    viewModel.leaveSetup(pauseSync: true)
                }
                .disabled(viewModel.isClearingHistory || viewModel.isRevokingAccess)
            }.padding(20)
        }
        .frame(minWidth: 800, minHeight: 540)
        .background(ReaderTheme.surface)
        .tint(ReaderTheme.accent)
    }

    private var title: String {
        if viewModel.pairedDeviceID != nil {
            return viewModel.lastSyncDate == nil ? "Bring your messages to your Mac" : "Your saved history is ready"
        }
        return viewModel.setupSearchStarted ? "Choose your Android phone" : "Prepare your Android phone"
    }

    private var stepLabel: String {
        if viewModel.pairedDeviceID != nil { return "Step 4 of 4 · Import messages" }
        if viewModel.showPairingSheet { return "Step 3 of 4 · Verify your phone" }
        return viewModel.setupSearchStarted ? "Step 2 of 4 · Find your phone" : "Step 1 of 4 · Get ready"
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Read your SMS and copy verification codes on your Mac over an encrypted local connection.")
                .font(.title3).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 16) {
                Label("Open SMSync on Android and allow SMS access.", systemImage: "iphone")
                Label("Connect your phone and Mac to the same Wi-Fi.", systemImage: "wifi")
                Label("Tap Start sync on your phone.", systemImage: "arrow.triangle.2.circlepath")
            }
            .font(.body)
            Text("Contact names and status notifications are optional. Allow Local Network access on your Mac if prompted.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Find My Phone") { viewModel.findSetupPhone() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!viewModel.canSync)
            Divider()
            Text("SMS only · Reply from your phone. MMS and RCS aren’t supported.")
                .font(.callout).foregroundStyle(.secondary)
            Text("Saved messages and contact names stay on this Mac until you remove them in Settings → Storage.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var phoneSelection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Keep SMSync running on your phone. Choose it below; next, you’ll verify it with the pairing code shown on that phone.")
            Text("Nearby names are not proof of identity. The pairing code verifies the phone you choose.")
                .font(.callout).foregroundStyle(.secondary)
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
                                Text("\(phone.hostName) · Port \(phone.port)").font(.callout).foregroundStyle(.secondary)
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
                        .font(.callout).foregroundStyle(.secondary)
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
            if let notice = viewModel.networkNotice { Text(notice).font(.callout).foregroundStyle(.secondary) }
            if let warning = viewModel.contactWarning { Text(warning).font(.callout).foregroundStyle(.secondary) }
        }
    }
}
