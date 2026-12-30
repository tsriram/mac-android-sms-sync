# Connection and sync status

The Mac shows one status line in the sidebar, the menu, and Settings, and at most one notice with one button. Both come from `PhoneStatus.swift`.

| Status line | Meaning |
| --- | --- |
| No phone connected / Waiting for your phone | Nothing is paired, or a setup code is on screen. |
| Connecting to … | The first attempts, including short interruptions. No warning yet. |
| … is connected | A full check completed. Live updates or periodic checks keep it current. |
| Copying messages… / Checking for new texts… | The first import, with a percentage, or a visible later pass. |
| … is out of reach | Several attempts failed. Retrying continues. |
| Paused | The user paused, or deleted local data. |
| Needs attention | Storage, or an incompatible app version. |

| Notice, most important first | Button |
| --- | --- |
| Many messages disappeared from the phone | Choose what to do |
| Your phone removed this Mac | Connect Again |
| Did you reset your phone? | Connect Again |
| Paused | Resume |
| The phone needs attention | Try Again |
| Can’t reach your phone | Help Me Fix It |
| Login codes arrive late | Not Now; approval happens on the phone |

Connection health describes the latest observation. A silent network failure may remain undetected until an HTTP request or socket heartbeat fails. Transport timeouts, sleep/wake handling, and adaptive reconnect behavior remain items 9 and 12.

## Durable statistics

The Mac reads saved message count and `lastSyncTimestamp` for the paired certificate fingerprint from Core Data after opening storage and completed passes. The timestamp is written with the final page's transaction. Lightweight unchanged polls do not advance it; recent previews never advance it either. A partial pass does not advance it; a failed save cannot report completion. Restarting restores the same committed value. Different phones have separate summaries. Unpairing hides the old phone's summary while retaining its history; clearing history removes the summary and messages together.

The sidebar and Settings show this time. The saved count is the number currently retained for the paired phone, including partially imported history after the next statistics refresh. Archived history is still readable but is not counted as the currently paired phone's history.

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
