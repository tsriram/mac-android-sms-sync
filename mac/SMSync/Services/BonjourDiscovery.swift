import Foundation
import Combine

@MainActor
class BonjourDiscovery: ObservableObject {
    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var notice: String?
    @Published private(set) var isScanning = false

    struct DiscoveredDevice: Identifiable {
        let name: String
        let hostName: String
        let port: Int
        var fingerprint: String? = nil
        var serviceID: String = "manual"
        var id: String { serviceID + "|" + hostName + ":" + String(port) }
    }

    private var generation = UUID()
    private var searchFailed = false
    private var browser: NetServiceBrowser?
    private var serviceDelegate: ServiceDelegate?
    private var services: [String: NetService] = [:]
    private var resolved: [String: [DiscoveredDevice]] = [:]
    private var refreshTask: Task<Void, Never>?

    private func key(_ service: NetService) -> String { service.domain + "|" + service.type + "|" + service.name }

    #if DEBUG
    /// Tests turn this off so real phones nearby cannot affect them.
    static var browsesNetwork = true
    #endif

    func startDiscovery() {
        #if DEBUG
        guard Self.browsesNetwork else { return }
        #endif
        stopDiscovery()
        isScanning = true
        let ticket = generation
        let delegate = ServiceDelegate()
        delegate.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self, self.generation == ticket, self.isScanning else { return }
                self.handle(event)
            }
        }
        serviceDelegate = delegate
        let browser = NetServiceBrowser()
        self.browser = browser
        browser.delegate = delegate
        browser.searchForServices(ofType: "_smsync._tcp.", inDomain: "local.")
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                guard let self, self.generation == ticket else { return }
                if self.searchFailed {
                    self.searchFailed = false
                    self.browser?.stop()
                    self.browser?.searchForServices(ofType: "_smsync._tcp.", inDomain: "local.")
                }
                for service in self.services.values { service.resolve(withTimeout: 5) }
                if self.devices.isEmpty { self.notice = "No phone found. Start sync on your phone, check Local Network access and Wi-Fi, or connect manually. Guest Wi-Fi or a VPN may block discovery." }
            }
        }
    }

    func stopDiscovery() {
        generation = UUID()
        searchFailed = false
        refreshTask?.cancel(); refreshTask = nil
        browser?.delegate = nil; browser?.stop(); browser = nil
        for service in services.values { service.delegate = nil; service.stop() }
        serviceDelegate?.onEvent = nil; serviceDelegate = nil
        services.removeAll(); resolved.removeAll()
        devices = []; notice = nil; isScanning = false
    }

    private func publishDevices() {
        devices = resolved.values.flatMap { $0 }.sorted { $0.id < $1.id }
    }

    private func handle(_ event: ServiceDelegate.Event) {
        switch event {
        case .found(let service):
            let id = key(service)
            guard services[id] == nil else { return }
            services[id] = service
            service.delegate = serviceDelegate
            service.resolve(withTimeout: 5)
        case .removed(let service):
            let id = key(service)
            services.removeValue(forKey: id)?.stop()
            resolved[id] = nil
            publishDevices()
        case .failed(let service):
            guard services[key(service)] === service else { return }
            resolved[key(service)] = nil
            publishDevices()
            notice = "Could not resolve a phone address. Discovery will retry; you can also enter the address shown on your phone."
        case .searchFailed:
            searchFailed = true
            notice = "Local discovery is unavailable. Check Local Network access in System Settings and your Wi-Fi/VPN settings, then retry or connect manually."
        case .resolved(let service):
            guard services[key(service)] === service, (1...65535).contains(service.port) else { return }
            let txt = service.txtRecordData().map(NetService.dictionary(fromTXTRecord:)) ?? [:]
            let fingerprint = txt["fingerprint"].flatMap { String(data: $0, encoding: .utf8) }?.lowercased()
            var hosts: [String] = []
            for data in service.addresses ?? [] {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = data.withUnsafeBytes { raw -> Int32 in
                    guard raw.count >= MemoryLayout<sockaddr>.size, let base = raw.baseAddress else { return -1 }
                    return getnameinfo(base.assumingMemoryBound(to: sockaddr.self), socklen_t(raw.count), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST)
                }
                if result == 0 { hosts.append(String(cString: buffer)) }
            }
            if let host = service.hostName { hosts.append(host) }
            let id = key(service)
            resolved[id] = Array(Set(hosts)).compactMap { host in
                guard let endpoint = try? PhoneEndpoint(host) else { return nil }
                return DiscoveredDevice(name: service.name, hostName: endpoint.host, port: service.port,
                    fingerprint: fingerprint.flatMap { PairingCode.validFingerprint($0) ? $0 : nil }, serviceID: id)
            }
            notice = nil
            publishDevices()
        }
    }
}

class ServiceDelegate: NSObject, NetServiceDelegate, NetServiceBrowserDelegate {
    enum Event { case found(NetService), removed(NetService), resolved(NetService), failed(NetService), searchFailed }
    var onEvent: ((Event) -> Void)?
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) { onEvent?(.found(service)) }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) { onEvent?(.removed(service)) }
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) { onEvent?(.searchFailed) }
    func netServiceDidResolveAddress(_ sender: NetService) { onEvent?(.resolved(sender)) }
    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) { onEvent?(.failed(sender)) }
}
