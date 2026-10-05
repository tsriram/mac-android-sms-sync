import SwiftUI

struct MessageThreadView: View {
    let conversation: Conversation

    @State private var showDetails = false
    @ObservedObject private var contacts = ContactResolver.shared

    @ObservedObject private var database = SMSDatabase.shared
    @State private var messages: [SMSMessage] = []
    @State private var cursors: [SMSDatabase.MessageCursor] = []
    @State private var older: SMSDatabase.MessageCursor?
    @State private var loading = false
    @State private var loadError: String?
    @State private var retry = 0
    @State private var pageID = UUID()
    @State private var loadedBefore: SMSDatabase.MessageCursor?
    private var before: SMSDatabase.MessageCursor? { cursors.last }
    private struct LoadKey: Hashable { let cursor: SMSDatabase.MessageCursor?; let revision: Int; let retry: Int }

    private var contactName: String {
        let name = ContactResolver.shared.displayName(for: conversation.contactName, deviceID: conversation.deviceID)
        return conversation.isLegacyArchive ? name + " (Archived)" : name
    }

    private var friendlyNumber: String {
        ContactResolver.shared.friendlyPhoneNumber(conversation.contactName)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Button("Older messages") { if let older { cursors.append(older) } }
                        .disabled(older == nil || loading)
                    Button("Newer messages") { if !cursors.isEmpty { cursors.removeLast() } }
                        .disabled(cursors.isEmpty || loading)
                    Spacer()
                    Text("\(messages.count) of \(conversation.messageCount) messages").font(.caption).foregroundStyle(.secondary)
                    Button("Latest") { cursors.removeAll() }.disabled(cursors.isEmpty || loading)
                }.padding(8)
                if let error = loadError {
                    HStack { Text(error).font(.caption); Button("Retry") { retry += 1 } }.padding(8)
                }
                if loading && messages.isEmpty { ProgressView("Loading messages…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { MessageScrollView(groups: MessageGroup.build(from: messages)).id(pageID) }
                if loading && !messages.isEmpty { ProgressView().controlSize(.small) }
            }

            if showDetails {
                ThreadDetailsPanel(
                    name: contactName,
                    phone: friendlyNumber,
                    messageCount: conversation.messageCount,
                    lastMessageDate: conversation.lastMessageDate
                )
                .frame(width: 300)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .task(id: LoadKey(cursor: before, revision: database.threadRevisions[conversation.id] ?? 0, retry: retry)) {
            loading = true
            loadError = nil
            do {
                let page = try await database.messagePage(thread: conversation.id, before: before)
                try Task.checkCancellation()
                if messages.isEmpty || before != loadedBefore { pageID = UUID() }
                loadedBefore = before
                messages = page.messages
                older = page.older
            } catch is CancellationError { return }
            catch { loadError = error.localizedDescription }
            loading = false
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                ConversationHeader(
                    name: contactName,
                    phone: friendlyNumber,
                    detailsActive: showDetails,
                    onToggleDetails: { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showDetails.toggle() } }
                )
            }
        }
        .toolbarBackground(.visible, for: .windowToolbar)
    }
}

struct ConversationHeader: View {
    let name: String
    let phone: String
    let detailsActive: Bool
    let onToggleDetails: () -> Void

