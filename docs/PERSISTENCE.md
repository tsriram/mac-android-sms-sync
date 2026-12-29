# Local history and storage recovery

## Integrity

Schema 4 retains schema 3 requirements: it requires a phone identity on every message and sync-state row. Core Data enforces one message per `(deviceID, id)` and one sync-state row per `deviceID`. Normal imports accept only verified certificate fingerprints. Archived rows use distinct archive identities and never participate in phone reconciliation. These constraints are part of the model version, not just application-side duplicate checks. [Apple uniqueness constraints](https://developer.apple.com/de/documentation/coredata/nsentitydescription/uniquenessconstraints)

One background context serializes sync writes. Each page's upserts, range deletions, and checkpoint save commit together. The error merge policy rejects constraint conflicts; it cannot silently discard a message while advancing progress. Failures roll back and pause sync. Invalid encoded checkpoint progress is cleared on the next read, preserving messages and restarting a full reconciliation.

Clear Local Data and per-phone deletion first cancel sync and invalidate its commit guard. A durable operation journal blocks sync until all requested steps finish; see `CONTACTS_AND_DELETION.md`. It deletes messages and checkpoints with one context save, rather than two independent SQL batch deletes. The displayed message cache and counters update after the database step succeeds. A failure rolls back and keeps the last displayed history available, with a storage-error notice. Large histories can make migration and transactional clearing expensive; these whole-store operations still need large-history profiling and adequate disk/memory headroom.

## Migration

The app retains exact schema 1, 2, and 3 model definitions. Startup compares metadata before opening a live store. A known older schema is copied/migrated to a temporary staging store in the same data folder. The original history is not normalized in place.

- Unscoped messages receive archive identities.
- If multiple rows have the same phone/message ID, one deterministic row remains in that phone's history. Every extra copy is preserved as an archived message. Conflicting IDs within an archive conversation receive separate archived threads so the UI can display both.
- Duplicate/unscoped sync-state metadata is removed; retained progress is reset for a fresh reconciliation. Message rows are not discarded.
- A second migration installs schema 4 indexes and retained uniqueness constraints in another temporary store. The app opens that store and checks that its message count matches the staging input before replacing the live store through Core Data's store-replacement API.

Schema 3 stores bypass legacy normalization: a staged migration adds `(deviceID, id)` and `(threadHash, date, id)` fetch indexes, checks message counts, and replaces the live store only after the resulting store opens.

Unknown versions, migration failures, and unreadable stores leave the app in a recovery state. There is no automatic history reset or in-memory fallback that could pretend data was saved. Temporary stores from a completed attempt are cleaned up. A process kill can leave a `migration-*` directory; it is not treated as the authoritative store and may contain sensitive message copies. Clear Local Data removes abandoned migration directories after the live database has opened. Per-phone deletion retains them because they may contain other phones or unscoped archives; its confirmation explains this scope. General diagnostics remain release work.

## Recovery experience

Opening and migration happen off the UI thread. The menu bar and main window show progress, or a persistent **Local history needs attention** notice with **Retry** and **Show Data Folder** actions. Startup, fetch, count, save, and clear errors propagate instead of crashing the app or returning false empty results. Already displayed conversations remain visible on a later read/save failure.

After fixing disk-space or folder-access problems, Retry reopens a failed startup store or re-reads an already loaded store; successful reads re-enable connection attempts. Writes must still succeed before progress advances. Unsupported or damaged data may require a compatible app version or restoration from a known backup; Retry does not silently repair or erase it. The app does not expose raw Core Data validation errors that could contain message text.

The database's public state and view-context access are isolated to the main actor. Migration uses private contexts; imports and deletion use the serial writer. Summary and paged-thread reads use separate private contexts and return value types. Explicit entity descriptions avoid relying on global model-class lookup while multiple migration models exist.

## Validation status

The Mac app compiles. No tests were added or run for this change. Release validation remains required for schema 1/2/3 fixtures (including conflicting rows), migration interruption, constraint violations, disk-full/permission/read failures, clear rollback, retry behavior, and large histories. Build success does not establish runtime migration correctness.

## Schema 5: Mac read acknowledgement

Schema 5 adds a nonoptional `localRead` Boolean with a false default. The staged
migration recognizes schemas 1–4; already constrained schemas 3/4 keep their model
through the staging copy. Existing message-count verification still precedes live
store replacement. Read acknowledgements live on their message rows and therefore
follow existing phone-scoped and all-history deletion. Sync never overwrites them.
The explicit Mark Read on Mac action uses one batch update on the serial writer;
summary readers reset before recounting incoming unread messages. Migration and
concurrent-operation acceptance remains pending.

## Starting fresh

If the store cannot be opened, Start Fresh detaches it and moves its files to a `backup-UUID` folder beside the store, then opens an empty one. A failed move is rolled back and reported. Clear All Local Data removes these backups; deleting one phone's data does not.
