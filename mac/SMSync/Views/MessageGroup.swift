import SwiftUI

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

            if let forced = currentOutgoing, forced != isOutgoing || currentMessages.last?.statusLabel != message.statusLabel {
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
