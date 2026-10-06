# Guided setup

## Android: implemented

The first card leads through SMS access, starting sync, and pairing from the Mac.
It explains read-only SMS/verification-code support, encrypted local transfer,
background operation, and local-copy retention before requesting access. Sending,
MMS messages (including attachments), and RCS are explicitly outside the scope.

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

## Mac: implemented

An unpaired installation that has not dismissed setup opens a visible walkthrough.
It explains SMS/OTP scope, local storage, Android permissions, same-Wi-Fi setup,
and the identity check before starting discovery. Find My Phone explicitly starts
the existing coordinator. Storage/journal recovery must finish before connection
actions become available; retrying storage alone does not start first-run discovery.
Existing paired installations retain their menu-bar startup behavior.

The phone picker lists names and endpoints, explains that nearby names are not
proof of identity, and uses the existing full-code pairing sheet and certificate
pinning. Search Again and a validated manual-address route are available with
local-network/guest-Wi-Fi/VPN guidance. It does not add another network or pairing
implementation.

After pairing, the walkthrough shows the coordinator's actual connection state,
checked-message progress, per-phone saved counts, and the last completed sync.
There is no fabricated percentage or import-complete claim from a live socket.
Users may open messages while history is importing. A completed zero-message
sync explains the SMS-only scope. The reader distinguishes opening storage,
storage failure, importing, no saved messages, and no selected conversation.

Read Saved Messages Offline (or Set Up Later when no saved conversations are
present) pauses network work and dismisses setup. That pause survives launch;
Find My Phone, Sync Now, or an explicit manual/phone selection resumes it.
Opening the message reader without pausing lets an active import continue. The
dismissal preference records a choice to leave setup, not proof of successful
pairing or completed import. Set Up Phone in the menu and reader toolbar reopens
the walkthrough without resetting pairing or deleting history.

A reusable window controller registers the SwiftUI window, presents first-run
setup, supports menu/Command-N reopening, and has a fallback if no window exists.
Opening the menu no longer hides the reader. Full lifecycle/settings work remains
item 18, and pairing-code transfer/expiry polish remains item 15.

## Acceptance still required

No tests were added or run for this change. Check fresh installs, existing grants,
first/repeated denial, dismissed/interrupted dialogs, rotation/process recreation,
return from Settings, app-wide and channel-level notification blocking on Android
26–32 and 33+, restricted SMS installations, optional-permission skipping,
missing/lost Wi-Fi, slow/failed startup, and actual phone-to-Mac pairing. Verify
small screens, large fonts, dark mode, TalkBack, and that an unfamiliar user can
complete setup without assistance. A successful build does not establish these
runtime outcomes. On the Mac, also check first launch versus an existing pairing,
close/reopen/minimize/Command-N, discovery denial, multiple phones, manual IPv6,
pairing cancellation/errors, interrupted and empty imports, reading while an
import runs, offline dismissal/relaunch, storage retry before first discovery,
pending-deletion recovery, keyboard navigation, and VoiceOver. Verify the window
registration/fallback path in a signed app bundle.

## Platform guidance

- [Android runtime permission requests](https://developer.android.com/training/permissions/requesting)
- [Android notification permissions](https://developer.android.com/develop/ui/views/notifications/notification-permission)
