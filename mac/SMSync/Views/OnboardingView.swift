import CoreImage.CIFilterBuiltins
import SwiftUI

/// Setup is two screens: show a code, then finish on the phone. Both move on by themselves.
struct OnboardingView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared

    var body: some View {
        VStack(spacing: 0) {
            StorageStatusView(viewModel: viewModel).padding(.horizontal, 24)
            Group {
                if viewModel.pairedDeviceID != nil && viewModel.pairingOffer == nil { SetupFinishView(viewModel: viewModel) }
                else { SetupCodeView(viewModel: viewModel) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 440)
        .navigationTitle("SMSync")
        .background(ReaderTheme.canvas)
        .tint(ReaderTheme.accent)
        .onAppear { viewModel.setupShown() }
        .onChange(of: database.isReady) { if $0 { viewModel.setupShown() } }
    }
}

private struct SetupCodeView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    @State private var showsHelp = false
    @State private var showsPhoneApp = false

    var body: some View {
        GeometryReader { space in ScrollView {
            HStack(spacing: 48) {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Connect your Android phone").font(.system(size: 26, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    step(1, "Open SMSync on your phone and allow access to your texts.")
                    step(2, "Point your phone at this code.")
                    Label("Both need to be on the same Wi-Fi.", systemImage: "wifi").foregroundStyle(.secondary)
                    if let problem = viewModel.networkNotice ?? viewModel.pairingError {
                        Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 20) {
                        Button("Having trouble?") { showsHelp = true }
                            .popover(isPresented: $showsHelp) { PhoneHelpView(viewModel: viewModel, connecting: true) }
                        Button("I don’t have the phone app") { showsPhoneApp = true }
                            .popover(isPresented: $showsPhoneApp) {
                                Text("SMSync for Android isn’t in Google Play yet. Install the SMSync app file on your phone, then open it.")
                                    .frame(width: 260).padding(18)
                            }
                        Button(database.conversations.isEmpty ? "Later" : "Read Saved Messages") { viewModel.leaveSetup() }
                    }
                    .buttonStyle(.plain).foregroundStyle(ReaderTheme.accent)
                }
                .frame(maxWidth: 340, alignment: .leading)
                VStack(spacing: 16) {
                    if let offer = viewModel.pairingOffer {
                        QRCode(text: offer.qrText).frame(width: 200, height: 200).padding(20)
                            .background(.white, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(ReaderTheme.border, lineWidth: 0.5))
                            .accessibilityLabel("Setup code. Scan it with SMSync on your phone, or type the code below.")
                        VStack(spacing: 4) {
                            Text("Can’t scan? Type this on your phone").font(.callout).foregroundStyle(.secondary)
                            Text(offer.spaced).font(.title3.bold().monospaced()).textSelection(.enabled)
                                .accessibilityLabel(offer.code.map(String.init).joined(separator: " "))
                        }
                    } else {
                        ProgressView().frame(width: 240, height: 240)
                    }
                }
            }
            .padding(40)
            .frame(maxWidth: .infinity, minHeight: space.size.height)
        } }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(number)").font(.callout.bold()).foregroundStyle(ReaderTheme.accent)
                .frame(width: 24, height: 24).background(ReaderTheme.accentWash, in: Circle())
            Text(text).font(.body).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct QRCode: View {
    let text: String
    var body: some View {
        if let image = Self.image(text) {
            Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
        }
    }

    private static func image(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let image = NSImage(size: output.extent.size)
        image.addRepresentation(NSCIImageRep(ciImage: output))
        return image
    }
}

private struct SetupFinishView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var advertiser: CompanionAdvertiser
    /// Stays in the list, checked off, once the phone approved this Mac.
    @State private var askedForCodes = false

    init(viewModel: SyncViewModel) {
        self.viewModel = viewModel
        self.advertiser = viewModel.companionAdvertiser
    }

    private var copied: Bool { viewModel.lastSyncDate != nil }

    var body: some View {
        VStack(spacing: 28) {
            Text(viewModel.codesDelayed ? "Finish on your phone" : copied ? "You’re all set" : "Your phone is connected")
                .font(.system(size: 26, weight: .semibold)).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 22) {
                item(true, "Connected to \(viewModel.phoneName)", "Your phone and Mac find each other by themselves from now on.")
                if viewModel.codesDelayed || askedForCodes {
                    item(!viewModel.codesDelayed, viewModel.codesDelayed ? "Approve login codes" : "Login codes arrive right away", codesDetail)
                }
                item(copied, copied ? "Messages copied" : "Copying your messages", copyDetail) {
                    if !copied {
                        ProgressView(value: viewModel.importProgress ?? 0).progressViewStyle(.linear).padding(.top, 6)
                            .accessibilityLabel("Messages copied")
                    }
                }
            }
            .padding(20)
            .frame(width: 480, alignment: .leading)
            .background(ReaderTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(ReaderTheme.border, lineWidth: 0.5))
            ProblemBanner(viewModel: viewModel).frame(width: 480).clipShape(RoundedRectangle(cornerRadius: 14))
            Button { viewModel.leaveSetup() } label: { Text("Read My Messages").padding(.horizontal, 8) }
                .buttonStyle(.borderedProminent).tint(ReaderTheme.outgoing).controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .onChange(of: viewModel.codesDelayed) { if $0 { askedForCodes = true } }
        .onAppear { if viewModel.codesDelayed { askedForCodes = true } }
    }

    private var codesDetail: String {
        guard viewModel.codesDelayed else { return "You only had to do this once." }
        if case .failed(let message) = advertiser.state { return message }
        return "On your phone, tap Approve. If macOS asks about Bluetooth, choose Allow."
    }

    private var copyDetail: String {
        if copied {
            return viewModel.messagesSynced == 0 ? "No SMS found on your phone. Picture messages and RCS chats aren’t included."
                : "\(viewModel.messagesSynced.formatted()) messages are saved on this Mac."
        }
        guard let progress = viewModel.importProgress, let total = viewModel.phoneTotal else { return "This starts in a moment." }
        return "\(Int(Double(total) * progress).formatted()) of \(total.formatted()). Your newest messages are ready to read now."
    }

    private func item(_ done: Bool, _ title: String, _ detail: String) -> some View { item(done, title, detail) { EmptyView() } }

    private func item<More: View>(_ done: Bool, _ title: String, _ detail: String, @ViewBuilder more: () -> More) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.system(size: 20))
                .foregroundStyle(ReaderTheme.accent).accessibilityLabel(done ? "Done" : "To do")
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                more()
            }
        }
        .accessibilityElement(children: .combine)
    }
}
