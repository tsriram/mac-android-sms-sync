# First-time setup

## Phone

One screen, one question at a time:

1. **Read your texts on your Mac**: explains access, then asks Android for it. If Android stops asking, the button opens Settings and says what to turn on.
2. **Scan the code on your Mac**, or type it. Sync starts here; there is no separate Start step.
3. **Connecting**: help appears after 15 seconds.
4. **Get login codes right away**: only on Android versions that hold codes back. Can be skipped.
5. **Show names instead of numbers**: optional contacts.
6. **Home**: one sentence with the current state and, if something is wrong, one button.

Notification access is optional. Setup resumes at the first unfinished step.

## Mac

An unpaired installation opens setup until the user chooses **Later**; the menu and Settings can reopen it. There are two screens: the code, then a checklist showing the connection, login codes if they are held back, and copying progress. The newest messages can be read while older ones are copied. Existing paired installations open quietly in the menu bar.

## When something goes wrong

The Mac shows at most one notice, with one button, in the main window and the menu. See `SYNC_STATUS.md`.

## Checked

Every phone screen was walked through on an API 37 emulator in dark mode. Mac screens were rendered in light mode, and setup and the menu in dark mode, with a stand-in phone and temporary data. The steps between them are covered by `mac/test-coordinator.sh`.

Not checked yet: a full run on physical devices, light mode on a phone, large text, TalkBack, VoiceOver, and Android versions before 17.
