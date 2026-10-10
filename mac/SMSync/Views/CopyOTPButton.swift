import SwiftUI

struct CopyOTPButton: View {
    let otp: String
    @State private var copied = false
    @State private var copyFailed = false
    @State private var copyRevision = 0

    var body: some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            copied = pasteboard.setString(otp, forType: .string)
            copyFailed = !copied
            copyRevision += 1
        } label: {
            Label(copied ? "Copied" : copyFailed ? "Try Again" : "Copy code · \(otp)",
                  systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.callout)
                .frame(minHeight: 28)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .help(copyFailed ? "Could not copy the code. Try again." : "Copy verification code")
        .accessibilityLabel("Copy verification code \(otp)")
        .accessibilityInputLabels(["Copy code", "Copy verification code"])
        .accessibilityValue(copied ? "Copied" : copyFailed ? "Copy failed. Try again." : "")
        .task(id: copyRevision) {
            guard copied else { return }
            do { try await Task.sleep(nanoseconds: 1_200_000_000) }
            catch { return }
            copied = false
        }
        .onChange(of: otp) { _ in
            copyRevision += 1
            copied = false
            copyFailed = false
        }
        .onDisappear {
            copied = false
            copyFailed = false
        }
    }
}
