# Mac lifecycle and settings

## Connected Settings scene

The app now declares a native SwiftUI Settings scene backed by the same sync
coordinator as the menu and reader. The reader toolbar and menu-bar popover expose
Settings; the scene supplies the standard Settings command (Command-comma).
macOS 14 and newer use SettingsLink. macOS 13 uses the platform’s
showSettingsWindow responder action. There is no independent settings coordinator
or duplicate custom settings window.

Opening Settings activates the app and closes the popover. A window-key observer
also closes the popover when an existing Settings window is reopened. Connection
settings show shared status, storage/maintenance recovery, Pause/Resume, and routes
to saved messages and setup. Sync settings show saved counts and the last completed
sync. About uses the bundle version and explains local storage, read-only SMS scope,
and browser/clipboard handling without claiming all user-triggered activity remains
on the local network. Existing reader-window reopening remains unchanged.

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

Devices settings distinguishes the single active pairing from history retained
for previously paired phones. It shows the saved pairing name, full selectable
certificate identity, and last-known address/port, without exposing credentials.
The address is routing information and is not a claim that the phone is online.
An unpaired installation offers Set Up Phone through the existing reader workflow.

Settings and the menu share one unpair confirmation. It captures the displayed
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

## Remaining item 18 work

Notification/privacy controls remain to be completed.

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
