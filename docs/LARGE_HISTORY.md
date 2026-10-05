# Large-history performance

## Local history

The sidebar holds value-type conversation summaries: address, a preview capped at 240 characters, most recent date, total count, and unread count. It no longer retains every message body or sorts a whole thread to draw a row. Startup reads distinct thread IDs and builds summaries with database counts and one latest-row fetch per thread on a background context.

Imports compare existing values and leave unchanged messages untouched. Only threads affected by an insertion, edit, move, or deletion are refreshed. Summary refreshes coalesce over 250 milliseconds and retain one in-flight read plus a set of pending thread IDs. Summary merging/sorting also runs off the UI actor. UI publication happens once per batch. Each changed thread has a revision so unrelated imports do not reload the selected thread.

Schema 4 adds composite indexes for `(deviceID, id)` and `(threadHash, date, id)`. Version 3 stores use a staged migration without legacy normalization; older stores retain the existing preservation/archive path. The new store must open and retain the input message count before replacement. Runtime migration/index validation is still required.

## Thread pages

A selected thread loads at most 200 messages, plus a one-row lookahead, on its own background context. It is not queued behind summary rebuilding. The cursor uses date plus ID, matching deterministic sort order. Older/Newer/Latest controls replace the window rather than accumulating the entire thread. Navigation retains only cursor metadata. Lazy layout renders groups as needed; stable group IDs distinguish equal timestamps. Day groups flush before inserting a new day separator.

Reading older pages does not force a return to the latest page when another thread changes. Updating the same window keeps its scroll container; explicit page navigation starts a new window. Full scroll-following behavior and conversation interactions still belong to item 16. Sidebar search covers displayed names/addresses and the summary preview; full-history search remains item 17.

## Sync traffic and recent messages

`/api/info?light=1` avoids querying provider counts/latest date on updated Android. It returns an instance UUID plus an observer-change counter. After a completed full pass, unchanged polls skip message import for up to 15 minutes measured with a monotonic clock. A changed revision, reconnect, manual Sync Now, or the safety interval triggers a full reconciliation. Old phones without these optional fields retain the previous behavior. A resumed partial pass does not enable skipping until a fresh complete pass follows it.

Before reconciliation, the optional authenticated `/api/recent` preview makes up to 200 recent-by-date messages readable while older ID ranges import. It uses the same writer/session validation, but performs only upserts: no interval deletion, no checkpoint advancement, and no completion timestamp. Preview failures do not block authoritative history loading except for authorization, cancellation, or storage errors.

Android requests provider-side row limits for recent and sync queries, while still bounding cursor reads and validating sync-page ordering/ranges. Providers may ignore limit hints. Saved-message statistics refresh at pass completion rather than counting the whole phone after every page.

## Limits and remaining evidence

This is not a durable Android change journal. Changed histories still transfer a complete bounded traversal so old edits and deletions reconcile correctly. Changes missed by the observer can wait until the safety pass plus its duration. An SMS created and deleted entirely between observations cannot be recovered.

Sidebar memory scales with conversation count, and initial summary generation issues count/latest queries per conversation. Migration, mass deletion/provider reset, and transactional cache clearing can still require substantial resources. Individual message/frame size limits are now specified in [protocol limits](PROTOCOL_LIMITS.md). Contact normalization and very large contact responses still need profiling. No numerical memory, latency, or battery targets have been established by builds alone.

Before marking item 11 complete:

- Migrate large schema 1/2/3 stores and confirm index installation, preserved archives/counts, and interruption recovery.
- Profile initial load, imports, selected-thread reads, and sidebar search with many messages and many distinct conversations. Record peak memory, UI responsiveness, query plans, and disk usage.
- Page through threads with tied dates, old timestamps, concurrent insertions/deletions, and edits; verify no stable-store gaps/duplicates and usable navigation.
- Delay preview/full pages, stop/resume, clear during queued reads, and inject storage failures. Confirm stale reads cannot repopulate cleared state and previews never advance checkpoints or delete missing rows.
- Confirm unchanged polls do not fetch SMS pages or provider counts. Exercise observer changes, server restarts, manual sync, lost notifications, and safety-pass timing.
- Validate limit hints and ordering on supported physical Android providers, and measure overnight battery/network use.

No tests or runtime benchmarks were added or run for this implementation.
