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

## 2026-10-04 — Enforce persistence integrity and expose recovery

- Commit subject: `fix: enforce history uniqueness and recover from storage failures`
- Implemented item 6's persistence changes. Schema 3 requires identities and enforces unique `(deviceID, id)` messages and one checkpoint state per device. Imports retain atomic page/checkpoint saves with an error merge policy; conflicting writes cannot silently advance progress. Invalid encoded checkpoints restart reconciliation without discarding history.
- Retained exact schema 1/2 model definitions. Migration works on temporary stores, assigns archive identities to unscoped rows, preserves extra conflicting message copies as separate archives, normalizes checkpoint metadata, installs constraints, opens the resulting store, and compares message counts before replacing the live store. Unknown formats fail without an automatic reset. Runtime migration validation remains pending.
- Removed fatal startup exits, silent directory creation failures, and false empty/count results on fetch errors. Storage opening/migration runs off the UI thread. The database's observable state and view-context access are main-actor isolated; writes use a private serial context. Explicit entity descriptions avoid ambiguous subclass lookup across migration models.
- Added a shared storage notice in the menu bar and main window with opening progress, actionable error text, Retry, and Show Data Folder. Storage failures pause and cancel sync. Existing displayed history survives subsequent failures; raw Core Data errors containing potentially sensitive values are not shown. Retry reattempts startup or refreshes an already opened store; it does not erase unsupported/corrupt data.
- Replaced independent batch deletes with one transactional clear of messages and checkpoints. Sync is invalidated before clearing, new sync is gated while clearing, and UI counters/history clear only after the save succeeds. Failures roll back and surface through the storage notice.
- Validation: `swift build` and `git diff --check` passed. The existing package warnings for unhandled Info.plist/entitlements remain under release packaging. No tests were added or run; schema fixtures, migration interruption, constraint violations, disk/permission failures, and clear/retry behavior still require runtime validation. Item 6 remains unchecked for those acceptance checks.
- Added `docs/PERSISTENCE.md` and updated README, protocol documentation, and TODO. Large-history migration/clearing costs and abandoned migration-directory cleanup remain release work; temporary copies can contain sensitive messages.
- Next: complete the asynchronous-work ownership and cancellation audit (item 7). Items 4 and 6 retain their outstanding runtime acceptance checks.

## 2026-10-04 — Cancel obsolete connection work

- Commit subject: `fix: cancel obsolete connection work and reject stale callbacks`
- Implemented item 7's cancellation changes. The Mac coordinator owns pairing, reconciliation, storage retry, clear, revocation, and abandoned-token cleanup tasks. Disconnect/replacement invalidates the connection revision and database session, cancels HTTP and pairing clients, and stops socket, polling, and retry work. Late contacts, startup readiness, and retry callbacks check the current connection and explicit connection intent before changing state.
- Rebuilt WebSocket handling around owned receive, ping, and reconnect tasks, with socket identity and generation checks. Disconnect cancels the transport/session and all scheduled work. Bonjour now runs on the main actor, stops outstanding resolution and detaches delegates, and rejects queued callbacks from obsolete scans. Removed cross-scan duplicate suppression so a phone can be rediscovered after restarting.
- Extended database session checks to checkpoint repair, completed writes, and errors. Obsolete operations cannot refresh cleared history or report an error that disconnects a replacement connection. Final database saves remain serialized with invalidation; the serial clear follows any save already committed.
- Pairing cancellation closes its dedicated HTTP client and cannot save credentials or reopen the sheet after the connection changes. Known abandoned tokens get independent best-effort revocation; lost responses and unavailable phones remain limitations documented with phone-side recovery. Requested clear/revocation transactions finish independently and cannot replace a newer connection status.
- Removed implicit reconnect when opening the menu. Sync Now can explicitly resume a disconnected session; canceling pairing leaves it closed. Clear/revocation block new sync while their transactions are in progress.
- Validation: `swift build` and `git diff --check` passed. Compilation caught the callback-only WebSocket ping API in the installed SDK; bridged it with a throwing continuation. No tests were added or run. Delayed-response, disconnect/save/clear races, socket/discovery cancellation, and interactive recovery remain runtime acceptance checks; item 7 stays unchecked.
- Added `docs/ASYNC_OWNERSHIP.md` with operation lifetimes, transaction exceptions, limitations, and the outstanding checks. Contact cache scoping/deletion remains item 13.
- Next: truthful connection and sync states (item 8). Physical-device acceptance for item 4 and runtime acceptance for items 6–7 remain open.

## 2026-10-04 — Make connection and sync status truthful

- Commit subject: `fix: report confirmed connections and durable sync status`
- Implemented item 8's status changes. Mac pairing no longer counts as connected. Device information is confirmed before entering sync; green live status requires a completed reconciliation and confirmed WebSocket communication. Lost sockets show amber live recovery while polling continues; failed reconciliation shows automatic retry guidance. Incompatible protocol stops connection work. Clearing and revocation have explicit progress states.
- Centralized status titles/descriptions and color mapping across menu, Settings, and the newly displayed main-window connection banner. Added committed-page progress without a guessed percentage. Sync Now works during recovery without replacing the live socket, prevents duplicate in-flight sync, and cancels pending delayed retries before a new attempt. Settings can disconnect while discovery/recovery is active.
- Restored saved message counts and last completed sync from phone-scoped Core Data state at startup, storage recovery, pairing, and page completion. Reused the timestamp already saved atomically with the final page; removed the independent UI completion timestamp. Clear removes it transactionally; unpair hides that phone's summary. Relative menu timestamps refresh periodically and expose a full-date tooltip.
- Surfaced optional contact fetch failures without blocking message access; revoked contact requests return to pairing. Removed unused HTTP-client connection/error flags. Contact cache and empty-response behavior remain item 13.
- Corrected Android's prepared-response claim: Last request and request guidance replace Last sync/SMS transferred. Persisted request time separately from live-client status; it does not claim delivery or a Mac commit.
- Validation: Mac `swift build`, Android `:app:assembleDebug`, and `git diff --check` passed. Existing NanoHTTPD deprecated parameter warnings remain. No tests were added or run; status transitions, offline relaunch, delayed failures, and rendered UI still require runtime validation. Item 8 remains unchecked for those acceptance checks.
- Added `docs/SYNC_STATUS.md` with status evidence, statistics semantics, limitations, and pending checks. Next: discovery and reconnection (item 9).

## 2026-10-05 — Recover discovery and connections safely

- Commit subject: `fix: select trusted phones and recover network connections`
- Implemented item 9's networking changes. Unpaired Macs explicitly choose a discovered phone. Android advertises model and public certificate fingerprint; paired automatic selection filters by saved fingerprint, while TLS pinning remains the authorization boundary. Healthy connections are not replaced by newly resolved advertisements. Older advertisers retain saved/manual-address compatibility.
- Reworked Bonjour into a service/address collection keyed by domain/type/name, with disappearance handling, checked numeric address conversion, retained IPv4/IPv6/hostname alternatives, generation guards, 30-second resolution refresh, browse retry, and visible troubleshooting. Added the Bonjour service declaration to the app plist template; packaging that plist remains item 21.
- Added shared endpoint parsing and URL construction for hostname, IPv4, bracketed/bare/scoped IPv6, and optional validated ports. Invalid manual input stays visible with an explanation. Android now falls back to a non-link-local Wi-Fi IPv6 address when IPv4 is unavailable and formats IPv6 endpoint hints with brackets. Link-local-only Android networks remain unsupported.
- HTTP recovery owns capped exponential delays with jitter and rotates matching candidates. Polling/socket hints cannot bypass the pending delay; explicit Sync Now can. Independent live-socket retries have capped backoff and an owned 15-second pong deadline. Successful reconciliation/live communication reset their respective counters.
- Added Mac sleep/wake and network-path handling. Suspension invalidates connection work and discovery; recovery honors the user's existing sync intent. Clear, unpair, cancellation, and explicit pause remain paused after wake. Same-interface address changes can recover through request failure and refreshed discovery.
- Validation: `swift build`, Android `:app:assembleDebug`, and `git diff --check` passed. Updated existing Swift harness source lists for the new endpoint dependency; no tests were added or run. Swift package plist/entitlement warnings remain. Physical IPv6, multiple-phone/spoofed-advertisement behavior, sleep/wake races, delay timing, and rendered selection UI remain unverified acceptance checks, so item 9 stays unchecked.
- Added `docs/DISCOVERY_AND_RECOVERY.md` and updated Android background guidance and TODO. Next: threading and resource ownership (item 10).

## 2026-10-05 — Own workers and bound server resources

