# SMSync — Android-to-Mac SMS Sync

Read your Android phone’s SMS and copy verification codes on your Mac over local Wi-Fi.

## Messaging scope

SMSync is a read-only SMS companion. It copies SMS history available on your phone
and reconciles later changes while connected. It does not send or reply to messages,
sync MMS messages (including their text and attachments), or sync RCS chats.
Continue using your phone’s messaging app to send messages.

Verification-code copying works on recognized codes in saved SMS; it is not a
separate source of codes from other apps. Mark Read on Mac affects only this Mac.
Clearing saved history on the Mac does not delete messages from your phone.
See [Messaging scope](docs/MESSAGING_SCOPE.md) for supported behavior and exclusions.

## How It Works

```
┌──────────────────┐       WiFi (mDNS + HTTPS/WSS)        ┌──────────────────┐
│   Android App    │ ◄─────────────────────────────────► │    Mac App       │
│   (Kotlin)       │       JSON over HTTPS/WebSocket      │   (Swift/SwiftUI)│
│                  │                                     │                  │
│ • READ_SMS       │  1. mDNS advertise (_smsync._tcp.)  │ • Bonjour discover│
│ • HTTP server    │  2. Mac verifies phone + pairs          │ • CoreData store │
│ • ContentObserver│  3. Batch sync all SMS              │ • Contact lookup  │
│ • mDNS broadcast │  4. Signal SMS changes via WebSocket      │ • Menu bar + Win  │
└──────────────────┘                                     └──────────────────┘
```

## Requirements

- **Android**: API 26+ (Android 8.0+); builds target API 36. Public distribution is pending permission approval and release work.
- **Mac**: macOS 13+, Xcode 15+

## Project Structure

```
mac-android-sms-sync/
├── android/              # Android project (Kotlin)
│   ├── app/src/main/java/com/smsync/
│   │   ├── MainActivity.kt
│   │   ├── SmsReader.kt
│   │   ├── LocalServer.kt
│   │   ├── MdnsAdvertiser.kt
│   │   ├── AuthManager.kt
│   │   └── models/SmsMessage.kt
│   └── build.gradle.kts
├── mac/                  # Xcode project (Swift)
│   ├── SMSync/
│   │   ├── SMSyncApp.swift
│   │   ├── Services/
│   │   ├── Models/
│   │   └── Views/
│   └── Package.swift
├── PLAN.md               # Implementation plan
├── STATUS.md             # Progress tracker
└── README.md
```

## Setup

### Android App

1. Open the `android/` folder in Android Studio with JDK 17 or 21 and Android SDK platform 36 installed
2. Let Gradle sync
3. Connect your Android device via USB
4. Enable Developer Options → USB Debugging
5. Run the app
6. Tap **Allow access to texts** and approve. SMSync does not replace your messaging app.
7. Scan the code shown by the Mac app, with both on the same Wi-Fi.

See [Android distribution and permissions](docs/ANDROID_DISTRIBUTION.md) for the Play declaration draft, permission inventory, and pending submission gates. Use **Pause sync** in the app or notification to stop. Sync resumes by itself after the phone restarts, SMSync updates, or Android ends the process. After a force stop, open SMSync to resume. See [background lifecycle](docs/ANDROID_BACKGROUND.md) for recovery behavior and pending device validation.

### Mac App

1. Open `mac/Package.swift` in Xcode
2. Select your Mac as the build destination
3. Press Cmd+R to build and run
4. The app will appear in the menu bar
5. The window shows a code. Scan it with SMSync on your phone, or type it there.

### Packaged Mac builds

Run `bash mac/build-app.sh` for a local debug app, or `bash mac/build-app.sh release`
for an optimized Apple Silicon + Intel app. Both use ad-hoc signing and are for local
use. Debug builds temporarily save pairing credentials in
`~/Library/Application Support/SMSync/DevelopmentPairing/credentials.json`, so
pairing survives app quits without Keychain prompts. This development-only file is
unencrypted, with owner-only access (directory `0700`, file `0600`). Removing the phone deletes
it. Saved messages are separate. Release builds still use Keychain. To opt a debug
build back into Keychain, quit SMSync and launch
`SMSYNC_USE_KEYCHAIN=1 mac/build/SMSync.app/Contents/MacOS/SMSync`.
Existing Keychain credentials are untouched by file-based pairing. Public signing,
notarization, installation, and updates remain pending; see
[release packaging](docs/RELEASE_PACKAGING.md).

