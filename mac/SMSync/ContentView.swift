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
            .frame(minWidth: 420, idealWidth: 480, maxWidth: 640,
                   minHeight: 360, idealHeight: 520, maxHeight: 560)
            .interactiveDismissDisabled(viewModel.isPairingInProgress)
    }
}

struct PairingForm: View {
    @ObservedObject var viewModel: SyncViewModel
    @FocusState private var codeFocused: Bool
    @StateObject private var scanner = PairingScanner()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Pair with your phone").font(.title2.bold())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(viewModel.pairingTarget).font(.headline)
                        Text(viewModel.pairingEndpoint).font(.caption).foregroundStyle(.secondary)
                    }
                    Text("On this phone, open SMSync and tap Show Pairing Code. Scan its QR code or enter the complete code below to verify its identity. Nearby device names alone do not verify a phone.")
                        .foregroundStyle(.secondary)
                    SecureField("SMSYNC1:…", text: Binding(get: { viewModel.pairingDraft }, set: viewModel.updatePairingDraft))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Complete pairing code from your phone")
                        .accessibilityHint(viewModel.pairingError ?? "Enter the complete SMSync pairing code shown on your phone.")
                        .focused($codeFocused)
                        .disabled(viewModel.isPairingInProgress)
                        .onSubmit { viewModel.submitPairingDraft() }
                    if scanner.scanning {
                        PairingCameraPreview(session: scanner.session)
                            .frame(height: 160)
                            .accessibilityLabel("Camera preview. Hold the phone’s pairing QR code in front of the camera.")
                        Button("Stop Camera") { scanner.stop() }
                    } else {
                        Button("Scan QR Code") {
                            codeFocused = false
                            scanner.start { code in
                                guard viewModel.showPairingSheet, !viewModel.isPairingInProgress else { return }
                                viewModel.updatePairingDraft(code)
                            }
                            if !scanner.scanning { codeFocused = true }
                        }.disabled(viewModel.isPairingInProgress)
                    }
                    if let message = scanner.message {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Paste Pairing Code") {
                        scanner.stop()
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
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            Divider()
            HStack {
                Button("Cancel") { scanner.stop(); viewModel.cancelPairing() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Pair") { scanner.stop(); viewModel.submitPairingDraft() }
                    .disabled(!viewModel.pairingDraftIsValid || viewModel.isPairingInProgress)
                    .keyboardShortcut(.defaultAction)
            }.padding(20)
        }
        .onAppear { codeFocused = true }
        .onDisappear { scanner.stop() }
        .onChange(of: viewModel.showPairingSheet) { if !$0 { scanner.stop() } }
        .onChange(of: viewModel.isPairingInProgress) { if $0 { scanner.stop() } }
        .onChange(of: scanner.scanning) { scanning in
            if !scanning && viewModel.showPairingSheet && !viewModel.isPairingInProgress && NSApp.isActive {
                codeFocused = true
            }
        }
        .onChange(of: viewModel.pairingError) { error in
            if error != nil && viewModel.showPairingSheet && !viewModel.isPairingInProgress {
                codeFocused = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in scanner.stop() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in scanner.stop() }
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
