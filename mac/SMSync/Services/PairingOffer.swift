import CryptoKit
import Foundation

/// A one-time code this Mac shows for the phone to scan or type.
///
/// Both sides prove they know it with an HMAC over the phone's certificate fingerprint, so a device
/// in between, which must present its own certificate, can neither answer nor pass a proof along.
/// Keep in step with PairingOffer in the Android app.
struct PairingOffer: Equatable {
    static let lifetime: TimeInterval = 600
    /// The phone keeps an entered code for three minutes, so honor a replaced one a little longer.
    static let grace: TimeInterval = 200
    /// No I, L, O or U, so the code survives being read aloud or typed.
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    let code: String
    let created = Date()
    /// Repeated with every request, so a lost reply can be asked for again.
    let nonce: String

    init() {
        // SystemRandomNumberGenerator is cryptographically secure on Apple platforms.
        code = String((0..<16).map { _ in Self.alphabet.randomElement()! })
        nonce = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    init(code: String, nonce: String) { self.code = code; self.nonce = nonce }

    var qrText: String { "SMSYNC2:" + code }
    var spaced: String {
        stride(from: 0, to: 16, by: 4).map { String(code.dropFirst($0).prefix(4)) }.joined(separator: " ")
    }

    func proof(fingerprint: String) -> String { hex(authenticate(["mac", fingerprint, nonce])) }

    func accepts(phoneProof: String, fingerprint: String, token: String) -> Bool {
        let expected = hex(authenticate(["phone", fingerprint, nonce, token])).utf8
        let given = phoneProof.utf8
        guard expected.count == given.count else { return false }
        return zip(expected, given).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func authenticate(_ parts: [String]) -> HMAC<SHA256>.MAC {
        HMAC<SHA256>.authenticationCode(for: Data(("SMSync pairing 2\n" + parts.joined(separator: "\n")).utf8),
                                        using: SymmetricKey(data: Data(code.utf8)))
    }

    private func hex(_ mac: HMAC<SHA256>.MAC) -> String { mac.map { String(format: "%02x", $0) }.joined() }
}
