import CoreBluetooth
import Foundation

/// Lets the phone find this Mac once, so Android 17 will treat SMSync as a companion app and stop
/// delaying texts with codes. It carries no data, accepts no connections, and proves no identity:
/// message access still depends only on the paired credential and pinned certificate.
@MainActor
final class CompanionAdvertiser: NSObject, ObservableObject {
    enum State: Equatable { case idle, starting, visible, failed(String) }
    @Published private(set) var state = State.idle

    /// Keep in step with CompanionAccess.SERVICE_UUID in the Android app.
    private static let service = CBUUID(string: "7D3F0C52-5C1E-4A55-9D0B-5A4D53594E43")
    private static let visibleFor: UInt64 = 180
    private var manager: CBPeripheralManager?
    private var expiry: Task<Void, Never>?

    /// Creating the manager can show the system Bluetooth prompt, so only call this from a user action.
    func start() {
        stop()
        state = .starting
        manager = CBPeripheralManager(delegate: self, queue: .main)
    }

    func stop() {
        expiry?.cancel(); expiry = nil
        manager?.delegate = nil
        manager?.stopAdvertising()
        manager = nil
        if state != .idle { state = .idle }
    }

    private func fail(_ message: String) {
        stop()
        state = .failed(message)
    }

    private func powerChanged(_ id: ObjectIdentifier) {
        guard let manager, ObjectIdentifier(manager) == id else { return }
        switch manager.state {
        case .poweredOn:
            guard !manager.isAdvertising else { return }
            // A short name fits beside the 128-bit service identifier.
            manager.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [Self.service],
                                      CBAdvertisementDataLocalNameKey: "SMSync Mac"])
        case .poweredOff: fail("Bluetooth is off. Turn it on, then try again.")
        case .unauthorized: fail("SMSync isn’t allowed to use Bluetooth. Allow it in System Settings > Privacy & Security > Bluetooth, then try again.")
        case .unsupported: fail("This Mac can’t be found over Bluetooth, so codes stay delayed.")
        default: break // Resetting or not yet known; another callback follows.
        }
    }

    private func started(_ id: ObjectIdentifier, succeeded: Bool) {
        guard let manager, ObjectIdentifier(manager) == id else { return }
        guard succeeded else { return fail("Could not make this Mac visible over Bluetooth. Try again.") }
        state = .visible
        expiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.visibleFor * 1_000_000_000)
            if !Task.isCancelled { self?.stop() }
        }
    }
}

// The manager was created with the main queue, so its callbacks already run on the main actor.
extension CompanionAdvertiser: CBPeripheralManagerDelegate {
    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        let id = ObjectIdentifier(peripheral)
        MainActor.assumeIsolated { powerChanged(id) }
    }

    nonisolated func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        let id = ObjectIdentifier(peripheral), succeeded = error == nil
        MainActor.assumeIsolated { started(id, succeeded: succeeded) }
    }
}
