import SwiftUI

struct BrandMark: View {
    var size: CGFloat = 38

    var body: some View {
        let mark = AppMark(small: size < 48)
        let scale = CGAffineTransform(scaleX: size / 100, y: size / 100)
        ZStack {
            Path(mark.screen).applying(scale).fill(.white)
            Path(mark.base).applying(scale).fill(Color(red: 0.608, green: 0.863, blue: 0.784))
        }
        .frame(width: size, height: size)
        .background(Color(red: 0.09, green: 0.42, blue: 0.341), in: RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
        .accessibilityHidden(true)
    }
}
