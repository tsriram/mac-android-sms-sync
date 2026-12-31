import SwiftUI

struct ThreadView: View {
    @ObservedObject var reader: ReaderState
    @ObservedObject var model: ThreadModel
    let conversation: Conversation
    @Environment(\.controlActiveState) private var windowState

    private struct ReadKey: Hashable { let thread: String; let unread: Int; let visible: Bool }
    private var showsLatest: Bool {
        windowState != .inactive && model.thread == conversation.id && model.atBottom && model.reachesLatest
    }

    var body: some View {
        MessageList(model: model)
            .overlay {
                if model.rows.isEmpty, let error = model.errorMessage {
                    VStack(spacing: 10) {
                        Text(error).multilineTextAlignment(.center).frame(maxWidth: 340)
                        Button("Try Again") { model.retry() }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    if model.resultMissing { notice("That message is no longer saved. These are the ones around it.") }
                    if !model.rows.isEmpty, let error = model.errorMessage {
                        notice(error) { Button("Try Again") { model.retry() } }
                    }
                    if !model.rows.isEmpty, !model.atBottom || !model.reachesLatest {
                        Button { model.jumpToLatest() } label: { Label("Latest Messages", systemImage: "arrow.down") }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(ReaderTheme.border, lineWidth: 0.5))
                            .contentShape(Capsule())
                    }
                }
                .padding(.bottom, 14)
            }
            // Messages on screen in the active window are read; a brief glance past them is not.
            .task(id: ReadKey(thread: conversation.id, unread: conversation.unreadCount, visible: showsLatest)) {
                guard showsLatest, conversation.unreadCount > 0 else { return }
                do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
                reader.markRead(conversation)
            }
    }

    private func notice(_ text: String) -> some View { notice(text) { EmptyView() } }
    private func notice<Action: View>(_ text: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: 12) { Text(text).font(.callout); action() }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ReaderTheme.border, lineWidth: 0.5))
            .padding(.horizontal, 20)
    }
}
