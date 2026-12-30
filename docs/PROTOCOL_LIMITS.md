# Protocol validation and limits

Update both apps. Unsupported requests are rejected. Oversized phone data is shortened with a visible note or sent in smaller pages, so one unusual row cannot block every other message.

| Boundary | Limit / behavior |
| --- | --- |
| Android HTTP headers | 8 KiB, one request per connection. Folded/malformed headers and duplicate security/framing headers are rejected. HTTP responses close the connection; live upgrades remain open. |
| Pairing body | Exactly 141 ASCII bytes: `nonce=` and `&proof=`, each with 64 lowercase hex digits. POST and form content type are required. No duplicate/unknown query fields, chunked encoding, or content encoding. No general body parser/temp-file allocation is used. |
| Other request bodies | Absent or Content-Length 0. GET for reads/live upgrade; POST for revocation. |
| Numeric parameters | Unsigned decimal syntax, parsed range checks, known names only, exactly one value. Sync pages are 1–200 rows. Legacy offset pages are at most 200 rows and offset 100,000. |
| Legacy timestamp route | `since` is rejected. The Mac helper fails locally; use bounded ID reconciliation. |
| SMS fields | Body at most 16,384 UTF-16 code units; address at most 512. Android shortens longer bodies and adds a note, clips longer addresses, and clamps unrepresentable dates and types. |
| Contacts | At most 10,000 valid phone rows; names/numbers at most 512 UTF-16 code units each. Longer names are clipped, rows with longer numbers are skipped, and rows past the count or response limit are left out. Contact pagination remains future work. |
| JSON responses | At most 8 MiB UTF-8. A sync page over the limit ends at its last sent row with `hasMore: true`; the remaining rows are requested next. Android also checks final output. Mac checks declared length and streams at most 8 MiB before decoding, including when length is absent or inaccurate. |
| Mac response validation | Successful payloads require JSON content type; malformed JSON/envelopes/field sizes become protocol errors. Existing cursor, ordering, uniqueness, date, and compatibility checks remain. |
| Android live input | Only masked, unfragmented ping/pong/close frames, payload at most 125 bytes. Text/binary/continuation/extended-length/reserved-bit frames are rejected before NanoWSD payload allocation. Client application messages are not supported. |
| Mac live input | Maximum message size 64 KiB. Server events remain sync hints, never direct writes. |

## Deadlines and cleanup

Android accepted HTTP connections have a 30-second deadline covering header/body/provider/response time. Socket reads retain the existing short timeout. An authenticated live upgrade replaces that deadline with a 45-second idle read timeout; frame assembly has five seconds after its first byte. Outbound frame writes keep the three-second deadline from item 10.

The input wrapper returns immediately at the HTTP header terminator so the HTTP parser cannot prefetch unvalidated live-frame headers. It buffers only a bounded control frame before passing it to NanoWSD. Header and frame limit violations can close the connection rather than return a JSON error.

Mac HTTP sessions use a 15-second inactivity timeout and 60-second resource timeout. Live sessions use a separate 24-hour resource setting plus owned heartbeat/pong deadlines, so HTTP resource timeout settings do not force minute-long live reconnect cycles. Bounded HTTP reads execute off the main actor and cancel their task on completion, overflow, invalid headers, or cancellation. Redirect rejection, certificate pinning, and ephemeral/no-cookie sessions remain in force.

Closing a socket cannot forcibly stop an Android content provider that ignores interruption. Such work retains its global request slot until it returns; resource growth remains bounded by item 10. Limits on wire data do not guarantee a precise process-memory bound: providers and JSON decoders can allocate intermediate objects.

## Errors and recovery

- 401 requests pairing again; revocation treats an already unauthorized credential as revoked.
- 403 from contacts reports missing Contacts access without stopping SMS service or presenting false empty contacts. SMS/provider security failures request service shutdown and return forbidden where the connection can still respond.
- Null contacts cursors and provider exceptions return unavailable/failure rather than false empty success. Error payloads contain generic descriptions, never raw provider exceptions.
- 413 means data exceeds the supported limits. The Mac pauses authoritative sync with guidance, retaining saved checkpoints/history. Optional preview failure can fall back to normal reconciliation.
- Malformed responses, permission errors, and size errors stop authoritative sync for user action. Transient server/network failures use the existing bounded retry path.

A phone with more than 10,000 contact rows supplies names for the first 10,000 only. The full text of a shortened SMS remains on the phone.

## Runtime acceptance still required

- Exercise exact limits and one-byte-over cases, duplicate query/security headers, invalid numbers, invalid methods, compressed/chunked bodies, malformed pairing forms, and oversized messages/contacts.
- Drip HTTP headers/bodies/responses and live frames; confirm deadlines close transports and release resources without thread growth.
- Pipeline upgrade headers and malicious large/fragmented frames in the same write; confirm rejection before payload allocation, while ordinary Mac heartbeat/close frames continue working.
- Verify pinning/redirect behavior with streaming reads, absent/false Content-Length, wrong content types, malformed JSON, and cancellation before/after headers.
- Revoke SMS/Contacts permission mid-query, fail providers, and exceed response limits during reconciliation. Confirm no false deletions, checkpoint advancement, or loss of pairing on permission failure.
- Run the existing security/auth harnesses and an end-to-end phone/Mac session, including mixed-version behavior. Existing fixture inputs were updated, but no tests were added or run for this change.

Compilation does not establish adversarial protocol safety or interoperability. Independent review and signed-device validation remain release gates.
