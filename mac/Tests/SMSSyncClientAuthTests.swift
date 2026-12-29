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
            ("Pairing posts PIN without old credentials", pairingRequest),
            ("Rejected PIN preserves server error", rejectedPin)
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
            try expect(request.url?.path == "/api/pair" && request.url?.query == nil, "PIN must not appear in URL")
            try expect(request.value(forHTTPHeaderField: "Authorization") == nil, "Pairing sent old credentials")
            try expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded", "Wrong pairing content type")
            let body: Data
            if let data = request.httpBody { body = data }
            else if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating: 0, count: 64)
                let count = stream.read(&bytes, maxLength: bytes.count)
                body = Data(bytes.prefix(max(0, count)))
            } else { body = Data() }
            try expect(String(data: body, encoding: .utf8) == "pin=123456", "Wrong pairing body")
            return (200, "{\"paired\":true,\"deviceToken\":\"\(token)\"}")
        }
        let response = try await client.initPairing(pin: "123456")
        try expect(response.paired && response.deviceToken == token, "Pairing response not decoded")
    }

    static func rejectedPin(_ client: SMSSyncClient) async throws {
        StubProtocol.handler = { _ in (401, #"{"paired":false,"error":"Invalid pin"}"#) }
        let response = try await client.initPairing(pin: "123456")
        try expect(!response.paired && response.error == "Invalid pin", "PIN error not preserved")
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
