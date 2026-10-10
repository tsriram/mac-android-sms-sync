import Foundation

enum PairingStoreFactory {
    static func make(environment: [String: String] = ProcessInfo.processInfo.environment) -> PairingCredentialStoring {
        #if DEBUG
        // Local ad-hoc builds can trigger repeated Keychain approval after rebuilding.
        // Opt back into the existing saved pairing when Keychain storage is desired.
        if environment["SMSYNC_USE_KEYCHAIN"] != "1" { return FilePairingStore() }
        #endif
        return KeychainPairingStore()
    }
}
