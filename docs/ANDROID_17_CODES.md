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

## Proposed design

1. While pairing, the Mac advertises an SMSync Bluetooth LE service UUID. It stops when pairing ends. This needs Bluetooth permission on the Mac.
2. After PIN pairing succeeds, the phone offers "Allow verification codes" and opens Android's dialog, filtered to that UUID. No phone Bluetooth permission is needed.
3. The association grants nothing else. Certificate pinning and the paired credential remain the only trust between the devices.
4. Skipping is allowed. The phone then shows that some codes are delayed and offers the step again. Offer it to already paired phones too.
5. Remove the association when the last Mac is unpaired.

Without an association, codes can disappear from and later return to the provider. Sync must not report such a change as a deletion on the phone.

## Still unverified

- A real Mac advertising to a physical phone, and behaviour on non-Pixel phones.
- Phones without Bluetooth, or with it turned off.
- Google Play approval. Its SMS policy lists companion and cross-device sync exceptions, granted case by case.
