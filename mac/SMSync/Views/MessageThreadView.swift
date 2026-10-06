import SwiftUI

struct MessageThreadView: View {
    let conversation: Conversation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var searchTarget: SMSDatabase.SearchHit? = nil
    @State private var showingSearchResult = true
    private var through: SMSDatabase.MessageCursor? {
        showingSearchResult && cursors.isEmpty ? searchTarget?.messageCursor : nil
    }

    @State private var showDetails = false
    @State private var markReadTask: Task<Void, Never>?
    @State private var readError: String?
    @ObservedObject private var contacts = ContactResolver.shared

    @ObservedObject private var database = SMSDatabase.shared
    @State private var messages: [SMSMessage] = []
    @State private var cursors: [SMSDatabase.MessageCursor] = []
    @State private var older: SMSDatabase.MessageCursor?
    @State private var loading = false
    @State private var loadError: String?
    @State private var retry = 0
    @State private var pageID = UUID()
    @State private var followingLatest = true
    @State private var pendingPage: SMSDatabase.MessagePage?
    @State private var scrollRevision = 0
    @State private var loadedBefore: SMSDatabase.MessageCursor?
    @State private var loadedThrough: SMSDatabase.MessageCursor?
    private var before: SMSDatabase.MessageCursor? { cursors.last }
    private struct LoadKey: Hashable { let cursor: SMSDatabase.MessageCursor?; let through: SMSDatabase.MessageCursor?; let revision: Int; let retry: Int }

    private var contactName: String {
        let name = ContactResolver.shared.displayName(for: conversation.contactName, deviceID: conversation.deviceID)
        return conversation.isLegacyArchive ? name + " (Archived)" : name
    }

    private var friendlyNumber: String {
        ContactResolver.shared.friendlyPhoneNumber(conversation.contactName)
    }

