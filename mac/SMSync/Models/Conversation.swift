import Foundation

/// Sidebar metadata only. Message bodies are fetched in bounded thread pages.
struct Conversation: Identifiable, Hashable, Sendable {
    let id: String
    let contactName: String
    let preview: String
    let lastMessageDate: Date
    let messageCount: Int
    let unreadCount: Int
    // New thread keys are prefixed with the verified certificate fingerprint.
    // Unscoped archives must never borrow a paired phone's address book.
    var deviceID: String? {
        guard let separator = id.firstIndex(of: ":") else { return nil }
        let identity = String(id[..<separator])
        guard identity.count == 64, identity.allSatisfy({ $0.isHexDigit }) else { return nil }
        return identity
    }
    var isLegacyArchive: Bool { !id.contains(":") }
}

extension Array where Element == Conversation {
    /// Archives and previously paired phones are history, not something waiting to be read.
    func unread(from deviceID: String?) -> Int {
        guard let deviceID else { return 0 }
        return reduce(0) { $0 + ($1.unreadCount > 0 && $1.deviceID == deviceID ? $1.unreadCount : 0) } // The count is the cheaper test.
    }
}
