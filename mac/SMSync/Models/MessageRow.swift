import AppKit

/// One line of the conversation, ready to draw. Built off the main thread.
struct MessageRow: Identifiable, Equatable {
    enum ID: Hashable { case day(Date), message(Int64) }

    /// The parts that need parsing; reused while the message text is unchanged.
    struct Content: Equatable {
        let source: String
        let fontSize: CGFloat
        let text: NSAttributedString
        let links: [URL]
        let code: String?
    }

    let id: ID
    /// The day's name, or the time below the last message of a group.
    let caption: String?
    var content: Content?
    var isOutgoing = false
    var failed = false

    var messageID: Int64? { if case .message(let id) = id { return id } else { return nil } }

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.caption == b.caption && a.isOutgoing == b.isOutgoing && a.failed == b.failed && a.content == b.content
    }

    /// Messages share one time when they follow each other closely, in the same direction and state.
    static func build(from messages: [SMSMessage], reusing known: [Int64: Content], fontSize: CGFloat,
                      calendar: Calendar, now: Date) -> [MessageRow] {
        let time = DateFormatter()
        time.calendar = calendar
        time.locale = calendar.locale ?? .current
        time.timeZone = calendar.timeZone
        time.dateStyle = .none
        time.timeStyle = .short
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        var rows: [MessageRow] = []
        rows.reserveCapacity(messages.count + 16)
        var day: Date?
        for (index, message) in messages.enumerated() {
            let messageDay = calendar.startOfDay(for: message.sent)
            if day != messageDay {
                day = messageDay
                rows.append(MessageRow(id: .day(messageDay), caption: DayLabel.text(for: messageDay, now: now, calendar: calendar)))
            }
            var endsGroup = true
            if index + 1 < messages.count {
                let next = messages[index + 1]
                endsGroup = next.isOutgoing != message.isOutgoing || next.statusLabel != message.statusLabel
                    || abs(next.sent.timeIntervalSince(message.sent)) > 15 * 60
                    || calendar.startOfDay(for: next.sent) != messageDay
            }
            var caption: String?
            if endsGroup {
                let sent = time.string(from: message.sent)
                caption = message.type == 1 || message.type == 2 ? sent : "\(message.statusLabel), \(sent)"
            }
            var content = known[message.id]
            if content?.source != message.body || content?.fontSize != fontSize {
                content = parse(message.body, outgoing: message.isOutgoing, fontSize: fontSize, detector: detector)
            }
            rows.append(MessageRow(id: .message(message.id), caption: caption, content: content,
                                   isOutgoing: message.isOutgoing, failed: message.type == 5))
        }
        return rows
    }

    /// Message text is never interpreted as Markdown or HTML; only plain web links are recognized.
    private static func parse(_ body: String, outgoing: Bool, fontSize: CGFloat, detector: NSDataDetector?) -> Content {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 1.5
        let text = NSMutableAttributedString(string: body, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: outgoing ? NSColor.white : NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        var links: [URL] = []
        if text.length <= 16_384, let detector {
            var count = 0
            detector.enumerateMatches(in: body, range: NSRange(location: 0, length: text.length)) { match, _, stop in
                guard let match, let url = match.url, WebLink.allows(url) else { return }
                text.addAttribute(.link, value: url, range: match.range)
                if !links.contains(url) { links.append(url) }
                count += 1
                if count >= 32 { stop.pointee = true }
            }
        }
        return Content(source: body, fontSize: fontSize, text: text, links: links, code: OTPDetector.otp(from: body))
    }
}

enum WebLink {
    static func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
        return true
    }
}

/// "Today", "Yesterday", a weekday for the past week, then a date.
enum DayLabel {
    static func text(for date: Date, now: Date, calendar: Calendar, short: Bool = false) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 || days == 1 { return cached("relative", calendar) {
            $0.dateStyle = .medium
            $0.timeStyle = .none
            $0.doesRelativeDateFormatting = true
        }.string(from: calendar.date(byAdding: .day, value: -days, to: Date()) ?? date) } // The formatter compares with the clock.
        if (2...6).contains(days) { return cached("weekday", calendar) { $0.setLocalizedDateFormatFromTemplate("EEEE") }.string(from: date) }
        return cached(short ? "short" : "medium", calendar) {
            $0.dateStyle = short ? .short : .medium
            $0.timeStyle = .none
        }.string(from: date)
    }

    static func time(_ date: Date, calendar: Calendar) -> String {
        cached("time", calendar) { $0.dateStyle = .none; $0.timeStyle = .short }.string(from: date)
    }

    // Making a formatter costs far more than using one, and the list needs one per row.
    private static let lock = NSLock()
    private static var formatters: [String: DateFormatter] = [:]
    private static func cached(_ kind: String, _ calendar: Calendar, _ configure: (DateFormatter) -> Void) -> DateFormatter {
        let locale = calendar.locale ?? .current
        let key = "\(kind)|\(locale.identifier)|\(calendar.identifier)|\(calendar.timeZone.identifier)"
        lock.lock()
        defer { lock.unlock() }
        if let known = formatters[key] { return known }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        configure(formatter)
        formatters[key] = formatter
        return formatter
    }

    /// Clock and language preferences can change without changing the identifiers above.
    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        formatters.removeAll()
    }
}
