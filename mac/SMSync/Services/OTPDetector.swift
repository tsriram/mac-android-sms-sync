import Foundation

enum OTPDetector {
    // Keyword groups must never change the code capture. Compile once, not per bubble.
    private static let keyword =
        #"(?i)\b(?:otp|one[- ]?time\s*(?:password|code|pin|pass)|verification\s*code|security\s*code|passcode|login\s*code|registration\s*code|activation\s*code)\b"#
    private static let code = #"(?<![\p{L}\p{N}_])(?<code>[0-9]{4,8})(?![\p{L}\p{N}_])"#
    private static let gap = #"[^\p{N}\r\n]{0,20}"#
    private static let patterns = [keyword + gap + code, code + gap + keyword]
        .compactMap { try? NSRegularExpression(pattern: $0) }

    static func otp(from body: String) -> String? {
        // Imported archives may predate the protocol's body limit. Bound UI work too.
        let text = body as NSString
        guard text.length <= 16_384 else { return nil }
        let range = NSRange(location: 0, length: text.length)
        var candidates = Set<String>()
        for pattern in patterns {
            for match in pattern.matches(in: body, range: range) {
                let capture = match.range(withName: "code")
                guard capture.location != NSNotFound else { continue }
                candidates.insert(text.substring(with: capture))
                // Do not choose between distinct keyword-associated codes.
                if candidates.count > 1 { return nil }
            }
        }
        return candidates.first
    }
}
