import Foundation
import Security
import CryptoKit

enum PhoneIdentity {
    static func validFingerprint(_ value: String) -> Bool {
        value.utf8.count == 64 && value.lowercased().utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

enum SecureConnectionError: LocalizedError {
    case missingIdentity
    case invalidCredential
    case keychain(OSStatus)
    var errorDescription: String? {
        switch self {
        case .missingIdentity: return "Connect your phone again to continue."
        case .invalidCredential: return "The saved connection to your phone is damaged. Connect it again."
        case .keychain(let status): return "Couldn’t open the saved connection in your Keychain (\(status)). Unlock your Mac and try again."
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
        guard PhoneIdentity.validFingerprint(fingerprint) else { return false }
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

/// Learns which certificate answers at an address someone typed. Sends nothing, and the result is
/// only a hint, exactly like a fingerprint seen in local discovery: pairing must still prove it.
enum PhoneIdentityProbe {
    private final class Delegate: NSObject, URLSessionDelegate {
        private let lock = NSLock()
        private var seen: String?
        var fingerprint: String? { lock.lock(); defer { lock.unlock() }; return seen }
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            if let trust = challenge.protectionSpace.serverTrust,
               let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first {
                let hash = SHA256.hash(data: SecCertificateCopyData(certificate) as Data)
                lock.lock(); seen = hash.map { String(format: "%02x", $0) }.joined(); lock.unlock()
            }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    static func fingerprint(host: String, port: Int) async -> String? {
        guard let url = PhoneEndpoint.url(scheme: "https", host: host, port: port) else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        let delegate = Delegate()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        _ = try? await session.data(from: url)
        return delegate.fingerprint
    }
}
