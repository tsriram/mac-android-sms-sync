import Foundation

enum OTPDetector {

    static func otp(from body: String) -> String? {
        // Only report a code when an explicit OTP keyword appears near it.
        return codeNearOTPKeyword(in: body)
    }

    private static let otpKeywordPattern =
        "(?i)\\b(otp|one[- ]?time\\s*(password|code|pin|pass)d?|" +
        "verification\\s*code|security\\s*code|passcode|login\\s*code|" +
        "registration\\s*code|activation\\s*code)\\b"

    private static func codeNearOTPKeyword(in text: String) -> String? {
        let nsText = text as NSString
        let length = NSRange(location: 0, length: nsText.length)
        let keywordFirst = otpKeywordPattern + "[^0-9]{0,20}(\\d{4,8})"
        let keywordLast = "(\\d{4,8})[^0-9]{0,20}" + otpKeywordPattern

        if let regex = try? NSRegularExpression(pattern: keywordFirst),
           let match = regex.firstMatch(in: text, range: length) {
            return nsText.substring(with: match.range(at: 1))
        }

        if let regex = try? NSRegularExpression(pattern: keywordLast),
           let match = regex.firstMatch(in: text, range: length) {
            return nsText.substring(with: match.range(at: 1))
        }

        return nil
    }
}