import Foundation
import Security
import CryptoKit

struct PairingCode {
    let fingerprint: String
    let pin: String

    init(_ value: String) throws {
        let fields = value.filter { !$0.isWhitespace }.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3, fields[0] == "SMSYNC1",
              Self.validFingerprint(String(fields[1])), fields[2].utf8.count == 6,
              fields[2].utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw SecureConnectionError.invalidPairingCode
        }
        fingerprint = fields[1].lowercased()
        pin = String(fields[2])
    }

    static func validFingerprint(_ value: String) -> Bool {
        value.utf8.count == 64 && value.lowercased().utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

enum SecureConnectionError: LocalizedError {
    case invalidPairingCode
    case missingIdentity
    case invalidCredential
    case keychain(OSStatus)
    var errorDescription: String? {
        switch self {
        case .invalidPairingCode: return "Paste the complete pairing code shown in SMSync on your phone."
        case .missingIdentity: return "Verify your phone with a new pairing code before connecting."
        case .invalidCredential: return "The saved pairing is invalid. Pair with your phone again."
        case .keychain(let status): return "Could not access the pairing in Keychain (\(status)). Unlock your Mac and try again."
        }
    }
}

/** Every session has one immutable pin, including its WebSocket connections. */
final class PinnedSessionDelegate: NSObject, URLSessionTaskDelegate {
    let fingerprint: String
    init(fingerprint: String) { self.fingerprint = fingerprint.lowercased() }

    private let lock = NSLock()
    private var rejected = false
    /// A device answered with a different certificate, as opposed to not answering at all.
    var identityRejected: Bool { lock.lock(); defer { lock.unlock() }; return rejected }
    private func record(rejected value: Bool) { lock.lock(); rejected = value; lock.unlock() }

    static func matches(_ certificateData: Data, fingerprint: String) -> Bool {
        guard PairingCode.validFingerprint(fingerprint) else { return false }
        let actual = SHA256.hash(data: certificateData).map { String(format: "%02x", $0) }.joined()
        return actual == fingerprint.lowercased()
    }

    private func challenge(_ challenge: URLAuthenticationChallenge,
                           completion: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let certificate = chain.first else {
            completion(.cancelAuthenticationChallenge, nil)
            return
        }
        let matches = Self.matches(SecCertificateCopyData(certificate) as Data, fingerprint: fingerprint)
        record(rejected: !matches)
        guard matches else {
            completion(.cancelAuthenticationChallenge, nil)
            return
        }
        // The phone's out-of-band certificate pin is its identity; LAN hostnames may change.
        // Still validate the certificate chain/signature and validity period.
        guard SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [certificate] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completion(.cancelAuthenticationChallenge, nil)
            return
        }
        completion(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        self.challenge(challenge, completion: completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        self.challenge(challenge, completion: completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func session(fingerprint: String) -> URLSession { makeSession(fingerprint: fingerprint, resourceTimeout: 60) }

    static func webSocketSession(fingerprint: String) -> URLSession {
        makeSession(fingerprint: fingerprint, resourceTimeout: 24 * 60 * 60)
    }

    private static func makeSession(fingerprint: String, resourceTimeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration, delegate: PinnedSessionDelegate(fingerprint: fingerprint), delegateQueue: nil)
    }
}
