import SwiftUI

struct DeviceSettingsTab: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var unpairTarget: SyncViewModel.PairedPhoneSummary?

    var body: some View {
        Form {
            StorageStatusView(viewModel: viewModel)
            Section("Connection") {
                PhoneConnectionView(viewModel: viewModel)
            }
            if viewModel.codesDelayed {
                Section("Verification Codes") { CodeAccessView(viewModel: viewModel) }
            }
            Section("Sync History") {
                LabeledContent("Last completed sync", value: viewModel.lastSyncDate?.formatted() ?? "Never")
                LabeledContent("Saved SMS for this phone", value: viewModel.messagesSynced.formatted())
                Text("Saved messages are available offline. Pausing sync keeps your pairing and history.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Paired Phone") {
                if viewModel.pairingUsesFileStorage {
                    Text("Pairing is saved locally for this development build and will be restored when you reopen SMSync.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let phone = viewModel.pairedPhone {
                    LabeledContent("Name", value: phone.name)
                    DisclosureGroup("Connection and identity details") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Verified pairing identity").font(.caption).foregroundStyle(.secondary)
                            Text(phone.id).font(.caption.monospaced()).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let host = phone.lastKnownHost {
                            LabeledContent("Last-known address", value: "\(host) · Port \(phone.port)")
                        }
                    }
                    Text("SMSync keeps one active pairing. Saved history from other phones can remain available offline.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Unpair Phone…", role: .destructive) { unpairTarget = phone }
                        .disabled(!viewModel.canUnpair)
                    Text("To pair a different phone, unpair this phone first. You can choose to keep its saved history.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("No phone is paired with this Mac.")
                    Button("Set Up Phone…") {
                        viewModel.beginSetup()
                        MainWindowController.shared.show()
                    }.disabled(viewModel.maintenanceBlocked)
                }
            }

        }
        .formStyle(.grouped)
        .unpairConfirmation(viewModel: viewModel, target: $unpairTarget)
    }
}

private struct UnpairConfirmation: ViewModifier {
    @ObservedObject var viewModel: SyncViewModel
    @Binding var target: SyncViewModel.PairedPhoneSummary?

    func body(content: Content) -> some View {
        content.confirmationDialog("Unpair this phone?", isPresented: Binding(
            get: { target != nil }, set: { if !$0 { target = nil } }
        ), presenting: target) { phone in
            Button("Unpair and Keep Local Data") {
                viewModel.unpair(expectedDeviceID: phone.id)
            }
            Button("Unpair and Delete This Phone’s Data", role: .destructive) {
                viewModel.unpair(expectedDeviceID: phone.id, deleteLocalData: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: { phone in
            Text("Revoke this Mac’s access to \(phone.name) (identity \(phone.id.prefix(12))…). The phone must be online. Choose whether to keep its local messages and contact names. Other phones and legacy archives are kept. Recovery copies may contain older data; Clear All Local Data removes those too.")
        }
    }
}

extension View {
    func unpairConfirmation(viewModel: SyncViewModel, target: Binding<SyncViewModel.PairedPhoneSummary?>) -> some View {
        modifier(UnpairConfirmation(viewModel: viewModel, target: target))
    }
}
