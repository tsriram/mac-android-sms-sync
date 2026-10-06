import Foundation
import SwiftUI

/// Bounded, serialized parsing; message text is never interpreted as Markdown or HTML.
actor MessageTextRenderer {
    static let shared = MessageTextRenderer()
    private let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    struct Content: Sendable {
        let source: String
        let text: AttributedString
        let links: [URL]
    }

    nonisolated static func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
        return true
    }

    func render(_ body: String) throws -> Content {
        try Task.checkCancellation()
        var text = AttributedString(body)
        var links: [URL] = []
        let length = (body as NSString).length
        if length <= 16_384, let detector {
            var count = 0
            detector.enumerateMatches(in: body, range: NSRange(location: 0, length: length)) { match, _, stop in
                if Task.isCancelled { stop.pointee = true; return }
                guard let match, let url = match.url, Self.allows(url),
                      let range = Range(match.range, in: body),
                      let lower = AttributedString.Index(range.lowerBound, within: text),
                      let upper = AttributedString.Index(range.upperBound, within: text) else { return }
                text[lower..<upper].link = url
                text[lower..<upper].underlineStyle = .single
                if !links.contains(url) { links.append(url) }
                count += 1
                if count >= 32 { stop.pointee = true }
            }
        }
        try Task.checkCancellation()
        return Content(source: body, text: text, links: links)
    }
}
