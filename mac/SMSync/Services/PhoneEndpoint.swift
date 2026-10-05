import Foundation
import Darwin

/// A host and optional port, never a URL containing credentials, paths, or queries.
struct PhoneEndpoint {
    let host: String
    let port: Int

    init(_ input: String) throws {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var host = value
        var port = 8484
        if value.hasPrefix("[") {
            guard let end = value.firstIndex(of: "]") else { throw InvalidAddress() }
            host = String(value[value.index(after: value.startIndex)..<end])
            guard host.contains(":") else { throw InvalidAddress() }
            let suffix = String(value[value.index(after: end)...])
            if !suffix.isEmpty {
                guard suffix.hasPrefix(":"), suffix.dropFirst().utf8.allSatisfy({ (48...57).contains($0) }), let parsed = Int(suffix.dropFirst()) else { throw InvalidAddress() }
                port = parsed
            }
        } else if value.filter({ $0 == ":" }).count == 1 {
            let parts = value.split(separator: ":", omittingEmptySubsequences: false)
            guard parts[1].utf8.allSatisfy({ (48...57).contains($0) }), let parsed = Int(parts[1]) else { throw InvalidAddress() }
            host = String(parts[0]); port = parsed
        }
        guard (1...65535).contains(port), !host.isEmpty else { throw InvalidAddress() }
        if host.contains(":") {
            let parts = host.split(separator: "%", omittingEmptySubsequences: false)
            guard parts.count <= 2 else { throw InvalidAddress() }
            var address = in6_addr()
            guard String(parts[0]).withCString({ inet_pton(AF_INET6, $0, &address) }) == 1 else { throw InvalidAddress() }
            if parts.count == 2 {
                let scope = String(parts[1])
                guard !scope.isEmpty, scope.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }),
                      if_nametoindex(scope) != 0 || (UInt32(scope) ?? 0) > 0 else { throw InvalidAddress() }
            }
        } else {
            if host.hasSuffix(".") { host.removeLast() }
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            guard host.utf8.count <= 253, labels.allSatisfy({ label in
                !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-" &&
                label.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }
            }) else { throw InvalidAddress() }
            if host.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }) {
                var address = in_addr()
                guard host.withCString({ inet_pton(AF_INET, $0, &address) }) == 1 else { throw InvalidAddress() }
            }
        }
        self.host = host.lowercased(); self.port = port
    }

    static func url(scheme: String, host: String, port: Int, path: String = "") -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host.contains(":") ? "[\(host)]" : host
        components.port = port
        components.path = path
        return components.url
    }

    struct InvalidAddress: LocalizedError {
        var errorDescription: String? { "Enter a hostname or IP address, optionally with a port (1–65535). Use [IPv6]:port for IPv6 with a port. Do not include https:// or a path." }
    }
}
