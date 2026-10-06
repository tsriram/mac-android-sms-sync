import SwiftUI

struct DeviceSettingsTab: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var unpairTarget: SyncViewModel.PairedPhoneSummary?
    @State private var showLocalData = false
    @State private var confirmClear = false

    var body: some View {
        Form {
            StorageStatusView(viewModel: viewModel)
            Section("Paired Phone") {
                if let phone = viewModel.pairedPhone {
                    LabeledContent("Name", value: phone.name)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Verified pairing identity").font(.caption).foregroundStyle(.secondary)
                        Text(phone.id).font(.caption.monospaced()).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let host = phone.lastKnownHost {
                        LabeledContent("Last-known address", value: "\(host) · Port \(phone.port)")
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
            Section("Saved Data") {
                Button("Manage Data by Phone…") { showLocalData = true }
                Text("Delete one phone’s saved messages and contacts without changing pairing. Legacy archives and recovery copies are removed only by Clear All Local Data.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Clear All Local Data…", role: .destructive) { confirmClear = true }
                    .disabled(!viewModel.canManageLocalData)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showLocalData) { LocalDataView(viewModel: viewModel) }
        .unpairConfirmation(viewModel: viewModel, target: $unpairTarget)
        .alert("Clear All Local Data?", isPresented: $confirmClear) {
            Button("Clear Data", role: .destructive) { viewModel.clearLocalHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All saved messages, sync progress, contact names, legacy archives, and SMSync migration recovery copies will be removed from this Mac. Sync will pause. Pairing is kept, and Sync Now will download data again. Your phone is untouched.")
        }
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
