# Mac history loading and sender navigation

The v5 model added `localRead` after assigning fetch indexes. Reassigning an
entity's properties clears its indexes, so the v5 SQLite store had no thread/date
index. Startup also performed three queries for each conversation before publishing
the sidebar. A populated database therefore appeared empty during a long restart.

Version 6 declares indexes after all attributes. It uses the existing staged Core
Data migration and verifies the message count before replacing the original store.
Exact previous models are retained for compatibility. No history reset is required.

Conversation summaries now use two grouped reads (totals/latest dates and unread
counts), followed by latest-message fetches in batches of 128 threads. Message
bodies from older history are not fetched for the sidebar. Incremental refreshes
use the same aggregation restricted to affected threads.

Sender navigation fetches 50 messages plus one pagination sentinel. The indexed
query prefetches row values, and a cancellation token prevents abandoned queued
loads from querying or publishing results. Unchanged sidebar rows use equatable
view inputs; reselecting the current sender does not recreate its reader. The
initial reader shows loading immediately instead of mounting an empty scroll view
and replacing it on the next task update.

## Validation (2026-10-10)

Measurements used a temporary SQLite backup containing 47,707 messages across
5,643 conversations, debug builds on the same Mac. These are local measurements,
not end-to-end UI frame-time guarantees.

| Operation | Before | After |
| --- | ---: | ---: |
| Open and publish conversations | 86.37 s | 0.36 s including migration |
| Reopen migrated database | — | 0.19 s |
| Mean latest-page read, 30 senders | 5.13 ms | 0.16 ms |

The migrated copy has a physical thread/date/id index; SQLite's query planner uses
it. Every application field in all 47,707 message rows and the saved sync-state row
was identical before/after migration. No real message contents are included here.

Run `bash mac/test-database.sh` for temporary-store regression tests covering v5
migration and fresh v6 stores, physical index creation, grouped counts, phone/local
read flags, legacy nil/unknown thread IDs, tied timestamps, gap-free pagination,
search targets, canceled navigation, and read-state persistence across reopen.
