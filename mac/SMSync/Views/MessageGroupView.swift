import SwiftUI

struct MessageGroupView: View {
    let group: MessageGroup
    let highlightedID: Int64?

    var body: some View {
        VStack(alignment: group.isOutgoing ? .trailing : .leading, spacing: 6) {
            ForEach(group.messages) { message in
                MessageBubbleRow(message: message, isOutgoing: group.isOutgoing)
                    .id(message.id)
                    .background(message.id == highlightedID ? Color.accentColor.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .leading) {
                        if message.id == highlightedID {
                            RoundedRectangle(cornerRadius: 2).fill(Color.accentColor).frame(width: 3)
                                .accessibilityLabel("Search result")
                        }
                    }
            }

            HStack(spacing: 5) {
                if group.messages.first?.type == 5 {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
                }
                Text(group.messages.first?.statusLabel ?? "")
                Text("·")
                Text(group.date, style: .time)
            }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, alignment: group.isOutgoing ? .trailing : .leading)
    }
}
