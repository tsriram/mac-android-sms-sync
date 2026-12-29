import SwiftUI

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
        HStack(spacing: 16) {
            Rectangle().fill(ReaderTheme.border).frame(height: 0.5)
            Text(label).font(.caption.bold()).foregroundStyle(.secondary).fixedSize()
            Rectangle().fill(ReaderTheme.border).frame(height: 0.5)
        }
        .padding(.vertical, 5)
    }
}
