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

Matching removes basic visual separators but preserves the entire number and
its leading `+`. Alphanumeric sender IDs, extensions, and malformed numbers do
not match. Conflicting names for the same normalized number are not used. There
is no suffix matching or guessed national formatting. Android offers an explicit
**Contact number country** picker; it defaults to unset, rather than guessing
from language, SIM, or roaming network. Select the country used by local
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

Clear Local Data pauses synchronization and invalidates network work, waits for
startup contact loading and pending saves, removes both contact files, then
clears messages and checkpoints through the existing database transaction. It
keeps pairing credentials. No new contact writes can be admitted during removal.
Success is reported only after both stores finish. Removal errors are visible
and the same command can be retried.

Contact deletion and database clearing are separate operations: a failure or
process exit between them can leave messages with their contact names removed.
This is not secure erasure of storage media or backups. Existing persistence
migration backups are governed by the persistence recovery policy, not this
live-cache command.

Unpairing still requires remote revocation acknowledgement before removing
Keychain credentials. The confirmation explicitly says that messages and
contact names are kept. Clear Local Data removes live cached data for all phones.
Per-phone deletion and an unpair-and-delete choice remain follow-up work.

## Remaining acceptance checks

No runtime checks were performed for this change. Before release, check two
phones with overlapping addresses, archived conversations, empty address books,
renamed/deleted contacts, permission denial/recovery, duplicate names, malformed
and international numbers, relaunch, manual refresh, clear during an admitted
save/startup load, and disk-removal failures. Confirm no obsolete network reply
or queued save restores deleted contact data. Inspect the rendered confirmations
and verify the partial-failure retry path across both stores.
