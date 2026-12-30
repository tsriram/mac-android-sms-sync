import Foundation
import Combine

@MainActor
class SMSSyncClient: ObservableObject {
    private var baseURL: String?
    private var session: URLSession?
    private let sessionFactory: (String) -> URLSession
    private var deviceToken: String?
    private(set) var fingerprint: String?

    init(sessionFactory: @escaping (String) -> URLSession = PinnedSessionDelegate.session) {
        self.sessionFactory = sessionFactory
    }

    func configureSecurity(fingerprint: String?, deviceToken: String?) {
        session?.invalidateAndCancel()
        session = nil
        self.fingerprint = fingerprint
        self.deviceToken = deviceToken
        if let fingerprint, PhoneIdentity.validFingerprint(fingerprint) {
            session = sessionFactory(fingerprint)
        }
    }

    func cancel() { session?.invalidateAndCancel() }

    struct SMSMessageJSON: Codable {
        let id: Int64
        let address: String
        let body: String
        let date: Int64
        let type: Int
        let read: Bool
        /// The phone's one spelling of this number. Absent for sender IDs and on older versions.
        var key: String? = nil
    }

    struct SMSResponse: Codable {
        let messages: [SMSMessageJSON]
        let total: Int
        let hasMore: Bool
    }

    struct SyncPage: Codable {
        let `protocol`: Int
        let after: Int64
        let upper: Int64
        let next: Int64
        let hasMore: Bool
        let messages: [SMSMessageJSON]

        func validate(after expected: Int64, upper boundary: Int64?) throws {
            guard self.protocol == 2, after == expected, after >= 0, upper >= after,
                  boundary == nil || upper == boundary, next >= after, next <= upper,
                  messages.count <= 200,
                  hasMore ? (next > after && next < upper && messages.last?.id == next) : next == upper
            else { throw SyncError.invalidResponse }
            var previous = after
            for message in messages {
                guard message.id > previous, message.id <= next,
                      (-62_135_596_800_000...253_402_300_799_999).contains(message.date),
                      message.address.utf16.count <= 512, message.body.utf16.count <= 16_384,
                      (message.key?.utf16.count ?? 0) <= 32,
                      Int16(exactly: message.type) != nil else { throw SyncError.invalidResponse }
                previous = message.id
            }
        }
    }

    func fetchSyncPage(after: Int64, upper: Int64?) async throws -> SyncPage {
        guard let baseURL, var components = URLComponents(string: baseURL) else { throw SyncError.invalidURL }
        components.path = "/api/sync"
        components.queryItems = [URLQueryItem(name: "after", value: String(after)),
                                 URLQueryItem(name: "limit", value: "200")]
        if let upper { components.queryItems?.append(URLQueryItem(name: "upper", value: String(upper))) }
        guard let url = components.url else { throw SyncError.invalidURL }
        let (data, _) = try await authenticatedData(from: url)
        let page = try Self.decode(SyncPage.self, from: data)
        try page.validate(after: after, upper: upper)
        return page
    }

    struct DeviceInfo: Codable {
        let deviceName: String
        let totalSMS: Int?
        let lastMessageTimestamp: Int64?
        let version: String
        let syncProtocol: Int?
        let historyRevision: String?
        let recentPreview: Bool?
        /// Android is hiding recent texts with codes from the phone app. Absent on older versions.
        let codesDelayed: Bool?
        /// The user is approving this Mac on the phone right now.
        var approvingCodes: Bool? = nil
        /// Country the phone used for conversation keys.
        let numberRegion: String?
    }

    struct PairResponse: Codable {
        let paired: Bool
        let deviceToken: String?
        let proof: String?
        let deviceName: String?
    }

    struct ContactJSON: Codable {
        let name: String
        let number: String
        var aliases: [String]? = nil
    }

    struct ContactsResponse: Codable {
        let contacts: [ContactJSON]
        let total: Int
    }

    func configure(host: String, port: Int) {
        baseURL = (1...65535).contains(port) ? PhoneEndpoint.url(scheme: "https", host: host, port: port)?.absoluteString : nil
    }

