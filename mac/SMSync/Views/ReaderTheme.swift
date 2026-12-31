import SwiftUI

/// System backgrounds with one accent. Colour marks selection, sent messages, and links.
enum ReaderTheme {
    /// Behind white text: sent messages, the selected conversation, and prominent buttons.
    static let outgoingColor = adaptive(0x176B57, 0x1F7A64, contrast: 0x0E4A3B, 0x17614F)
    static let accentColor = outgoingColor
    /// Links and symbols, on the window's background.
    static let linkColor = adaptive(0x176B57, 0x7FD0B6, contrast: 0x0E4A3B, 0xB5F0DE)
    static let incomingColor = adaptive(0xECECEF, 0x37373A, contrast: 0xDCDCE0, 0x4A4A4E)
    static let avatarColor = adaptive(0x7D828D, 0x6B707B, contrast: 0x5B606A, 0x555A64)

    static let accent = Color(nsColor: linkColor)
    static let outgoing = Color(nsColor: outgoingColor)
    static let canvas = Color(nsColor: .textBackgroundColor)
    static let surface = Color(nsColor: adaptive(0xF6F6F8, 0x2A2A2D, contrast: 0xF0F0F2, 0x303034))
    static let accentWash = Color.primary.opacity(0.06)
    static let attentionWash = Color.orange.opacity(0.14)
    static let border = Color(nsColor: .separatorColor)

    private static func adaptive(_ light: UInt32, _ dark: UInt32, contrast strongLight: UInt32, _ strongDark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let value: UInt32
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: value = dark
            case .accessibilityHighContrastAqua: value = strongLight
            case .accessibilityHighContrastDarkAqua: value = strongDark
            default: value = light
            }
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        }
    }
}
