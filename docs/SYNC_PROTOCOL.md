# Resumable SMS reconciliation (protocol 2)

Update both apps. The Mac requires `syncProtocol: 2` from the authenticated `/api/info` response and displays an upgrade error for older phones. TLS, certificate pinning, and bearer authorization apply to `/api/sync` exactly as to other private routes.

## Pages and checkpoints

The first request is `GET /api/sync?after=0&limit=200`. Android reads the highest SMS `_id` as the pass's upper bound. Subsequent requests include that `upper` and the last committed `next` value. IDs, cursors, and millisecond timestamps are 64-bit integers. The server permits 1–500 messages per page; this Mac requests and accepts at most 200.

Each response contains `protocol`, `after`, `upper`, `next`, `hasMore`, and ordered `messages`. Android queries `_id > after AND _id <= upper`, in ascending ID order, and reads one extra row to detect another page. A nonterminal page advances `next` to its last message. A terminal page advances it to `upper`, including when the provider is empty. A null provider cursor is an error, never evidence that messages were deleted. Invalid provider ordering/ranges also fail the request. [Android provider query guidance](https://developer.android.com/guide/topics/providers/content-provider-basics)

The Mac validates version, echoed cursor/bound, ordering, unique IDs, bounds, progress, message count, and representable values before applying a page. In one Core Data save it:

1. Upserts all returned messages, including edits and read/type changes.
2. Deletes rows missing from the authoritative interval `(after, next]`, for this phone only.
3. Saves the next cursor and upper bound for this phone, or marks the pass complete.
4. On completion, removes this phone's rows above the bound, covering a reset or emptied provider with a lower maximum ID.

The verified Android certificate fingerprint identifies the phone. Network addresses and reissued pairing tokens do not define history identity. Only reconciliation pages write messages, so no concurrent live import can add records above a pass's bound. A failed save rolls back both history changes and the cursor. After interruption or Mac restart, the next connection resumes the last committed page boundary. A response received but not saved is requested again.

## Consistency and live changes

This is a repeatable bounded traversal, **not a point-in-time snapshot** of Android's SMS provider. New IDs above the bound and edits/insertions/deletions behind the cursor are picked up by the next pass. ID-based traversal avoids shifting offsets and timestamp ties; it does not depend on SMS dates increasing with insertion order.

Content-observer notifications emit `sync_required` hints for inserts, edits, and deletions. Socket hints, socket reconnection, and a 10-second poll request the same single sync task. Hints received during an active pass are covered by a later poll; they never advance a durable checkpoint or write messages directly. Reconciliation continues even if an observer notification or socket event is lost. A complete pass over a quiescent provider converges local phone-scoped history to provider contents.

Every poll currently scans history in pages. This favors correctness but needs the large-history performance work in TODO item 11 before public release. This protocol does not provide a durable Android change journal or recover a message created and deleted entirely between observations.

## Existing installations

The Mac retains the original programmatic models and migrates through temporary stores before installing schema 3 uniqueness constraints. Unrecognized schemas or migration errors show a recovery notice rather than silently reset data. See [persistence and recovery](PERSISTENCE.md) for the current migration path and runtime validation still required. [Apple inferred mapping API](https://developer.apple.com/documentation/coredata/nsmappingmodel/inferredmappingmodel%28forsourcemodel%3Adestinationmodel%3A%29)

Existing messages have no trustworthy phone identity. They remain separate, labeled **Archived**, and are not deleted or assigned to the currently paired phone by reconciliation. Freshly downloaded history can therefore appear alongside an archived copy. Clear Local Cache explicitly removes all local history and checkpoints; the phone is unchanged. Legacy timestamps already truncated by earlier versions cannot be repaired in archived rows; newly imported messages retain millisecond precision.

## Validation status

Both application builds compile. No tests or runtime migration/recovery scenarios were run for this change. Release validation still needs interrupted pages and saves, provider failures, tied timestamps, concurrent edits/deletions, provider reset/empty history, multiple phone identities, legacy-store migration, and large-history behavior. Item 6 tracks the remaining runtime persistence validation; item 7 tracks the full cancellation audit.
