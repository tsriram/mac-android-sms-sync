# First-time setup

## Phone

One screen, one question at a time:

1. **Your texts, on your Mac**: says what is read and where it goes, then asks Android for access to texts. If Android stops asking, the button opens settings and says what to turn on.
2. **Scan the code on your Mac**: explains the camera before Android asks. Once the camera is allowed, it opens straight away. The code can be typed instead; it connects by itself after the last character.
3. **Connecting**: after 12 seconds it lists what to check, with this phone's address for typing on the Mac.
4. **Get login codes right away**: only on Android versions that hold codes back. Can be skipped.
5. **Two useful extras**: contact names and an alert if texts stop. Both start on; **Finish** asks Android only for the ones left on.

Setup resumes at the first unfinished step. People who finished setup in an earlier version go straight to the main screen.

## Phone's main screen

One screen, without separate settings:

- An amber card while login codes are held back.
- The current state. **Pause** and **Resume** share one place, with a second button beside it when something can be fixed.
- Each connected Mac, with its own state when there is more than one.
- Switches for contact names and the alert, and the country for local numbers.

## Mac

An unpaired installation opens setup until the user chooses **Later**; the menu and Settings can reopen it. There are two screens: the code, then a checklist showing the connection, login codes if they are held back, and copying progress. The newest messages can be read while older ones are copied. Existing paired installations open quietly in the menu bar.

## When something goes wrong

The Mac shows at most one notice, with one button, in the main window and the menu. See `SYNC_STATUS.md`.

## Checked

Phone screens were walked through on an API 37 emulator on 2026-12-31 with a stand-in Mac: the main screens in light and dark, setup and the main screen at 200% text, two screens in landscape, and an update from the previous version both during and after setup. A device test opens the app and builds every layout. Mac screens were rendered in light and dark with a stand-in phone and temporary data. The Mac's steps are covered by `mac/test-coordinator.sh`.

Not checked yet: a full run on physical devices, TalkBack, VoiceOver, and how the phone screens look on Android versions before 17.
