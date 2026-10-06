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

## Remaining item 18 work

Launch-at-login, paired-device/settings management, and notification/privacy
controls remain to be completed. These controls are not advertised as available.

## Acceptance pending

No tests were added or run for this slice. Verify Settings entry and Command-comma
on macOS 13 and newer, first open/reopen/minimize, popover dismissal, reader window
reopening, setup/pairing routing, recovery while Settings is open, and keyboard/
VoiceOver behavior. Verify explicit pause across relaunch, sleep/network changes,
storage retry, and resume, including that ordinary Quit does not introduce a pause.
Build success does not establish runtime window or persistence behavior.
