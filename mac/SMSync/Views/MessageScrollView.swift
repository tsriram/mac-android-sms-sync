import SwiftUI

struct MessageScrollView<HistoryControls: View>: View {
    let messages: [SMSMessage]
    let threadID: String
    let highlightedID: Int64?
    @State private var displayCalendar = Calendar.current
    let scrollRevision: Int
    let onBottomChanged: (Bool) -> Void
    @ViewBuilder let historyControls: HistoryControls
    @State private var bottomY: CGFloat = .infinity
    @Namespace private var viewport
    private let bottomID = "thread-bottom"

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let groups = MessageGroup.build(from: messages, threadID: threadID, calendar: displayCalendar)
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            historyControls
                            ForEach(groups) { group in
                                if group.isDateSeparator {
                                    DateSeparator(day: group.date, now: timeline.date, calendar: displayCalendar)
                                } else {
                                    MessageGroupView(group: group, highlightedID: highlightedID)
                                }
                            }
                            Color.clear.frame(height: 1).id(bottomID)
                        }
                        .padding(.vertical, 16)
                        .padding(.horizontal, 32)
                        .frame(maxWidth: ReaderTheme.readingWidth)
                        .frame(maxWidth: .infinity)
                        .background(
                            GeometryReader { content in
                                Color.clear.preference(key: ThreadBottomPreference.self,
                                    value: content.frame(in: .named(viewport)).maxY)
                            }
                        )

                    }
                    .background(ReaderTheme.canvas)
                    .coordinateSpace(name: viewport)
                    .onPreferenceChange(ThreadBottomPreference.self) { bottom in
                        guard bottom.isFinite else { return }
                        bottomY = bottom
                        onBottomChanged(bottom <= geometry.size.height + 24)
                    }
                    .onChange(of: geometry.size.height) { height in
                        if bottomY.isFinite { onBottomChanged(bottomY <= height + 24) }
                    }
                    .onAppear {
                        guard let highlightedID, let group = groups.first(where: { $0.messages.contains { $0.id == highlightedID } }) else {
                            proxy.scrollTo(bottomID, anchor: .bottom)
                            return
                        }
                        // The row exists only once its lazy group is on screen, so move there first.
                        proxy.scrollTo(group.id, anchor: .center)
                        DispatchQueue.main.async { proxy.scrollTo(highlightedID, anchor: .center) }
                    }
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
