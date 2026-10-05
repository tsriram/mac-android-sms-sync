# Asynchronous work and cancellation

The Mac coordinator owns connection work on the main actor. Each connection has a revision and a database write session. Disconnect, replacement, pairing restart, authorization failure, and clearing history invalidate the old connection before starting new work.

| Work | Lifetime and completion rule |
| --- | --- |
| History and contacts | One owned sync task. Disconnect cancels the task and HTTP session. Responses check cancellation and connection revision before updating state or contacts. |
| Database pages and checkpoint repair | One serial writer. Session invalidation shares a lock with the final save, so a save either commits before invalidation or is rejected. Obsolete completions and errors cannot refresh history or pause a replacement connection. |
| Pairing | Owned task and separate HTTP client. Cancellation closes the client; the current revision is required before saving credentials or opening sync. |
| WebSocket | Owned receive, ping, and delayed reconnect tasks. Transport closure cancels all tasks, socket, and session. A generation and socket identity reject old replies and reconnects. |
| Discovery | Stopping detaches delegates, stops browser and service resolution, and advances a generation. Already queued callbacks check that generation. The same phone can be discovered again on a later scan. |
| Polling and retry | Timer callbacks and delayed retries capture the connection revision and check whether connection is still requested. |
| Storage retry | Owned task. A late open completion cannot restart discovery after disconnect. The database finishes opening or migrating safely. |

## Operations that finish once requested

Clearing history first disconnects and invalidates sync, then owns the database clear until its transaction succeeds or fails. New sync is blocked while clearing. A save that won the invalidation lock finishes before the serial clear; a later save is rejected. Counters clear only after a successful transaction. Opening the menu does not restart discovery; Sync Now explicitly resumes it.

Access revocation uses an independent client and owned task. Disconnecting again does not abort the requested revocation. Local credentials are removed only after remote acknowledgement and only if they still match the original credential. A late result cannot replace a newer connection status.

If pairing receives a valid token but cannot save it, an independently owned task attempts revocation. Cleanup is best effort: an unavailable phone or a lost response can leave a remote pairing active. If the token was never received, the Mac cannot revoke it individually. Use Remove All Paired Macs on the phone to recover from that situation.

## Outstanding runtime acceptance

The implementation compiles; these races have not been exercised at runtime:

- Cancel pairing during a delayed response and immediately start another attempt. Old responses must not save credentials or reopen the sheet; exercise known-token cleanup failure too.
- Disconnect or clear while a page save is queued, committing, or returning to the main actor. After clear succeeds, old work must not restore messages or checkpoints.
- Delay contacts and database failures across disconnect and replacement. Old contacts must not populate the cache and old failures must not pause the new connection.
- Stop discovery with resolution callbacks queued; restart and rediscover the same address.
- Disconnect while receiving a socket event, waiting for pong, or waiting for reconnect. No old callback may reconnect or request sync.
- Disconnect during storage retry and revocation. Migration/revocation should finish safely without reconnecting or overwriting later status.
- Open and close the menu after disconnect/clear, then explicitly select Sync Now to resume.

Item 13 now scopes contact caches and journals per-phone/all-data deletion plus unpair keep/delete choices. Pending operations block sync across relaunch; see `CONTACTS_AND_DELETION.md`. Truthful connection states, network deadlines/backoff, and sleep/wake recovery remain items 8, 9, and 12. This change does not establish those acceptance criteria.
