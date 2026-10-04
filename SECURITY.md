# Connection security

## Trust model

SMSync uses the platform TLS implementations with a certificate pinned through a code obtained from the phone. It does not implement a new encryption algorithm or password key exchange. Local-network discovery and saved addresses are untrusted hints about where to connect, not proof of device identity.

The threat model includes other devices on the LAN, interception of network traffic, and forged discovery results. It assumes the phone and Mac themselves are not compromised and that the user obtains the pairing code directly from their phone or through a trusted transfer. A stolen pairing code can authorize a Mac until its PIN expires, is used, or is locked by failed attempts.

## Pairing and transport

1. Android generates a persistent P-256 identity in Android Keystore. Its private key is non-exportable; hardware backing depends on the device. Its self-signed certificate is the identity pinned by the Mac.
2. The phone displays `SMSYNC1:<SHA-256 of certificate DER>:<six-digit PIN>`. The complete 256-bit fingerprint is used, never a shortened hash or a certificate fetched over an unverified connection.
3. The Mac establishes TLS and checks the exact certificate fingerprint, validity, and trust chain against the pinned certificate before transmitting the PIN. LAN hostname changes do not change the trusted identity. A mismatch cancels authentication; it never automatically replaces the pin.
4. The PIN is sent in a POST body. It expires after two minutes, can be used once, and is locked after five failed attempts. Generating a replacement requires local interaction on the phone.
5. The phone issues a random 256-bit bearer credential and stores only its SHA-256 hash. The Mac stores the token and certificate fingerprint as one Keychain record. HTTP and WebSocket sessions both use the immutable pinned identity. HTTP redirects are rejected.

The listener only accepts TLS 1.2 or newer. The clients only construct HTTPS and WSS URLs. There is no plaintext or trust-on-first-use fallback. The client and sync coordinator run on the main actor so a session's identity cannot change between selecting a credential and constructing its request. Obsolete connection results are discarded when switching or revoking pairings.

## Storage and upgrades

- The Android identity key remains in Keystore. Token hashes and short-lived PIN state live in app-private preferences. Android backup is disabled and preference transfer is explicitly excluded.
- The Mac record is a non-synchronizing Keychain generic password with `AfterFirstUnlockThisDeviceOnly` accessibility. No token is written to UserDefaults. Keychain failures are surfaced and never cause fallback to plaintext storage.
- Credentials and active PINs from the plaintext prototype are not trusted after this upgrade. Both apps must be updated and paired again.
- Reinstalling or clearing the phone app may replace its identity. Existing Macs must obtain a fresh code; an identity mismatch never silently repairs itself.
- Persistent message and contact caches are separate from pairing credentials; their retention and deletion work is tracked in TODO item 13.

## Revocation

The authenticated `POST /api/unpair` endpoint removes the caller's credential. The Mac clears its saved pairing only after revocation is acknowledged, or after the phone confirms the credential is already unauthorized. If the phone cannot be reached, the app reports failure and retains the credential so revocation can be retried.

Android's **Remove All Paired Macs** invalidates every credential and the active PIN. The server closes revoked WebSockets and checks authorization before admitting additional live events. Authorization locks are not held during blocking socket writes. Data already admitted to a connection or received by a Mac cannot be retracted. Removing a pairing does not delete cached message history.

## Validation

- Android unit tests cover unauthenticated routes, PIN expiry/lockout and concurrency, persistence, legacy rejection, and selective/all-device revocation.
- Android instrumentation exercises the actual Keystore identity, non-exportable private key, TLS 1.2 handshake, HTTP pairing over TLS, an open WebSocket closed by revocation, subsequent 401 responses, and plaintext rejection.
- Mac request checks cover credential headers, POST pairing, and error handling.
- Mac security checks exercise real Keychain operations, storage failure handling, actual HTTPS/WSS against a temporary TLS server, incorrect certificate rejection before HTTP credential delivery, and redirect rejection.

These checks do not replace an independent security review or physical-device and signed-release testing. Onboarding improvements, including an easier transfer of the full pairing code, remain in TODO items 14–15.

## References

- [Apple: manual server trust authentication](https://developer.apple.com/documentation/Foundation/performing-manual-server-trust-authentication)
- [Android: Keystore key generation parameters](https://developer.android.com/reference/android/security/keystore/KeyGenParameterSpec)
- [Apple: Keychain accessibility](https://developer.apple.com/documentation/security/ksecattraccessibleafterfirstunlockthisdeviceonly)
