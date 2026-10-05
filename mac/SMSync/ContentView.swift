import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var viewModel: SyncViewModel

    var body: some View {
        Group {
            if viewModel.showSetup { OnboardingView(viewModel: viewModel) }
            else { MainWindowView(viewModel: viewModel) }
        }
            .background(MainWindowRegistration())
            .sheet(isPresented: Binding(get: { viewModel.showPairingSheet }, set: { presented in
                if !presented && viewModel.showPairingSheet { viewModel.cancelPairing() }
            })) {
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
            .frame(width: 420)
            .interactiveDismissDisabled(viewModel.isPairingInProgress)
    }
}

struct PairingForm: View {
    @ObservedObject var viewModel: SyncViewModel
    @FocusState private var codeFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pair with your phone").font(.title2.bold())
            VStack(alignment: .leading, spacing: 3) {
                Text(viewModel.pairingTarget).font(.headline)
                Text(viewModel.pairingEndpoint).font(.caption).foregroundStyle(.secondary)
            }
            Text("On this phone, open SMSync and tap Show Pairing Code. Enter the complete code below to verify its identity. Nearby device names alone do not verify a phone.")
                .foregroundStyle(.secondary)
            SecureField("SMSYNC1:…", text: Binding(get: { viewModel.pairingDraft }, set: viewModel.updatePairingDraft))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Complete pairing code from your phone")
                .focused($codeFocused)
                .disabled(viewModel.isPairingInProgress)
                .onSubmit { viewModel.submitPairingDraft() }
            Button("Paste Pairing Code") {
                viewModel.pastePairingCode()
                codeFocused = true
            }.disabled(viewModel.isPairingInProgress)
            if !viewModel.pairingDraft.isEmpty {
                Text(viewModel.pairingDraftIsValid
                     ? "Complete code entered. Choose Pair to verify the phone."
                     : "Enter the whole SMSYNC1 code, including the phone identity and the six-digit ending. A PIN alone is not enough.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = viewModel.pairingError {
                Text(error).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Codes expire on the phone after two minutes and can be used once. If rejected, check that you chose the right phone. If the code has expired, show a new code and try again.")
                .font(.caption).foregroundStyle(.secondary)
            if viewModel.isPairingInProgress {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Verifying phone and saving pairing…").font(.callout)
                }
            }
            HStack {
                Button("Cancel") { viewModel.cancelPairing() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Pair") { viewModel.submitPairingDraft() }
                    .disabled(!viewModel.pairingDraftIsValid || viewModel.isPairingInProgress)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear { codeFocused = true }
    }
}

struct PairingSuccessView: View {
    @ObservedObject var viewModel: SyncViewModel
    var body: some View {
        if let message = viewModel.pairingSuccess, viewModel.pairedDeviceID != nil {
            HStack(alignment: .top) {
                Label(message, systemImage: "checkmark.shield")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { viewModel.dismissPairingSuccess() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss pairing confirmation")
            }.padding(10).background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
