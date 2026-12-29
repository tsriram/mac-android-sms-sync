# Mac lifecycle and settings

## Connected Settings scene

The app now declares a native SwiftUI Settings scene backed by the same sync
coordinator as the menu and reader. The reader toolbar and menu-bar popover expose
Settings; the scene supplies the standard Settings command (Command-comma).
macOS 14 and newer use SettingsLink. macOS 13 uses the platform’s
showSettingsWindow responder action. There is no independent settings coordinator
or duplicate custom settings window.

Opening Settings activates the app and closes the popover. A window-key observer
also closes the popover when an existing Settings window is reopened. Phone & Sync
combines shared connection status, Pause/Resume, manual connection, pairing identity,
saved counts, and last completed sync. Storage contains per-phone history management
and Clear All Local Data, with the existing confirmations and recovery controls.
Notifications & Privacy retains notification preferences. About uses the bundle
version and explains local storage, read-only SMS scope, and browser/clipboard handling.

The reader sidebar footer opens connection details. Routine connection activity
stays in that footer; storage recovery and actionable connection/contact warnings
remain above the reader. The menu-bar popover prioritizes Open Messages and sync
controls, with Settings providing access to administration.

## Explicit pause

Pause Sync in Settings or the menu cancels existing connection/sync work through
the coordinator and records a persistent pause using the existing onboarding pause
preference. Pairing and saved history are retained. Startup, network recovery, and
storage retry respect that preference. Resume Sync / Sync Now and explicit phone
selection or manual connection use the existing paths that clear it.

The internal disconnect function does not write this preference: transport/storage
errors, pairing cancellation, and ordinary quitting must not silently turn into a
persistent user pause. Quitting after an explicit pause preserves it.

## Launch at login

General settings offers an opt-in Launch SMSync at login toggle backed by
SMAppService.mainApp (macOS 13+). Merely opening Settings or starting the app only
reads status; it never registers a login item. There is no helper, LaunchAgent
plist, or duplicate UserDefaults setting for registration.

The checkbox represents registration intent: it is on for enabled and approval-
required states, with explicit text explaining when macOS approval is still needed.
Off, enabled, approval required, missing service, and unknown states are distinct.
Open Login Items Settings uses the platform navigation API after a click. Status
refreshes when Settings appears, the app becomes active, or Refresh Status is chosen.

One app-owned serial worker performs registration, removal, and status reads away
from the UI actor. Controls are disabled during a change, repeated refresh requests
coalesce, and an authorized change finishes even if Settings closes. Every change
reads macOS status back instead of optimistically saving a checkbox preference.
Failures show recovery guidance; a later status change clears stale error text.

A bare SwiftPM executable shows unavailable guidance and cannot register. The
installed app must be properly code signed for ServiceManagement; the API remains
the authority and registration failures are reported. Login starts the main app
through its existing startup path, preserving saved pause/setup choices. Disabling
launch at login does not quit SMSync or pause the current connection.

The implementation was checked against the installed Apple SDK’s SMAppService.h.
No login item was registered or removed during implementation/build validation.
Signed bundle and real login acceptance remain release gates.

## Devices and saved history

Phone & Sync settings distinguishes the single active pairing from history retained
for previously paired phones. It shows the saved pairing name, full selectable
certificate identity, and last-known address/port, without exposing credentials.
The address is routing information and is not a claim that the phone is online.
An unpaired installation offers Set Up Phone through the existing reader workflow.

Phone & Sync settings presents the unpair confirmation. It captures the displayed
phone’s identity and names it in the confirmation; the coordinator rechecks that
identity before starting. If another pairing replaced it while the dialog was
open, nothing is unpaired and recovery text explains the change. Unpair actions
are disabled during pairing or unfinished maintenance. Missing routing information
produces reconnect guidance rather than a silent no-op.

The existing durable unpair operation still revokes on the phone first, then
optionally deletes local data, then removes Keychain pairing. Keep-data and
phone-only-delete choices disclose archives/recovery-copy retention. The phone
must be reachable; failed or interrupted operations use the same stored intent,
retry, and changed-address recovery already shown by StorageStatusView.

