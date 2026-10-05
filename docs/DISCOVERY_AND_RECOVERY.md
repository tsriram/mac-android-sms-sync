# Discovery and connection recovery

## Choosing a phone

An unpaired Mac lists discovered phones in its menu. Selecting a phone opens pairing; an advertisement alone never authorizes a connection. The pairing code still supplies the certificate fingerprint, and HTTPS/WSS still verify it before sending credentials.

Android advertises its model and certificate fingerprint in Bonjour TXT data. An already paired Mac only automatically selects advertised candidates matching the saved fingerprint. TXT data is an untrusted routing hint: copying a fingerprint into another advertisement cannot bypass TLS pinning. Advertisements expose a stable public identifier on the local network.

A live connection is not replaced simply because another phone or address appears. Discovery tracks services by domain, type, and name; keeps their resolved addresses; removes disappeared services; and refreshes resolution every 30 seconds. Resolution and browse failures produce troubleshooting guidance. A failed browse is retried on that refresh interval. Disappearance removes a candidate without dropping an otherwise working connection: multicast availability is not proof of TCP availability.

Old Android versions without fingerprint TXT data require the last successfully saved address or an explicit manual address for paired reconnection. Updating both apps enables discovery after address changes.

## Addresses

Manual entry accepts IPv4, ASCII hostnames, bare IPv6, and bracketed IPv6, with optional ports from 1 through 65535. IPv6 with a port uses `[address]:port`; bare IPv6 always uses port 8484. Scoped IPv6 uses the Mac's interface name or index, for example `[fe80::1234%en0]:8484`. URL schemes, credentials, paths, queries, malformed literals, and invalid ports are rejected with an inline explanation before connection work changes.

HTTP and WebSocket use the same bracket-aware URL builder. Bonjour numeric address resolution preserves scope IDs and checks conversion errors. All resolved addresses plus a DNS hostname remain candidates, so a later retry can use another address.

Android prefers usable Wi-Fi IPv4, falling back to non-link-local IPv6. TLS and JmDNS bind to that selected Wi-Fi address. IPv6-only binding is implemented but unverified on a physical network. Android link-local-only networks are not supported. Hotspot behavior, multicast filtering, scoped URLs, and dual-stack routing need the acceptance checks below.

## Retry ownership

HTTP failures stop polling and close the live socket so those paths cannot bypass the retry delay. Retry waits grow from roughly 2 seconds to at most 60 seconds, with 80–100% jitter. Attempts rotate through current fingerprint-matching candidates; without candidates they retain the explicit/current address or use the saved address. A full reconciliation resets the failure count. Sync Now explicitly overrides a pending delay.

When HTTP works but only the live socket fails, socket retries use their own capped exponential delay. A pong or received message confirms communication and resets its failure count. Each ping has an owned 15-second deadline; expiry closes the transport. Pings run every 30 seconds after a successful pong, so silent failure detection is not instantaneous. Disconnect cancels ping deadlines and reconnect tasks along with the transport.

## Sleep and network changes

Mac sleep invalidates connection work and stops discovery while preserving the user's intent to sync. Wake resumes discovery and durable reconciliation only if sync was still requested. Explicit pause, pairing cancellation, clear, and unpair do not silently resume on wake.

A network-path monitor detects availability and interface changes. Loss cancels connection work; return restarts discovery. Internet reachability is not required. Same-interface address changes may instead be detected by request failure and refreshed discovery. Android separately rebinds on Wi-Fi link-address changes.

Local Network permission, a guest network, client isolation, firewall rules, or VPN routing can block discovery or traffic. The UI gives these checks and a manual-address fallback. The Info.plist template declares the Bonjour service; the packaged app must include that plist (release item 21).

## Runtime acceptance still required

- Select between multiple phones, including identical model names, and verify another advertisement never steals the active pairing/connection.
- Spoof TXT fingerprint data with a different TLS certificate; confirm no credential is delivered.
- Change the phone address, remove/re-add services, fail resolution/browsing, and block multicast while retaining TCP connectivity.
- Validate manual input errors, custom ports, IPv4, hostnames, global/ULA IPv6, scoped IPv6, and IPv6-only Wi-Fi on supported systems.
- Interrupt HTTP and WSS independently; observe bounded retry spacing, endpoint rotation, explicit retry, and ping timeout cancellation.
- Sleep/wake during pairing, sync, and backoff; repeat after explicit pause/clear/unpair and verify no automatic resume.
- Switch Wi-Fi networks, remove network access, and use local-only Wi-Fi, a VPN, and guest isolation. Check status, checkpoint recovery, and battery behavior.

Builds alone do not establish these outcomes. No runtime or automated test execution is claimed for this change.