- Commit subject: `fix: own background workers and bound connection resources`
- Implemented item 10's remaining ownership changes. Android count queries moved off the main thread into a retained ActivityWorkModel, with one in-flight refresh, CancellationSignal, cursor cleanup, and stale-result rejection on stop. Counts use ID projections; Phone numbers accurately labels the provider-row count. Pairing-code generation and credential removal use a separate serial worker with application context and lifecycle-aware observable results. Activity-capturing raw threads were removed; requested revocation finishes after screen closure.
- Replaced NanoHTTPD's default request runner with eight globally admitted handlers across server generations and no queued sockets. Rejected connections close immediately; old blocked provider work retains its slot until cleanup returns. Capped live membership at four with atomic admission under the authorization boundary. Existing delivery remains a single worker with a queue of 32.
- Added three-second deadlines around all outbound WebSocket frames, including protocol replies; failures/timeouts/revocation close the owning raw transport instead of merely removing membership or waiting on a close frame. Queue saturation closes live clients without terminating unrelated HTTP work. Shutdown closes sockets and stops all owned executors. Raised authenticated live-socket idle timeout to 45 seconds to accommodate the Mac's 30-second heartbeat; ordinary HTTP retains its shorter timeout.
- Inspected the installed NanoHTTPD/NanoWSD class APIs to confirm handler cleanup hooks and synchronized frame writes. This was source/API inspection, not a runtime test.
- Added main-actor isolation to Mac pairing and contact observable state. Contact cache loading, JSON persistence, and atomic file writes run in a serial actor; late startup loads cannot replace fresh contacts, and saves coalesce to one pending snapshot. Storage failures surface sanitized warnings; the menu now observes contact count changes directly. Existing Core Data actor/context and commit-session boundaries are retained.
- Validation: Mac `swift build`, Android `:app:assembleDebug`, and `git diff --check` passed. Existing NanoHTTPD deprecated parameter warnings remain. No tests were added or run; rotation, cancellation-resistant providers, saturation, stalled socket writes, concurrent revocation, and runtime actor diagnostics remain acceptance checks. Item 10 stays unchecked until those pass.
- Added `docs/RESOURCE_OWNERSHIP.md` and updated TODO. Query cancellation remains provider-dependent; global bounds can preserve resource limits while unavailable providers prevent progress. Large UI fetch/render work remains item 11, protocol limits item 12, and contact semantics item 13. Next: large-history performance (item 11).

## 2026-10-05 — Bound history rendering and avoid unchanged imports

- Commit subject: `perf: page message threads and refresh history incrementally`
- Implemented item 11's main performance changes. Conversation values now contain counts, a capped latest preview, and metadata instead of every message. Startup summary reads use a private context; subsequent imports collect only affected thread IDs. Unchanged rows skip assignment/refresh, and summary reads/merges/sorts coalesce off the main actor with one publication per batch. Removed redundant UI-triggered whole-history fetches.
- Added schema 4 composite indexes for phone/message lookup and thread/date/ID paging. Retained exact older models; schema 3 takes a staged index migration without legacy normalization, while older schemas retain their preservation/archive path. The resulting store is opened and message counts checked before replacing live history. Runtime migration/index evidence remains pending.
- Selected threads use a separate background read context, keyset cursors, a 200-message window, and one-row lookahead. Older/Newer/Latest replace the window instead of accumulating the thread. Lazy rendering and stable message-derived group IDs avoid eager whole-thread views and equal-timestamp group collisions. Day boundaries flush groups before separators. Per-thread revisions prevent unrelated imports from reloading the selected page; same-window refresh keeps its scroll container.
- Added optional lightweight device info with an instance/history revision. Unchanged polls skip imports after a complete pass; changes, reconnects, manual sync, and a 15-minute monotonic safety interval still reconcile fully. A resumed partial pass requires a fresh full pass before skipping. Android avoids count/latest queries for lightweight info and supplies provider row-limit hints while retaining bounded cursor reads and page validation.
- Adjusted the existing TLS fixture's info-route matching to accept the new lightweight query parameter; no test cases were added or executed.
- Added an authenticated, bounded recent-message preview before full reconciliation. Preview upserts use the same serial writer/session guard but never delete missing intervals, advance checkpoints, or record completion. Optional preview failures fall back to authoritative pages. Recent messages can become readable while older ranges import. Saved-message statistics now refresh at pass completion instead of counting after each page.
- Validation: Mac `swift build`, Android `:app:assembleDebug`, and `git diff --check` passed. Existing NanoHTTPD deprecated parameter warnings remain. No tests, runtime migration checks, or benchmarks were added or run. Index installation, cursor behavior under mutations, preview/clear races, provider limit support, and memory/latency/battery measurements remain acceptance checks; item 11 stays unchecked.
- Added `docs/LARGE_HISTORY.md`; updated protocol, persistence, status, ownership, README, and TODO documentation. Sidebar memory still scales with conversation count; changed histories still transfer full bounded passes, and migration/mass deletion/clearing can be expensive. This is not a durable Android change journal; lost observer changes can wait for the safety pass. Next: network protocol hardening (item 12).

## 2026-10-05 — Bound and validate network traffic

- Commit subject: `fix: bound protocol traffic and surface transfer failures`
- Implemented item 12's protocol changes. Android accepts one bounded HTTP request per socket, rejects duplicate/unknown query parameters and malformed numeric ranges, and validates methods/body framing. Pairing reads only the exact ten-byte PIN form; removed general form-body parsing and deprecated parameter access. Retired unbounded timestamp SMS requests, capped legacy offset requests, and aligned sync pages at 200 rows.
- Added an input wrapper that limits headers to 8 KiB, rejects folded/malformed and duplicate security/framing headers, and stops HTTP prefetch at the header terminator. After upgrade it accepts only masked, unfragmented control frames up to 125 bytes and rejects oversized/application frames before NanoWSD allocation. Frame assembly has a five-second deadline; accepted HTTP sockets have a 30-second deadline. Existing live idle, write, and membership limits remain.
- Bounded SMS fields, contacts, and JSON output. Oversized data fails with 413 rather than returning incomplete authoritative success. Contacts denial now returns 403 without stopping SMS service; null cursors/provider failures no longer masquerade as empty contacts. Generic provider errors do not expose raw exceptions. Current contact and message limits are explicitly documented.
- Mac HTTP reads stream off the main actor with declared/actual 8 MiB limits, JSON content-type validation, task cleanup, and normalized decode/field errors. HTTP sessions have 15-second inactivity/60-second resource settings; live sessions have a separate resource setting and 64 KiB message limit. Permission/size/malformed-response failures pause authoritative sync while preserving pairing and saved data; transient failures retain backoff. Existing TLS pinning, redirect rejection, and cursor compatibility checks remain.
- Updated existing Android authorization fixture inputs for parameter maps, fixed-length request streams, and the 200-row default. No test cases were added or executed. Compilation caught a Swift response-variable naming collision, which was corrected.
- Validation: Mac `swift build`, Android `:app:assembleDebug`, and `git diff --check` passed. No tests or adversarial/runtime traffic checks were run. Slow input, pipelined upgrade/frame rejection, deadline cleanup, permission races, streaming TLS behavior, and mixed-version compatibility remain acceptance checks, so item 12 stays unchecked.
- Added `docs/PROTOCOL_LIMITS.md` and updated protocol/resource/performance guidance and TODO. Provider work may ignore cancellation and retain a bounded request slot. Large contacts currently fail instead of paginating, and oversized SMS rows block their page instead of being silently lost. Next: contacts and deletion (item 13).

## 2026-10-05 — Isolate contact caches and clear saved names

- Commit subject: `fix: scope contact caches to phones and clear saved names`
- Completed the first logical part of item 13. Replaced the global cache with fingerprint-scoped contact snapshots; conversation rows, search, and thread headers use the conversation's identity. Legacy unscoped archives never borrow another phone's names. Removed the old unscoped contact file without migrating ambiguous ownership.
- Removed last-ten-digit matching and guessed US/India formatting. Matching retains full numbers and international prefixes, rejects sender IDs/extensions/malformed input, and suppresses conflicting names for the same number. Region-aware aliases remain a separate follow-up.
- Refresh after launch, every five minutes of successful connected sync, and on Sync Now. Empty successful responses remove old names; failures keep saved names with a stale-name warning. Startup loading finishes before refresh mutation, preserving caches for other phones.
- Clear Local Data now waits for contact loads/saves and deletes current plus legacy contact files before the message/checkpoint transaction. Network generation invalidation and contact mutation guards prevent pending work from restoring cleared data. Deletion failures remain visible and retryable. The two stores are not one atomic transaction; interruption can leave messages without names. Recovery-backup retention remains open.
- Menu counts show the paired phone's resolvable numbers. Unpair explicitly keeps messages and names; clear confirmation explains all-phone scope, retained pairing, pause, and redownload on resume. Maintenance actions are mutually disabled.
- Validation: Mac `swift build` passed. No tests were added or run; Android was unchanged. Runtime cross-phone, refresh/deletion, disk-failure, cancellation, and rendered-UX checks remain pending. Item 13 remains unchecked; next logical changes are region-aware aliases and per-phone retention/deletion controls. Added `docs/CONTACTS_AND_DELETION.md` and updated TODO.

## 2026-10-05 — Match regional contact numbers explicitly

