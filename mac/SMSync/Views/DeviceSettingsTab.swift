import SwiftUI

struct DeviceSettingsTab: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var showsHelp = false
    @State private var unpairTarget: SyncViewModel.PairedPhoneSummary?

    var body: some View {
        Form {
            StorageStatusView(viewModel: viewModel)
            Section("Phone") {
                HStack {
                    Circle().fill(viewModel.statusColor).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(viewModel.statusLine)
                    Spacer()
                    if viewModel.pairedDeviceID != nil {
                        Button(viewModel.canPause ? "Pause" : "Resume") {
                            if viewModel.canPause { viewModel.pauseSync() } else { viewModel.syncNow() }
                        }.disabled(!viewModel.canPause && !viewModel.canSync)
                    }
                }
                if let phone = viewModel.pairedPhone {
                    if let problem = viewModel.problem, problem.isProblem {
                        Text(problem.detail).font(.callout).foregroundStyle(.secondary)
                    }
                    LabeledContent("Messages on this Mac", value: viewModel.messagesSynced.formatted())
                    LabeledContent("Last complete check", value: viewModel.lastSyncDate?.formatted() ?? "Not yet")
                    HStack {
                        Text("Can’t reach your phone?")
                        Spacer()
                        Button("Show Help…") { showsHelp = true }
                            .popover(isPresented: $showsHelp) { PhoneHelpView(viewModel: viewModel) }
                    }
                    HStack {
                        Text("To use a different phone, remove this one first.").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Remove Phone…", role: .destructive) { unpairTarget = phone }.disabled(!viewModel.canUnpair)
                    }
                } else {
                    Button("Connect Phone…") {
                        viewModel.beginSetup()
                        MainWindowController.shared.show()
                    }.disabled(viewModel.maintenanceBlocked)
                }
            }
            if viewModel.codesDelayed {
                Section("Login Codes") {
                    Text("Android holds texts with codes back for up to three hours. To get them right away, open SMSync on your phone, tap Login codes, and approve this Mac.")
                        .font(.callout)
                }
            }
            if let warning = viewModel.contactWarning {
                Section("Contact Names") { Text(warning).font(.callout) }
            }
            if let phone = viewModel.pairedPhone {
                Section {
                    DisclosureGroup("Technical details") {
                        if let host = phone.lastKnownHost { LabeledContent("Address", value: "\(host):\(phone.port)") }
                        LabeledContent("Phone identity") {
                            Text(phone.id).font(.caption.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        if viewModel.pairingUsesFileStorage { Text("This development build keeps its connection in a file.").font(.caption) }
                    }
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
        content.confirmationDialog("Remove this phone?", isPresented: Binding(
            get: { target != nil }, set: { if !$0 { target = nil } }
        ), presenting: target) { phone in
            Button("Remove and Keep Messages") {
                viewModel.unpair(expectedDeviceID: phone.id)
            }
            Button("Remove and Delete Its Messages", role: .destructive) {
                viewModel.unpair(expectedDeviceID: phone.id, deleteLocalData: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: { phone in
            Text("\(phone.name) stops sending texts to this Mac. Your phone must be on this Wi-Fi. You can keep the messages already saved here, or delete them with their contact names. Messages on your phone don’t change.")
        }
    }
}

extension View {
    func unpairConfirmation(viewModel: SyncViewModel, target: Binding<SyncViewModel.PairedPhoneSummary?>) -> some View {
        modifier(UnpairConfirmation(viewModel: viewModel, target: target))
    }
}
