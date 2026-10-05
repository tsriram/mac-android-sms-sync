# Connection and sync status

Mac menu, main-window banner, and Settings use the same status titles and descriptions. The main window keeps cached conversations visible during interruption and recovery.

| Status | Evidence and behavior |
| --- | --- |
| Sync paused | Connection work is stopped. Sync Now explicitly resumes it. |
| Searching | Discovery is active; finding an address does not prove a connection. |
| Connecting | The authenticated, certificate-pinned device-information request is pending. |
| Pair your phone / Verifying pairing | Credentials are needed or being verified. Neither state counts as connected. |
| Syncing messages | Device information and protocol compatibility were confirmed. Pages are being reconciled; the displayed count is messages checked in this attempt, not a percentage or number of new messages. |
| Connected · Live updates | A full reconciliation completed and the socket confirmed communication with a received message or pong. |
| Live updates reconnecting | HTTP reconciliation completed but the live socket is unavailable. The socket retries and periodic reconciliation continues. This is an amber state. |
| Sync interrupted · Retrying | A reconciliation request failed. The UI explains recovery and retained progress; automatic retry remains enabled. |
| Needs attention | Storage, incompatible protocol, or revocation needs intervention. An incompatible protocol stops connection work until the user retries after updating. |
| Clearing / Revoking | A requested operation is in progress; it is not presented as an error. |

Connection health describes the latest observation. A silent network failure may remain undetected until an HTTP request or socket heartbeat fails. Transport timeouts, sleep/wake handling, and adaptive reconnect behavior remain items 9 and 12.

## Durable statistics

The Mac reads saved message count and `lastSyncTimestamp` for the paired certificate fingerprint from Core Data after opening storage and completed passes. The timestamp is written with the final page's transaction. Lightweight unchanged polls do not advance it; recent previews never advance it either. A partial pass does not advance it; a failed save cannot report completion. Restarting restores the same committed value. Different phones have separate summaries. Unpairing hides the old phone's summary while retaining its history; clearing history removes the summary and messages together.

The menu labels this value Last completed, refreshes relative text periodically, and exposes the full date in a tooltip. Saved SMS is the number currently retained for the paired phone, including partially imported history after the next statistics refresh. Archived history is still readable but is not counted as the currently paired phone's history.

Contact request failures are nonblocking and visible in the menu and main window. Unauthorized contact requests return to pairing. Contact permission disclosure, empty responses, cache freshness, and device scoping still need item 13.

Android's Last request timestamp records an authenticated SMS/contact request for which the server prepared a response. It is persisted in app preferences, but it is not proof of network delivery or a Mac database commit. The phone directs the user to the Mac for sync progress. Its connection indicator reflects authenticated live clients, independently of that request timestamp.

## Outstanding runtime checks

- Fresh pairing, incorrect/expired codes, successful pairing, and revoked credentials never show a premature connected state.
- Delay device information, pages, contacts, and final saves; confirm progress, disabled duplicate actions, and unchanged completion time for partial/failed imports.
- Interrupt only the socket, then interrupt HTTP too; confirm amber live recovery, retry guidance, and recovery after reconnection.
- Relaunch offline after a complete and a partial pass; confirm the correct phone's persisted count and completed timestamp.
- Clear, unpair, re-pair a different phone, and reject an incompatible protocol; confirm statistics and status remain consistent across views.
- Confirm Android request wording and persisted time after restart, including a response the Mac never receives.
- Inspect the menu, banner, and Settings at runtime for layout, accessibility, and long localized dates. No interactive UX validation is claimed by compilation alone.