- Commit subject: `fix: match contact numbers using an explicit country setting`
- Continued item 13 with an Android country picker that defaults to unset. Regional matching uses the user's choice rather than language or roaming state. Contact queries capture one setting per snapshot and generate validated E.164 and same-region national aliases off the UI thread using pinned Google libphonenumber 9.0.40.
- Alias generation rejects sender IDs, extensions, malformed input, invalid numbers, and foreign national inference. The authenticated contact response carries at most two optional aliases per number. Mac validates counts/lengths, retains exact matching for older phones, and suppresses conflicting names across aliases and original numbers.
- Added a contact snapshot format that retains the original-number count rather than inflating it with aliases, with decoding support for the previous phone-scoped format. Country changes take effect on the next successful refresh; the Android UI points to Sync Now. Foreign contacts should use full international numbers; not every IDD spelling is enumerated.
- Validation: Mac `swift build`, Android `:app:assembleDebug`, and `git diff --check` passed. Removed new Locale-constructor deprecation warnings and rebuilt successfully. No tests were added or run. Physical country-picker UX, international numbering cases, alias conflicts, cache-format upgrade, and mixed-version checks remain pending.
- Updated TODO and contact documentation. Item 13 remains unchecked; per-phone retention/deletion controls are the next logical fix, followed by runtime acceptance and recovery-artifact retention policy.

## 2026-10-05 — Add per-phone deletion and recoverable retention choices

- Commit subject: `fix: add recoverable per-phone deletion and unpair choices`
- Completed item 13's remaining implementation. Manage Local Data lists phone-scoped messages, contacts, and checkpoint-only identities; the current phone uses its saved name, and previously paired phones use identity prefixes with counts/latest-message dates. Explicit confirmations delete one phone's messages, checkpoint, and contact snapshot while preserving other phones and unscoped archives. Remaining conversation summaries reload off the UI executor.
- Unpair offers keep or delete local data. An owned operation first gets pinned remote revocation acknowledgement, optionally deletes that phone's local data, then removes its Keychain credential. Already-revoked credentials support retry. A replacement address can be supplied for retry without changing the pinned phone identity.
- Added an atomic, bounded pending-operation journal with idempotent revoke/clear/forget phases. Startup checks it before allowing discovery, pairing, or sync, and resumes unfinished work once storage is ready. Failures stay visible with Retry Operation; unreadable journals block new sync. New operations cannot overwrite pending intent. Closing the sheet or disconnecting does not cancel admitted cleanup. A completed-operation pause is saved across launches; explicit Sync Now/manual connection resumes downloads.
- Per-phone contact removal waits for startup loading/admitted saves, reads and atomically rewrites disk snapshots, and preserves other phones including unsaved in-memory names. The database deletes both entities in one identity-filtered transaction. Separate stores remain independently committed, so an interruption can temporarily leave messages without names; the journal prevents repopulation and retries the requested steps.
- Clear Local Data now also removes abandoned migration-UUID directories after the live store opens. Per-phone deletion retains mixed-phone migration copies and legacy archives; UI confirmations disclose this. External backups and secure storage-media erasure are outside these controls. Damaged/unsupported stores still require storage recovery before database deletion. Existing previous-phone names cannot be recovered from identity-only records.
- Validation: Mac `swift build` and `git diff --check` passed. Initial build planning reported the existing unhandled Info.plist/entitlements resource warnings; packaging remains item 21. No tests were added or run. Android was unchanged in this commit. Physical UX, disk/Keychain failures, phase-by-phase interruption, recovery-copy removal, mixed-version numbering behavior, and cross-phone retention remain acceptance checks. Item 13 remains unchecked until those pass.
- Updated TODO, contacts/deletion, persistence, and async-ownership documentation. Next planned implementation item: guided onboarding (item 14).

## 2026-10-05 — Guide Android setup and recover denied permissions

- Commit subject: `feat: guide Android setup and permission recovery`
- Implemented the first logical part of item 14. A top-of-screen setup card explains read-only SMS/OTP scope, local encrypted transfer, background use, and Mac-copy retention before requesting SMS access. It leads through permission, explicit Start sync, local-network readiness, and pairing from the Mac menu. Pairing codes sit adjacent to setup rather than below statistics.
- Removed automatic Contacts requests after SMS grants and notification prompts from Start sync. Optional contact names and status notifications have separate explanatory actions in an expandable panel; country selection sits with contact access. Users can start sync without either optional grant. Granting SMS never starts the service.
- Added persistent answered-request tracking plus Android rationale checks to choose retry versus settings, with visible denial guidance and installer/policy caveats. Empty permission results do not count as denial. Request ownership and panel expansion survive Activity recreation; returning from Settings refreshes access without prompting automatically. Actual rotation/process-death behavior remains unverified.
- Notification state includes app-wide access and the service channel; blocked channels open channel settings, and older Android versions use settings without requesting a nonexistent runtime permission. Contact controls remain reachable after an earlier denial or grant.
- Added a service-readiness signal under existing generation guards. Setup waits for the local server before enabling pairing-code actions and distinguishes an authenticated connection from completed Mac history import. Saved-message availability while offline is explained without claiming the Android side knows import completion.
- Validation: Android `:app:assembleDebug` and `git diff --check` passed after the final layout/copy changes. No tests were added or run; Mac code was unchanged. Fresh-install, denial, Settings return, notification-channel, interruption/rotation, restricted-installer, Wi-Fi/startup, small-screen/large-text, and TalkBack acceptance remain pending.
- Updated TODO and Android distribution guidance; added `docs/ONBOARDING.md`. Item 14 remains partially implemented. Next: the Mac first-run walkthrough, initial import/empty states, and explicit access to offline history. Pairing-code transfer/expiry polish remains item 15.

## 2026-10-05 — Guide Mac setup and preserve offline access

- Commit subject: `feat: add Mac onboarding and offline history entry`
- Completed item 14's Mac implementation. An unpaired installation without a setup-dismissal choice opens a visible walkthrough explaining read-only SMS/OTP scope, Android permissions, local storage, same-Wi-Fi setup, and code-based identity verification. Discovery starts from Find My Phone; storage retry does not bypass that first-run choice. Existing paired installations retain menu-bar startup behavior.
- Added phone selection with names/endpoints, explicit unverified-name guidance, Search Again, local-network troubleshooting, and validated manual-address entry. Selection reuses the existing full-code pairing form, certificate pinning, and coordinator; no second pairing/network implementation was introduced.
- Paired setup shows actual coordinator status, checked-message progress, phone-scoped saved counts, and the last completed sync. Users can open messages during import; a completed empty sync explains SMS-only scope. The reader now distinguishes storage opening/failure, import progress, empty history, and no selection, with actionable setup/sync controls.
- Read Saved Messages Offline / Set Up Later cancels network work and persists a pause across launches. Explicit search, Sync Now, manual connection, or phone selection resumes it. Dismissal is recorded as a user choice, not as a claim of completed pairing/import. Menu and reader toolbar actions reopen setup without erasing data.
- Added reusable main-window registration, first-run presentation, menu/Command-N/application reopening, minimum sizing, and a fallback window. Late scene registration keeps one reader window. Opening the menu no longer hides the reader. Error-alert dismissal now clears its binding. Full lifecycle/settings polish remains item 18.
- Validation: Mac `swift build` and `git diff --check` passed after final window changes. Initial planning reported the existing unhandled Info.plist/entitlements resource warnings; packaging remains item 21. No tests were added or run; Android was unchanged. First-launch/reopen behavior in a signed app, multi-phone/manual pairing, denied discovery, empty/interrupted imports, storage/journal recovery, persistent offline pause, keyboard access, and VoiceOver remain acceptance checks.
- Updated TODO and `docs/ONBOARDING.md`. Item 14 implementation is complete but remains unchecked pending runtime acceptance. Next planned implementation item: unified pairing UX (item 15).

## 2026-10-05 — Unify Mac pairing entry and cancellation

- Commit subject: `fix: unify Mac pairing entry and cancellation`
- Completed the first logical part of item 15. Removed the menu's independent inline pairing form; phone selection/manual connection opens the main-window sheet, and the menu offers an explicit return-to-pairing action. Onboarding uses the same sheet and coordinator.
- Moved the draft into coordinator-owned memory with a 512-byte input bound. Explicit Paste reads only on click, validates a complete bounded code, and preserves the existing draft on invalid clipboard contents. Secure-field paste remains available. No code/clipboard logging, persistence, or background polling was added.
- Added selected-phone name/endpoint, clear distinction between complete syntax and verified identity, initial keyboard focus, verification/storage progress, complete-code guidance, and phone-authoritative expiry instructions. Pair is disabled for incomplete input; submission clears the draft. Clipboard transport between Android and Mac is not implied.
- Cancel and interactive dismissal call the same coordinator cancellation path. Main-window closure observes the actual registered window and cancels pairing; connection invalidation also clears input. Busy sheet dismissal is blocked while the explicit Cancel button remains usable. Existing cancellation-generation checks, pinned requests, Keychain persistence, and best-effort abandoned-token revocation are retained.
- Added a dismissible success confirmation only after verified pairing and Keychain storage. Menu, reader, and onboarding show it separately from import status; unpair/replacement clears it. Pairing success is not reported as history completion.
- Validation: Mac `swift build` and `git diff --check` passed after the final input bound. No tests were added or run; Android was unchanged. Menu/sheet/window-close behavior, delayed-response cancellation, clipboard edge cases, wrong/expired/consumed codes, Keychain failure, focus, VoiceOver, and rendered layout remain runtime acceptance checks.
- Updated TODO and added `docs/PAIRING_UX.md`. Item 15 remains partial. Next: Android remaining-time/consumed-code feedback, regeneration, and easier full-code transfer such as QR display/scan or import.

