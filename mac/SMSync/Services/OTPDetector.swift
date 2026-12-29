import Foundation

/// Finds the one verification code in a message, or nothing when the choice is unclear.
enum OTPDetector {
    private static let keyword = #"""
    (?i:(?<![\p{L}\p{N}])(?:otp|one[- ]?time\s*(?:password|passcode|code|pin|pass)|passcode
    |(?:your|login|security|verification|temporary)\s+(?:pin|password)
    |(?<!promo\s|coupon\s|discount\s|voucher\s|referral\s|gift\s|offer\s|invite\s|zip\s|postal\s|pin\s|area\s|country\s|dress\s|error\s|bar\s|qr\s)codes?
    |c[oó]digo|codice)(?![\p{L}\p{N}]))
    """#
    // Reject amounts, account endings, dates, and parts of longer numbers.
    private static let before = #"(?<![\p{L}\p{N}_.,+*$€£₹])(?<![\p{N}][\s-])(?<!(?i:inr\s|rs\s|rs\.\s|usd\s|ending\s|ending\sin\s|ending\swith\s|a/c\s|acct\s|account\s))(?<!\p{N}[-/:])"#
    private static let after = #"(?![\p{L}\p{N}_])(?![.,/:-]\p{N})"#
    private static let digits = before + #"(?:[A-Z]{1,3}-)?(?<code>[0-9]{4,8}|[0-9]{3}[\s-][0-9]{3}(?![\s-]\p{N})|[0-9]{4}[\s-][0-9]{4}(?![\s-]\p{N}))"# + after
    private static let mixed = before + #"(?<code>(?=[A-Z]*[0-9])(?=[0-9]*[A-Z])[A-Z0-9]{5,8})"# + after
    /// Anything short except digits and the end of a sentence.
    private static let gap = #"(?:(?![.!?]\s)[^\p{N}]){0,40}?"#

    private static func compile(_ patterns: [String]) -> [NSRegularExpression] {
        // The keyword is written over several lines for reading; its spaces are not significant.
        patterns.map { try! NSRegularExpression(pattern: $0.replacingOccurrences(of: "\n", with: "")) }
    }

    private static let website = compile([#"(?m)^@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\s+#(?<code>[A-Za-z0-9-]{4,12})(?:\s|$)"#])
    /// "code … is 1234", "code: 1234", "1234 is your code", "enter 1234 … code"
    private static let direct = compile(directPatterns(digits) + directPatterns(mixed))
    private static func directPatterns(_ code: String) -> [String] {
        let link = #"(?:(?![.!?]\s)[^\r\n]){0,80}?(?:(?i:\bis|\bes)\s*:?|[:=>])\s*"#
        let leads: String = keyword + link + code
        let follows: String = code + #"\s+(?i:is|as|es)\s"# + gap + keyword
        let instructs: String = #"(?i:\b(?:use|enter|type))\s+"# + code + #"\s"# + gap + keyword
        return [leads, follows, instructs]
    }
    private static let nearby = compile([keyword + gap + digits, digits + gap + keyword])
    private static let offer = compile([#"(?i)%\s*off\b|\bdiscount|\bcoupon|\bpromo|\bcheckout\b|\bsale\b"#])[0]

    static func otp(from body: String) -> String? {
        // Imported archives may predate the protocol's body limit. Bound UI work too.
        let text = body as NSString
        guard text.length <= 16_384 else { return nil }
        let range = NSRange(location: 0, length: text.length)
        if let code = only(website, in: body, range) ?? nil { return code }
        guard offer.firstMatch(in: body, range: range) == nil else { return nil }
        for tier in [direct, nearby] {
            // Do not choose between distinct codes, and do not fall back to a weaker rule.
            if let result = only(tier, in: body, range) {
                return result.map { $0.filter { !$0.isWhitespace && $0 != "-" } }
            }
        }
        return nil
    }

    /// Outer nil: no match. Inner nil: several different codes.
    private static func only(_ patterns: [NSRegularExpression], in body: String, _ range: NSRange) -> String?? {
        var found = Set<String>()
        for pattern in patterns {
            for match in pattern.matches(in: body, range: range) {
                guard let capture = Range(match.range(withName: "code"), in: body) else { continue }
                found.insert(String(body[capture]))
            }
        }
        if found.isEmpty { return nil }
        return .some(found.count == 1 ? found.first : nil)
    }
}
