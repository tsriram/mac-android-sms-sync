import Foundation

// A focused executable test suite runnable with Apple's Command Line Tools.
// Compile alongside SMSSyncClient.swift using mac/test-auth.sh.
private struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

private func expect(_ condition: Bool, _ message: String) throws {
    if !condition { throw TestFailure(description: message) }
}

@main
@MainActor
private struct AuthTests {
    static func main() async throws {
        let tests: [(String, (SMSSyncClient) async throws -> Void)] = [
            ("Protected requests carry authorization", protectedRequests),
            ("Missing credentials fail before networking", missingCredential),
            ("Unauthorized responses request re-pairing", unauthorizedResponse),
            ("Pairing posts a proof without old credentials", pairingRequest),
            ("A phone that was not scanned, or cannot prove itself, is not paired", rejectedPairing),
            ("Proofs match the Android app", sharedVectors)
        ]
        for (name, test) in tests {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubProtocol.self]
            let client = SMSSyncClient(sessionFactory: { _ in URLSession(configuration: configuration) })
            defer { client.cancel(); StubProtocol.handler = nil }
            client.configure(host: "phone.local", port: 8484)
            client.configureSecurity(fingerprint: token, deviceToken: nil)
            try await test(client)
            print("PASS: \(name)")
        }
        print("All \(tests.count) Mac authorization tests passed.")
    }

    static let token = String(repeating: "a", count: 64)

    static func protectedRequests(_ client: SMSSyncClient) async throws {
        client.configureSecurity(fingerprint: token, deviceToken: token)
        StubProtocol.handler = { request in
            try expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)", "Missing bearer header")
            try expect(!request.url!.absoluteString.contains(token), "Credential leaked into URL")
            switch request.url!.path {
            case "/api/info": return (200, #"{"deviceName":"Phone","totalSMS":0,"lastMessageTimestamp":0,"version":"1.0","codesDelayed":true}"#)
            case "/api/contacts": return (200, #"{"contacts":[],"total":0}"#)
            case "/api/sms": return (200, #"{"messages":[],"total":0,"hasMore":false}"#)
            default: throw TestFailure(description: "Unexpected request")
            }
        }
        let info = try await client.fetchDeviceInfo()
        try expect(info.codesDelayed == true, "Code delay not decoded")
        _ = try await client.fetchAllSMS()
        _ = try await client.fetchContacts()
    }

    static func missingCredential(_ client: SMSSyncClient) async throws {
        StubProtocol.handler = { _ in throw TestFailure(description: "Unauthenticated request sent") }
        do {
            _ = try await client.fetchDeviceInfo()
            throw TestFailure(description: "Expected authorization failure")
        } catch SMSSyncClient.SyncError.unauthorized {}
    }

    static func unauthorizedResponse(_ client: SMSSyncClient) async throws {
        client.configureSecurity(fingerprint: token, deviceToken: token)
        StubProtocol.handler = { _ in (401, #"{"error":"Pair again"}"#) }
        do {
            _ = try await client.fetchAllSMS()
            throw TestFailure(description: "Expected authorization failure")
        } catch SMSSyncClient.SyncError.unauthorized {}
    }

    static func pairingRequest(_ client: SMSSyncClient) async throws {
        client.configureSecurity(fingerprint: token, deviceToken: token)
        StubProtocol.handler = { request in
            try expect(request.httpMethod == "POST", "Pairing must use POST")
            try expect(request.url?.path == "/api/pair" && request.url?.query == nil, "Proof must not appear in URL")
            try expect(request.value(forHTTPHeaderField: "Authorization") == nil, "Pairing sent old credentials")
            try expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded", "Wrong pairing content type")
            let body: Data
            if let data = request.httpBody { body = data }
            else if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating: 0, count: 256)
                let count = stream.read(&bytes, maxLength: bytes.count)
                body = Data(bytes.prefix(max(0, count)))
            } else { body = Data() }
            let text = String(data: body, encoding: .utf8) ?? ""
            try expect(text == "nonce=\(offer.nonce)&proof=\(offer.proof(fingerprint: token))", "Wrong pairing body")
            try expect(!text.contains(offer.code), "The code itself was sent")
            return (200, "{\"paired\":true,\"deviceToken\":\"\(token)\",\"deviceName\":\"Phone\",\"proof\":\"\(phoneProof)\"}")
        }
        let paired = try await client.pair(offer)
        try expect(paired?.deviceToken == token && paired?.name == "Phone", "Pairing response not decoded")
    }

    static let offer = PairingOffer(code: "K7QF2M9XR4TB8WNC", nonce: String(repeating: "1", count: 64))
    /// For the fingerprint and token used here, both "a" repeated; computed outside both apps.
    static let phoneProof = "eae6779bd13f80e3ef128ff1a7a8bf48f3af3e8592a5dee7e574d00ac71bf64c"

    static func rejectedPairing(_ client: SMSSyncClient) async throws {
        StubProtocol.handler = { _ in (401, #"{"paired":false}"#) }
        try expect(try await client.pair(offer) == nil, "An unscanned phone was treated as paired")
        for proof in [#""#, #","proof":"""#, ",\"proof\":\"\(String(repeating: "0", count: 64))\""] {
            StubProtocol.handler = { _ in (200, "{\"paired\":true,\"deviceToken\":\"\(token)\"\(proof)}") }
            do {
                _ = try await client.pair(offer)
                throw TestFailure(description: "Accepted a phone without a valid proof")
            } catch SMSSyncClient.SyncError.invalidResponse {}
        }
    }

    static func sharedVectors(_ client: SMSSyncClient) async throws {
        let identity = String(repeating: "f", count: 64)
        try expect(offer.proof(fingerprint: identity) == "2f74ba955015d51a71bb88b72440f2ec1876cbe257893594c67a7f989a74ad71", "Mac proof differs")
        try expect(offer.accepts(phoneProof: "f5189978e3e9853a46176c7bcfc5f04878ce08b9acac652bce4d756a2aea27dd", fingerprint: identity, token: token), "Phone proof differs")
        let fresh = PairingOffer()
        try expect(fresh.code.count == 16 && fresh.nonce.count == 64 && fresh.code != PairingOffer().code, "Malformed code")
        try expect(offer.qrText == "SMSYNC2:K7QF2M9XR4TB8WNC" && offer.spaced == "K7QF 2M9X R4TB 8WNC", "Code shown differently")
    }
}

private final class StubProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, String))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw TestFailure(description: "No request handler") }
            let (status, body) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
