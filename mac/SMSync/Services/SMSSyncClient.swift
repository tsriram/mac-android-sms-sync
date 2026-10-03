import Foundation
import Combine

class SMSSyncClient: ObservableObject {
    @Published var isConnected = false
    @Published var lastError: String?

    private var baseURL: String?
    private let session: URLSession
    private var deviceToken: String?

    init(session: URLSession? = nil) {
        self.session = session ?? URLSession(configuration: .ephemeral, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    func setDeviceToken(_ token: String?) {
        deviceToken = token
    }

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

    struct DeviceInfo: Codable {
        let deviceName: String
        let totalSMS: Int
        let lastMessageTimestamp: Int64
        let version: String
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
        baseURL = "http://\(host):\(port)"
    }

    func fetchDeviceInfo() async throws -> DeviceInfo {
        guard let baseURL, let url = URL(string: "\(baseURL)/api/info") else {
            throw SyncError.invalidURL
        }
        let (data, _) = try await authenticatedData(from: url)
        return try JSONDecoder().decode(DeviceInfo.self, from: data)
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

    private func authenticatedData(from url: URL) async throws -> (Data, URLResponse) {
        guard let deviceToken, !deviceToken.isEmpty else { throw SyncError.unauthorized }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidResponse }
        if http.statusCode == 401 { throw SyncError.unauthorized }
        guard http.statusCode == 200 else { throw SyncError.httpStatus(http.statusCode) }
        return (data, response)
    }

    enum SyncError: LocalizedError {
        case invalidURL
        case invalidResponse
        case unauthorized
        case httpStatus(Int)

        var errorDescription: String? {
            switch self {
            case .invalidURL: return "The phone address or pairing PIN is invalid."
            case .invalidResponse: return "The phone returned an invalid response."
            case .unauthorized: return "Pair this Mac with your phone again to continue."
            case .httpStatus(let status): return "The phone returned an error (\(status))."
            }
        }
    }
}

// Never forward a pairing PIN or bearer credential to a redirected destination.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
