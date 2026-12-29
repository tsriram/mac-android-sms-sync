import SwiftUI

/// Shown only while the phone reports that Android is delaying texts with codes.
struct CodeAccessView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var advertiser: CompanionAdvertiser
    var onDismiss: (() -> Void)?

    init(viewModel: SyncViewModel, onDismiss: (() -> Void)? = nil) {
        self.viewModel = viewModel
        self.advertiser = viewModel.companionAdvertiser
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Your phone is delaying verification codes", systemImage: "clock.badge.exclamationmark")
                .font(.headline)
            Group {
                switch advertiser.state {
                case .visible:
                    Text("Your phone can find this Mac for 3 minutes. Open SMSync on the phone, tap Find My Mac, then tap Allow. Keep Bluetooth on and the two close together.")
                case .starting:
                    Text("Starting Bluetooth…")
                case .failed(let message):
                    Text(message)
                case .idle:
                    Text("Android holds back many texts with codes for three hours. Allow this Mac once over Bluetooth to get them right away.")
                }
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                switch advertiser.state {
                case .visible, .starting:
                    Button("Stop") { advertiser.stop() }
                case .idle, .failed:
                    Button("Allow Codes…") { advertiser.start() }
                    if let onDismiss { Button("Not Now", action: onDismiss) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
