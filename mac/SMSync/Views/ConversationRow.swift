import SwiftUI

struct ConversationRow: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.conversation == rhs.conversation && lhs.now == rhs.now
            && lhs.pairedDeviceID == rhs.pairedDeviceID && lhs.isSelected == rhs.isSelected
    }

    let conversation: Conversation
    let now: Date
    let pairedDeviceID: String?
    let isSelected: Bool
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @ObservedObject private var contacts = ContactResolver.shared

    private var contactName: String {
        let name = contacts.displayName(for: conversation.contactName, deviceID: conversation.deviceID)
        return name
    }

    private var archiveLabel: String? {
        if conversation.isLegacyArchive { return "Archived history" }
        if conversation.deviceID != pairedDeviceID { return "Previously paired phone" }
        return nil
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
        return "\(archiveLabel.map { $0 + ". " } ?? "")\(unread) Latest message: \(date). \(conversation.preview)"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(name: contactName, size: 34)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(contactName)
                        .font(.headline)
                        .lineLimit(1)

                    if let archiveLabel {
                        Image(systemName: "archivebox")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help(archiveLabel)
                    }

                    Spacer(minLength: 8)

                    Text(lastMessageTime)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 4) {
                    Text(conversation.preview)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2, reservesSpace: true)

                    if hasUnread {
                        Spacer(minLength: 8)
                        Text(conversation.unreadCount.formatted())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ReaderTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(ReaderTheme.surface, in: Capsule())
                            .fixedSize()
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? ReaderTheme.selection : Color.clear,
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule().fill(ReaderTheme.accent).frame(width: 3, height: 24).padding(.leading, 1)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(contactName)
        .accessibilityValue(accessibleSummary)
        .accessibilityHint("Select to read this conversation")
    }
}
