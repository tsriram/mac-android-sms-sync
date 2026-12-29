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
            if isOutgoing { Spacer(minLength: 36) }

            bubble

            if !isOutgoing { Spacer(minLength: 36) }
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
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 16) {
                Text(currentContent?.text ?? AttributedString(message.body))
                    .textSelection(.enabled)
                    .tint(isOutgoing ? .white : ReaderTheme.accent)
                    .contextMenu { messageActions }
                    .font(.title3)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(isOutgoing ? Color.white : Color.primary)

                if let otp { CopyOTPButton(otp: otp) }
                if let copyFeedback {
                    Text(copyFeedback).font(.callout)
                        .foregroundStyle(isOutgoing ? Color.white : Color.secondary)
                }
            }
            .padding(18)
            .background(isOutgoing ? ReaderTheme.outgoing : ReaderTheme.surface,
                        in: RoundedRectangle(cornerRadius: ReaderTheme.corner))
            .overlay(RoundedRectangle(cornerRadius: ReaderTheme.corner)
                .strokeBorder(isOutgoing ? Color.clear : ReaderTheme.border, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.025), radius: 6, y: 2)

            Menu { messageActions } label: {
                Label("Message actions", systemImage: "ellipsis")
                    .frame(minWidth: 24, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .labelStyle(.iconOnly)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .foregroundStyle(.secondary)
            .fixedSize()
            .help("Copy this message or open and copy its web links")
        }
        .frame(maxWidth: 540, alignment: isOutgoing ? .trailing : .leading)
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
