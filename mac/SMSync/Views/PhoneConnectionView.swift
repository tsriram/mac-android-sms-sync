import SwiftUI

struct PhoneConnectionView: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var address = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(viewModel.statusTitle, systemImage: "iphone.radiowaves.left.and.right")
                .font(.headline)
            Text(viewModel.connectionStateMessage)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if viewModel.isWorking { ProgressView().controlSize(.small) }
            HStack {
                Button(viewModel.canPause ? "Sync Now" : "Resume Sync") { viewModel.syncNow() }
                    .disabled(!viewModel.canSync)
                if viewModel.canPause {
                    Button("Pause Sync") { viewModel.pauseSync() }
                }
            }
            if viewModel.pairedDeviceID == nil || viewModel.needsPhoneSelection || viewModel.showPairingSheet {
                Button(viewModel.showPairingSheet ? "Enter Pairing Code…" : "Set Up Phone…") {
                    if !viewModel.showPairingSheet { viewModel.beginSetup() }
                    MainWindowController.shared.show()
                }
            }
            DisclosureGroup("Connect with an address") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Phone address or hostname", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(connect)
                    Text("Use the address shown in SMSync on Android, such as phone.local:8484.")
                        .font(.callout).foregroundStyle(.secondary)
                    if let error = viewModel.manualAddressError {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                    Button("Connect", action: connect)
                        .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !viewModel.canSync)
                }.padding(.top, 8)
            }
        }
    }

    private func connect() {
        guard viewModel.canSync, !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        viewModel.connectManually(to: address)
        if viewModel.showPairingSheet { MainWindowController.shared.show() }
    }
}