## 2026-10-05 — Show authoritative pairing expiry and regenerate codes

- Commit subject: `fix: show pairing code expiry and support regeneration`
- Continued item 15 with an Android countdown using the original code/deadline snapshot from the authorization store. Redisplaying an active code does not restart its lifetime. The visible Activity ticks once per second and admits one coalesced off-main-thread authorization check, alongside at most one serialized security action.
- Expired codes are removed from the visible text immediately; consumed, replaced, revoked, and attempt-exhausted codes are removed on the next completed status check. Inactive-code text does not infer pairing or import success. Late results are rejected after Activity stop, loss of service readiness, or replacement. Revoked SMS access also hides code text.
- Added Generate New Code with confirmation when replacing a valid code. Generation invalidates the previous stored PIN and avoids regenerating that same stored value, resets its two-minute deadline, and keeps existing paired credentials. No automatic regeneration was introduced.
- Enforced a monotonic deadline in addition to wall-clock expiry, scoped to a random process identifier. Backward clock changes cannot restart the countdown; forward changes may expire it earlier. Codes from older versions or a previous Android process are invalid until explicitly shown/generated again. The wire format and saved Mac credentials remain unchanged.
- Validation: Android `:app:assembleDebug` and `git diff --check` passed. No tests were added or run; Mac code was unchanged. Countdown/clock/sleep behavior, consume/regenerate races, attempt exhaustion, rotation/backgrounding, process restart, permission loss, delayed workers, and accessibility remain runtime acceptance checks.
- Updated TODO and `docs/PAIRING_UX.md`. Item 15 remains partial. Next logical change: easier full-code transfer, such as Android QR display and Mac scan/import.

## 2026-10-05 — Transfer pairing codes with QR scanning

- Commit subject: `feat: add QR pairing transfer between phone and Mac`
- Completed item 15 implementation with an Android QR image of the exact existing identity-bearing code and explicit Mac camera scanning into the unified pairing draft. Users still choose Pair, which retains selected-endpoint TLS fingerprint verification, expiry enforcement, Keychain storage, and cancellation ownership.
- Android encodes once on the security worker using pinned ZXing core 3.5.4, with its license bundled in APK assets. QR and selectable text share code/deadline state and clear together on expiry, invalidation, backgrounding, or lost readiness. Encoding failure retains manual text; countdown ticks reuse the bitmap.
- Mac uses native AVFoundation and Vision on one serial worker, discards late frames, limits decoding to four frames per second, accepts only bounded valid SMSYNC1 payloads, and ignores ambiguous multi-code frames. Frames are neither stored nor uploaded. Camera stop/cancel, sheet dismissal, submission, app deactivation, sleep, and a 30-second timeout release capture; generation checks reject late permission/decode callbacks.
- Added camera permission copy and entitlement to app-bundle inputs. Missing bundle usage metadata, denied access, unavailable camera, decoding failure, and timeout have manual-entry recovery. If the permission dialog deactivates the app, users explicitly restart scanning after granting access. Signed distribution and device acceptance remain pending.
- Validation: final Mac `swift build`, Android `:app:assembleDebug`, and `git diff --check` passed. The first Mac build reported the existing SwiftPM unhandled plist/entitlements warnings; bundle packaging remains item 21. No tests were added or run. Real phone/Mac camera, permission, cancellation, lighting, multiple-code, expiry, accessibility, and camera-indicator checks are documented but unexecuted.
- Updated TODO and `docs/PAIRING_UX.md`. Item 15 implementation is complete and remains unchecked pending runtime acceptance. Next implementation item: conversation behavior (item 16).

## 2026-10-05 — Preserve conversation reading during updates

- Commit subject: `fix: preserve conversation pages while reading updates`
- Started item 16 with bounded-page scroll behavior. The latest page follows changes only when its bottom is within 24 points of the viewport bottom. A dedicated bottom sentinel handles arrivals that extend the existing last visual group without changing its ID.
- While reading away from the bottom, or viewing historical pages, retain the displayed page and coalesce changes into one bounded pending snapshot. Show Updates applies it and scrolls to that page’s bottom; returning to the latest page’s bottom resumes following. Latest is now usable from a scrolled-up latest page as well as historical pages.
- Deferred updates include edits and deletions, so the notice does not claim every change is a new message. Unchanged snapshots do not force scrolling. Page navigation clears pending snapshots, existing thread identity isolates conversation switches, and background progress uses an overlay to avoid resizing the reading viewport.
- Validation: final Mac `swift build` and `git diff --check` passed. An initial build invocation from the repository root found no Package.swift; builds were then run successfully from mac/. No tests were added or run. Arrival/edit/deletion, pagination, rapid scroll/refresh, resize, cancellation, and accessibility acceptance remain pending.
- Updated TODO and added `docs/CONVERSATION_BEHAVIOR.md`. Item 16 remains partial; local Mac read state and stable-group/day-boundary review remain next logical changes. Android was unchanged.

## 2026-10-05 — Persist Mac-local conversation read acknowledgements

- Commit subject: `feat: persist Mac-local conversation read state`
- Added explicit Mark Read on Mac for all saved incoming messages in the selected conversation. Merely opening a bounded page does not acknowledge unseen history. Unread indicators now require incoming type, Android unread status, and no Mac acknowledgement; the phone is never modified.
- Schema 5 adds a false-default localRead flag. Staged migration recognizes schema 4 alongside prior schemas and preserves already constrained schemas through staging before the existing count-verified replacement. Sync leaves local acknowledgements untouched, and existing message/history deletion removes them atomically with their rows.
- A single SQL batch update runs on the serial sync/deletion writer. Rows imported after the action retain their default flag, including late historical backfill. Summary refreshes remain generation guarded, and failures use existing storage recovery with a visible error. Phone-scoped thread predicates isolate matching SMS IDs across devices.
- Validation: Mac `swift build` and `git diff --check` passed. No tests were added or run. Schema upgrades, relaunch, read-status changes, sync/deletion races, failure recovery, and multi-phone isolation still require runtime acceptance.
- Updated TODO, persistence documentation, and conversation guidance. Item 16 remains partial; group identity/day-boundary review is the next logical change.

## 2026-10-05 — Keep conversation groups and day labels consistent

- Commit subject: `fix: refresh conversation calendar boundaries and labels`
- Completed item 16 implementation review by explicitly scoping message-group and date-separator IDs to their thread. Appending within an existing group keeps its first-message identity; phone and archive identities remain distinct.
- Grouping and relative-day labels now share one calendar/timezone. Yesterday uses calendar-day subtraction, including daylight-saving boundaries. The grouping gap calculation converts timestamps before subtracting to avoid integer overflow.
- Added minute-based label refresh without resetting page identity, plus timezone/locale notification handling to regroup the displayed snapshot. Date formatting uses the same calendar/timezone. Timezone changes can legitimately change layout; exact pixel preservation across calendar regrouping is not claimed.
- Validation: final Mac `swift build` and `git diff --check` passed. A repository-root build invocation found no Package.swift; the Mac-directory builds succeeded. No tests were added or run. Midnight/DST/year boundaries, timezone/locale changes, stable append behavior, and scroll preservation still require runtime acceptance.
- Updated TODO and conversation documentation. Item 16 implementation is complete but remains unchecked pending acceptance, including the read-state migration checks from the preceding commit. Next implementation item: message interactions, OTPs, and search (item 17).

## 2026-10-05 — Correct OTP extraction and clipboard feedback

- Commit subject: `fix: extract OTP digits and report clipboard results`
- Started item 17 by fixing keyword-first OTP extraction, which previously returned a keyword capture instead of digits. Both directions now use a named code capture and noncapturing keyword groups; patterns compile once for reuse.
- Restricted shortcuts to isolated 4–8 ASCII digits near a recognized keyword, preserved leading zeros, prevented partial longer/alphanumeric tokens and numeric/newline gaps, suppressed distinct matched candidates, and bounded scanning of legacy message bodies. No bare-number fallback or code-validity claim was added.
- Copy feedback now checks the pasteboard result before showing Copied and offers Try Again on failure. Replaced the uncancelled delayed callback with a view-owned task; repeated copying, code changes, and disappearance reset/cancel feedback. Added help and accessibility status text without logging codes or reading clipboard content.
- Validation: Mac `swift build` and `git diff --check` passed. No tests were added or run. Detection cases, clipboard failures, rapid copying, edits, view disappearance, keyboard access, and VoiceOver remain runtime acceptance checks.
- Updated TODO and added `docs/MESSAGE_INTERACTIONS.md`. Item 17 remains partial; next are message selection/copying, links, keyboard actions, and full-history search/navigation. Android was unchanged.

## 2026-10-05 — Add message selection, copying, and web links