    var body: some View {
        Button(action: onToggleDetails) {
            HStack(spacing: 8) {
                if detailsActive {
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 2) {
                    Text(name)
                        .font(.headline)
                        .lineLimit(1)
                    if !phone.isEmpty {
                        Text(phone)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .help("Toggle details")
    }
}

struct MessageScrollView: View {
    let groups: [MessageGroup]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(groups) { group in
                        if group.isDateSeparator {
                            DateSeparator(day: group.date)
                        } else {
                            MessageGroupView(group: group)
                        }
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(
                    LinearGradient(
                        colors: [Color(nsColor: .textBackgroundColor),
                                 Color(nsColor: .windowBackgroundColor)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .onAppear {
                if let last = groups.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }
}

struct ThreadDetailsPanel: View {
    let name: String
    let phone: String
    let messageCount: Int
    let lastMessageDate: Date

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                AvatarView(name: name, size: 72)
                    .padding(.top, 24)

                Text(name)
                    .font(.title2)
                    .multilineTextAlignment(.center)

                if !phone.isEmpty {
                    Text(phone)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                Label {
                    Text("\(messageCount) messages")
                } icon: {
                    Image(systemName: "text.bubble")
                        .foregroundStyle(.secondary)
                }

                Label {
                    Text("Last activity \(lastMessageDate.formatted(date: .abbreviated, time: .shortened))")
                } icon: {
                    Image(systemName: "clock")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.body)
            .padding(.horizontal, 20)
            .padding(.top, 20)

            Spacer()

            Text("SMS shown read-only")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 12)
        }
        .background(.background)
    }
}

struct MessageGroup: Identifiable {
    let date: Date
    let messages: [SMSMessage]
    let isOutgoing: Bool
    var isDateSeparator = false

    var id: String { isDateSeparator ? "day:\(date.timeIntervalSince1970)" : "message:\(messages.first?.id ?? 0)" }

    static func build(from messages: [SMSMessage]) -> [MessageGroup] {
        var groups: [MessageGroup] = []
        var currentDay: Date?
        var currentMessages: [SMSMessage] = []
        var currentOutgoing: Bool?

        let calendar = Calendar.current

        func flush() {
            guard !currentMessages.isEmpty else { return }
            groups.append(MessageGroup(
                date: Date(timeIntervalSince1970: Double(currentMessages.last!.date) / 1000.0),
                messages: currentMessages,
                isOutgoing: currentOutgoing ?? false
            ))
            currentMessages = []
            currentOutgoing = nil
        }

        for message in messages {
            let messageDay = calendar.startOfDay(
                for: Date(timeIntervalSince1970: Double(message.date) / 1000.0)
            )

            if currentDay != messageDay {
                flush()
                groups.append(MessageGroup(date: messageDay, messages: [], isOutgoing: false, isDateSeparator: true))
            }

            let isOutgoing = message.isOutgoing

            if let forced = currentOutgoing, forced != isOutgoing {
                flush()
            }

            if let last = currentMessages.last,
               abs(last.date - message.date) > 15 * 60 * 1000 {
                flush()
            }

            currentDay = messageDay
            currentOutgoing = isOutgoing
            currentMessages.append(message)
        }
        flush()

        return groups
    }
}

struct DateSeparator: View {
    let day: Date

    private var label: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        if calendar.isDate(day, equalTo: Date(), toGranularity: .weekOfYear) {
            return day.formatted(.dateTime.weekday(.wide))
        }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        Text(label)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .background(.thinMaterial, in: Capsule())
            .padding(.vertical, 6)
    }
}

struct MessageGroupView: View {
    let group: MessageGroup

    var body: some View {
        VStack(alignment: group.isOutgoing ? .trailing : .leading, spacing: 2) {
            ForEach(Array(group.messages.enumerated()), id: \.element.id) { index, message in
                MessageBubbleRow(message: message, isOutgoing: group.isOutgoing, index: index, count: group.messages.count)
            }

            Text(group.date, style: .time)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 6)
                .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, alignment: group.isOutgoing ? .trailing : .leading)
    }
}

struct MessageBubbleRow: View {
    let message: SMSMessage
    let isOutgoing: Bool
    let index: Int
    let count: Int

    private var otp: String? {
        OTPDetector.otp(from: message.body)
    }

    private var isLast: Bool { index == count - 1 }
    private var isFirst: Bool { index == 0 }

    var body: some View {
        HStack(spacing: 6) {
            if isOutgoing { Spacer(minLength: 64) }

            bubble

            if !isOutgoing { Spacer(minLength: 64) }
        }
        .padding(.vertical, 9)
    }

    private var bubble: some View {
        VStack(alignment: .trailing, spacing: 5) {
            Text(message.body)
                .font(.system(size: 13))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(bubbleColor)
                        .mask(bubbleShape(isFirst: isFirst, isLast: isLast))
                )
                .foregroundColor(isOutgoing ? .white : .primary)

            if let otp {
                CopyOTPButton(otp: otp)
                    .offset(x: 2, y: 0)
            }
        }
    }

    private var bubbleColor: Color {
        isOutgoing ? .blue : Color(nsColor: .controlBackgroundColor)
    }

    private func bubbleShape(isFirst: Bool, isLast: Bool) -> some View {
        let tailRadius: CGFloat = 5
        let mainRadius: CGFloat = 16
        let side: Edge = isOutgoing ? .trailing : .leading

        return UnevenRoundedRectangle(
            topLeadingRadius: side == .leading && isFirst ? tailRadius : mainRadius,
            bottomLeadingRadius: side == .leading && isLast ? tailRadius : mainRadius,
            bottomTrailingRadius: side == .trailing && isLast ? tailRadius : mainRadius,
            topTrailingRadius: side == .trailing && isFirst ? tailRadius : mainRadius,
            style: .continuous
        )
    }
}

struct CopyOTPButton: View {
    let otp: String
    @State private var copied = false

    var body: some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(otp, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if copied { copied = false }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 9, weight: .bold))
                Text(copied ? "Copied" : "Copy OTP")
                    .font(.system(size: 10, weight: .semibold))
            }
            .frame(width: 76)
            .padding(.vertical, 4)
            .background(
                LinearGradient(
                    colors: copied
                        ? [Color(red: 0.32, green: 0.75, blue: 0.38),
                           Color(red: 0.22, green: 0.62, blue: 0.32)]
                        : [Color(red: 0.33, green: 0.52, blue: 0.95),
                           Color(red: 0.22, green: 0.38, blue: 0.85)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: Capsule()
            )
            .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5)
            )
            .frame(height: 20)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.white)
        .animation(.easeInOut(duration: 0.15), value: copied)
    }
}
