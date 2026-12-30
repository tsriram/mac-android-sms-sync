import Foundation
import Security

struct PairingCredential: Codable, Equatable {
    let deviceToken: String
    let fingerprint: String

    var isValid: Bool {
        PhoneIdentity.validFingerprint(fingerprint) && deviceToken.utf8.count == 64 &&
            deviceToken.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

protocol PairingCredentialStoring {
    func load() throws -> PairingCredential?
    func save(_ credential: PairingCredential) throws
    func remove() throws
}

final class KeychainPairingStore: PairingCredentialStoring {
    private let service: String
    init(service: String = "com.smsync.mac.pairing.v2") { self.service = service }
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "paired-phone",
         kSecAttrSynchronizable as String: false]
    }

    func load() throws -> PairingCredential? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SecureConnectionError.keychain(status) }
        guard let data = result as? Data,
              let credential = try? JSONDecoder().decode(PairingCredential.self, from: data), credential.isValid else {
            throw SecureConnectionError.invalidCredential
        }
        return credential
    }

    func save(_ credential: PairingCredential) throws {
        guard credential.isValid else { throw SecureConnectionError.invalidCredential }
        let data = try JSONEncoder().encode(credential)
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let insertion = query.merging(attributes) { _, value in value }
            let added = SecItemAdd(insertion as CFDictionary, nil)
            guard added == errSecSuccess else { throw SecureConnectionError.keychain(added) }
        } else if status != errSecSuccess { throw SecureConnectionError.keychain(status) }
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecureConnectionError.keychain(status) }
    }
}
