import SwiftUI

struct ConversationHeader: View {
    let name: String
    let phone: String
    let detailsActive: Bool
    let onToggleDetails: () -> Void

    var body: some View {
        Button(action: onToggleDetails) {
            HStack(spacing: 8) {

                VStack(spacing: 2) {
                    Text(name)
                        .font(.headline)
                        .lineLimit(1)
                    if !phone.isEmpty {
                        Text(phone)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "info.circle")
                    .foregroundStyle(detailsActive ? Color.accentColor : Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .help("Toggle conversation details")
        .accessibilityLabel("Conversation details for \(name)")
        .accessibilityValue(detailsActive ? "Expanded" : "Collapsed")
    }
}
