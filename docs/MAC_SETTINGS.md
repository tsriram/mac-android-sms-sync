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

## Remaining item 18 work

Paired-device/settings management and notification/privacy controls remain to be
completed. These controls are not advertised as available.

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