    var body: some View {
        GeometryReader { geometry in
            let compactDetails = geometry.size.width < 780
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        HStack { pageButtons; Spacer(); pageCount }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack { pageButtons }.fixedSize(horizontal: true, vertical: false)
                            pageCount
                        }
                        VStack(alignment: .leading, spacing: 8) { pageButtons; pageCount }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    if showingSearchResult, cursors.isEmpty, let searchTarget {
                        Text(!loading && !messages.contains(where: { $0.id == searchTarget.cursor.messageID })
                            ? "This result changed or was removed. Search again, or choose Latest."
                            : "Search result highlighted below. Choose Latest to return to recent messages.")
                            .font(.caption).foregroundStyle(.secondary).padding(8)
                    }
                    if let readError {
                        HStack {
                            Text(readError).font(.caption)
                            Button("Dismiss") { self.readError = nil }
                        }.padding(8)
                    }
                    if let error = loadError {
                        HStack { Text(error).font(.caption); Button("Retry") { retry += 1 } }.padding(8)
                    }
                    if pendingPage != nil {
                        HStack {
                            Text("This conversation has updates. Your reading position is preserved.")
                                .font(.caption)
                            Spacer()
                            Button("Show Updates") { showPendingPage() }
                                .disabled(loading || before != loadedBefore)
                        }.padding(8)
                    }
                    if loading && messages.isEmpty { ProgressView("Loading messages…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                    else {
                        MessageScrollView(messages: messages, threadID: conversation.id, highlightedID: through?.id, scrollRevision: scrollRevision) { atBottom in
                            followingLatest = atBottom
                            if atBottom && before == nil && through == nil && pendingPage != nil { showPendingPage() }
                        }.id(pageID)
                            .overlay(alignment: .topTrailing) {
                                if loading { ProgressView().controlSize(.small).padding(8) }
                            }
                    }
                }

                .disabled(showDetails && compactDetails)
                .allowsHitTesting(!showDetails || !compactDetails)
                .accessibilityHidden(showDetails && compactDetails)

                if showDetails && !compactDetails {
                    detailsPanel.frame(width: 300)
                        .transition(detailsTransition)
                }
            }
            .overlay(alignment: .trailing) {
                if showDetails && compactDetails {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.18)
                            .contentShape(Rectangle())
                            .onTapGesture { toggleDetails() }
                            .accessibilityHidden(true)
                        detailsPanel.frame(width: min(340, geometry.size.width))
                            .background(.background)
                    }
                    .transition(detailsTransition)
                }
            }
        }
        .task(id: LoadKey(cursor: before, through: through, revision: database.threadRevisions[conversation.id] ?? 0, retry: retry)) {
            loading = true
            loadError = nil
            do {
                let page = try await database.messagePage(thread: conversation.id, before: before, through: through)
                try Task.checkCancellation()
                let changedPage = before != loadedBefore || through != loadedThrough || messages.isEmpty
                if changedPage {
                    pendingPage = nil
                    followingLatest = true
                    pageID = UUID()
                    loadedBefore = before
                    loadedThrough = through
                    messages = page.messages
                    older = page.older
                } else if page.messages == messages {
                    pendingPage = nil
                    older = page.older
                } else if before == nil && through == nil && followingLatest {
                    pendingPage = nil
                    messages = page.messages
                    older = page.older
                    scrollRevision += 1
                } else {
                    // Keep one bounded replacement snapshot. Do not evict visible rows or
                    // change group heights while the reader is away from the live edge.
                    pendingPage = page
                }
            } catch is CancellationError { return }
            catch { loadError = error.localizedDescription }
            loading = false
        }
        .onDisappear { markReadTask?.cancel(); markReadTask = nil }
        .toolbar {
            ToolbarItem {
                Button("Mark Read on Mac") {
                    readError = nil
                    markReadTask = Task {
                        defer { markReadTask = nil }
                        do { try await database.markConversationRead(thread: conversation.id) }
                        catch is CancellationError { return }
                        catch { readError = error.localizedDescription }
                    }
                }
                .disabled(conversation.unreadCount == 0 || markReadTask != nil || !database.isReady)
                .help("Mark all saved incoming messages in this conversation as read on this Mac. Your phone is unchanged.")
            }
            ToolbarItem(placement: .principal) {
                ConversationHeader(
                    name: contactName,
                    phone: friendlyNumber,
                    detailsActive: showDetails,
                    onToggleDetails: toggleDetails
                )
            }
        }
        .toolbarBackground(.visible, for: .windowToolbar)
    }

    private var detailsTransition: AnyTransition {
        reduceMotion ? .identity : .move(edge: .trailing).combined(with: .opacity)
    }

    private func toggleDetails() {
        if reduceMotion { showDetails.toggle() }
        else { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showDetails.toggle() } }
    }

    private var detailsPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Conversation details").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Close") { toggleDetails() }
                    .fixedSize()
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close conversation details")
            }.padding(12)
            Divider()
            ThreadDetailsPanel(name: contactName, phone: friendlyNumber,
                messageCount: conversation.messageCount, lastMessageDate: conversation.lastMessageDate)
        }
    }

    private var pageCount: some View {
        Text("\(messages.count.formatted()) of \(conversation.messageCount.formatted()) messages")
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var pageButtons: some View {
        Button("Older messages") { if let older { pendingPage = nil; cursors.append(older) } }
            .disabled(older == nil || loading)
        Button("Newer messages") { if !cursors.isEmpty { pendingPage = nil; cursors.removeLast() } }
            .disabled(cursors.isEmpty || loading)
        Button("Latest") {
            if through != nil || !cursors.isEmpty {
                showingSearchResult = false
                pendingPage = nil
                cursors.removeAll()
            } else { showPendingPage() }
        }.disabled(loading || (through == nil && cursors.isEmpty && followingLatest && pendingPage == nil))
    }

    private func showPendingPage() {
        if let page = pendingPage {
            messages = page.messages
            older = page.older
            pendingPage = nil
        }
        followingLatest = true
        scrollRevision += 1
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
        .help("Toggle conversation details")
        .accessibilityLabel("Conversation details for \(name)")
        .accessibilityValue(detailsActive ? "Expanded" : "Collapsed")
    }
}

private struct ThreadBottomPreference: PreferenceKey {
    static var defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct MessageScrollView: View {
    let messages: [SMSMessage]
    let threadID: String
    let highlightedID: Int64?
    @State private var displayCalendar = Calendar.current
    let scrollRevision: Int
    let onBottomChanged: (Bool) -> Void
    @State private var bottomY: CGFloat = .infinity
    @Namespace private var viewport
    private let bottomID = "thread-bottom"

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let groups = MessageGroup.build(from: messages, threadID: threadID, calendar: displayCalendar)
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(groups) { group in
                                if group.isDateSeparator {
                                    DateSeparator(day: group.date, now: timeline.date, calendar: displayCalendar)
                                } else {
                                    MessageGroupView(group: group, highlightedID: highlightedID)
                                }
                            }
                            Color.clear.frame(height: 1).id(bottomID)
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity)
                        .background(
                            GeometryReader { content in
                                Color.clear.preference(key: ThreadBottomPreference.self,
                                    value: content.frame(in: .named(viewport)).maxY)
                            }
                        )
                        .background(
                            LinearGradient(
                                colors: [Color(nsColor: .textBackgroundColor),
                                         Color(nsColor: .windowBackgroundColor)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                    .coordinateSpace(name: viewport)
                    .onPreferenceChange(ThreadBottomPreference.self) { bottom in
                        guard bottom.isFinite else { return }
                        bottomY = bottom
                        onBottomChanged(bottom <= geometry.size.height + 24)
                    }
                    .onChange(of: geometry.size.height) { height in
                        if bottomY.isFinite { onBottomChanged(bottomY <= height + 24) }
                    }
                    .onAppear { proxy.scrollTo(bottomID, anchor: .bottom) }
                    .onChange(of: scrollRevision) { _ in proxy.scrollTo(bottomID, anchor: .bottom) }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            displayCalendar = Calendar.current
        }
        .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
            displayCalendar = Calendar.current
        }
    }
}

