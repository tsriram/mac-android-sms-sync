# Resumable SMS reconciliation (protocol 2)

Update both apps. The Mac requires `syncProtocol: 2` from the authenticated `/api/info` response and displays an upgrade error for older phones. TLS, certificate pinning, and bearer authorization apply to `/api/sync` exactly as to other private routes.

## Pages and checkpoints

The first request is `GET /api/sync?after=0&limit=200`. Android reads the highest SMS `_id` as the pass's upper bound. Subsequent requests include that `upper` and the last committed `next` value. IDs, cursors, and millisecond timestamps are 64-bit integers. The server permits 1–200 messages per page; this Mac requests and accepts at most 200.

Each response contains `protocol`, `after`, `upper`, `next`, `hasMore`, and ordered `messages`. Android queries `_id > after AND _id <= upper`, in ascending ID order, and reads one extra row to detect another page. A nonterminal page advances `next` to its last message. A terminal page advances it to `upper`, including when the provider is empty. A null provider cursor is an error, never evidence that messages were deleted. Invalid provider ordering/ranges also fail the request. [Android provider query guidance](https://developer.android.com/guide/topics/providers/content-provider-basics)

The Mac validates version, echoed cursor/bound, ordering, unique IDs, bounds, progress, message count, and representable values before applying a page. In one Core Data save it:

1. Upserts all returned messages, including edits and read/type changes.
2. Deletes rows missing from the authoritative interval `(after, next]`, for this phone only.
3. Saves the next cursor and upper bound for this phone, or marks the pass complete.
4. On completion, removes this phone's rows above the bound, covering a reset or emptied provider with a lower maximum ID.

Before step 2 or 4 removes 20 or more rows amounting to at least a fifth of the saved history in one pass, the page is refused and sync stops until the user chooses to check again, archive the rows, or remove them. The checkpoint carries the running removal count.

While the phone reports `codesDelayed: true`, missing rows newer than four hours are kept, because Android may be hiding them. See [verification codes on Android 17](ANDROID_17_CODES.md).

The verified Android certificate fingerprint identifies the phone. Network addresses and reissued pairing tokens do not define history identity. The serial writer applies reconciliation pages and an optional recent-message preview fetched before the pass. Live socket events never write messages. The preview only upserts and does not change checkpoints or delete missing rows. A failed save rolls back both history changes and the cursor. After interruption or Mac restart, the next connection resumes the last committed page boundary. A response received but not saved is requested again.

## Consistency and live changes

This is a repeatable bounded traversal, **not a point-in-time snapshot** of Android's SMS provider. New IDs above the bound and edits/insertions/deletions behind the cursor are picked up by the next pass. ID-based traversal avoids shifting offsets and timestamp ties; it does not depend on SMS dates increasing with insertion order.

Content-observer notifications emit `sync_required` hints for inserts, edits, and deletions, settled over 300 ms. While live updates are connected, the Mac checks only on hints and every five minutes. Without them it polls every 10 seconds. All of these share one sync task. A hint during a pass saves the recent preview before the next page and repeats the check afterwards; it never advances a checkpoint. A complete pass over a quiescent provider converges local phone-scoped history to provider contents.

A lightweight info request returns a server-instance/history revision. Once a check has succeeded in this connection, an unchanged revision needs no further work. For a changed revision, and first of all after reconnecting or reopening the Mac app with a complete copy, the Mac saves the recent preview and compares its message count with the phone's total. Equal counts end the check. If the phone has fewer, the Mac compares its newest 200 messages with the same ID range on the phone, then the 200 before those, up to ten times, and stops when the counts agree. These pages remove missing rows but move no checkpoint, and are skipped when the counts already show a large removal, so nothing goes before the user answers. If the counts still differ, a full pass runs. A full pass also runs on manual sync, when the phone's country changes, and once the last one is an hour old and the connection has lasted an hour. It never waits longer than a day: reconnecting after that starts one at once. An edit to a message outside the newest 200, or an old message restored while another is deleted, therefore appears within an hour of staying connected, or within a day if connections are always shorter. After a resumed pass, the next check compares counts, which finds messages added or deleted behind the cursor during the break; edits there wait for the next scheduled pass. Older servers without revision hints continue full polling. This protocol does not provide a durable Android change journal or recover a message created and deleted entirely between observations.

## Existing installations

The Mac retains the original programmatic models and migrates through temporary stores before installing schema 4 indexes and the retained schema 3 uniqueness constraints. Unrecognized schemas or migration errors show a recovery notice rather than silently reset data. See [persistence and recovery](PERSISTENCE.md) for the current migration path and runtime validation still required. [Apple inferred mapping API](https://developer.apple.com/documentation/coredata/nsmappingmodel/inferredmappingmodel%28forsourcemodel%3Adestinationmodel%3A%29)

Existing messages have no trustworthy phone identity. They remain separate, labeled **Archived**, and are not deleted or assigned to the currently paired phone by reconciliation. Freshly downloaded history can therefore appear alongside an archived copy. Clear Local Cache explicitly removes all local history and checkpoints; the phone is unchanged. Legacy timestamps already truncated by earlier versions cannot be repaired in archived rows; newly imported messages retain millisecond precision.

## Validation status

Both application builds compile. No tests or runtime migration/recovery scenarios were run for this change. Release validation still needs interrupted pages and saves, provider failures, tied timestamps, concurrent edits/deletions, provider reset/empty history, multiple phone identities, legacy-store migration, and large-history behavior. Item 6 tracks the remaining runtime persistence validation; item 7 tracks the full cancellation audit.

## Conversation keys and drafts

A message may include `key`, the E.164 form of its number, when the phone can validate it using the selected country or its SIM's country. The Mac groups by `key`, or by exact address when it is absent. `/api/info` includes `numberRegion`; when it changes, the Mac runs a full pass so saved messages regroup. Read state is kept. The phone omits drafts from pages, previews, and totals.

`POST /api/pair` accepts an optional percent-encoded `X-SMSync-Mac-Name` header, shown only in the phone's Paired Macs list.

## Recent-message preview

Updated Android advertises `recentPreview: true`. Authenticated `GET /api/recent` returns at most 200 recent-by-date messages, sorted by ID in a validated page envelope. Its interval is **not authoritative**: the Mac uses it only for upserts before reconciliation. It never deletes missing IDs, changes an existing checkpoint, or records completion. Optional preview failure falls back to normal reconciliation; authorization, cancellation, and storage failures still stop work. See [large-history performance](LARGE_HISTORY.md).

Request, field, response, and deadline limits are specified in [protocol limits](PROTOCOL_LIMITS.md). Oversized authoritative pages fail without advancing checkpoints or omitting rows.