## Usage

- **Menu bar icon**: The latest login code (click to copy), recent texts, and the phone’s status
- **Main window**: Choose Open SMSync. While a window is open, SMSync also has a Dock icon and menus
- **Search**: Press Command-F to search people and saved messages together. The down arrow moves into the results
- **Messages**: Right-click to copy a message, code, or link. Older messages load as you scroll up
- **Shortcuts**: Shift-Command-C copies the latest code, Command-R checks for new texts, Command-I shows details, Command-[ and Command-] change conversation, Command-plus and Command-minus change text size
- **Settings**: One page for the phone, login, notifications, and deleting saved messages
- **Updates**: While Android sync is enabled and both devices are connected, live change signals and periodic reconciliation keep the Mac’s SMS copy up to date. Delivery is not guaranteed to be immediate.

## Privacy

- SMS sync uses a direct encrypted local connection; no cloud relay is used
- Saved SMS and contact names are stored locally on the Mac
- Opening message links uses your browser; copying text puts it on the system clipboard
- No analytics, no tracking

## Connection security

Messages, contacts, device information, and live events require a paired credential over TLS 1.2 or newer. The Android identity key stays in Android Keystore; the Mac stores its credential and the verified certificate fingerprint together in Keychain. No HTTP/WS fallback is provided.

The Mac shows a one-time code. Your phone reads it with its camera, so it never crosses the network. Each device then proves that it knows the code before the Mac trusts the phone's certificate or the phone gives the Mac access. See [pairing](docs/PAIRING_UX.md).

Update both apps together. Versions that showed the code on the phone cannot pair with newer ones. A reset or reinstalled phone needs to be connected again.

To remove access, choose **Remove Phone…** in the Mac's settings while the phone is online, or remove the Mac in the phone's settings. This closes live connections and rejects further access. It cannot take back data already received. Messages stay on the Mac until you delete them.

See [SECURITY.md](SECURITY.md) for the trust model and validation details. Public-release work remains tracked in [TODO.md](TODO.md).

## Resumable sync

Update both apps for sync protocol 2. History imports in pages, with each page and its phone-specific checkpoint saved together. Reconnection resumes saved progress; repeated reconciliation picks up edits, deletions, and missed live events. Existing unscoped history remains separately labeled **Archived**. The Mac shows compact conversation summaries and pages threads in windows of 50 messages. Updated phones supply a recent-message preview and lightweight unchanged-history checks. See [sync protocol and migration](docs/SYNC_PROTOCOL.md) and [large-history performance](docs/LARGE_HISTORY.md) for consistency, performance, and validation limits.

## Local history recovery

If storage cannot open, read, save, or clear, sync pauses and the app shows **Local history needs attention**. Fix disk-space or folder-access problems, then use **Retry**. History is not automatically reset. See [persistence and migration](docs/PERSISTENCE.md) for archive handling and remaining validation.

## Authorization regression checks

With the Android SDK and a compatible JDK configured:

```sh
cd android
./gradlew :app:testDebugUnitTest :app:assembleDebug
```

With Apple's Command Line Tools installed (the focused Mac checks do not require XCTest):

```sh
cd mac
bash test-auth.sh
bash test-security.sh
bash test-codes.sh
bash test-coordinator.sh
bash test-coordinator.sh 50000
bash test-database.sh
swift build
```

GitHub runs all of these, plus the device tests on Android 8 and 16, for every push ([workflow](.github/workflows/checks.yml)).

The security suite uses temporary loopback HTTPS/WSS fixtures and creates/removes only its own uniquely named Keychain item. To exercise Android Keystore, TLS 1.2, live WebSocket revocation, and plaintext rejection on a connected test emulator:

```sh
cd android
./gradlew :app:connectedDebugAndroidTest
```

## License

Private — personal use only.