struct ThreadDetailsPanel: View {
    let name: String
    let phone: String
    let messageCount: Int
    let lastMessageDate: Date

    var body: some View {
        ScrollView {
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

                Text("Read-only SMS. Reply from your phone’s messaging app.")
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 24)
                    .padding(.bottom, 12)
            }
        }
        .background(.background)
    }
}

struct MessageGroup: Identifiable {
    let threadID: String
    let date: Date
    let messages: [SMSMessage]
    let isOutgoing: Bool
    var isDateSeparator = false

    var id: String { isDateSeparator ? "\(threadID):day:\(date.timeIntervalSince1970)" : "\(threadID):message:\(messages.first?.id ?? 0)" }

    static func build(from messages: [SMSMessage], threadID: String, calendar: Calendar) -> [MessageGroup] {
        var groups: [MessageGroup] = []
        var currentDay: Date?
        var currentMessages: [SMSMessage] = []
        var currentOutgoing: Bool?

        func flush() {
            guard !currentMessages.isEmpty else { return }
            groups.append(MessageGroup(
                threadID: threadID,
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
                groups.append(MessageGroup(threadID: threadID, date: messageDay, messages: [], isOutgoing: false, isDateSeparator: true))
            }

            let isOutgoing = message.isOutgoing

            if let forced = currentOutgoing, forced != isOutgoing {
                flush()
            }

            if let last = currentMessages.last,
               abs(Double(last.date) / 1000 - Double(message.date) / 1000) > 15 * 60 {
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
    let now: Date
    let calendar: Calendar

    private var label: String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(day, inSameDayAs: yesterday) { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.locale = calendar.locale ?? .current
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if calendar.isDate(day, equalTo: now, toGranularity: .weekOfYear) {
            formatter.setLocalizedDateFormatFromTemplate("EEEE")
        } else {
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
        }
        return formatter.string(from: day)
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
    let highlightedID: Int64?

    var body: some View {
        VStack(alignment: group.isOutgoing ? .trailing : .leading, spacing: 2) {
            ForEach(Array(group.messages.enumerated()), id: \.element.id) { index, message in
                MessageBubbleRow(message: message, isOutgoing: group.isOutgoing, index: index, count: group.messages.count)
                    .background(message.id == highlightedID ? Color.accentColor.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .leading) {
                        if message.id == highlightedID {
                            RoundedRectangle(cornerRadius: 2).fill(Color.accentColor).frame(width: 3)
                                .accessibilityLabel("Search result")
                        }
                    }
            }

            Text(group.date, style: .time)
                .font(.caption2)
                .foregroundStyle(.secondary)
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

    private var isLast: Bool { index == count - 1 }
    private var isFirst: Bool { index == 0 }

    var body: some View {
        HStack(spacing: 6) {
            if isOutgoing { Spacer(minLength: 64) }

            bubble

            if !isOutgoing { Spacer(minLength: 64) }
        }
        .padding(.vertical, 9)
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
        VStack(alignment: .trailing, spacing: 5) {
            Text(currentContent?.text ?? AttributedString(message.body))
                .textSelection(.enabled)
                .tint(isOutgoing ? .white : .accentColor)
                .contextMenu { messageActions }
                .font(.body)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(bubbleColor)
                        .mask(bubbleShape(isFirst: isFirst, isLast: isLast))
                )
                .foregroundColor(isOutgoing ? .white : .primary)

            HStack(spacing: 8) {
                if let copyFeedback {
                    Text(copyFeedback).font(.caption).foregroundStyle(.secondary)
                }
                if let otp { CopyOTPButton(otp: otp) }
                Menu { messageActions } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Message actions")
                .help("Copy this message or open and copy its web links")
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
            Label(copied ? "Copied" : copyFailed ? "Try Again" : "Copy OTP",
                  systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.callout)
                .frame(minHeight: 28)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .help(copyFailed ? "Could not copy the code. Try again." : "Copy verification code")
        .accessibilityLabel("Copy verification code")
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
