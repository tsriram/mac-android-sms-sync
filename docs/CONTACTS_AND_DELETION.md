# Contacts and local data

## Implemented

Contact names are stored under the verified phone certificate fingerprint in
`Application Support/SMSync/contacts-by-device.json`. Conversations resolve names
only from their own phone's cache. Unscoped archived conversations show their
original addresses. The former `contact-cache.json` is deleted rather than
assigned to whichever phone connects next; removal failures are visible.

Each app launch refreshes contacts on the next successful sync. While connected,
a successful refresh stays fresh for five minutes (monotonic time). Sync Now
requests a refresh. Refresh occurs after message synchronization, so a long
history pass can delay it. An empty successful response replaces saved contacts;
failed/denied requests preserve saved names and show a stale-name warning.

Turning off **Contact names** on the phone sends an empty list without reading
contacts, so the Mac forgets the names at its next refresh. Turning it back on sends
them again.

Matching removes basic visual separators but preserves the entire number and
its leading `+`. Alphanumeric sender IDs, extensions, and malformed numbers do
not match. Conflicting names for the same normalized number are not used. There
is no suffix matching. The **Country for local numbers** picker defaults to
Automatic, which uses the SIM's country; language and roaming networks are never
used. Without a SIM or a selection, local numbers match exactly. Select the country used by local
numbers, then use Sync Now on the Mac (or wait for the contact refresh).

Android uses pinned [Google libphonenumber 9.0.40](https://github.com/google/libphonenumber/releases/tag/v9.0.40)
to validate complete numbers and send at most two optional aliases: E.164 and a
national spelling only when the number belongs to the selected country. Foreign
contacts should be stored with their full international numbers. Unknown regions,
short codes, extensions, and invalid numbers get no inferred aliases. This does
not enumerate every possible international dialing prefix or spelling.

Mac validates alias counts/lengths, applies its conservative key normalization,
and suppresses ambiguous keys across original numbers and aliases. Existing
phone-scoped caches upgrade on read; the saved contact-number count does not
include extra aliases. Older Android versions omit aliases and retain exact
matching. Older Mac versions ignore the added field. Country changes replace
aliases on the next successful refresh; offline saved names can remain stale.

## Deletion and retention

**Manage Local Data** lists the currently paired phone and saved phones with
message/contact counts, latest-message dates, and identity prefixes. Previous
phone names were not retained by older versions, so those rows use their verified
identity to distinguish them. Delete removes that phone's contact snapshot,
messages, and sync checkpoint. Other phones and unscoped legacy archives remain.
Pairing stays intact. The phone does not need to be online for local deletion.

**Unpair Phone** offers Keep Local Data or Delete This Phone's Data. Both first
require a pinned, authenticated remote revocation acknowledgement (an already
revoked credential is also success). Delete then removes that phone's local data.
Keychain removal is last. A failure retains the unfinished operation and pauses
sync; Retry Operation continues it. If the phone's address changed, Retry at
Address accepts its new address while retaining the original certificate pin.

**Clear Local Data** removes all live contact caches, messages, checkpoints, and
legacy archives, plus abandoned `migration-<UUID>` directories in SMSync's data
folder after the database has opened. It keeps pairing credentials. Per-phone
operations preserve these mixed-phone recovery copies and say so in their
confirmations. External backups and storage-media secure erasure are outside
these commands. Damaged/unsupported live stores still require storage recovery
before database deletion can proceed.

Every operation disconnects and invalidates sync work before writing its intent
to `pending-local-data.json`. The journal contains identity/routing metadata and
phase, never credentials or message contents. Startup reads it before enabling
connections. Revocation, contact removal, message/checkpoint deletion, and
Keychain removal can repeat safely after interruption. The requested operation
continues on relaunch once local storage is ready; network/disk failures expose
a retry action. A malformed or unreadable journal blocks syncing rather than
silently ignoring the user's deletion request. Closing the sheet does not cancel
an admitted operation.

Contact removal waits for startup loading and admitted saves, blocks new contact
mutations, and atomically rewrites the remaining phone snapshots. Message and
checkpoint deletion use one database transaction filtered by identity; remaining
conversation summaries are reloaded off the UI executor. All-data deletion
removes both current and legacy contact files. Success is reported only when all
requested steps and journal cleanup finish. These stores are not one atomic
transaction: an interrupted operation can leave messages without names until
its retry completes. No sync may repopulate them while the intent is pending.

Completed maintenance persists a paused-sync preference across launches. Sync
Now or an explicit manual connection resumes sync and can download cleared data
again. This preference is separate from the durable pending-operation journal.

## Remaining acceptance checks

No runtime checks were performed for this change. Before release, check two
phones with overlapping addresses, archived conversations, empty address books,
renamed/deleted contacts, permission denial/recovery, duplicate names, malformed
and international numbers, relaunch, manual refresh, clear during an admitted
save/startup load, and disk-removal failures. Confirm no obsolete network reply
or queued save restores deleted contact data. Inspect the rendered country picker, saved-phone list, and retention confirmations.
Interrupt every journal phase (including after remote acknowledgement, database
save, and Keychain removal), relaunch, and verify recovery, retained other-phone
data, certificate pinning at a replacement address, completed-operation pause,
and failures removing mixed-phone migration copies. Check unreadable/corrupt
journal behavior, contact-format upgrades, and rollback/retry across both stores.