- Commit subject: `feat: add message selection and web link actions`
- Continued item 17 with native selectable literal text and Message actions/context menus for copying complete messages, detected verification codes, and web destinations. Standard selected-text Copy remains owned by native text selection; no global shortcut overrides other fields. Native menus provide keyboard alternatives to inline links.
- Added a serial actor for bounded link detection, with view-owned tasks and stale/canceled-result checks. Detection processes at most 16,384 UTF-16 units and 32 accepted link occurrences per message. Original visible text is preserved; no Markdown/HTML interpretation, previews, network fetching, or shared message-text cache was introduced.
- Only HTTP(S) destinations with a host and without embedded credentials become underlined links. Browser actions recheck this policy, report launch failure, and offer Copy Link recovery. Menus expose full destinations through help/accessibility labels despite truncated visual titles. Unsupported schemes remain plain text.
- Copy actions check pasteboard success and report failures. Feedback resets with cancellable view-owned tasks and message-body changes. Existing OTP shortcut behavior remains available.
- Validation: final Mac `swift build` and `git diff --check` passed. The first build reported the existing SwiftPM unhandled plist/entitlements warnings. No tests were added or run. Selected-text copying, keyboard/menu navigation, VoiceOver, link rendering/opening/failure, Unicode, and rapid edit/page cancellation checks remain pending.
- Updated TODO and message-interaction documentation. Item 17 remains partial; full-history search with result navigation is next. Android was unchanged.

## 2026-10-06 — Search saved history and open matching messages

- Commit subject: `feat: search saved message history and navigate to matches`
- Completed item 17 implementation with a Search Messages toolbar action and Command-F sheet. Literal case/diacritic-insensitive body and phone-number search covers all locally saved phones and archives; contact names remain in the existing conversation filter. Input is bounded to 256 characters and debounced for 300 ms.
- Added a dedicated background search context, 50-result pages with a one-row lookahead, deterministic date/message-ID/device-identity keyset cursors, match-adjacent snippets, and phone/archive labels. Explicit cancellation tokens skip obsolete queued SQL and reject canceled results; running SQL finishes without publishing stale results. No query or result history is persisted or logged.
- Added loading, empty, storage-unavailable, query-failure/retry, and vanished-conversation handling. History revisions clear results and reset pagination, so sustained imports may delay search until revisions settle. Substring queries can scan large stores and still need profiling; bounded result pages are not a latency guarantee.
- Result selection opens a fresh phone-scoped thread view on a bounded historical page ending at the matching date/ID, highlights that message, and retains Older/Newer/Latest controls. Missing results show recovery guidance. Selecting a normal conversation clears search positioning. Search does not change read acknowledgements or sync progress.
- Validation: final Mac `swift build` and `git diff --check` passed. Initial build planning reported the existing unhandled plist/entitlements warnings. No tests were added or run. Large-history latency, multi-phone tie pagination, rapid query/cancellation, sync/clear races, stale matches, keyboard/VoiceOver, and rendered navigation remain acceptance checks.
- Updated TODO and message-interaction documentation. Item 17 implementation is complete but remains unchecked pending runtime acceptance. Next implementation item: Mac lifecycle and settings (item 18). Android was unchanged.

## 2026-10-06 — Connect Mac Settings and persistent pause controls

- Commit subject: `feat: connect Mac settings and persistent sync pause`
- Started item 18 by wiring the existing settings UI into a native SwiftUI Settings scene using the shared sync coordinator. Added reader-toolbar and menu-bar entry points, SettingsLink on macOS 14+, and the Settings responder action on macOS 13. Native scene commands provide the standard Settings shortcut.
- Settings opening activates the app and dismisses the popover. A settings-window key observer also handles reopening an existing window. Connection settings expose the common status and storage/maintenance recovery UI, saved-message/setup routes, and Pause/Resume; sync settings retain actual saved counts and last completed sync.
- Added an explicit pause method that records the existing persistent pause preference and delegates cancellation to the coordinator. Settings and the menu use it. Existing Resume/Sync Now/explicit connection paths clear the preference; internal disconnects and ordinary Quit do not create a persistent user pause.
- About now reads the bundle version and describes read-only SMS scope, local saved history, and browser/clipboard handling. It no longer claims all activity stays on the local network after users open links or copy text.
- Validation: final Mac `swift build` and `git diff --check` passed. No tests were added or run. macOS 13/newer Settings commands, close/reopen/minimize, popover behavior, persistent pause/relaunch, storage recovery, keyboard, and VoiceOver acceptance remain pending.
- Updated TODO and added `docs/MAC_SETTINGS.md`. Item 18 remains partial; launch-at-login, paired-device/settings management, and notification/privacy controls remain. Android was unchanged.

## 2026-10-06 — Add opt-in launch at login

- Commit subject: `feat: add opt-in Mac launch at login`
- Continued item 18 with General settings backed by SMAppService.mainApp on macOS 13+. The toggle reads actual registration state, distinguishes enabled/pending approval/off/missing/unknown states, and offers explicit Login Items navigation and status refresh. Launch and refresh never register automatically.
- Added one app-owned serial worker for registration, removal, and status reads, with busy gating and coalesced refreshes. Authorized changes survive Settings closure; every operation reads back macOS status. Errors show recovery guidance, and externally changed status clears stale errors on refresh. Activation and Settings appearance refresh state.
- Bare executables show unavailable guidance. No helper or LaunchAgent was added, and no duplicate registration preference is stored. Login uses existing app startup, including persistent sync pause; disabling login registration does not quit or pause the running app.
- Validation: consulted the installed Apple SDK SMAppService header; final Mac `swift build` and `git diff --check` passed. Initial build planning reported existing unhandled plist/entitlements warnings. No tests were added or run, and no login item was registered or removed. Signed-app registration/approval, actual login, external revocation, moved apps, and rapid-toggle/window lifecycle acceptance remain pending.
- Updated TODO and `docs/MAC_SETTINGS.md`. Item 18 remains partial; paired-device/settings management and notification/privacy controls are next. Android was unchanged.

## 2026-10-06 — Manage paired devices and saved data from Settings

- Commit subject: `feat: add paired-device management to Mac settings`
- Continued item 18 with a Devices tab distinguishing the single active pairing from previously paired phones’ saved history. Shows the saved phone name, full selectable certificate identity, and last-known routing address without exposing the credential. Unpaired installations can open existing setup.
- Settings and the menu now share an unpair confirmation that captures/names the displayed phone identity. The coordinator checks that identity before acting and refuses stale replacement-phone confirmations. Pairing/maintenance disable unpair controls, and missing endpoint information now produces reconnect guidance.
- Reused existing keep-data/delete-phone-data unpair choices and journaled remote-revoke/local-delete/Keychain-removal sequencing. Settings exposes the existing per-phone data manager and confirmed all-data clearing, preserving existing archive/recovery-copy disclosures and failure recovery. No separate deletion or automatic pairing-replacement mechanism was introduced.
- Validation: Mac `swift build` and `git diff --check` passed. Initial build planning reported existing unhandled plist/entitlements warnings. No tests were added or run. Paired/unpaired views, stale confirmations, offline/changed-address revocation, keep/delete choices, storage failures, interruption/relaunch, keyboard, and VoiceOver checks remain pending.
- Updated TODO and `docs/MAC_SETTINGS.md`. Item 18 remains partial; notification/privacy controls are next. Android was unchanged.

## 2026-10-06 — Add private opt-in saved-message notifications

- Commit subject: `feat: add opt-in private message notifications`
- Completed item 18 implementation with Privacy settings for opt-in alerts, optional sound, permission status/request/recovery, and clearing SMSync notifications. Defaults are off. Startup and Settings reads never prompt; bare executables cannot request permission or post alerts. The notification delegate is initialized during app launch.
- Added generic local notifications containing no sender, phone number, SMS body, OTP, count, device identity, or routing metadata. Opening an alert opens the reader. No remote push, badge, preview-content switch, or notification OTP action was added.
- Database saves now return an eligible new-row count after commit. Only newly inserted incoming unread rows after the session/enable baseline qualify; initial reconciliation, existing rows, older history, and excessive future timestamps are silent. Preview inserts and later authoritative updates cannot alert twice for the same existing row. Clock skew and reconnect baselines can suppress delivery, as documented.
- One owned delivery task coalesces bursts and replaces one app-owned notification. Authorization, preference/revision, cancellation, and foreground checks precede submission. Activation, pause/disconnect, disable, and explicit clearing invalidate queued work and clear alerts; late submissions receive cleanup. OS-accepted alerts cannot be retroactively prevented. Message history is unchanged.
- Validation: consulted the installed UserNotifications SDK header; final Mac `swift build` and `git diff --check` passed. Initial planning reported existing plist/entitlements warnings. No tests were added or run, no notification permission was requested, and no notification was sent. Permission/Focus/sound, import suppression, delivery deduplication, cancellation races, clock skew, alert activation, and payload inspection remain runtime acceptance checks.
- Updated TODO and `docs/MAC_SETTINGS.md`. Item 18 implementation is complete but remains unchecked pending acceptance. Next implementation item: accessibility and visual consistency (item 19). Android was unchanged.

## 2026-10-06 — Improve Mac reader accessibility and date presentation

