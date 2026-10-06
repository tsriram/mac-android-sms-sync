import SwiftUI

struct ConversationListView: View {
    @Binding var selectedThreadHash: String?
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject private var database = SMSDatabase.shared
    @ObservedObject private var contacts = ContactResolver.shared
    @State private var searchText = ""

    var body: some View {
        VStack(spacing: 0) {
            sidebarSearchField

            Divider()

            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                List(selection: $selectedThreadHash) {
                    ForEach(filteredConversations) { conversation in
                        ConversationRow(conversation: conversation, now: timeline.date)
                            .tag(conversation.id)
                    }
                }
                .listStyle(.plain)
                .accessibilityLabel("Conversations")
                .overlay {
                    if !searchText.isEmpty && filteredConversations.isEmpty {
                        VStack(spacing: 10) {
                            Text("No conversations match").font(.headline)
                            Text("Try another name, number, or latest-message text.")
                                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("Clear Filter") { searchText = "" }
                        }.padding()
                    }
                }
            }
        }
    }

    private var sidebarSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Filter conversations", text: Binding(get: { searchText }, set: { searchText = String($0.prefix(256)) }))
                .textFieldStyle(.plain)
                .accessibilityLabel("Filter conversations")
                .help("Filter by name, phone number, or latest message. Use Search Messages (Command-F) to search all saved messages.")

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear conversation filter")
                .help("Clear conversation filter")
            }
        }
        .font(.body)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var filteredConversations: [Conversation] {
        let contacts = ContactResolver.shared
        if searchText.isEmpty {
            return database.conversations
        }
        return database.conversations.filter {
            let name = contacts.displayName(for: $0.contactName, deviceID: $0.deviceID)
            return name.localizedCaseInsensitiveContains(searchText)
                || $0.contactName.localizedCaseInsensitiveContains(searchText)
                || $0.preview.localizedCaseInsensitiveContains(searchText)
        }
    }
}

struct ConversationRow: View {
    let conversation: Conversation
    let now: Date
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @ObservedObject private var contacts = ContactResolver.shared

    private var contactName: String {
        let name = contacts.displayName(for: conversation.contactName, deviceID: conversation.deviceID)
        return conversation.isLegacyArchive ? name + " (Archived)" : name
    }

    private var hasUnread: Bool {
        conversation.unreadCount > 0
    }

    private var lastMessageTime: String { formattedDate(full: false) }

    private func formattedDate(full: Bool) -> String {
        var localCalendar = calendar
        localCalendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = localCalendar
        formatter.timeZone = timeZone
        if full || localCalendar.isDate(conversation.lastMessageDate, inSameDayAs: now) {
            formatter.dateStyle = full ? .full : .none
            formatter.timeStyle = .short
        } else {
            formatter.dateStyle = .short
            formatter.timeStyle = .none
        }
        return formatter.string(from: conversation.lastMessageDate)
    }

    private var accessibleSummary: String {
        let unread = hasUnread ? "\(conversation.unreadCount.formatted()) unread." : "No unread messages."
        let date = formattedDate(full: true)
        return "\(unread) Latest message: \(date). \(conversation.preview)"
    }

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(name: contactName, size: 40)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(contactName)
                        .font(.body.weight(hasUnread ? .semibold : .medium))
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Text(lastMessageTime)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 4) {
                    Text(conversation.preview)
                        .font(.callout)
                        .foregroundStyle(hasUnread ? .primary : .secondary)
                        .lineLimit(1)

                    if hasUnread {
                        Spacer(minLength: 8)
                        Text("\(conversation.unreadCount.formatted()) unread")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .fixedSize()
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(contactName)
        .accessibilityValue(accessibleSummary)
        .accessibilityHint("Select to read this conversation")
    }
}