Manage Data by Phone opens the existing per-phone data manager. Clear All Local
Data has its own destructive confirmation and uses the existing all-history flow,
including migration recovery copies. Clearing keeps pairing and pauses sync.
There is no second deletion implementation or implicit phone replacement action.

## Notifications and privacy

Notifications & Privacy settings offers opt-in notifications and a separate sound toggle; both
preferences default off. Permission is requested only by an explicit enable or
Request Permission action. Startup and Settings appearance only read macOS status.
Denied permission has System Settings guidance; bare executables cannot request
permission or deliver alerts. System Settings opens through the installed app’s
bundle identifier, with manual recovery instructions if opening fails.

Notifications always use a generic title/body. They never contain contact names,
phone numbers, SMS text, OTPs, message counts, phone identity, or routing metadata.
There is no preview-content switch or remote push registration. An optional Copy
Code action, off by default, copies a detected code that is held only in memory for
ten minutes; macOS requires the Mac to be unlocked first. It necessarily shows that
a message contained a code. Opening an alert shows the reader, not a particular
sensitive message. macOS Focus and alert settings remain authoritative.

The database returns a count only after committing newly inserted incoming unread
rows. Existing rows and read-status changes do not alert. A text is eligible when it
is dated after alerts were enabled and after the last completed full pass, less five
minutes for clock differences. That time is saved, so texts that arrived while the
phone was out of reach or SMSync was closed still alert, and the first import stays
silent. Timestamps more than five minutes in the future are suppressed. Reconnecting
does not clear an alert. This is a best-effort convenience, not an exactly-once inbox.

One owned task coalesces eligible arrivals over two seconds and replaces a single
SMSync notification. Delivery rechecks macOS authorization, preference, connection/
preference revision, and foreground state. The app suppresses foreground banners.
Opening the app, pausing, deleting data, unpairing, disabling notifications, or Clear SMSync
Notifications invalidates queued work and clears the app-owned notification. Late
OS submissions receive cleanup after completion; an alert already accepted or
presented by macOS cannot be retroactively prevented. Saved history is unchanged.

Item 18 implementation is complete; runtime acceptance remains pending.

## Acceptance pending

No tests were added or run for this slice. Verify Settings entry and Command-comma
on macOS 13 and newer, first open/reopen/minimize, popover dismissal, reader window
reopening, setup/pairing routing, recovery while Settings is open, and keyboard/
VoiceOver behavior. Verify explicit pause across relaunch, sleep/network changes,
storage retry, and resume, including that ordinary Quit does not introduce a pause.
Build success does not establish runtime window or persistence behavior.

Launch-at-login acceptance requires a signed installed app: enable/disable, approval
required or revoked externally, denied registration, missing/moved app, return from
System Settings, repeated toggles, closing Settings during a change, actual logout/
login, and login while sync is paused. Verify no automatic registration on launch
and that disabling registration leaves the current app running. None of these
runtime checks have been executed for this change.

Device-management acceptance includes paired/unpaired Settings, stale-dialog
confirmation after replacement, shared menu/Settings actions, keep/delete choices,
offline revocation, changed-address retry, missing endpoint guidance, Keychain/disk
failure, interruption/relaunch, and closing Settings during maintenance. Confirm
other phones’ history survives phone-only deletion and all-data clearing removes
archives/recovery copies. These runtime checks remain pending.

Notification acceptance requires a bundled app: first enable, grant/deny and
Settings recovery, sound off/on, active/background app, first import, preview/full
sync deduplication, older backfill, clock skew, burst coalescing, pause/unpair/clear
and disable during pending delivery, app relaunch, Focus, clicking/dismissing an
alert, and failures from Notification Center. Inspect delivered payloads to confirm
no message or identity data is present. No permission prompt or notification was
triggered during this implementation; these runtime checks remain outstanding.
