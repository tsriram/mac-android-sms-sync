import Foundation

@main struct OTPDetectorTests {
    static func main() {
        // Invented messages in the styles real services use.
        let cases: [(String, String?)] = [
            ("Your verification code is 482913", "482913"),
            ("482913 is your Example verification code.", "482913"),
            ("Your code is 7731. It expires in 10 minutes.", "7731"),
            ("G-551204 is your Google verification code.", "551204"),
            ("Your Example code: 123-456. Don't share it.", "123456"),
            ("Use 123 456 as your login code", "123456"),
            ("Your Example code is: 91827\nDo not share this code", "91827"),
            ("Your OTP for transaction of INR 5,000 at SHOP is 482913. Valid for 10 mins.", "482913"),
            ("482913 is the OTP for your txn of Rs 2500 on card ending 1234. Do not share.", "482913"),
            ("Your access code is AB12CD", "AB12CD"),
            ("Enter 5521 to finish signing in. This code expires soon.", nil),
            ("Enter 5521 as your code to sign in", "5521"),
            ("Your one-time passcode:\n660144", "660144"),
            ("Your code is ready.\n\n@example.com #774411", "774411"),
            ("Tu código de verificación es 339201", "339201"),
            ("<#> 204060 is your Example code. AbCdEf12345", "204060"),
            ("Your OTP 445566 is valid for 5 minutes. Call 18005551234 for help.", "445566"),
            // Nothing to copy.
            ("Use code SAVE20 for 20% off", nil),
            ("Use promo code 2024 at checkout", nil),
            ("Your order 99887766 has shipped.", nil),
            ("Never share your code. Order 7788 is on its way.", nil),
            ("Your account ending 1234 was charged $4500", nil),
            ("Call 650-253-0000 about your code", nil),
            ("PIN code 560001 is now served", nil),
            ("Codes 1111 and 2222: your code is 1111 or your code is 2222", nil),
            ("Lunch at 1230?", nil),
        ]
        var failed = 0
        for (text, expected) in cases where OTPDetector.otp(from: text) != expected {
            print("FAIL: \(text.debugDescription) gave \(OTPDetector.otp(from: text) ?? "nothing"), expected \(expected ?? "nothing")")
            failed += 1
        }
        let start = Date()
        _ = OTPDetector.otp(from: String(repeating: "your code 12 is ", count: 1000))
        if Date().timeIntervalSince(start) > 0.5 { print("FAIL: a long message took too long"); failed += 1 }
        if failed > 0 { exit(1) }
        print("PASS code detection: \(cases.count) messages")
    }
}