- Commit subject: `fix: improve reader accessibility and localized dates`
- Started item 19 with explicit textual unread counts and conversation accessibility summaries covering contact, unread state, full date/time, and latest preview. Retained native List selection and hid redundant decorative avatars.
- Labeled the conversation filter and clear action, enlarged the clear/action-menu hit areas, explained full-history search separately, bounded filter input, and added a no-match state with Clear Filter recovery.
- Replaced static 12-hour/day-month sidebar formatters with locale/calendar/timezone-aware formatting, including full spoken dates. A minute timeline refreshes day classification without resetting list identity or selection.
- Adopted semantic fonts in reader text, stronger timestamp styling, and a native bordered Copy OTP button with flexible width and larger minimum height. Removed the tiny fixed gradient capsule and its explicit feedback animation while preserving clipboard result and task ownership behavior.
- Validation: final Mac `swift build` and `git diff --check` passed. No tests were added or run. VoiceOver/keyboard selection, focus, hit targets, increased text/contrast, light/dark layout, locale/calendar/timezone changes, and midnight refresh remain acceptance checks.
- Updated TODO and added `docs/ACCESSIBILITY.md`. Item 19 remains partial; Android dark mode/accessibility and remaining app-wide visual, keyboard, motion, and localization work remain. Android was unchanged.

## 2026-10-06 — Support Android dark mode and accessible setup layouts

- Commit subject: `feat: add Android dark mode and accessible layouts`
- Continued item 19 with a system-following Material DayNight theme, matching page/card/text/control/status palettes, and theme-aware system-bar icons. Retained a dark header with opaque white text and the QR image’s white background. The in-content header replaces the redundant native action bar.
- Replaced narrow three-column stats with full-width stacked label/value groups and locale-aware full integer counts. Added descriptive unavailable values, larger small labels, stronger secondary text, 48dp minimum wrapping button controls, and removed the redundant Mac-link label to free connection-status width.
- Added compatibility-backed heading and grouped-stat semantics, label/value associations, and expanded/collapsed state for optional permissions. Decorative logo/status-dot elements are hidden from TalkBack; status text remains. Runtime status colors now use palette resources. No continuously repeating accessibility live region was introduced.
- Moved touched static labels into string resources; complete translation/runtime-copy extraction remains outstanding.
- Validation: final Android `:app:assembleDebug` and `git diff --check` passed. No tests were added or run; Mac was unchanged. Device/emulator appearance, system bars, API 26/current versions, large fonts, landscape, TalkBack traversal/focus, and light/dark QR scanning remain acceptance checks.
- Updated TODO and `docs/ACCESSIBILITY.md`. Item 19 remains partial; remaining app-wide focus, motion, contrast, sizing, localization, and rendered acceptance work is next.

## 2026-10-06 — Keep pairing actions reachable and respect reduced motion

- Commit subject: `fix: improve pairing layout focus and reduced motion`
- Continued item 19 with bounded flexible pairing-sheet dimensions, scrollable content, and a separate Pair/Cancel footer. Camera/error/help content can grow without pushing the actions outside the visible sheet. Existing submit/cancel shortcuts and ownership remain.
- Restored code-field focus after scanner stop/completion/start failure and pairing errors, with current error guidance in the field’s accessibility hint. Background/dismissed scanner transitions do not request focus.
- Conversation details now respect Reduce Motion by disabling their explicit spring/slide transition. The toggle exposes contact and expansion state, and long details content scrolls vertically. Settings uses minimum/ideal sizing rather than a fixed window size; About adopts the shared grouped form style.
- Validation: final Mac `swift build` and `git diff --check` passed. No tests were added or run; Android was unchanged. Minimum-size pairing with QR/errors, focus/keyboard traversal, VoiceOver hints, settings resizing, and reduced-motion behavior remain runtime acceptance checks.
- Updated TODO and `docs/ACCESSIBILITY.md`. Item 19 remains partial; remaining compact-window layouts, keyboard/focus/contrast review, localization, and rendered assistive-technology acceptance are still outstanding.

## 2026-10-06 — Adapt conversation layouts to compact windows

- Commit subject: `fix: adapt conversation layouts to compact windows`
- Continued item 19 with conversation details beside wide readers and a trailing overlay in narrow readers. The underlying message view stays mounted, is disabled/hidden from accessibility while covered, and retains its page identity. Added a labeled Close button and Escape dismissal; clicking the dimmed area also closes details. Reduced-motion handling remains in place.
- Message paging controls adapt from one row to separate count/buttons and finally vertically stacked buttons. Message counts use locale-aware formatting. Search results place dates below senders, and search paging controls can stack.
- Replaced fixed search/local-data sheet sizes with bounded minimum/ideal/maximum dimensions, retaining their existing scrolling content.
- Validation: Mac `swift build` and `git diff --check` passed. No tests were added or run; Android was unchanged. Rendered minimum-size layouts, resizing/reflow, focus restoration, keyboard/VoiceOver traversal, increased text, and appearance checks remain pending.
- Updated TODO and `docs/ACCESSIBILITY.md`. Item 19 remains partial; remaining keyboard/focus/contrast/large-text/localization work and rendered assistive-technology acceptance are outstanding.

## 2026-10-06 — Prepare Android setup text for localization

- Commit subject: `fix: localize Android setup text and request dates`
- Continued item 19 by extracting setup connection labels, paired-Mac removal confirmation/actions, startup failure feedback, and pairing/revocation recovery messages into string resources. Cancel actions use the Android system label.
- Retained security state now carries annotated string resource IDs, resolved by the current screen when displaying notices or toasts, instead of holding English text across screen recreation.
- Replaced English relative-time abbreviations and month/day-only last-request dates with complete local date/time formatting that follows Android date and 12/24-hour preferences. Future timestamps no longer appear as “Just now”; the stored request instant is unchanged.
- Validation: Android `:app:assembleDebug` and `git diff --check` passed. No tests were added or run; Mac was unchanged. Locale/timezone/clock changes, recreation, long text, and TalkBack acceptance remain pending.
- Updated TODO and `docs/ACCESSIBILITY.md`. Item 19 remains partial; service/notification text extraction, translations, remaining app-wide accessibility work, and rendered acceptance remain outstanding.

## 2026-10-06 — Clarify read-only SMS scope throughout the product

- Commit subject: `fix: clarify read-only SMS messaging scope`
- Completed item 20’s source/copy review against the SMS reader, Android manifest, and Mac reader controls. The implementation reads Android’s SMS provider and has no message composer/send action; MMS text as well as attachments and RCS are outside the supported scope.
- Aligned Mac setup/About/empty-state wording and replaced the menu’s two-way-sync tagline. Conversation details now direct replies to the phone’s messaging app. Android keeps scope visible after permissions/setup transitions, with separate step-specific permission guidance.
- Added `docs/MESSAGING_SCOPE.md` covering SMS/OTP behavior, local-only read acknowledgements, exclusions, delayed updates, and separately proposed future scope. Updated README scope/update/privacy wording and related onboarding/distribution copy. Marked prototype PLAN/STATUS documents as historical and superseded rather than treating their old feature ideas as release promises.
- Validation: Mac `swift build`, Android `:app:assembleDebug`, and `git diff --check` passed. No tests were added or run. Rendered text wrapping and user comprehension remain release acceptance checks; no messaging capabilities changed.
- Updated TODO to complete item 20 and record the user’s decision to defer translations. Next implementation item: release packaging and updates (21); item 19’s remaining UI/accessibility review is still open.

## 2026-10-06 — Package optimized universal Mac builds

- Commit subject: `build: add optimized universal Mac app packaging`
- Started item 21 with explicit debug/release modes in the Mac bundle script. Default debug retains `mac/build/SMSync.app`; release compiles arm64 and x86_64 against a macOS 13 deployment target, combines them with lipo, and writes `mac/build/release/SMSync.app`.
- Resolves executable paths through SwiftPM instead of assuming `.build/debug`. Assembles in a temporary directory, checks plist syntax, release architectures, and the ad-hoc signature before replacing the previous artifact. Failed replacement attempts restore the previous bundle; failed restoration preserves its staging directory for recovery.
- Excluded the manually packaged plist/entitlement files from SwiftPM source handling, removing its unhandled-resource warnings. Existing entitlements are retained; no public signing, launch, upload, or installation was performed.
- Validation: both `bash mac/build-app.sh release` and `bash mac/build-app.sh debug` completed, including their packaging checks; `git diff --check` passed. The first release packaging attempt caught an incorrect lipo argument order, corrected before the successful rerun. No tests were added or run. Intel/macOS 13 runtime acceptance and clean-install behavior remain pending.
- Updated TODO/README and added `docs/RELEASE_PACKAGING.md`. Item 21 remains partial: assets, trusted signing/hardened runtime/notarization, installer/updates, Android release work, versioning, and reproducibility remain. The generated bundles are explicitly for local use.

## 2026-10-06 — Polish saved-message search interactions and states

