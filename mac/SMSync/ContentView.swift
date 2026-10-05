import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var viewModel: SyncViewModel

    var body: some View {
        Group {
            if viewModel.showSetup { OnboardingView(viewModel: viewModel) }
            else { MainWindowView(viewModel: viewModel) }
        }
            .background(MainWindowRegistration())
            .sheet(isPresented: $viewModel.showPairingSheet) {
                PairingView(viewModel: viewModel)
            }
            .alert("Error", isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })) {
                Button("OK") { viewModel.errorMessage = nil }
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
    }
}

struct PairingView: View {
    @ObservedObject var viewModel: SyncViewModel
    var body: some View {
        PairingForm(viewModel: viewModel)
            .padding(24)
            .frame(width: 360)
            .interactiveDismissDisabled(viewModel.isPairingInProgress)
    }
}

struct PairingForm: View {
    @ObservedObject var viewModel: SyncViewModel
    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pair securely with your phone").font(.headline)
            Text("On your phone, tap Show Pairing Code. Enter the complete code here to verify its identity.")
                .font(.caption).foregroundStyle(.secondary)
            SecureField("SMSYNC1:…", text: $code)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Pairing code from your phone")
                .disabled(viewModel.isPairingInProgress)
                .onSubmit { pair() }
            if let error = viewModel.pairingError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            Text("Use only the code displayed by SMSync on your phone. It expires in two minutes.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { code = ""; viewModel.cancelPairing() }
                Spacer()
                if viewModel.isPairingInProgress { ProgressView().controlSize(.small) }
                Button("Pair") { pair() }
                    .disabled((try? PairingCode(code)) == nil || viewModel.isPairingInProgress)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func pair() {
        guard (try? PairingCode(code)) != nil else { return }
        viewModel.completePairing(code: code)
        code = ""
    }
}
