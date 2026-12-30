# Android distribution and permission review

Prepared 2026-10-04. This is a submission draft, not a Play approval or a release authorization. Public distribution remains blocked by the release checklist in `TODO.md`.

## Distribution strategy

Prepare Google Play distribution as a read-only phone-to-Mac SMS companion. Request the cross-device synchronization exception for `READ_SMS`. Google lists phone-to-laptop synchronization as an eligible use, subject to review; approval is not guaranteed. Do not request the default SMS role. If approval is declined, reconsider the distribution or product scope before publishing. [Google Play SMS policy](https://support.google.com/googleplay/android-developer/answer/10208820)

Debug APK installation is for development. Sideloading does not guarantee SMS access: `READ_SMS` is a hard-restricted permission that requires installer allowlisting as well as the runtime grant. Validate the intended installer and phone; do not instruct users to replace their messaging app or bypass platform restrictions. [Android permission reference](https://developer.android.com/reference/android/Manifest.permission#READ_SMS)

## Build target

The app compiles and targets API 36, retaining Android 8.0/API 26 as its minimum. API 36 is required for new phone apps and updates from August 31, 2026. Recheck this requirement before submission. [Play target API requirements](https://support.google.com/googleplay/android-developer/answer/11926878)

Use JDK 17 or 21, Android SDK platform 36, AGP 8.10.1, Gradle 8.11.1, and Kotlin 2.2.21. The wrapper and plugin versions are pinned. [AGP compatibility](https://developer.android.com/build/releases/agp-8-10-0-release-notes), [Kotlin compatibility](https://kotlinlang.org/docs/gradle-configure-project.html)

The main scroll view applies system-window insets. Background operation uses a user-started `remoteMessaging` foreground service on Android 14+, matching phone-to-Mac text transfer. Earlier Android versions use an untyped foreground service. Android's generic data-sync time budget is no longer the service strategy. See [background lifecycle](ANDROID_BACKGROUND.md) for startup, pause, recovery, and pending physical-device validation. [Android foreground service types](https://developer.android.com/develop/background-work/services/fgs/service-types#remote-messaging)

## Permission inventory

| Permission | Implementation purpose |
| --- | --- |
| `RECEIVE_BOOT_COMPLETED` | Resume sync after a restart, only if the user left it on. |
| `READ_SMS` | Read SMS history and changes from the system provider for paired Macs. The only SMS permission requested. |
| `READ_CONTACTS` | Resolve contact names for messages; an explicit optional runtime request with denial/settings recovery. See `ONBOARDING.md` for implementation and pending acceptance. |
| `POST_NOTIFICATIONS` | Show the foreground sync notification on Android 13+; optional and requested only from its own setup action. Denial does not block sync. |
| `CAMERA` | Scan the code shown by the Mac, on the scanning screen only. Optional: the code can be typed. Images are neither saved nor sent. |
| `INTERNET`, `ACCESS_NETWORK_STATE` | Local encrypted server connections and network monitoring. |
| `ACCESS_WIFI_STATE`, `CHANGE_WIFI_MULTICAST_STATE` | Wi-Fi address lookup and multicast discovery. |
| `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_REMOTE_MESSAGING` | User-started remote messaging with a visible notification and Pause action; declare this use in the release submission. |

There are no SMS/MMS delivery receivers and no `RECEIVE_SMS`, `SEND_SMS`, call-log, or SMS-write permission. New SMS are detected through a content observer on the SMS provider. The app does not send SMS, read MMS messages or their attachments, or read RCS.

## Draft SMS permission declaration

- **Use case:** Cross-device synchronization or transfer of SMS or calls (SMS only).
- **Requested restricted permission:** `android.permission.READ_SMS`.
- **Core functionality:** SMSync lets a user read their Android phone's SMS history and new messages on their paired Mac over the local network. The Android companion reads message contents, sender/recipient addresses, timestamps, and message metadata. It serves them only to authenticated paired clients over TLS. The Mac retains a local copy.
- **Why access is necessary:** Importing existing conversations and observing subsequent SMS changes requires reading the SMS provider. A verification-code retrieval flow alone does not provide conversation history. SMSync does not need to send messages or replace the default messaging app.
- **User control:** Before requesting SMS permission, the Android screen explains message access, verification codes, background transfer, paired Macs, and retained copies. Users approve Android's runtime permission and explicitly scan or type a one-time code shown by their Mac. Android can revoke every paired Mac; a connected Mac can revoke itself. Revocation does not delete existing Mac history.
- **Data handling:** Direct HTTPS/WSS communication with certificate pinning; Android identity in Keystore, Mac credential in Keychain. No application-operated relay, advertising, or analytics service is implemented. Message and contact data are stored on the Mac. Final privacy and Data safety answers must account for the shipped implementation and dependencies; do not infer “no data collection” solely from local networking.

## Reviewer demonstration to record before submission

Use synthetic messages and contacts. Provide the exact Android release version, a usable signed Mac companion, installation instructions, and a recording without personal messages or usable pairing credentials.

1. Install on a supported phone without changing its default messaging app.
2. Show the SMS disclosure and Android grant flow. Explain optional contacts, and show Pause in Settings.
3. Put both devices on the same network. Scan the Mac's code with the phone and show both moving on.
4. Show historical SMS and a newly received SMS appearing on the Mac. Show that the existing messaging app still receives messages.
5. Revoke pairing on the phone and demonstrate that the Mac loses access. Explain that downloaded history remains.
6. Demonstrate permission denial/revocation and recovery once the corresponding TODO work is complete. Record actual release behavior; do not promise unfinished flows.

## Submission gates

- [ ] Complete the production-readiness and device acceptance checks in `TODO.md`.
- [ ] Choose and confirm the final application ID, signing identity, and Play account.
- [ ] Publish a privacy policy, link it in the app and store listing, and supply a support contact.
- [ ] Complete Data safety and foreground-service declarations against the final artifact.
- [ ] Supply the reviewer video and installable Mac companion with clear instructions.
- [ ] Submit the SMS permission declaration and retain Google's decision.
- [ ] Receive permission approval and validate an installation through the intended Play track.

No Play submission has been made by this change. These gates require the publisher's account, release artifacts, and external review.
