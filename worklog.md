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

## 2026-10-04 — Make Android background sync explicit and recoverable

- Commit subject: `fix: own Android sync service lifecycle and recovery`
- Implemented the code portion of item 4. Selected Android's remoteMessaging foreground-service type for cross-device text transfer, with an untyped foreground service on older supported versions. Removed the dataSync type and the permanent high-performance Wi-Fi lock/WAKE_LOCK permission. The multicast discovery lock exists only while discovery runs.
- Added Start/Pause controls and a notification Pause action. Foreground promotion precedes TLS, provider, and discovery work. Removed automatic starts from activity resume/permission approval and sticky process resurrection. Process death, system Stop, force-stop, and reboot require explicit Start sync; the UI reports paused state instead of pretending to be waiting for a Mac.
- Serialized resource creation/rollback/cleanup on a worker shared across service instances. Network session generations reject obsolete requests and callbacks. Partial startup failures release acquired resources and present retry guidance. Stop and defensive timeout callbacks invalidate admission and terminate foreground operation immediately, then clean up sockets, observer, discovery, and multicast resources off the UI thread.
- Monitored Wi-Fi link addresses, including local-only networks. Bound the server and discovery to the selected Wi-Fi IPv4 address; loss/change invalidates the old session and rebuilds it. No mobile-data fallback or IPv6-only support is claimed.
- Checked SMS permission/AppOps before requests and periodically while enabled; provider/observer denial stops sync. Contacts denial returns an empty list without requiring contacts for SMS. Revoking all pairings now pauses service and clears credentials without creating a new service just for revocation.
- Moved observer reads off the main thread, coalesced pending observer callbacks, and isolated live socket delivery behind a bounded queue. Saturated delivery closes connections for reconnect/history recovery, which remains dependent on TODO item 5. Shutdown closes raw sockets without waiting to send WebSocket close frames. Connection state accounts for all remaining clients.
- Added `docs/ANDROID_BACKGROUND.md` with the lifecycle contract and outstanding physical-device acceptance scenarios; updated Android distribution guidance, README, and TODO. Item 4 intentionally remains unchecked until device, overnight, and battery validation is complete.
- Validation: Android `:app:assembleDebug` and `git diff --check` passed. Compilation caught an unavailable platform permission-listener API; replaced it with public permission/AppOps checks and a cancellable 30-second foreground-service check. Existing NanoHTTPD deprecated parameter access remains. No tests were added or run; no emulator, physical-device, battery, or end-to-end recovery verification is claimed.
- Remaining: physical acceptance for item 4, durable interrupted-sync recovery (item 5), broader networking support (item 9), and complete permission onboarding/UI polish. Service-type selection still requires the final Play declaration and external review.

## 2026-10-04 — Resume and reconcile SMS history in durable pages

- Commit subject: `fix: reconcile SMS history with durable per-phone checkpoints`
- Implemented TODO item 5 with authenticated protocol 2 ID-range pages. Android fixes an upper ID per pass, uses ordered keyset queries with one-row lookahead, validates cursor inputs/provider ordering, and treats missing provider cursors as failures. Offset shifts and equal/old message timestamps no longer control the Mac's sync position.
- Mac validates each response, imports at most 200 messages at once, and atomically saves phone-scoped upserts, missing-range deletions, and the next checkpoint. Save errors roll back and propagate. Completed passes remove obsolete high IDs after provider resets/emptying. Interrupted requests resume the last committed page; no full-history in-memory accumulation or timestamp-based catch-up remains in the active sync path.
- Added phone identity and checkpoint fields plus an explicit migration from the original programmatic Core Data model. The certificate fingerprint scopes records and cursors across address/token changes. Original unscoped history remains separately labeled Archived; it is not guessed to belong to the paired phone. Converted millisecond timestamps with floating-point division and rounded reconstruction instead of integer-second truncation.
- Provider inserts, edits, and deletions now emit sync-required hints. Polling, reconnects, and live hints use one reconciliation task. Live events never write messages directly. A later pass catches changes behind a cursor and above the pass bound; this is eventual reconciliation, not a frozen provider snapshot or change journal.
- Introduced one database writer and a session commit guard: invalidation and the final save are serialized so canceled work cannot later commit a queued page. Clear invalidates sync before deleting history/checkpoints. This provides the necessary foundation for item 5; the remaining persistence constraints, error UX, and full asynchronous-path audit remain items 6 and 7.
- Validation: Android `:app:assembleDebug`, Mac `swift build`, and `git diff --check` pass. No tests were added or run. Migration, interrupted-save recovery, multiple-phone isolation, concurrent provider mutations, and large-history runtime behavior remain unverified release checks.
- Added `docs/SYNC_PROTOCOL.md`, updated README/background documentation, and recorded the completed implementation and remaining checks in TODO. Every reconciliation pass currently traverses history; indexing, incremental optimization, and UI scale remain item 11. Unknown-schema/store-load failures still use the existing fatal-error path, to be replaced in item 6.
- Next: database constraints, migration validation, and recoverable persistence failures (item 6). Physical-device acceptance for item 4 remains open.