    /// Totals make the phone count every message, so ask for them only when they will be used.
    func fetchDeviceInfo(totals: Bool = false) async throws -> DeviceInfo {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/info\(totals ? "" : "?light=1")") else {
            throw SyncError.invalidURL
        }
        let (data, _) = try await authenticatedData(from: url)
        let info = try Self.decode(DeviceInfo.self, from: data)
        guard !info.deviceName.isEmpty, info.deviceName.utf16.count <= 256, info.version.utf16.count <= 64,
              (info.historyRevision?.utf16.count ?? 0) <= 128, (info.numberRegion?.utf16.count ?? 0) <= 8, (info.totalSMS ?? 0) >= 0 else { throw SyncError.invalidResponse }
        return info
    }

    func fetchRecentPreview() async throws -> SyncPage {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/recent") else { throw SyncError.invalidURL }
        let (data, _) = try await authenticatedData(from: url)
        let page = try Self.decode(SyncPage.self, from: data)
        try page.validate(after: 0, upper: nil)
        return page
    }

    struct PairedPhone { let deviceToken: String; let name: String? }

    /// Nil when this phone is not waiting for this code, which is the normal answer until it is scanned.
    func pair(_ offer: PairingOffer) async throws -> PairedPhone? {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/pair") else { throw SyncError.invalidURL }
        guard let session, let fingerprint else { throw SecureConnectionError.missingIdentity }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // Lets the phone show which Mac this is. Sent only over the pinned connection.
        if let name = Host.current().localizedName.map({ String($0.prefix(64)) })?
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics), !name.isEmpty {
            request.setValue(name, forHTTPHeaderField: "X-SMSync-Mac-Name")
        }
        request.httpBody = Data("nonce=\(offer.nonce)&proof=\(offer.proof(fingerprint: fingerprint))".utf8)
        let (data, response) = try await Self.boundedData(for: request, session: session, readUnauthorized: true)
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidResponse }
        if http.statusCode == 401 { return nil }
        guard http.statusCode == 200 else { throw SyncError.httpStatus(http.statusCode) }
        let reply = try Self.decode(PairResponse.self, from: data)
        // Without the phone's proof, anything on this network could claim to be the phone.
        guard reply.paired, let token = reply.deviceToken, let proof = reply.proof,
              PairingCredential(deviceToken: token, fingerprint: fingerprint).isValid,
              offer.accepts(phoneProof: proof, fingerprint: fingerprint, token: token) else { throw SyncError.invalidResponse }
        return PairedPhone(deviceToken: token, name: reply.deviceName.map { String($0.prefix(64)) }.flatMap { $0.isEmpty ? nil : $0 })
    }

    func fetchAllSMS(offset: Int = 0, limit: Int = 200) async throws -> SMSResponse {
        guard (0...100_000).contains(offset), (1...200).contains(limit) else { throw SyncError.invalidURL }
        guard let baseURL, let url = URL(string: "\(baseURL)/api/sms?offset=\(offset)&limit=\(limit)") else {
            throw SyncError.invalidURL
        }
        let (data, _) = try await authenticatedData(from: url)
        let response = try Self.decode(SMSResponse.self, from: data)
        guard response.total >= 0, response.messages.count <= limit else { throw SyncError.invalidResponse }
        let messages = response.messages.sorted { $0.id < $1.id }
        let upper = messages.last?.id ?? 0
        try SyncPage(protocol: 2, after: 0, upper: upper, next: upper, hasMore: false, messages: messages).validate(after: 0, upper: nil)
        return response
    }

    func fetchContacts() async throws -> ContactsResponse {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/contacts") else {
            throw SyncError.invalidURL
        }
        let (data, _) = try await authenticatedData(from: url)
        let response = try Self.decode(ContactsResponse.self, from: data)
        guard response.contacts.count <= 10_000, response.total == response.contacts.count,
              response.contacts.allSatisfy({ $0.name.utf16.count <= 512 && $0.number.utf16.count <= 512
                  && ($0.aliases?.count ?? 0) <= 2
                  && ($0.aliases ?? []).allSatisfy { $0.utf16.count <= 512 } }) else { throw SyncError.invalidResponse }
        return response
    }

    func revokePairing() async throws {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/unpair"),
              let deviceToken, let session else { throw SyncError.unauthorized }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await Self.boundedData(for: request, session: session)
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidResponse }
        // A previously revoked credential is already unable to access the phone.
        guard http.statusCode == 200 || http.statusCode == 401 else { throw SyncError.httpStatus(http.statusCode) }
        if http.statusCode == 200 {
            struct Revocation: Decodable { let revoked: Bool }
            guard (try? Self.decode(Revocation.self, from: data).revoked) == true else { throw SyncError.invalidResponse }
        }
    }

    private func authenticatedData(from url: URL) async throws -> (Data, URLResponse) {
        guard let deviceToken, !deviceToken.isEmpty else { throw SyncError.unauthorized }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")
        guard let session else { throw SecureConnectionError.missingIdentity }
        let (data, response) = try await Self.boundedData(for: request, session: session)
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidResponse }
        if http.statusCode == 401 { throw SyncError.unauthorized }
        if http.statusCode == 403 { throw SyncError.permissionDenied }
        if http.statusCode == 413 { throw SyncError.responseTooLarge }
        guard http.statusCode == 200 else { throw SyncError.httpStatus(http.statusCode) }
        return (data, response)
    }

    private nonisolated static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw SyncError.invalidResponse }
    }

    private nonisolated static func boundedData(for request: URLRequest, session: URLSession, readUnauthorized: Bool = false) async throws -> (Data, URLResponse) {
        let limit = 8 * 1024 * 1024
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(for: request) }
        catch {
            // A deliberate cancellation stays a cancellation, even after an earlier rejection.
            try Task.checkCancellation()
            if (session.delegate as? PinnedSessionDelegate)?.identityRejected == true { throw SyncError.identityChanged }
            throw error
        }
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidResponse }
        // Status errors do not need their response body; retain the code for route-specific handling.
        if http.statusCode != 200 && !(http.statusCode == 401 && readUnauthorized) { return (Data(), response) }
        guard response.expectedContentLength <= Int64(limit) else { throw SyncError.responseTooLarge }
        guard response.mimeType?.lowercased() == "application/json" else { throw SyncError.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < limit else { throw SyncError.responseTooLarge }
            data.append(byte)
        }
        return (data, response)
    }

    enum SyncError: LocalizedError {
        case incompatibleProtocol
        case identityChanged
        case invalidURL
        case invalidResponse
        case unauthorized
        case permissionDenied
        case responseTooLarge
        case httpStatus(Int)

        var errorDescription: String? {
            switch self {
            case .incompatibleProtocol: return "Update the Android app to use resumable sync, then reconnect."
            case .identityChanged: return "The device at this address is not the phone you paired. If you reset the phone or reinstalled SMSync, pair again."
            case .invalidURL: return "The phone’s address isn’t valid."
            case .invalidResponse: return "The phone returned an invalid response."
            case .permissionDenied: return "SMSync can’t read the texts on your phone. Open it there and allow access."
            case .responseTooLarge: return "Phone data exceeds the supported transfer limits. Sync is paused and saved history is unchanged by this response."
            case .unauthorized: return "Your phone no longer recognizes this Mac. Connect it again."
            case .httpStatus(let status): return "The phone returned an error (\(status))."
            }
        }
    }
}
