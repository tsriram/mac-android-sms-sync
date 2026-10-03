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
