import SwiftUI

struct ConversationRow: View {
    let conversation: Conversation
    let now: Date
    let pairedDeviceID: String?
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
                        .foregroundStyle(.secondary)
                        .lineLimit(2)

                    if hasUnread {
                        Spacer(minLength: 8)
                        Text(conversation.unreadCount.formatted())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .fixedSize()
                    }
                }
                if let archiveLabel {
                    Label(archiveLabel, systemImage: "archivebox")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(contactName)
        .accessibilityValue(accessibleSummary)
        .accessibilityHint("Select to read this conversation")
    }
}
