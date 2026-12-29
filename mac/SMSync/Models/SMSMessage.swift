import Foundation

struct SMSMessage: Identifiable, Sendable, Equatable {
    let id: Int64
    let address: String
    let body: String
    let date: Int64
    let type: Int
    let read: Bool

    var isOutgoing: Bool {
        (2...6).contains(type)
    }

    /// Android's own states. Anything not sent must not look received.
    var statusLabel: String {
        switch type {
        case 2: return "Sent from phone"
        case 3: return "Draft, not sent"
        case 4, 6: return "Sending from phone"
        case 5: return "Not sent"
        default: return "Received"
        }
    }

    var contactName: String? {
        // Will be resolved by ContactResolver
        nil
    }
}
