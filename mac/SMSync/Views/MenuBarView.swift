import SwiftUI

struct MenuBarView: View {
    @ObservedObject var viewModel: SyncViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                BrandMark(size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("SMSync").font(.title2.bold())
                    Text("Your phone, on your Mac.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 4)

            VStack(alignment: .leading, spacing: 10) {
                StorageStatusView(viewModel: viewModel)
                ConnectionAttentionView(viewModel: viewModel)
                PairingSuccessView(viewModel: viewModel)
            }.padding(.horizontal, 16)

            PhoneStatusView(viewModel: viewModel)

            VStack(spacing: 12) {
                Button { MainWindowController.shared.show() } label: {
                    HStack {
                        Label("Open Messages", systemImage: "text.bubble")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.headline)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(ReaderTheme.outgoing)
                .controlSize(.large)

                HStack {
                    Button { viewModel.syncNow() } label: {
                        Label(viewModel.canPause ? "Sync now" : "Resume sync", systemImage: "arrow.clockwise")
                    }
                    .disabled(!viewModel.canSync)
                    Spacer()
                    if viewModel.canPause {
                        Button { viewModel.pauseSync() } label: {
                            Label("Pause", systemImage: "pause")
                        }
                    }
                }
                .buttonStyle(.borderless)
                .font(.callout)

                if viewModel.pairedDeviceID == nil || viewModel.needsPhoneSelection || viewModel.showPairingSheet {
                    Button(viewModel.showPairingSheet ? "Enter Pairing Code…" : "Set Up Phone…") {
                        if !viewModel.showPairingSheet { viewModel.beginSetup() }
                        MainWindowController.shared.show()
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)

            Divider()
            HStack {
                AppSettingsButton()
                Spacer()
                Button("Quit SMSync") {
                    viewModel.disconnect()
                    NSApplication.shared.terminate(nil)
                }
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(16)
        }
        .frame(width: 340)
        .background(ReaderTheme.sidebar)
        .tint(ReaderTheme.accent)
    }
}