- Commit subject: `fix: polish saved-message search UX`
- Returned to UI/UX polish at the user’s request. Search results now use native List selection, select the first returned result, and expose an explicit Open Message default action, double-click opening, and a named accessibility action. Opening retains the existing conversation-availability guard.
- Added a labeled clear control with input-focus recovery, consistent centered initial/loading/no-match/error states, clearer offline/SMS-only guidance, and conditional pagination with a compact two-row fallback. The footer identifies counts as the current page rather than implying a total result count.
- Fixed query editing that erased results for whitespace-only changes without changing the trimmed task key. Real query changes, page loads, and data revisions reset selection/results; loading and storage availability gate opening.
- Validation: final Mac `swift build` and `git diff --check` passed. No tests were added or run; Android was unchanged. Keyboard List navigation/Return, double-click, VoiceOver, compact sizing, appearance, and background refresh acceptance remain pending.
- Updated TODO and `docs/ACCESSIBILITY.md`. Item 19 remains partial, and release-packaging work remains available to resume after UI polish.

## 2026-12-29 — Prevent data loss and sync dead ends

- Replaced the open backlog with the 2026-12-29 review plan and completed items 1–5, 19, and 20.
- Large removals: reconciliation refuses to delete 20 or more messages when they are at least a fifth of the phone's saved history. The running total is stored in the checkpoint, so losses spread over pages count. The user can check again, archive the rows, or approve one pass. Smaller deletions still mirror silently.
- Unpairing: added Forget Anyway and Keep Pairing for a phone that never confirms, allowed unpairing without a known address, saved the address at pairing time, and allowed an unreadable operation record to be discarded.
- Changed identity: a certificate mismatch is now distinct from an unreachable phone, and offers Pair Again. No credential is sent, and pairing still requires the phone's code.
- Oversized data: the phone shortens long messages with a visible note, clamps unrepresentable values, ends over-budget pages at the last sent row, and keeps usable contact names. This replaces the earlier rule of failing the whole page.
- Unreadable history: Start Fresh moves the store files to a `backup-UUID` folder before opening an empty store. A failed move is rolled back.
- Tests and lint: removed the stale timestamp-sync helper and its test call; the device test now expects a closed transport after revocation; the status receiver is private on every Android version; navigation-bar styling is split for API 27; telephony hardware is optional.
- Validation: 16 Android unit tests, lint with no errors, and the device test on an API 37 emulator passed. All four Mac scripts passed against the macOS 26.5 SDK, including new removal, archive, fresh-start, and identity checks. The Mac app compiles and links.
- Not verified: the new Mac dialogs and recovery flows have not been run in the app, and no physical phone was used. `swift build` still fails on this Mac (item 21).

## 2026-12-29 — Prototype the Android 17 code exemption

- Tested a throwaway probe app outside the repository on an API 37 emulator. A companion-device association restored hidden code texts, and survived the device leaving, an app reinstall, and a reboot. Recorded results and the proposed design in `docs/ANDROID_17_CODES.md`.
- Found that the current app, targeting 36, already loses website-style codes (`@domain #code`) on Android 17.
- Not verified: a real Mac advertising over Bluetooth, a physical phone, or Google Play approval. No app code changed.

## 2026-12-29 — Keep verification codes available on Android 17

- The phone reports when Android is delaying codes and offers Find My Mac, which opens Android's companion approval dialog. The Mac offers Allow Codes and advertises over Bluetooth for three minutes only after that click. Removing the last paired Mac removes the approval.
- While codes are hidden, the Mac does not treat recent missing messages as deleted.
- Validation: 18 Android unit tests and lint passed. All four Mac scripts passed and the app links. On an API 37 emulator with the code filter enabled, the real phone app hid both kinds of code, showed both after approval, recovered from a canceled dialog, and removed the approval through both unpair and Remove All Paired Macs. A script stood in for the Mac app, and a simulated Bluetooth device for its advertising.
- Not verified: advertising from a real Mac, the macOS Bluetooth prompt, the new Mac notice on screen, or a physical phone (item 0b).

## 2026-12-29 — Keep sync running and make routine checks quiet

- Completed Phase 2, items 6–12.
- Phone: sync resumes after process death, updates, reboots, and reopening the app until the user pauses it. A notification appears when it cannot. Failed startup and failed discovery retry instead of turning sync off. Provider signals are settled over 300 ms.
- Mac: live updates replace 10-second polling, routine checks leave the status alone, ordinary changes fetch only recent messages, new messages do not wait for a running pass, and a returning phone reconnects at once.
- Added `mac/test-coordinator.sh`, which runs the real coordinator against a fake phone in a temporary home folder. It refuses to run against real data, and also covers the Phase 1 recovery logic.
- Validation: 18 Android unit tests, lint, and the device test passed. On an API 37 emulator, sync returned about 1 second after a process kill and an update, and about 9 seconds after a reboot; it recovered from a busy port and stayed paused after a user pause. All five Mac scripts passed. One text now raises two signals instead of four.
- Not verified: physical phones, manufacturer battery restrictions, Mac sleep and wake, or the failed-discovery path. A phone that vanishes without closing its connection is noticed within about 45 seconds; polling previously noticed sooner.

## 2026-12-29 — Improve everyday behaviour

- Completed Phase 3, items 13–18.
- Phone: messages carry one key per valid number, using the selected country or the SIM's country. Drafts are not sent. Paired Macs lists each Mac with its name and last connection and can remove one.
- Mac: spellings of one number share a conversation, unsent messages are labeled, search refreshes in place and shows messages after a result, opening a conversation marks it read, the menu bar shows unread messages, and alerts survive reconnects and cover missed texts. Copy Code in alerts is optional and off by default.
- Rewrote code detection and added `mac/test-codes.sh`. All 26 samples pass; the previous version failed 12 of them.
- The coordinator test no longer browses the real network, where a nearby phone could change its result.
- Validation: Android unit tests, lint, and the device test passed, and all six Mac scripts passed. The Mac app links. On an API 37 emulator, grouping keys, the Mac list, and removing one Mac worked. The real Mac thread view was rendered with a temporary database to check search centering, labels, and marking read.
- Not verified: delivered macOS alerts, the Copy Code button, and the menu bar count in the running app; a real draft or failed text on a phone; Macs paired before this change, which appear as Unnamed Mac.

## 2026-12-29 — Add CI and large-history tests

- Completed item 22. GitHub builds and tests both apps on every push: Android unit tests and lint, device tests on API 26 and 36, all Mac scripts, and a universal Mac app kept for seven days as a test build.
- Added a 50,000-message mode to `mac/test-coordinator.sh` and `SmsReaderTest` for the phone's queries, including drafts.
- Fixed a failure the new test found: more than about 1,000 conversations changing at once stopped sync with a storage error.
- Validation: every check passed locally and on GitHub. The 50,000-message import took 5 seconds locally and 8 on GitHub, over loopback.
- Not verified: a large history on a physical phone over Wi-Fi. GitHub sometimes has no Mac machine free, which fails a run without a code problem; rerun it.

## 2026-12-29 — Redesign setup and status in both apps

- Pairing is reversed: the Mac shows a one-time code and the phone scans or types it. This replaces PINs, the phone picker, the code sheet, clipboard paste, and the Mac's camera use. Older versions cannot pair with this one. See `docs/PAIRING_UX.md`.
- Phone: rewritten as a guided setup, then a home screen with one status sentence and one action.
- Mac: setup is a code and a checklist. One status line and at most one notice replace the separate connection panels. The menu starts with the latest login code and opens conversations. The unread-count option moved to Settings.
- The Mac now offers itself over Bluetooth during setup, or when the phone asks, instead of needing an Allow Codes button.
- A Mac removed on the phone keeps its messages and says how to connect again.
- Validation: Android unit tests, lint, and the TLS device test passed; every phone screen was checked on an API 37 emulator. All six Mac scripts passed, including 50,000 messages, impostor phones, wrong codes, and reconnecting after removal. Mac screens were rendered with a stand-in phone, and the drawn code was decoded.
- The Mac code also paired with the Android app on the emulator, stayed connected, and noticed when the phone removed it. That phone had no messages.
- Not verified: scanning with a physical camera, the approval dialog with a real Mac, light mode and large text on a phone, and Android before 17.

## 2026-12-29 — Remove recently deleted texts at once

- Reported from the first real use: a text deleted on the phone stayed on the Mac. It did go, but only after the Mac had reread all 24,000 messages, oldest first.
- The Mac now looks for deletions from the newest messages back and stops when the counts agree. Only the Mac app changes.
- Validation: the coordinator test covers a recent deletion (one page), the oldest one, and 50,000 messages. All six Mac scripts passed.
- Not verified: how long a full pass takes on the physical phone. A single text older than the newest 2,000 still needs one.

## 2026-12-29 — Show Settings and Quit in the menu

- Quit was only inside the menu's ⋯ button, where it was not found. Settings and Quit SMSync now sit at the bottom of the menu.
- Validation: the menu was rendered with temporary data. Not verified: clicking them in the running app.

## 2026-12-29 — Test builds without Keychain prompts

- An ad-hoc signed build has no lasting identity, so macOS asks for the Keychain password after every rebuild. Local test builds now use the existing private-file store (the `DEBUG` setting). Release builds still use Keychain; item 23 (Developer ID) removes the prompt there.
- With saved messages but no phone, the menu and main window now show Connect Phone. It was only behind the menu's ⋯ button.
- Validation: all six Mac scripts passed.

