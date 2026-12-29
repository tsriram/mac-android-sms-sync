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
            VStack(alignment: .leading, spacing: 9) {
                Text("VERIFICATION CODE")
                    .font(.caption.bold()).tracking(1.2).foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { code; Spacer(minLength: 8); copyLabel }
                    VStack(alignment: .leading, spacing: 10) { code; copyLabel }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ReaderTheme.accentWash, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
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

    private var code: some View {
        Text(otp).font(.title.bold().monospaced()).tracking(3)
            .foregroundStyle(ReaderTheme.accent)
            .fixedSize()
    }

    private var copyLabel: some View {
        Label(copied ? "Copied" : copyFailed ? "Try again" : "Copy code",
              systemImage: copied ? "checkmark" : "doc.on.doc")
            .font(.callout.bold())
            .foregroundStyle(ReaderTheme.accent)
            .fixedSize()
    }

}
