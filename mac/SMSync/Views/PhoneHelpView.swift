import SwiftUI

/// Shown on request when the phone and Mac do not find each other.
struct PhoneHelpView: View {
    @ObservedObject var viewModel: SyncViewModel
    /// Setting up a phone, rather than reaching one that is already connected.
    var connecting = false
    @State private var address = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(connecting ? "If nothing happens after scanning" : "Can’t reach your phone").font(.headline)
            check("wifi", "Put both on the same Wi-Fi. Guest networks often keep devices apart.")
            check("iphone", connecting ? "Keep SMSync open on your phone." : "Open SMSync on your phone. It says what’s wrong, if anything.")
            check("network.badge.shield.half.filled", "Turn off any VPN on either one for a moment.")
            HStack(alignment: .firstTextBaseline) {
                check("lock.shield", "Let SMSync use your local network on this Mac.")
                Spacer(minLength: 0)
                Button("Open") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") { NSWorkspace.shared.open(url) }
                }
                .accessibilityLabel("Open Local Network settings")
            }
            Divider()
            Text(connecting ? "Still nothing? After about 15 seconds your phone shows an address. Enter it here."
                 : "If your phone’s address changed, enter the new one.").font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Address, such as 192.168.1.20", text: $address).textFieldStyle(.roundedBorder).onSubmit(connect)
                    .accessibilityLabel("Phone address")
                Button("Connect", action: connect)
                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.checkingAddress)
            }
            if viewModel.checkingAddress { ProgressView().controlSize(.small) }
            else if let error = viewModel.manualAddressError {
                Text(error).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if !connecting {
                Button("Try Now") { viewModel.syncNow() }.disabled(!viewModel.canSync)
            }
        }
        .padding(20)
        .frame(width: 380)
        .tint(ReaderTheme.accent)
    }

    private func check(_ icon: String, _ text: String) -> some View {
        Label { Text(text).font(.callout).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: icon).foregroundStyle(ReaderTheme.accent).frame(width: 20)
        }
    }

    private func connect() {
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        viewModel.connectManually(to: address)
    }
}
