import SwiftUI

struct MenuBarView: View {
    @ObservedObject private var contacts = ContactResolver.shared
    @ObservedObject private var database = SMSDatabase.shared
    @ObservedObject var viewModel: SyncViewModel
    @State private var manualIP = ""
    @State private var confirmClearCache = false
    @State private var confirmUnpair = false
    @State private var showLocalData = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            StorageStatusView(viewModel: viewModel)

            statusCard
            PairingSuccessView(viewModel: viewModel)

            if database.storageError == nil && !viewModel.connectionStateMessage.isEmpty {
                Text(viewModel.connectionStateMessage).font(.caption).foregroundStyle(.secondary)
            }

            if let warning = viewModel.contactWarning {
                Text(warning).font(.caption).foregroundStyle(.secondary)
            }

            if let warning = contacts.storageWarning {
                Text(warning).font(.caption).foregroundStyle(.secondary)
            }

            if let notice = viewModel.networkNotice {
                Text(notice).font(.caption).foregroundStyle(.secondary)
            }

            if viewModel.needsPhoneSelection && !viewModel.discoveredPhones.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Choose your phone").font(.caption.weight(.semibold))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(viewModel.discoveredPhones) { device in
                                Button {
                                    viewModel.selectPhone(device)
                                    if viewModel.showPairingSheet { openMainWindow() }
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(device.name)
                                        Text("\(device.hostName) · Port \(device.port)").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(maxHeight: 110)
                    Text("Verify the pairing code on the phone you select.").font(.caption2).foregroundStyle(.secondary)
                }
            }

            statsCard

            if viewModel.showPairingSheet {
                Button("Enter Pairing Code…") { openMainWindow() }
            }

            VStack(spacing: 2) {
                actionRow(title: "Sync Now", symbol: "arrow.clockwise", disabled: !database.isReady || !viewModel.canSync) {
                    viewModel.syncNow()
                }

                if viewModel.canPause {
                    actionRow(title: "Pause Sync", symbol: "pause.circle") { viewModel.pauseSync() }
                }

                DisclosureGroup(isExpanded: $showManualConnect) {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Phone address or hostname", text: $manualIP)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                            Button("Connect") {
                                viewModel.connectManually(to: manualIP)
                                if viewModel.showPairingSheet { openMainWindow() }
                                if viewModel.manualAddressError == nil { manualIP = "" }
                            }
                            .disabled(manualIP.isEmpty)
                            .controlSize(.small)
                        }
                        if let error = viewModel.manualAddressError {
                            Text(error).font(.caption).foregroundStyle(.red)
                        }
                        Text("Use the address in the Android app. Optional port: phone.local:8484 or [IPv6]:8484.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.top, 8)
                    .padding(.leading, 22)
                } label: {
                    Label("Connect manually", systemImage: "link")
                        .font(.system(size: 13))
                }
                .font(.caption)
            }

            Divider()

            VStack(spacing: 2) {
                actionRow(title: "Open Full Window", symbol: "macwindow") {
                    openMainWindow()
                }
                AppSettingsButton()
                    .buttonStyle(.plain)
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                actionRow(title: "Set Up Phone…", symbol: "iphone") {
                    viewModel.beginSetup()
                    openMainWindow()
                }
                actionRow(title: "Manage Local Data…", symbol: "externaldrive") {
                    showLocalData = true
                }
                actionRow(title: "Unpair Phone…", symbol: "link.badge.minus", disabled: viewModel.pairedDeviceID == nil || viewModel.maintenanceBlocked || viewModel.isRevokingAccess || viewModel.isClearingHistory) {
                    confirmUnpair = true
                }
                actionRow(title: viewModel.isClearingHistory ? "Clearing history…" : "Clear Local Data…", symbol: "trash", disabled: !viewModel.canManageLocalData) {
                    confirmClearCache = true
                }
                actionRow(title: "Quit SMSync", symbol: "power") {
                    viewModel.disconnect()
                    NSApplication.shared.terminate(nil)
                }
            }
        }
        .padding(14)
        .frame(width: 300)
        .sheet(isPresented: $showLocalData) { LocalDataView(viewModel: viewModel) }
        .confirmationDialog("Revoke this Mac’s access to your phone?", isPresented: $confirmUnpair) {
            Button("Unpair and Keep Local Data") { viewModel.unpair() }
            Button("Unpair and Delete This Phone’s Data", role: .destructive) { viewModel.unpair(deleteLocalData: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your phone must be online to revoke access. Choose whether to keep its local messages and contact names. Other phones and legacy archives are kept. Recovery copies may contain older data; Clear Local Data removes those too.")
        }
        .alert("Clear Local Data?", isPresented: $confirmClearCache) {
            Button("Clear Data", role: .destructive) {
                viewModel.clearLocalHistory()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All saved messages, sync progress, contact names, legacy archives, and SMSync migration recovery copies will be removed from this Mac. Sync will pause. Pairing is kept, and Sync Now will download data again. Your phone is untouched.")
        }
    }

    @State private var showManualConnect = false

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color.blue.opacity(0.85), Color.blue.opacity(0.55)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(width: 34, height: 34)
                Image(systemName: "message.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .shadow(color: .blue.opacity(0.3), radius: 4, y: 1)

            VStack(alignment: .leading, spacing: 1) {
                Text("SMSync")
                    .font(.system(size: 14, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private var subtitle: String {
        if let name = viewModel.deviceName {
            return name
        }
        return "Mac ↔ Android SMS sync"
    }

    private var statusCard: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(viewModel.statusColor.opacity(0.18))
                    .frame(width: 22, height: 22)
                Circle()
                    .fill(viewModel.statusColor)
                    .frame(width: 9, height: 9)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(viewModel.statusTitle)
                    .font(.system(size: 13, weight: .medium))
                if viewModel.isWorking { ProgressView().controlSize(.small) }
            }

            Spacer()
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private var statsCard: some View {
        HStack(spacing: 0) {
            statTile(value: "\(viewModel.messagesSynced)", label: "Saved SMS")
            statDivider
            statTile(value: "\(contacts.contactCount(deviceID: viewModel.pairedDeviceID))", label: "Contacts")
            statDivider
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                statTile(value: lastSyncShort, label: "Last completed")
                    .help(viewModel.lastSyncDate?.formatted() ?? "No completed sync for this phone")
            }
        }
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1, height: 26)
    }

    private func statTile(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var lastSyncShort: String {
        guard let date = viewModel.lastSyncDate else { return "—" }
        return date.formatted(.relative(presentation: .named))
    }

    private func actionRow(title: String, symbol: String, role: ButtonRole? = nil, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(disabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                Text(title)
                    .font(.system(size: 13))
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .foregroundStyle(.primary)
    }

    private func openMainWindow() {
        MainWindowController.shared.show()
    }

}
