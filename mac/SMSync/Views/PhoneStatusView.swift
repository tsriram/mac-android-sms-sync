import SwiftUI

/// A quiet, persistent connection summary; operational details stay one click away.
struct PhoneStatusView: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var showConnection = false

    var body: some View {
        Button { showConnection.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: "iphone")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(viewModel.deviceName ?? "Android phone").font(.headline).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(viewModel.statusColor).frame(width: 6, height: 6)
                        Text(viewModel.statusTitle).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(2)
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
                Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Connection details and sync controls")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Show connection details and sync controls")
        .popover(isPresented: $showConnection) {
            PhoneConnectionView(viewModel: viewModel).padding(16).frame(width: 340)
        }
    }
}
