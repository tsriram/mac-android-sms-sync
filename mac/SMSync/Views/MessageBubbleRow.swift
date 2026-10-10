import SwiftUI

struct MessageBubbleRow: View {
    let message: SMSMessage
    let isOutgoing: Bool
    @State private var content: MessageTextRenderer.Content?
    @State private var copyFeedback: String?
    @State private var copyRevision = 0
    @State private var linkError: String?

    private var currentContent: MessageTextRenderer.Content? {
        content?.source == message.body ? content : nil
    }

    private var otp: String? {
        OTPDetector.otp(from: message.body)
    }


    var body: some View {
        HStack(spacing: 6) {
            if isOutgoing { Spacer(minLength: 64) }

            bubble

            if !isOutgoing { Spacer(minLength: 64) }
        }
        .padding(.vertical, 4)
        .task(id: message.body) {
            copyFeedback = nil
            linkError = nil
            do {
                let rendered = try await MessageTextRenderer.shared.render(message.body)
                try Task.checkCancellation()
                content = rendered
            } catch { return }
        }
        .task(id: copyRevision) {
            guard copyFeedback != nil else { return }
            do { try await Task.sleep(nanoseconds: 2_000_000_000) }
            catch { return }
            copyFeedback = nil
        }
        .environment(\.openURL, OpenURLAction { url in
            openLink(url)
            return .handled
        })
        .alert("Could Not Open Link", isPresented: Binding(
            get: { linkError != nil }, set: { if !$0 { linkError = nil } }
        )) {
            Button("OK") { linkError = nil }
        } message: { Text(linkError ?? "") }
    }

    private var bubble: some View {
        VStack(alignment: isOutgoing ? .trailing : .leading, spacing: 5) {
            HStack(alignment: .bottom, spacing: 4) {
                Text(currentContent?.text ?? AttributedString(message.body))
                    .textSelection(.enabled)
                    .tint(isOutgoing ? .white : .accentColor)
                    .contextMenu { messageActions }
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 14).fill(isOutgoing ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary)))
                    .foregroundStyle(isOutgoing ? .white : .primary)

                Menu { messageActions } label: {
                    Label("Message actions", systemImage: "ellipsis")
                        .frame(minWidth: 24, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Copy this message or open and copy its web links")
            }
            if otp != nil || copyFeedback != nil {
                HStack(spacing: 8) {
                    if let copyFeedback {
                        Text(copyFeedback).font(.caption).foregroundStyle(.secondary)
                    }
                    if let otp { CopyOTPButton(otp: otp) }
                }
                .padding(isOutgoing ? .trailing : .leading, isOutgoing ? 28 : 12)
            }
        }
    }

    @ViewBuilder private var messageActions: some View {
        Button("Copy Message") { copy(message.body, success: "Message copied") }
        if let otp { Button("Copy Verification Code") { copy(otp, success: "Code copied") } }
        if let links = currentContent?.links, !links.isEmpty {
            Divider()
            ForEach(links, id: \.absoluteString) { url in
                Menu(String(url.absoluteString.prefix(100))) {
                    Button("Open in Browser") { openLink(url) }
                    Button("Copy Link") { copy(url.absoluteString, success: "Link copied") }
                }
                .help(url.absoluteString)
                .accessibilityLabel(url.absoluteString)
            }
        }
    }

    private func copy(_ value: String, success: String) {
        NSPasteboard.general.clearContents()
        copyFeedback = NSPasteboard.general.setString(value, forType: .string)
            ? success : "Could not copy. Try again."
        copyRevision += 1
    }

    private func openLink(_ url: URL) {
        guard MessageTextRenderer.allows(url) else { return }
        if !NSWorkspace.shared.open(url) {
            linkError = "No browser could open this link. Use Copy Link from the message actions menu and open it in your browser."
        }
    }

}
