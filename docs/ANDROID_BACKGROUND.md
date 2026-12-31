# Android background lifecycle

## Strategy

Sync starts when the user connects a Mac or taps **Resume** while the Android app is visible. Android 14+ runs a `remoteMessaging` foreground service, matching transfer of texts between devices. Older versions use an untyped foreground service. The notification explains availability and offers **Pause**. This service type does not authorize SMS access or imply Google Play approval. [Android service types](https://developer.android.com/develop/background-work/services/fgs/service-types#remote-messaging)

The service promotes itself before TLS setup, provider queries, or discovery. Those operations and resource cleanup run on a serial worker shared across service instances. Live-message writes use a separate bounded queue; a stalled connection cannot occupy the lifecycle worker. Overflow disconnects clients so they can reconnect and request history; durable page recovery and reconciliation are described in [sync protocol 2](SYNC_PROTOCOL.md).

The app remembers that the user turned sync on (`sync_wanted`) until they pause it or remove all paired Macs. While it is set, sync resumes after process death (`START_STICKY`), a reboot, an app update, or when the app is opened. It never starts from permission approval alone. If SMS access is missing or Android refuses the restart, a separate notification says so, unless the user turned off **Tell me if texts stop**. Force stop still requires opening the app.

Startup failures such as a busy port are retried after 2 to 60 seconds. If only local discovery fails, the phone keeps serving Macs that know its address and retries discovery. There is no wake alarm, battery-optimization exemption request, or permanent high-performance Wi-Fi lock. Android and device manufacturers can still suspend networking. This behavior must be evaluated on real phones before release. [Foreground startup restrictions](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)

## Lifecycle behavior

| Event | Behavior |
| --- | --- |
| Connect or resume | Promote immediately, check SMS access, then monitor Wi-Fi. Repeated starts do not create another server. |
| Wi-Fi unavailable | Keep a visible waiting state; create no listener or discovery socket. No mobile-data fallback. |
| Wi-Fi becomes available | Bind TLS and discovery to that Wi-Fi IPv4 address, or a non-link-local IPv6 address when IPv4 is unavailable. Local-only Wi-Fi is supported without an internet-validation requirement. |
| Wi-Fi loss/address change | Invalidate old request admission and callbacks, close old resources, then bind the replacement address. |
| TLS, port, provider, or discovery initialization fails | Clean up partially created resources and stop the service with an actionable retry message. |
| SMS access removed | Guard requests with permission/AppOps checks; catch provider denial; stop on provider denial or the periodic permission check. Android may kill the process itself during revocation. |
| Contacts denied | Refuse the contacts request, so the Mac keeps the names it has; SMS access remains independent. Android can still stop the process when permissions change. |
| **Contact names** turned off | Return an empty contacts list without reading contacts, so the Mac removes the names it saved. |
| Pause/revoke all pairings | Stop foreground operation and invalidate further request admission. Unregister callbacks/observer, close server sockets and discovery, release multicast lock. Revocation also removes credentials without launching a new service. |
| Android timeout callback | Request service termination immediately and enqueue cleanup; never wait for network I/O on the main thread. No normal data-sync timeout is expected for remoteMessaging. |
| Late startup/connection/sync callback | Ignore callbacks belonging to an invalidated service session. |

Already admitted requests or bytes in flight cannot be retracted. IPv6-only binding is implemented but still requires device/network validation; link-local-only Android networks and hotspot-specific discovery remain unsupported/unverified. A hard process kill provides no cleanup callback; Android reclaims process resources, and the app does not silently restart.

## Validation still required

This implementation has been compiled, not exercised on physical devices. Keep TODO item 4 open until the following acceptance scenarios have been run on representative phones and documented:

- Start/Pause repeatedly, including during TLS/discovery initialization; verify the notification, port, threads, observer, and multicast lock are released.
- Occupy the server port or interrupt initialization; confirm useful failure state and successful explicit retry.
- Toggle Wi-Fi, change access points/addresses, and use a local-only Wi-Fi network; confirm old sockets close and discovery returns.
- Deny/revoke SMS, contacts, and notification permissions; verify service and UI behavior without a crash or unauthorized access.
- Kill the process, update the app, and reboot; confirm sync resumes. Pause it and repeat; confirm it stays paused. Check manufacturers that restrict background starts.
- Swipe away the activity, lock the screen, leave the Mac offline overnight, then reconnect; record delivery gaps, recovery, and battery impact.
- Stall a Mac's socket reads, then pause or switch networks; confirm cleanup remains responsive.
- Exercise API 26, 29–33, and 34+ foreground-service branches, including timeout callback handling and Android 16 UI insets.

Build-only review does not establish overnight reliability, OEM compatibility, or acceptable battery consumption. No test suite or device exercise was run as part of this change.
