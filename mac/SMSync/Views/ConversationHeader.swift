import SwiftUI

/// The selected sender occupies the native toolbar instead of a second header row.
struct ConversationHeader: View {
    let name: String

    var body: some View {
        HStack(spacing: 8) {
            AvatarView(name: name, size: 26)
            Text(name).font(.headline).lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
