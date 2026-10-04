# Work log

Each fix commit includes an entry here, together with any corresponding `TODO.md` update. Entries record what changed, validation performed, and remaining limitations. Commit subjects identify the associated commits without embedding self-referential hashes.

## 2026-10-03 — Record production-readiness plan

- Commit subject: `docs: record production readiness backlog and work log`
- Saved all 22 review items, their priorities, and public-release acceptance checks in `TODO.md`.
- Validation: compared the backlog with the implementation review; no application code changed.
- Next: enforce authorization across the Android server and Mac client (item 1).

## 2026-10-03 — Enforce paired access to phone data

- Commit subject: `fix: require paired credentials for phone data and live updates`
- Completed TODO item 1: removed remote PIN retrieval and required a registered bearer credential for device information, messages, contacts, and WebSocket upgrades. Pairing uses POST form data and returns a token only after persistence succeeds.
- Phone credentials are stored as SHA-256 hashes. PIN consumption and credential registration are serialized across AuthManager instances. PINs expire after two minutes, lock after five failed attempts, and are no longer logged. PINs use ASCII digits regardless of locale.
- The Mac sends its credential on data requests and WebSocket reconnects, rejects missing pairing tokens, avoids caching HTTP responses, refuses HTTP redirects, and opens pairing again after an unauthorized sync response. Legacy prototype installations must update both apps and pair again.
- Added 11 Android unit tests for authorization boundaries, persistence, PIN expiration/lockout, concurrent pairing, and WebSocket upgrades; all pass. Android debug APK builds successfully.
- Added 5 Mac request regression checks covering authenticated requests, missing/invalid credentials, POST pairing, and rejected PINs; all pass with `bash mac/test-auth.sh`. `swift build` passes.
- Validation environment: Gradle required explicit installed JDK/Android SDK paths and compiler/cache access outside the sandbox. XCTest is absent from the installed Command Line Tools, so the focused Swift checks use a standalone executable with URLProtocol stubs. No physical-device pairing or live socket delivery test has been performed.
- Remaining limitations: HTTP/WS is still unencrypted; Mac credentials remain in UserDefaults; cryptographic device verification and revocation are still pending (item 2). Existing Swift concurrency and package-resource warnings remain tracked under items 10 and 21.
- Next: secure transport, device identity, credential storage, and revocation (item 2).

## 2026-10-04 — Secure transport, verified identities, and revocation

- Commit subject: `fix: pin TLS identities and protect and revoke pairing credentials`
- Completed TODO item 2 using platform TLS and an out-of-band full certificate fingerprint. Android now serves TLS 1.2+ only with a persistent, non-exportable P-256 key in Android Keystore. The Mac uses HTTPS/WSS, verifies the pinned certificate before sending a PIN or credential, and rejects redirects and identity mismatches without fallback.
- Replaced PIN-only entry with `SMSYNC1:<certificate fingerprint>:<PIN>` and a shared Mac pairing form. The code comes from the phone itself; its PIN remains single-use, expires after two minutes, and locks after five failed attempts. Easier code transfer and broader onboarding polish remain item 15.
- Stored the token and verified fingerprint together in a non-synchronizing Mac Keychain record. Keychain errors fail closed. Removed the old UserDefaults token; invalidated Android credentials and active PINs from the plaintext protocol. Both apps must be upgraded and paired again. Disabled Android backups and explicitly excluded preference transfer.
- Added authenticated self-revocation on the Mac and removal of all paired Macs on Android. Revocation closes existing WebSockets and rejects subsequent access. The Mac retains its pairing when remote revocation cannot be confirmed, allowing retry; cached messages are not deleted. Bytes already in flight cannot be retracted.
- Isolated the Mac client/sync coordinator on the main actor, gave sessions immutable pins, canceled obsolete sessions, and guarded asynchronous pairing/sync results during connection changes. Made WebSocket membership thread-safe and removed phone-number logging from the SMS observer. General concurrency, background lifecycle, and cache cancellation work remain separate TODO items.
- Validation passed: 14 Android unit tests; Android debug build; 1 instrumentation test on a read-only Pixel 7 Pro emulator (Android 17), exercising actual non-exportable Keystore identity, explicit TLS 1.2 pairing, WebSocket closure on revocation, 401 after revocation, and plaintext rejection; 5 Mac request checks; 8 Mac security scenarios covering real Keychain CRUD, failed storage/legacy migration, actual HTTPS/WSS, wrong-certificate rejection before credential delivery, redirects, and revocation; `swift build`; `git diff --check`.
- Integration testing caught and fixed Android Conscrypt's need for `DIGEST_NONE` authorization when signing a prehashed TLS transcript. The portable Mac TLS fixture explicitly uses SHA-256 and named EC parameters to work across installed OpenSSL/LibreSSL versions. Test-created Keychain records and TLS fixtures are removed by the harness.
- Added `SECURITY.md` with the trust model, storage/migration behavior, revocation semantics, platform references, and remaining validation limits. No physical-device, complete interactive pairing, independent security review, or signed-release validation is claimed.
- Next: Android distribution/permission strategy, required target API, and removal of the incomplete default-SMS-app path (item 3).

## 2026-10-04 — Prepare Android distribution and permissions

- Commit subject: `fix: prepare Android permissions and API 36 distribution`
- Completed the repository preparation for TODO item 3. Raised compile/target SDK to 36 while retaining minimum API 26. Updated AGP to 8.10.1, Gradle to 8.11.1, and Kotlin to 2.2.21 with the supported compiler-options DSL. Checked official Play and toolchain documentation for the required target and version compatibility.
- Removed the default-SMS-app action, its button/string, both nonfunctional SMS/MMS delivery receivers, and the unused RECEIVE_SMS permission. READ_SMS remains the only requested SMS permission; the existing content observer detects provider changes.
- Added a visible disclosure before SMS permission approval explaining message/code access, encrypted transfers to paired Macs, background access, and retained Mac copies. Replaced the button toggle group with a single permission action.
- Enabled system-window inset handling on the main scroll view and added the newer foreground-service timeout callback to stop foreground operation and request service shutdown. Replaced the unconditional background-running promise. The complete service lifecycle, cleanup, recovery, and physical-device behavior remain item 4.
- Added `docs/ANDROID_DISTRIBUTION.md` with the cross-device exception strategy, permission inventory, concrete declaration draft, reviewer demonstration, installer restrictions, and unsubmitted Play release gates. Updated README and TODO; actual store approval is explicitly unchecked in the public-release checklist.
- Validation: `:app:assembleDebug` succeeded using JDK 21 and SDK 36; `git diff --check` passed. Gradle downloaded the new toolchain and missing SDK platform using the existing SDK license. Existing deprecated NanoHTTPD/Wi-Fi APIs and an SDK tooling XML-version warning remain. No tests were added or run for this item, and no interactive/emulator/physical-device behavior is claimed as validated.
- No store submission was made. Hosted privacy policy, signing, reviewer artifacts, permission approval, and validation through the intended installer remain release dependencies.
- Next: redesign Android background operation and finish lifecycle/error recovery (item 4).
