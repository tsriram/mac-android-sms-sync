# Mac lifecycle and settings

## Windows, menus, and Settings

SMSync is a menu bar app. While the main window or Settings is open it becomes an
ordinary app with a Dock icon, menus, and a place in Command-Tab, and it returns to
the menu bar only when the last one closes. The menu bar icon opens a native menu
(`StatusMenu`), rebuilt each time it opens.

Settings is one page in its own window (`SettingsWindow`), opened with Command-comma
or from the menu bar icon. A SwiftUI Settings scene is not used because it cannot be
opened from an AppKit menu on macOS 14 and newer. The page holds only lasting
choices: the phone (with Pause and Remove), open at login, the unread count, notifications, and deleting
saved messages. Checking for texts, help, and technical details are in the
Phone and Help menus (`AppCommands`).

The menu bar menu holds the latest code and the commands; messages are read in the
window. Pause and Resume take turns in one place there.

Notices that need an answer sit at the foot of the conversation list and at the top
of the menu bar menu. Nothing is shown while the phone is connected and up to date.

## Explicit pause

Pause in Settings, the Phone menu, or the menu bar menu cancels existing connection/sync work through
the coordinator and records a persistent pause using the existing onboarding pause
preference. Pairing and saved history are retained. Startup, network recovery, and
storage retry respect that preference. Resume Sync / Sync Now and explicit phone
selection or manual connection use the existing paths that clear it.

The internal disconnect function does not write this preference: transport/storage
errors, pairing cancellation, and ordinary quitting must not silently turn into a
persistent user pause. Quitting after an explicit pause preserves it.

## Launch at login

Settings offers an opt-in Open at login toggle backed by
SMAppService.mainApp (macOS 13+). Merely opening Settings or starting the app only
reads status; it never registers a login item. There is no helper, LaunchAgent
plist, or duplicate UserDefaults setting for registration.

The checkbox represents registration intent: it is on for enabled and approval-
required states. Only when macOS approval is missing does a line with a button to
Login Items appear. Status refreshes when Settings appears or the app becomes active.

One app-owned serial worker performs registration, removal, and status reads away
from the UI actor. Controls are disabled during a change, repeated refresh requests
coalesce, and an authorized change finishes even if Settings closes. Every change
reads macOS status back instead of optimistically saving a checkbox preference.
Failures show recovery guidance; a later status change clears stale error text.

A bare SwiftPM executable disables the toggle and cannot register. The
installed app must be properly code signed for ServiceManagement; the API remains
the authority and registration failures are reported. Login starts the main app
through its existing startup path, preserving saved pause/setup choices. Disabling
launch at login does not quit SMSync or pause the current connection.

The implementation was checked against the installed Apple SDK’s SMAppService.h.
No login item was registered or removed during implementation/build validation.
Signed bundle and real login acceptance remain release gates.

## Devices and saved history

Help → Copy Technical Details copies the versions, status, certificate identity,
last-known address, and counts, without credentials, names, or messages. An unpaired
installation offers Connect Phone.

Settings presents the unpair confirmation. It captures the displayed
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

Delete removes everything saved, including archives and backups. When more than one
phone has saved messages, it is a menu that also offers each phone alone. Clearing keeps pairing and pauses sync.
There is no second deletion implementation or implicit phone replacement action.

## Notifications and privacy

Settings offers opt-in notifications, off by default. The sound is controlled in
System Settings. Permission is requested only when notifications are turned on. Startup and Settings appearance only read macOS status.
Denied permission shows a button to Notification Settings; bare executables cannot
request permission or deliver alerts.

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
Opening the app, pausing, deleting data, unpairing, or disabling notifications invalidates queued work and clears the app-owned notification. Late
OS submissions receive cleanup after completion; an alert already accepted or
presented by macOS cannot be retroactively prevented. Saved history is unchanged.

Item 18 implementation is complete; runtime acceptance remains pending.

## Acceptance pending

No tests were added or run for this slice. Verify Settings entry and Command-comma
on macOS 13 and newer, first open/reopen/minimize, reader window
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
Settings recovery, active/background app, first import, preview/full
sync deduplication, older backfill, clock skew, burst coalescing, pause/unpair/clear
and disable during pending delivery, app relaunch, Focus, clicking/dismissing an
alert, and failures from Notification Center. Inspect delivered payloads to confirm
no message or identity data is present. No permission prompt or notification was
triggered during this implementation; these runtime checks remain outstanding.
