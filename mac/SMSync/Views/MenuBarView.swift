import SwiftUI

struct MenuBarView: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var showConnection = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "message.fill").font(.title2).foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("SMSync").font(.headline)
                    Text(viewModel.deviceName ?? "Your Android messages on Mac")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
            }

            StorageStatusView(viewModel: viewModel)
            ConnectionAttentionView(viewModel: viewModel)
            PairingSuccessView(viewModel: viewModel)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(viewModel.statusColor).frame(width: 7, height: 7)
                    Text(viewModel.statusTitle).font(.callout)
                    Spacer()
                    if viewModel.isWorking { ProgressView().controlSize(.small) }
                }
                if let date = viewModel.lastSyncDate {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        Text("Synced \(date.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Button { MainWindowController.shared.show() } label: {
                Label("Open Messages", systemImage: "macwindow")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            HStack {
                Button(viewModel.canPause ? "Sync Now" : "Resume Sync") { viewModel.syncNow() }
                    .disabled(!viewModel.canSync)
                Spacer()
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

            Divider()
            HStack {
                AppSettingsButton()
                Spacer()
                Button { showConnection.toggle() } label: {
                    Label("Connection Details", systemImage: "info.circle")
                }
                .labelStyle(.iconOnly)
                .help("Connection details and manual connection")
                .popover(isPresented: $showConnection) {
                    PhoneConnectionView(viewModel: viewModel).padding(16).frame(width: 340)
                }
                Button("Quit") {
                    viewModel.disconnect()
                    NSApplication.shared.terminate(nil)
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 320)
    }
}
