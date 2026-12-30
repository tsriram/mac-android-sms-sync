# Verification codes on Android 17

Android 17 hides texts containing codes from ordinary apps for three hours. An app with a companion-device association is exempt. Prototype result, 2026-12-29: **the exemption works for an ordinary app without a special device profile or Bluetooth permission.**

## Measured behaviour

A throwaway probe app with `READ_SMS` queried `content://sms` on an API 37 emulator (build CP21.260330.005).

| App target | Associated with a device | Ordinary code texts | Website codes ending in `@domain #code` |
| --- | --- | --- | --- |
| 36 (the app today) | No | Visible | **Hidden** |
| 36 | Yes | Visible | Visible |
| 37 | No | **Hidden** | Not tested with a correctly formatted message |
| 37 | Yes | Visible | Not tested with a correctly formatted message |

At target 37, existing hidden messages appeared as soon as the association was approved, and a code that arrived later was visible at once. Access continued with the device out of range, after reinstalling the app over itself, and after a reboot. Removing the association hid the codes again.

The target 37 association used `CompanionDeviceManager.associate` and Android's real approval dialog with a simulated Bluetooth LE device. The target 36 association was created by a shell command.

## Rule

`SmsManager.isAppTrustedForSmsOtp` in the Android 16 (36.1) source trusts any package with a companion association. The Android 17 provider calls the same method, and the results above match. Google's announcement names connected device companion apps as exempt but does not define them, so a later release could narrow the rule.

Self-managed associations need no Bluetooth, but their permission is limited to system apps on this build. The phone must therefore discover the Mac over Bluetooth once.

## How SMSync uses it

1. The phone includes `codesDelayed` in `/api/info` when it runs Android 17 or later, has no association, and supports Bluetooth LE. The flag is also part of `historyRevision`, so the Mac reconciles as soon as it changes.
2. The Mac advertises an SMSync service UUID over Bluetooth by itself, only while its setup is open or the phone reports `approvingCodes` (the user is on the phone's login-code screen). The first time, macOS may ask about Bluetooth. It stops once the phone reports codes are visible.
3. During setup, or later from **Login codes**, the phone opens Android's dialog filtered to that UUID. The phone app needs no Bluetooth permission.
4. The association grants the Mac nothing. Any nearby device could advertise the UUID, but message access still depends only on certificate pinning and the paired credential.
5. Removing the last paired Mac, from either app, removes the association.

While `codesDelayed` is true, the Mac keeps saved messages from the last four hours even if the phone omits them, because they may only be hidden. A later pass removes any that were really deleted.

Phones without Bluetooth LE or companion support show an explanation instead of the button.

## Still unverified

- A real Mac advertising to a physical phone, and behaviour on non-Pixel phones.
- The Mac's Bluetooth permission prompt, advertising, and new notice in the running app.
- Phones without Bluetooth, or with it turned off.
- Google Play approval. Its SMS policy lists companion and cross-device sync exceptions, granted case by case.
