import AppKit
import SwiftUI

// Run through make-icons.sh. Arguments: iconset folder, Android res folder.
let pine = CGColor(srgbRed: 0x17 / 255, green: 0x6B / 255, blue: 0x57 / 255, alpha: 1)
let mint = CGColor(srgbRed: 0x9B / 255, green: 0xDC / 255, blue: 0xC8 / 255, alpha: 1)

@main struct MakeIcons {
    static func main() throws {
        let iconset = URL(fileURLWithPath: CommandLine.arguments[1]), res = CommandLine.arguments[2]
        for points in [16, 32, 128, 256, 512] {
            // macOS 26 puts a grey frame round 16 and 32 pixel images, and scales the others down well.
            for factor in points <= 32 ? [2] : [1, 2] {
                let name = "icon_\(points)x\(points)\(factor == 2 ? "@2x" : "").png"
                try png(points * factor, small: points <= 32).write(to: iconset.appendingPathComponent(name))
            }
        }
        let mark = AppMark(), small = AppMark(small: true)
        // Android shows the middle 72 of 108; this keeps the mark inside its safe area.
        func launcher(_ comment: String, _ base: String) -> String {
            vector(size: 108, view: 108, comment: comment, body: """
                <group android:scaleX="0.62" android:scaleY="0.62" android:translateX="23" android:translateY="23.6">
                    <path android:fillColor="#FFFFFF" android:pathData="\(data(mark.screen))"/>
                    <path android:fillColor="\(base)" android:pathData="\(data(mark.base))"/>
                </group>
            """)
        }
        func save(_ text: String, _ name: String) throws { try text.write(toFile: "\(res)/drawable/\(name).xml", atomically: true, encoding: .utf8) }
        try save(launcher("Created by mac/make-icons.sh.", "#9BDCC8"), "ic_launcher_foreground")
        try save(launcher("Created by mac/make-icons.sh. Themed icons use only the shape.", "#99FFFFFF"), "ic_launcher_monochrome")
        try save(vector(size: 24, view: 100, comment: "Created by mac/make-icons.sh.", body: """
                <path android:fillColor="#FFFFFF" android:pathData="\(data(small.screen)) \(data(small.base))"/>
            """), "ic_stat_smsync")
    }

    static func png(_ pixels: Int, small: Bool) -> Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            .retagging(with: .sRGB)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
        // macOS icons fill 824 of 1024 points; the rest is margin.
        let scale = CGFloat(pixels) / 1024 * 8.24
        context.translateBy(x: CGFloat(pixels) / 2 - 50 * scale, y: CGFloat(pixels) / 2 + 50 * scale)
        context.scaleBy(x: scale, y: -scale)
        let tile = IconTile.path
        context.addPath(tile); context.setFillColor(pine); context.fillPath()
        let mark = AppMark(small: small)
        context.addPath(mark.screen); context.setFillColor(.white); context.fillPath()
        context.addPath(mark.base); context.setFillColor(mint); context.fillPath()
        return bitmap.representation(using: .png, properties: [:])!
    }

    static func vector(size: Int, view: Int, comment: String, body: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <!-- \(comment) -->
        <vector xmlns:android="http://schemas.android.com/apk/res/android"
            android:width="\(size)dp"
            android:height="\(size)dp"
            android:viewportWidth="\(view)"
            android:viewportHeight="\(view)">
        \(body)
        </vector>

        """
    }

    static func data(_ path: CGPath) -> String {
        var out: [String] = []
        func f(_ p: CGPoint) -> String { [p.x, p.y].map { String(format: "%.2f", $0) }.joined(separator: ",") }
        path.applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: out.append("M" + f(p[0]))
            case .addLineToPoint: out.append("L" + f(p[0]))
            case .addQuadCurveToPoint: out.append("Q" + f(p[0]) + " " + f(p[1]))
            case .addCurveToPoint: out.append("C" + f(p[0]) + " " + f(p[1]) + " " + f(p[2]))
            case .closeSubpath: out.append("Z")
            @unknown default: break
            }
        }
        return out.joined()
    }
}

/// The rounded tile with macOS's smooth corners.
enum IconTile {
    static var path: CGPath {
        RoundedRectangle(cornerRadius: 22.5, style: .continuous).path(in: CGRect(x: 0, y: 0, width: 100, height: 100)).cgPath
    }
}
