import Foundation

/// The newest code that could still be useful.
struct LatestCode {
    let code: String
    let conversation: Conversation

    static func find(in conversations: [Conversation], now: Date) -> LatestCode? {
        // Conversations are already newest first.
        for conversation in conversations.prefix(10) where abs(now.timeIntervalSince(conversation.lastMessageDate)) < 600 {
            if let code = OTPDetector.otp(from: conversation.preview) { return LatestCode(code: code, conversation: conversation) }
        }
        return nil
    }
}
