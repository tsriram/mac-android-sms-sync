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
        if let fingerprint, PairingCode.validFingerprint(fingerprint) {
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
        let page = try JSONDecoder().decode(SyncPage.self, from: data)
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
    }

    struct PairResponse: Codable {
        let paired: Bool
        let deviceToken: String?
        let error: String?
    }

    struct ContactJSON: Codable {
        let name: String
        let number: String
    }

    struct ContactsResponse: Codable {
        let contacts: [ContactJSON]
        let total: Int
    }

    func configure(host: String, port: Int) {
        baseURL = (1...65535).contains(port) ? PhoneEndpoint.url(scheme: "https", host: host, port: port)?.absoluteString : nil
    }

    func fetchDeviceInfo() async throws -> DeviceInfo {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/info?light=1") else {
            throw SyncError.invalidURL
        }
        let (data, _) = try await authenticatedData(from: url)
        return try JSONDecoder().decode(DeviceInfo.self, from: data)
    }

    func fetchRecentPreview() async throws -> SyncPage {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/recent") else { throw SyncError.invalidURL }
        let (data, _) = try await authenticatedData(from: url)
        let page = try JSONDecoder().decode(SyncPage.self, from: data)
        try page.validate(after: 0, upper: nil)
        return page
    }

    func initPairing(pin: String) async throws -> PairResponse {
        guard pin.count == 6, pin.utf8.allSatisfy({ (48...57).contains($0) }),
              let baseURL, let url = URL(string: "\(baseURL)/api/pair") else {
            throw SyncError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("pin=\(pin)".utf8)
        guard let session else { throw SecureConnectionError.missingIdentity }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidResponse }
        guard http.statusCode == 200 || http.statusCode == 401 else {
            throw SyncError.httpStatus(http.statusCode)
        }
        return try JSONDecoder().decode(PairResponse.self, from: data)
    }

    func fetchAllSMS(offset: Int = 0, limit: Int = 500) async throws -> SMSResponse {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/sms?offset=\(offset)&limit=\(limit)") else {
            throw SyncError.invalidURL
        }
        let (data, _) = try await authenticatedData(from: url)
        return try JSONDecoder().decode(SMSResponse.self, from: data)
    }

    func fetchSMSSince(timestamp: Int64) async throws -> SMSResponse {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/sms?since=\(timestamp)") else {
            throw SyncError.invalidURL
        }
        let (data, _) = try await authenticatedData(from: url)
        return try JSONDecoder().decode(SMSResponse.self, from: data)
    }

    func fetchContacts() async throws -> ContactsResponse {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/contacts") else {
            throw SyncError.invalidURL
        }
        let (data, _) = try await authenticatedData(from: url)
        return try JSONDecoder().decode(ContactsResponse.self, from: data)
    }

    func revokePairing() async throws {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/unpair"),
              let deviceToken, let session else { throw SyncError.unauthorized }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidResponse }
        // A previously revoked credential is already unable to access the phone.
        guard http.statusCode == 200 || http.statusCode == 401 else { throw SyncError.httpStatus(http.statusCode) }
        if http.statusCode == 200 {
            struct Revocation: Decodable { let revoked: Bool }
            guard (try? JSONDecoder().decode(Revocation.self, from: data).revoked) == true else { throw SyncError.invalidResponse }
        }
    }

    private func authenticatedData(from url: URL) async throws -> (Data, URLResponse) {
        guard let deviceToken, !deviceToken.isEmpty else { throw SyncError.unauthorized }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")
        guard let session else { throw SecureConnectionError.missingIdentity }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidResponse }
        if http.statusCode == 401 { throw SyncError.unauthorized }
        guard http.statusCode == 200 else { throw SyncError.httpStatus(http.statusCode) }
        return (data, response)
    }

    enum SyncError: LocalizedError {
        case incompatibleProtocol
        case invalidURL
        case invalidResponse
        case unauthorized
        case httpStatus(Int)

        var errorDescription: String? {
            switch self {
            case .incompatibleProtocol: return "Update the Android app to use resumable sync, then reconnect."
            case .invalidURL: return "The phone address or pairing PIN is invalid."
            case .invalidResponse: return "The phone returned an invalid response."
            case .unauthorized: return "Pair this Mac with your phone again to continue."
            case .httpStatus(let status): return "The phone returned an error (\(status))."
            }
        }
    }
}
