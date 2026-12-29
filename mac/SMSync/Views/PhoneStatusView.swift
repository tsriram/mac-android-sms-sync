import SwiftUI

struct PhoneStatusView: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var showConnection = false

    var body: some View {
        Button { showConnection.toggle() } label: {
            HStack(spacing: 12) {
                Image(systemName: "iphone")
                    .font(.title2)
                    .foregroundStyle(ReaderTheme.accent)
                    .frame(width: 38, height: 44)
                    .background(ReaderTheme.accentWash, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 5) {
                    Text(viewModel.deviceName ?? "Connect your phone").font(.headline).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(viewModel.statusColor).frame(width: 6, height: 6)
                        Text(viewModel.statusTitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if let date = viewModel.lastSyncDate {
                        TimelineView(.periodic(from: .now, by: 30)) { _ in
                            Text("Synced \(date.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
                if viewModel.isWorking { ProgressView().controlSize(.small) }
                else { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(14)
            .background(ReaderTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(ReaderTheme.border, lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .padding(16)
        .help("Connection details and sync controls")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Show connection details and sync controls")
        .popover(isPresented: $showConnection) {
            PhoneConnectionView(viewModel: viewModel).padding(20).frame(width: 340)
                .tint(ReaderTheme.accent)
        }
    }
}
