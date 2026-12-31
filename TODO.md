# Production readiness

Source: full review of both apps, 2026-12-29. This replaces the open items of the 2026-10-03 backlog. Older docs and worklog entries use that backlog's item numbers; read it with `git show 8868b5e:TODO.md`. Its unfinished runtime checks are covered by item 28 and the acceptance checks below.

Work in order, one logical change per commit, with a `worklog.md` entry for each. Check off an item only when it is implemented and tested; note anything unverified.

## Decide first

- [x] 0. **Android 17 hides verification codes: prototype.** A companion-device association restores them. Website-style codes are already hidden from the current app. See `docs/ANDROID_17_CODES.md`.
- [x] 0a. Build the approval step into both apps. The phone side passed end to end on an emulator with a simulated Mac.
- [ ] 0b. Verify it with a real Mac and a physical Android 17 phone. Stay on target 36 until then.

## Phase 1 — Data loss and dead ends

- [x] 1. Ask before mirroring a large removal (20 or more messages and at least a fifth of saved history, accumulated across a pass). Choices: check again, keep as archive, remove.
- [x] 2. Let an unpair finish without the phone (Forget Anyway), be canceled (Keep Pairing), or start without a known address. An unreadable operation record can be discarded. The logic is tested; the screens have not been run.
- [x] 3. Detect a changed phone identity and offer Pair Again, keeping the old pairing until the new one succeeds. The logic is tested; the screens have not been run.
- [x] 4. Shorten oversized messages with a visible note, end over-budget pages early, and keep usable contact names instead of failing all of them.
- [x] 5. Back up unreadable history and start fresh. Backups are removed by Clear All Local Data.

## Phase 2 — Reliable sync

- [x] 6. Restore sync after an app update, process death, or reboot if the user had it on; notify when that fails.
- [x] 7. Retry failed startup, and keep serving when only discovery fails.
- [x] 8. Stop polling every 10 seconds while live updates work.
- [x] 9. Keep background checks out of the visible status.
- [x] 10. Send only the newest messages for ordinary changes instead of re-reading all history. The first import saves the newest 200, then the rest from oldest to newest.
- [x] 11. Fetch recent messages immediately when a change arrives mid-sync.
- [x] 12. Reconnect as soon as the paired phone reappears instead of waiting out the retry delay.

## Phase 3 — Everyday behaviour

- [x] 13. Group conversations by normalized number.
- [x] 14. Hide drafts and label failed or unsent messages; both currently show as received.
- [x] 15. Improve code detection; 8 of 12 typical messages were missed.
- [x] 16. Keep search results on screen while an import refreshes them.
- [x] 17. Keep unread alerts across reconnects, and alert for texts that arrived while disconnected.
- [x] 18. Mark read on open, menu bar unread count, optional Copy Code notification action, messages after a search result, and a per-Mac list on the phone.

## Phase 4 — Tests

- [x] 19. Repair the stale Mac authorization and Android device tests.
- [x] 20. Fix all Android lint errors.
- [ ] 21. Repair the local Command Line Tools: Swift 6.3.3 is paired with a 6.4 SDK, and `swift build` fails to start. Needs an administrator. Until then, run the Mac tests with `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk`.
- [x] 22. Add CI, and test 50,000-message histories on both sides.

## Redesign — one step at a time

- [x] R1. Pair by scanning the Mac's code with the phone. Both sides prove they know it.
- [x] R2. Phone: guided setup, one status sentence, one button when something is wrong.
- [x] R3. Mac: a two-screen setup, one status line, one notice at a time, and the latest code first in the menu.
- [x] R4. Rewrite messages as what happened and what to do.
- [ ] R5. Go through a clean install on a physical phone and Mac.

## Mac design — a native window

- [x] M1. Speed: native lists that reuse their rows, history that loads while scrolling, and search without a fixed wait.
- [x] M2. Main window: system sidebar, title, and colours in light, dark, and high contrast; notices at the foot of the list.
- [x] M3. Settings on one page.
- [x] M4. Menu bar panel, menus, and keyboard shortcuts.
- [x] M5. Setup and help screens in the same style.
- [ ] M6. Check every screen by hand: high contrast, keyboard only, VoiceOver, largest window, macOS 13. Light, dark, and the smallest window were checked in off-screen renderings.

## Android design — one screen

- [x] A1. Look: Material 3 with the Mac's neutral colours and Pine, in light and dark.
- [x] A2. Main screen: no separate settings, Pause and Resume in one place, real switches, each Mac's own state.
- [x] A3. Setup: shorter welcome, the camera explained first, a code that connects at its last character, extras in one step.
- [x] A4. Help: what to check when connecting is slow, and a searchable country list.
- [ ] A5. Check by hand on a physical phone, with TalkBack, and on Android 8. The emulator checks are listed in `docs/ONBOARDING.md`.

## Phase 5 — Release

- [ ] 23. Mac: Developer ID, hardened runtime, notarization, icon, installer, automatic updates.
- [ ] 24. Android: release signing, versioning, optimization, and a replacement for NanoHTTPD 2.3.1.
- [ ] 24a. Check Google's brand rules for the Android robot against our icon.
- [ ] 25. Google Play: privacy policy, Data safety, SMS and foreground-service declarations. Apply early.
- [ ] 26. Decide on distribution outside Play, considering Android developer verification.
- [ ] 27. Exportable diagnostics, dependency notices, and battery-setting help for restrictive manufacturers.
- [ ] 28. Several days on at least two physical phones: overnight sync, sleep, Wi-Fi changes, battery, accessibility, and a 50,000-message history.

## Public release acceptance checks

- [ ] Android SMS permission declaration approved and the intended distribution/install path validated (see `docs/ANDROID_DISTRIBUTION.md`).

- [ ] Unpaired and revoked devices cannot access messages, contacts, or live events.
- [ ] Pairing and subsequent traffic resist interception and device impersonation.
- [ ] Large histories sync correctly while messages arrive, change, and are deleted.
- [ ] Sync recovers after an overnight disconnection, sleep, and network changes.
- [ ] Clearing local data remains complete after in-flight work settles.
- [ ] Background operation and battery use are acceptable on supported physical Android devices.
- [ ] An unfamiliar user can install, pair, and read messages without assistance.
- [ ] Signed release artifacts install, update, and recover on supported OS versions.

## Platform references

- [Google Play SMS permissions](https://support.google.com/googleplay/android-developer/answer/10208820)
- [Google Play target API requirements](https://support.google.com/googleplay/android-developer/answer/11926878)
- [Android foreground service timeouts](https://developer.android.com/develop/background-work/services/fgs/timeout)
- [Apple distribution guidance](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)
