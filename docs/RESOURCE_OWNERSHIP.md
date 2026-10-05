# Thread and resource ownership

## Android

| Work | Owner and limits |
| --- | --- |
| Screen message/phone-number counts | ActivityWorkModel survives rotation. One count request is admitted at a time; repeated refreshes coalesce. Queries use only ID projections, close cursors with `use`, and accept a CancellationSignal. Stopping the screen invalidates results and requests cancellation. |
| Pairing-code generation and credential removal | A separate serial worker in ActivityWorkModel captures application context, never views or the activity. One operation is admitted at a time. Stale pairing results are hidden after stop; authorized revocation finishes after screen closure. Workers shut down when the model is cleared. |
| UI updates | Lifecycle-aware LiveData observers and the main handler. Screen workers return values rather than touching widgets. |
| Service startup/cleanup and provider observation | Existing serial service worker, generation checks, and coalesced observer invalidations. Cleanup remains off the UI thread. |
| HTTP and WebSocket request handlers | BoundedRequestRunner allows eight handlers across server generations, with no queued sockets. Saturated admission closes the new connection. An old provider call retains its slot until its handler finishes, even after a service restart. |
| Live membership | A concurrent set plus a lock around size-check/admission, serialized against credential revocation by AuthManager. At most four live clients per server, leaving capacity for ordinary HTTP requests under normal use. |
| Live delivery | One delivery worker with a queue of 32 invalidations. Each outbound frame, including protocol replies, has a three-second deadline. Timeout/failure closes that client's transport; saturation closes live clients so they reconnect and reconcile. Ordinary HTTP requests are not closed merely because the delivery queue filled. |
| Shutdown | Closes accepted sockets before stream cleanup, stops delivery/deadline/request executors, and clears membership. It does not wait for WebSocket close frames behind a blocked write. |

Live sockets use a 45-second read timeout, allowing the Mac's 30-second heartbeat interval. Ordinary HTTP sockets retain NanoHTTPD's shorter read timeout. The installed NanoWSD implementation serializes `sendFrame`; the outer deadline also bounds waiting for that frame-write lock.

A canceled ContentResolver query depends on the provider honoring cancellation; Java interruption cannot forcibly terminate arbitrary provider work. The screen admits no replacement count query until its existing query returns. Network handlers retain global slots when blocked, bounding resource growth at the expense of availability. These limits do not constitute complete protocol/denial-of-service hardening; item 12 adds frame/body/response limits and request-level deadlines; see [protocol limits](PROTOCOL_LIMITS.md).

The count labeled Phone numbers counts phone-number provider rows, not unique people. It no longer loads every contact name and number merely to display a count.

## Mac

Sync, discovery, sockets, pairing state, and contact observable state are main-actor isolated. Core Data view-context access remains on that actor; the private writer owns mutations via `context.perform`, and its session lock serializes commit against invalidation. Store migration/opening already runs off the UI executor.

Contact-cache file lookup, directory creation, JSON encoding/decoding, and atomic writes now run in a separate serial actor. Loading cannot overwrite contacts received later. Saving retains at most one in-flight snapshot and one replacement snapshot, so disk backlog does not grow with updates. Sanitized read/write failures appear in the menu and main window. Menu contact counts now observe the contact resolver directly.

Conversation summaries now refresh on a private background context, and thread reads use a separate context with a 200-message window (item 11). Contact normalization remains synchronous on its owning actor; large contact sets still need profiling. Contact identity/scoping, normalization policy, empty-response behavior, and deletion remain item 13. This change preserves those semantics.

## Runtime acceptance still required

- Use StrictMode/UI profiling while refreshing large providers; confirm queries and security operations do not run on the Android main thread.
- Rotate, background, close, and reopen during counts, code generation, and revocation. Verify stale results cannot update a replacement screen, and requested revocation completes.
- Deny/revoke provider permissions while queries run; exercise provider cancellation and unavailable cursors.
- Saturate request admission and live-client limits, including service restarts during a blocked provider call. Confirm bounded threads and eventual slot release.
- Stall data and protocol-frame writes, revoke clients concurrently, and stop/restart repeatedly. Verify transport closure, accurate membership, and executor/socket cleanup.
- Leave an idle live connection through multiple heartbeats; confirm it does not reconnect on the ordinary HTTP timeout.
- Delay contact-cache loading while fresh contacts arrive; make writes slow/fail and verify ordering, coalescing, warnings, and UI responsiveness.
- Run actor/thread and Core Data concurrency diagnostics on the complete apps. Compilation alone does not establish runtime safety or latency.
