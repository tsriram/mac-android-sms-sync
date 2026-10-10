import Foundation
import Combine

@MainActor
class PairingManager: ObservableObject {
    @Published private(set) var isPaired = false
    @Published private(set) var pairedDeviceName: String?
    private(set) var credential: PairingCredential?

    private let defaults: UserDefaults
    private let store: PairingCredentialStoring
    init(defaults: UserDefaults = .standard, store: PairingCredentialStoring = PairingStoreFactory.make()) {
        self.defaults = defaults
        self.store = store
        // Legacy credentials crossed plaintext connections and have no verified phone identity.
        // Never migrate them into a trusted pairing.
        defaults.removeObject(forKey: "pairing.deviceToken")
    }

    var usesFileStorage: Bool { store is FilePairingStore }

    var deviceToken: String? { credential?.deviceToken }
    var fingerprint: String? { credential?.fingerprint }
    var lastKnownHost: String? { defaults.string(forKey: "pairing.deviceHost") }
    var lastKnownPort: Int {
        let port = defaults.integer(forKey: "pairing.devicePort")
        return port == 0 ? 8484 : port
    }

    func completePairing(deviceToken: String, fingerprint: String, deviceName: String) throws {
        let value = PairingCredential(deviceToken: deviceToken, fingerprint: fingerprint)
        try store.save(value)
        credential = value
        defaults.set(deviceName, forKey: "pairing.deviceName")
        pairedDeviceName = deviceName
        isPaired = true
    }

    func checkPairingStatus() throws {
        credential = try store.load()
        isPaired = credential != nil
        pairedDeviceName = isPaired ? defaults.string(forKey: "pairing.deviceName") : nil
    }

    func unpair() throws {
        try store.remove()
        credential = nil
        isPaired = false
        pairedDeviceName = nil
        for key in ["pairing.deviceToken", "pairing.deviceName", "pairing.deviceHost", "pairing.devicePort"] {
            defaults.removeObject(forKey: key)
        }
    }

    func saveLastKnown(host: String, port: Int) {
        defaults.set(host, forKey: "pairing.deviceHost")
        defaults.set(port, forKey: "pairing.devicePort")
    }
}
