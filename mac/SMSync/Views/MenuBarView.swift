import SwiftUI

/// The latest code first, then what is new. Everything else is one click further.
struct MenuBarView: View {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    @ObservedObject private var contacts = ContactResolver.shared
    @State private var showsHelp = false

    private var conversations: [Conversation] {
        database.conversations.filter { $0.deviceID == viewModel.pairedDeviceID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            StorageStatusView(viewModel: viewModel)
            ProblemBanner(viewModel: viewModel, compact: true).clipShape(RoundedRectangle(cornerRadius: 12))
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                VStack(alignment: .leading, spacing: 14) {
                    let latest = LatestCode.find(in: conversations, now: timeline.date)
                    if let latest { code(latest) }
                    recent(except: latest?.conversation.id)
                }
            }
            Button {
                if viewModel.pairedDeviceID == nil, database.conversations.isEmpty { viewModel.beginSetup() }
                MainWindowController.shared.show()
            } label: {
                Text(viewModel.pairedDeviceID == nil && database.conversations.isEmpty ? "Connect Phone" : "Open Messages")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent).tint(ReaderTheme.outgoing).controlSize(.large)
            HStack {
                AppSettingsButton()
                Spacer()
                Button {
                    viewModel.disconnect()
                    NSApplication.shared.terminate(nil)
                } label: { Label("Quit SMSync", systemImage: "power") }
                .keyboardShortcut("q")
            }
            .buttonStyle(.borderless).font(.callout)
        }
        .padding(18)
        .frame(width: 340)
        .background(ReaderTheme.canvas)
        .tint(ReaderTheme.accent)
    }

    private var header: some View {
        HStack(spacing: 9) {
            Circle().fill(viewModel.statusColor).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(viewModel.statusLine).font(.headline).lineLimit(1)
            Spacer(minLength: 0)
            Menu {
                PhoneMenuItems(viewModel: viewModel, showsHelp: $showsHelp)
                if let device = viewModel.pairedDeviceID, database.conversations.unread(from: device) > 0 {
                    Button("Mark All as Read on This Mac") { Task { try? await database.markAllRead(deviceID: device) } }
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Phone options")
            .popover(isPresented: $showsHelp) { PhoneHelpView(viewModel: viewModel) }
        }
    }

    private func name(_ conversation: Conversation) -> String {
        contacts.displayName(for: conversation.contactName, deviceID: conversation.deviceID)
    }

    private func open(_ conversation: Conversation) {
        viewModel.leaveSetup()
        viewModel.requestedConversation = conversation.id
        MainWindowController.shared.show()
    }

    private func code(_ latest: LatestCode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("From \(name(latest.conversation)), \(latest.conversation.lastMessageDate.formatted(.relative(presentation: .named)))")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            CopyOTPButton(otp: latest.code)
        }
    }

    @ViewBuilder private func recent(except shownAbove: String?) -> some View {
        let shown = conversations.lazy.filter { $0.id != shownAbove }.prefix(3)
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Recent").font(.callout.weight(.medium)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                ForEach(Array(shown)) { conversation in
                    Button { open(conversation) } label: { HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(name(conversation)).font(.callout.bold()).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(conversation.lastMessageDate.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(conversation.preview).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if conversation.unreadCount > 0 {
                            Circle().fill(ReaderTheme.accent).frame(width: 8, height: 8).accessibilityLabel("Unread")
                        }
                    }.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
        } else if viewModel.pairedDeviceID == nil {
            Text("Read your Android texts and copy login codes on this Mac.").font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// The newest code that could still be useful.
struct LatestCode {
    let code: String
    let conversation: Conversation

    static func find(in conversations: [Conversation], now: Date) -> LatestCode? {
        // Conversations are already newest first.
        for conversation in conversations.prefix(10) where abs(now.timeIntervalSince(conversation.lastMessageDate)) < 600 {
            if let code = OTPDetector.otp(from: conversation.preview) { return LatestCode(code: code, conversation: conversation) }
        }
        return nil
    }
}
