# Large-history performance

## Local history

The sidebar holds value-type conversation summaries: address, a preview capped at 240 characters, most recent date, total count, and unread count. It no longer retains every message body or sorts a whole thread to draw a row. Startup builds summaries using two grouped reads and batched latest-row fetches on a background context.

Imports compare existing values and leave unchanged messages untouched. Only threads affected by an insertion, edit, move, or deletion are refreshed. Summary refreshes coalesce over 250 milliseconds and retain one in-flight read plus a set of pending thread IDs. Summary merging/sorting also runs off the UI actor. UI publication happens once per batch. Each changed thread has a revision so unrelated imports do not reload the selected thread.

Schema 6 restores composite indexes for `(deviceID, id)` and `(threadHash, date, id)` that were inadvertently removed from the v5 model when its properties changed. Version 3–5 stores use a staged migration without legacy normalization; older stores retain the existing preservation/archive path. The new store must open and retain the input message count before replacement. See [measured performance and migration validation](MAC_DATABASE_PERFORMANCE.md).

## Thread pages

A selected thread loads at most 50 messages, plus a one-row lookahead, on its own background context. It is not queued behind summary rebuilding. The cursor uses date plus ID, matching deterministic sort order. Older/Newer/Latest controls replace the window rather than accumulating the entire thread. Navigation retains only cursor metadata. Lazy layout renders groups as needed; stable group IDs distinguish equal timestamps. Day groups flush before inserting a new day separator.

Reading older pages does not force a return to the latest page when another thread changes. Updating the same window keeps its scroll container; explicit page navigation starts a new window. Full scroll-following behavior and conversation interactions still belong to item 16. Unified sidebar search covers sender names/numbers and saved message content.

## Sync traffic and recent messages

`/api/info?light=1` avoids querying provider counts/latest date on updated Android. It returns an instance UUID plus an observer-change counter. After a successful check in the same connection, unchanged polls skip message import until the next full pass is due. A changed revision or a reconnect compares counts and the newest messages first; a mismatch, manual sync, or the schedule triggers a full reconciliation (see [sync protocol](SYNC_PROTOCOL.md)). Old phones without these optional fields retain the previous behavior. A resumed partial pass does not enable skipping until a fresh complete pass follows it.

Before reconciliation, the optional authenticated `/api/recent` preview makes up to 200 recent-by-date messages readable while older ID ranges import. It uses the same writer/session validation, but performs only upserts: no interval deletion, no checkpoint advancement, and no completion timestamp. Preview failures do not block authoritative history loading except for authorization, cancellation, or storage errors.

Android requests provider-side row limits for recent and sync queries, while still bounding cursor reads and validating sync-page ordering/ranges. Providers may ignore limit hints. Saved-message statistics refresh at pass completion rather than counting the whole phone after every page.

## Limits and remaining evidence

This is not a durable Android change journal. Changed histories still transfer a complete bounded traversal so old edits and deletions reconcile correctly. Changes missed by the observer can wait until the safety pass plus its duration. An SMS created and deleted entirely between observations cannot be recovered.

Sidebar memory scales with conversation count; initial summary generation uses grouped queries and latest-row batches. Migration, mass deletion/provider reset, and transactional cache clearing can still require substantial resources. Individual message/frame size limits are now specified in [protocol limits](PROTOCOL_LIMITS.md). Contact normalization and very large contact responses still need profiling. No numerical memory, latency, or battery targets have been established by builds alone.

## Automated large-history checks

`bash mac/test-coordinator.sh 50000` runs the optimized coordinator against a fake phone holding 50,000 messages from 2,000 senders. During the import a text arrives, messages on both sides of the cursor are edited and deleted, and the phone disappears and returns. The import must resume from its checkpoint, and every message read back through the conversation pages must match the phone. On 2026-12-29 it took 5 seconds over loopback, with a 27 ms longest interface pause and 90 MB peak memory; Wi-Fi and a real SMS provider are slower.

`SmsReaderTest` runs the phone's real queries over 50,000 rows in memory, including drafts, missing values, changes between pages, and providers that ignore row limits.

The first run exposed a failure: more than about 1,000 changed conversations in one refresh exceeded SQLite's expression depth and stopped sync. The refresh now uses one list predicate.

Still to check by hand:

- Migrate large schema 1/2/3 stores and confirm index installation, preserved archives/counts, and interruption recovery.
- Profile initial load, imports, selected-thread reads, and sidebar search with many messages and many distinct conversations. Record peak memory, UI responsiveness, query plans, and disk usage.
- Page through threads with tied dates, old timestamps, concurrent insertions/deletions, and edits; verify no stable-store gaps/duplicates and usable navigation.
- Delay preview/full pages, stop/resume, clear during queued reads, and inject storage failures. Confirm stale reads cannot repopulate cleared state and previews never advance checkpoints or delete missing rows.
- Confirm unchanged polls do not fetch SMS pages or provider counts. Exercise observer changes, server restarts, manual sync, lost notifications, and safety-pass timing.
- Validate limit hints and ordering on supported physical Android providers, and measure overnight battery/network use.

Database regression tests and copied-database benchmarks are documented in [Mac database performance](MAC_DATABASE_PERFORMANCE.md). The broader Android/provider and interruption checks above remain separate acceptance work.
