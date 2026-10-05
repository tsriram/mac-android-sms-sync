# Guided setup

## Android: implemented

The first card leads through SMS access, starting sync, and pairing from the Mac.
It explains read-only SMS/verification-code support, encrypted local transfer,
background operation, and local-copy retention before requesting access. Sending,
MMS attachments, and RCS are explicitly outside the scope.

SMS is the required permission. Granting it does not start the service or launch
another permission request. Users choose Start sync after connecting both devices
to the same Wi-Fi. The guide distinguishes starting, waiting for a local server,
ready to pair, and an authenticated Mac connection. Pairing-code actions remain
disabled until the service is ready. Connection is not presented as completed
history sync: users are directed to the Mac for import progress.

Contact names and status notifications are independent, optional actions in an
expandable section. Start sync does not request notifications. Names can be
enabled later without repeating SMS setup; country selection lives alongside
contact access. Notification status checks both app-wide access and the actual
service channel, including Android versions before runtime notification access.
A blocked channel opens its settings rather than requesting an already-granted
permission again.

Denied permissions keep the app usable. The screen explains what is unavailable,
allows an explicit retry, and offers settings when an earlier answered request
and Android's rationale state indicate the dialog may no longer appear. This is
a recovery heuristic, not proof of permanent denial. Empty callbacks do not mark
a request as denied. Prompt ownership and optional-panel expansion survive
Activity recreation; result callbacks clear ownership. No prompt is triggered
from onResume. Returning from Settings recomputes access, service controls, and
optional features. Saved Mac history remains accessible independently of these
phone permissions; revoking Contacts does not erase already saved Mac names.

## Remaining item 14 work

Implement the Mac first-run walkthrough, visible app/window entry, verified phone
selection, initial import progress/empty states, and an explicit route to offline
history. Existing Mac menu selection, pairing form, and status/progress reporting
remain available but have not yet been combined into guided onboarding. Pairing
code transfer/expiry polish is tracked separately in item 15.

## Acceptance still required

No tests were added or run for this change. Check fresh installs, existing grants,
first/repeated denial, dismissed/interrupted dialogs, rotation/process recreation,
return from Settings, app-wide and channel-level notification blocking on Android
26–32 and 33+, restricted SMS installations, optional-permission skipping,
missing/lost Wi-Fi, slow/failed startup, and actual phone-to-Mac pairing. Verify
small screens, large fonts, dark mode, TalkBack, and that an unfamiliar user can
complete setup without assistance. A successful build does not establish these
runtime outcomes.

## Platform guidance

- [Android runtime permission requests](https://developer.android.com/training/permissions/requesting)
- [Android notification permissions](https://developer.android.com/develop/ui/views/notifications/notification-permission)
