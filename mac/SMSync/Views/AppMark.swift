import AppKit

/// The app's mark: the phone, peeking out of the Mac's screen. Drawn in a 100-point square, y down.
/// `mac/make-icons.sh` creates the app icons for both platforms from these shapes.
struct AppMark {
    /// Small sizes need a bigger robot to stay readable.
    var small = false

    /// The laptop screen, with the robot cut out of it.
    var screen: CGPath {
        let frame = small ? CGRect(x: 17, y: 16, width: 66, height: 51) : CGRect(x: 21, y: 21, width: 58, height: 44)
        let radius: CGFloat = small ? 24 : 19
        let head = CGMutablePath()
        head.addArc(center: CGPoint(x: 50, y: frame.maxY), radius: radius, startAngle: .pi, endAngle: 0, clockwise: false)
        head.closeSubpath()
        let antennae = CGMutablePath(), eyes = CGMutablePath()
        for side: CGFloat in [-1, 1] {
            let from = small ? CGPoint(x: 13, y: 46) : CGPoint(x: 10, y: 48), to = small ? CGPoint(x: 19, y: 34) : CGPoint(x: 15, y: 39)
            antennae.move(to: CGPoint(x: 50 + side * from.x, y: from.y))
            antennae.addLine(to: CGPoint(x: 50 + side * to.x, y: to.y))
            let eye: CGFloat = small ? 4 : 2.8
            eyes.addEllipse(in: CGRect(x: 50 + side * (small ? 9.5 : 7.5) - eye, y: (small ? 56 : 56.5) - eye, width: eye * 2, height: eye * 2))
        }
        let robot = head.union(antennae.copy(strokingWithWidth: small ? 5.5 : 3.6, lineCap: .round, lineJoin: .round, miterLimit: 1))
        return CGPath(roundedRect: frame, cornerWidth: small ? 9 : 8, cornerHeight: small ? 9 : 8, transform: nil)
            .subtracting(robot).union(eyes)
    }

    var base: CGPath {
        small ? CGPath(roundedRect: CGRect(x: 8, y: 71, width: 84, height: 11), cornerWidth: 5.5, cornerHeight: 5.5, transform: nil)
            : CGPath(roundedRect: CGRect(x: 13, y: 69, width: 74, height: 8), cornerWidth: 4, cornerHeight: 4, transform: nil)
    }

    /// One color, so macOS can match it to the menu bar.
    static func menuBarImage() -> NSImage {
        let mark = AppMark(small: true)
        let image = NSImage(size: NSSize(width: 21, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let scale = rect.width / 88
            context.translateBy(x: rect.midX - 50 * scale, y: rect.midY - 49 * scale)
            context.scaleBy(x: scale, y: scale)
            context.addPath(mark.screen); context.addPath(mark.base)
            context.setFillColor(.black)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "SMSync"
        return image
    }
}
