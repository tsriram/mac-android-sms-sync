import SwiftUI

struct PhoneToolbarStatus: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var showConnection = false

    private var isConnected: Bool {
        if case .connected = viewModel.connectionState { return true }
        return false
    }

    var body: some View {
        Button { showConnection.toggle() } label: {
            HStack(spacing: 6) {
                Circle().fill(viewModel.statusColor).frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(isConnected ? (viewModel.deviceName ?? "Phone") : viewModel.statusTitle)
                    .lineLimit(1).truncationMode(.tail)
            }
        }
        .help("\(viewModel.deviceName ?? "Phone"): \(viewModel.statusTitle) — connection and sync controls")
        .accessibilityLabel("\(viewModel.deviceName ?? "Phone"): \(viewModel.statusTitle)")
        .popover(isPresented: $showConnection) {
            PhoneConnectionView(viewModel: viewModel).padding(20).frame(width: 340)
                .tint(ReaderTheme.accent)
        }
    }
}
