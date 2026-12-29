import SwiftUI

struct AvatarView: View {
    let name: String
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.34)
                .fill(ReaderTheme.avatarColor(for: name))
            Text(initials)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var initials: String {
        let words = name.split(whereSeparator: { !$0.isLetter })
        guard let first = words.first else { return "#" }
        if let last = words.last, words.count > 1 {
            return String(first.prefix(1) + last.prefix(1)).uppercased()
        }
        return String(first.prefix(2)).uppercased()
    }

}
