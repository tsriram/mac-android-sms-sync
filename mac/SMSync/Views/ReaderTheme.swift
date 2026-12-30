import SwiftUI

/// Shared surfaces and spacing for the reader, popover, and setup flow.
enum ReaderTheme {
    static let accent = adaptive(0x176B57, 0x9BDCC8)
    static let canvas = adaptive(0xF7F9F7, 0x151B19)
    static let sidebar = adaptive(0xEDF1ED, 0x1C2421)
    static let surface = adaptive(0xFFFFFF, 0x26302C)
    static let selection = adaptive(0xDCE9DF, 0x31483D)
    static let accentWash = adaptive(0xEAF3EC, 0x30463A)
    static let attentionWash = adaptive(0xFCEFD9, 0x4A3A22)
    static let outgoing = Color(red: 0.09, green: 0.34, blue: 0.27)
    static let border = Color(nsColor: .separatorColor)
    static let corner: CGFloat = 16
    static let inset: CGFloat = 24
    static let readingWidth: CGFloat = 760

    static func avatarColor(for name: String) -> Color {
        let index = name.utf8.reduce(0) { ($0 + Int($1)) % 4 }
        return [adaptive(0xDCE8DC, 0x3C5040), adaptive(0xE8DFD5, 0x51483D),
                adaptive(0xDFE3ED, 0x3D465B), adaptive(0xE9DCDF, 0x554148)][index]
    }

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}
