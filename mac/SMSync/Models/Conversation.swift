import Foundation

/// Sidebar metadata only. Message bodies are fetched in bounded thread pages.
struct Conversation: Identifiable, Hashable, Sendable {
    let id: String
    let contactName: String
    let preview: String
    let lastMessageDate: Date
    let messageCount: Int
    let unreadCount: Int
    var isLegacyArchive: Bool { !id.contains(":") }
}