## 2026-12-29 — App icon

- The user chose "robot on a laptop" in pine green from eleven drawings. The Mac app had no icon before.
- `mac/make-icons.sh` creates the Mac icon and Android's launcher, themed, and notification icons from one drawing, `AppMark.swift`. The Mac's menu bar and in-app mark use the same shapes. The smallest sizes have a larger robot.
- The robot is our own drawing but resembles Google's Android robot. Check Google's brand rules before release.
- Validation: all sizes and variants were drawn and inspected; both apps build and all checks pass.

## 2026-12-30 — Rebuild the Mac reader with native lists

- Commit subject: `feat: rebuild the Mac reader with native lists`
- Completed TODO items M1 and M2. The conversation and message lists are `NSTableView`s inside the SwiftUI window. Rows are reused, and message heights are measured before drawing. Older and newer messages load while scrolling and keep the reading position. The page buttons, "updates" bar, per-message menu button, and details side panel are gone; message actions are on right-click and details are in a popover.
- `ReaderState` holds the selection and search, and `ThreadModel` the loaded messages, so menu commands can use them later. Search shows names at once and messages after 40 ms instead of 300 ms, in the same rows as the conversation list.
- Colours: system backgrounds and one green accent, with variants for dark and high contrast. Well-known number layouts (+1, +91) are grouped for reading; matching still uses the full number.
- Longest pause with 24,943 generated messages, window off screen: switching conversations 63–85 ms before, 18–37 ms after; opening the window 206 ms before, about 100 ms after. The 16 ms goal for switching is not met.
- Added `mac/test-reader.sh` (rows, paging, reading position, search, quick reselection, clearing) and run it in CI.
- Validation: all seven Mac test scripts pass. Screens were inspected in light and dark from off-screen windows with generated messages. Not tested by hand yet: VoiceOver, macOS 13, and real scrolling with a trackpad.

## 2026-12-30 — One-page Settings, a native menu, and shortcuts

- Commit subject: `feat: one-page Settings, a native menu, and keyboard shortcuts on the Mac`
- Completed TODO items M3–M5. Five settings tabs became one page. The menu bar panel became a native menu with the latest code first. Every action is in the menu bar with standard shortcuts, and ⌘N no longer opens the window.
- SMSync now has a Dock icon, menus, and a place in ⌘-Tab while a window is open, and only the menu bar icon otherwise.
- Removed the notification sound switch: notifications now ask for the default sound, which System Settings controls.
- Setup and help use the same colours, sizes, and accent as the reader. Fixed a long notice growing the window beyond its size.
- Validation: all seven Mac test scripts pass. An isolated copy of the app was launched: its menus, shortcuts, windows, and Dock state were as intended. All screens were inspected in light and dark. Three repeated timings: switching conversations pauses 15–27 ms, 55 ms for the first; opening the window 117–130 ms.
- Not checked: Increase Contrast on screen (off-screen rendering did not apply it), VoiceOver, macOS 13, and the menu bar menu's appearance.

## 2026-12-30 — Cheaper unread count during a sync

- Commit subject: `perf: count unread texts without parsing every conversation`
- Profiling the installed app during its full check showed the menu commands recounting unread texts for every conversation. The count now looks at the phone's identity only for conversations with unread texts.
- Validation: all seven Mac test scripts pass. The installed build (before this change) connected to the phone, finished its full check, and used no measurable processor time when idle.

## 2026-12-30 — Simplify the menu bar menu and the reader toolbar

- Commit subject: `feat: simplify the Mac menu and add Pause to Settings`
- From trying the redesign: removed the details button and popover, and recent texts and Check for New Texts from the menu bar menu. Check for New Texts stays in the Phone menu. Copy Number stays on right-click in the conversation list.
- Pause and Resume share one place in the menu bar menu, and Settings has the same button.
- Validation: all seven Mac test scripts pass. The menu's items were checked connected and paused, and the changed screens were inspected in off-screen renderings.

## 2026-12-31 — Roomier conversation list

- Commit subject: `feat: give the Mac conversation list more room`
- Rows are 64 points tall instead of 50, with 40-point avatars and text one point larger. The list starts 320 points wide instead of 290, so previews keep their length.
- Validation: all seven Mac test scripts pass, and the list was inspected in off-screen renderings in light, dark, and the smallest window.

## 2026-12-31 — Coordinator test recovers from an interrupted run

- Commit subject: `test: clear leftover settings before the coordinator test`
- A run cut off when the Mac went to sleep left its own preferences behind, so every later run failed waiting for the setup code. They are now cleared at the start and after a failure too.
- Validation: the test failed twice with the leftover preferences in place, and passes with this change without removing them by hand.

## 2026-12-31 — Phone can turn contact names and alerts off

- Commit subject: `feat: let the phone stop sharing names and tell connected Macs apart`
- The phone knows which paired Macs are connected, not only whether any is.
- With contact names off, it answers with an empty list without reading contacts, which the Mac already treats as "forget the names". A phone that never had contact access still refuses, and the Mac keeps what it had. The alert about stopped sync can be turned off too.
- Validation: two new unit tests. On an emulator, a stand-in Mac received a contact, an empty list after turning names off, and the contact again after turning them on.

## 2026-12-31 — Android screens redesigned

- Commit subject: `feat: redesign the Android app as one screen with a shorter setup`
- One main screen replaces home and Settings. Pause and Resume share one place; late login codes, names, alerts, country, and each Mac are on it. Setup explains the camera first, connects when the typed code is complete, and asks about names and alerts in one step. Slow connections list what to check. The country list can be searched.
- Colours match the Mac app, with Material 3 switches and dialogs.
- Validation: 29 unit tests, lint without errors, and the device tests, including a new one that opens the app and builds every layout. Walked through on an API 37 emulator in light, dark, 200% text, and landscape, and updated from the previous version during and after setup.
- Not checked: a physical phone, TalkBack, scanning a real code with the new camera screen, approving a Mac over Bluetooth, and the look on older Android versions.

## 2026-12-31 — Say that SMSync must be open on the Mac

- Commit subject: `fix: tell people to open SMSync on the Mac while the phone waits`
- The waiting message named only sleep and Wi-Fi, but on a real phone the cause was that the Mac app was not running. It now says to open it.
- Validation: Android build, unit tests, and lint.

## 2026-12-31 — Show how far copying is on the phone

- Commit subject: `feat: show copying progress on the phone`
- The phone said "Copying your messages" for minutes, without a count, each time a Mac reconnected and rechecked its whole history. It now shows a bar with the number of messages sent. After the first full copy the pass is called a check, and the title stays "Connected to" that Mac.
- Pairings from before this change count as copied after a day. Failing to count messages never stops them from being sent.
- Validation: a new unit test covers paging, repeated pages, resuming, and a failed count; a device test covers the count query. A slow first copy and a later check of 30 made-up texts were watched on an emulator in light and dark.
- Remaining: the full recheck on every reconnect is unchanged, so it still takes as long.

## 2026-12-31 — Reconnect without rereading everything

- Commit subject: `perf: check only recent changes when the Mac reconnects`
- Every reconnect and every start of the Mac app read the whole history again, which took minutes on a real phone. With a complete copy, the Mac now compares counts and the newest messages first. The full pass follows after an hour of connection, at the latest a day after the previous one, or at once when counts disagree, the phone's country changed, or the user asks.
- The time of the last full pass was already saved; the phone and country it was grouped for are now saved too. The first connection after this update still runs one full pass.
- Validation: the coordinator test drops the phone, changes four messages, and sees one page read on return and three for a requested sync. The timing rule is tested directly. All seven Mac test scripts and a 50,000-message run pass.
- Not checked: closing and reopening the real app with a real phone.

## 2026-12-31 — Pausing keeps the progress

- Commit subject: `feat: keep copying progress on screen while paused`
- Pausing during a copy replaced the bar and count with a general message. They now stay where they stopped, also after the app is closed or while the phone waits for the Mac, and continue from there.
- Validation: a new unit test for the saved progress. On an emulator, a copy of 30 made-up texts was paused at 12, the app force-stopped and reopened, resumed to 15, and finished; pausing after that shows the ordinary message.

## 2026-12-31 — One pass after a pause, not two

- Commit subject: `perf: do not repeat a full pass that was interrupted`
- After a pause or lost connection the Mac finished its pass and then ran a second complete one, so progress on the phone started again from zero. The next check now compares counts instead. An edit made to an already-read message during the break appears with the next scheduled pass, up to an hour later while connected.
- Validation: the coordinator test interrupts a pass partway, deletes a message, and sees only the remaining pages. All seven Mac test scripts and a 50,000-message run with an interruption pass.

## 2026-12-31 — A requested sync is always visible

- Commit subject: `fix: give a requested sync its own pass`
- Since the quicker reconnect check, a sync requested while a routine check was running could be carried out by that check, which shows no progress. The request looked ignored although everything was read. It now always gets its own pass. GitHub's Mac tests caught this, as an occasional timeout.
- Validation: the coordinator test failed in one of three runs before the change and passes six times in a row after it. The fake phone now answers slowly in that step, so a fast sync cannot be missed by the test itself.
