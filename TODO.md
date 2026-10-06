# Production readiness

Source: implementation review, 2026-10-03. Work through these items in order, one logical change per commit. Include a `worklog.md` entry in every fix commit describing the change, validation, and remaining limitations. Check off an item only when its acceptance criteria are met; record partial completion explicitly.

## P0 — Before distributing to other people

- [x] 1. Enforce pairing and authorization. Remove remotely readable PINs; persist paired credentials; authenticate SMS, contacts, device information, and WebSocket access; have the Mac send its credential. Reject missing/invalid credentials. Implemented with 11 Android and 5 Mac regression checks; physical-device validation remains in the release checklist.
- [x] 2. Secure transport and device identity. Implemented platform TLS with out-of-band certificate pinning, persistent Android Keystore identity, Mac Keychain pairing records, legacy credential/PIN rejection, attempt limits, and revocation from both apps. Verified by 14 Android unit tests, a real Keystore/TLS/live-revocation emulator test, 5 Mac request checks, and 8 Mac security scenarios. See `SECURITY.md`; physical-device and signed-release validation remain release gates.
- [x] 3. Prepare Android distribution and permissions. Target API 36 with a compatible toolchain; remove the incomplete default-SMS-app path and unused SMS/MMS receivers; disclose SMS use before requesting access. The cross-device SMS declaration draft and explicit unsubmitted release gates are in `docs/ANDROID_DISTRIBUTION.md`. Store approval remains an external release dependency; background reliability remains item 4.
- [ ] 4. Redesign Android background operation. Implementation complete: user-started remoteMessaging foreground service, Start/Pause controls, explicit restart after process death, permission guards, Wi-Fi rebinding, serialized startup/rollback/cleanup, stale-callback rejection, and defensive timeout shutdown. Physical-device/battery/overnight validation remains required before checking this item off; see `docs/ANDROID_BACKGROUND.md`.
- [x] 5. Implement resumable, loss-resistant reconciliation. Protocol 2 uses bounded ID pages, transactional phone-scoped checkpoints/upserts/range deletions, full-precision millisecond conversion, and periodic reconciliation for edits, deletions, and missed live events. Legacy rows remain archived. Builds pass; runtime migration/recovery validation remains a release gate. See `docs/SYNC_PROTOCOL.md` for consistency and performance limits.
- [ ] 6. Harden persistence. Implementation complete: schema 3 enforces message/checkpoint uniqueness; staged migration preserves conflicting copies as archives; storage errors pause sync with Retry; cache clearing is transactional. Runtime migration/failure-injection validation remains required before checking this item off. See `docs/PERSISTENCE.md`.
- [ ] 7. Own and cancel sync work. Implementation complete: owned pairing/sync/socket/reconnect tasks, canceled HTTP sessions, discovery generations, connection-scoped contacts and database completions, and explicit resume after disconnect/clear. Clear and revocation transactions finish independently once requested. Runtime race checks remain required before checking this item off; see `docs/ASYNC_OWNERSHIP.md`.

## P1 — Dependable everyday use

- [ ] 8. Truthful connection and sync states. Implementation complete: shared Mac status presentation separates pairing, connecting, syncing, live-update recovery, automatic retry, pause, and maintenance; green requires a completed reconciliation and confirmed live transport. Saved counts and last completed sync restore from phone-scoped database records. Android reports requests without claiming Mac persistence. Runtime transition/relaunch checks remain required; see `docs/SYNC_STATUS.md`.
- [ ] 9. Discovery and reconnection. Implementation complete: explicit first-phone selection, pinned-identity discovery hints, service removal/address refresh, validated host/port and IPv6 handling, Android IPv6 fallback, sleep/network recovery, capped jittered retries, ping deadlines, and troubleshooting. Physical/network acceptance remains required; see `docs/DISCOVERY_AND_RECOVERY.md`. Android link-local-only networks remain unsupported.
- [ ] 10. Threading and resource ownership. Implementation complete: lifecycle-owned Android count/security workers, cancellable count queries, global request admission limits, atomic live-client admission, frame-write deadlines and transport cleanup, and Mac pairing/contact actor isolation with serial coalesced cache I/O. Runtime concurrency/resource checks remain required; see `docs/RESOURCE_OWNERSHIP.md`. Large-history UI work remains item 11.
- [ ] 11. Large-history performance. Implemented incremental local upserts/summary refresh, schema 4 indexes, background summary reads, bounded 200-message thread pages with lazy rendering, recent-message previews, and lightweight unchanged-history polling. Changed histories still use full bounded reconciliation; profiling, index/migration validation, and large-history acceptance remain required. See `docs/LARGE_HISTORY.md`.
- [ ] 12. Network protocol hardening. Implemented bounded HTTP headers/bodies/responses, strict query/method validation, fixed pairing forms, bounded SMS/contact results, control-frame validation before allocation, transfer/frame deadlines, streaming Mac reads, and explicit permission/size/protocol errors. Runtime adversarial and interoperability checks remain required; see `docs/PROTOCOL_LIMITS.md`.
- [ ] 13. Contacts and deletion. Implementation complete: phone-scoped contact caches and lookups, periodic/manual refresh, authoritative empty results, bounded regional aliases using an explicit Android country setting, per-phone deletion, unpair keep/delete choices, all-data clearing including abandoned migration copies, and journaled recovery that blocks sync during unfinished operations. Physical numbering/UX and interruption/failure acceptance remain required; see `docs/CONTACTS_AND_DELETION.md`. Per-phone deletion retains mixed-phone recovery copies and legacy archives; confirmations disclose this scope.

## P1 — Finished user experience

- [ ] 14. Guided onboarding. Implementation complete: Android scope/privacy disclosure, staged required/optional permissions, denial/settings recovery, and readiness guidance; Mac visible first-run setup, explicit discovery, phone selection with existing verified pairing, initial import/empty states, and persistent offline-history access. Physical UX, lifecycle, permission/interruption, and accessibility acceptance remain required; see `docs/ONBOARDING.md`.
- [ ] 15. Unified pairing UX. Mac form/state unified: one sheet across entry points, bounded coordinator-owned input, explicit paste, selected phone/endpoint, validation/progress, cancellation on dismissal/window close, and a separate pairing-success confirmation. Android now shows the authoritative remaining lifetime, removes expired/inactive codes, and offers confirmed regeneration; codes also have a monotonic lifetime bound and are invalidated on process restart. Android now displays the same code as a QR image, and Mac offers explicit local camera scanning into the existing form, with bounded validation, camera cancellation, and manual fallback. Implementation complete; runtime user/camera/cancellation/expiry acceptance remains pending. See `docs/PAIRING_UX.md`.
- [ ] 16. Correct conversation behavior. First implementation slice complete: latest-page updates follow only near the bottom; reading away from the bottom or on historical pages retains the displayed snapshot and offers Show Updates/Latest. Background loading no longer resizes the message viewport; deferred refreshes remain bounded to one page. Added persistent Mac-only read acknowledgements and an explicit Mark Read on Mac action; sync preserves acknowledgements and deletion removes them with their messages. Group IDs are explicitly thread-scoped; calendar-based day separators refresh with time and timezone/locale changes. Implementation complete; runtime read-state/migration/scroll/pagination/calendar acceptance remains pending. See `docs/CONVERSATION_BEHAVIOR.md`.
- [ ] 17. Message interactions and OTPs. OTP extraction and copy feedback implemented: named numeric capture, bounded token matching, conflicting-match suppression, cached regexes, truthful clipboard result, and cancellable feedback reset. Added selectable literal message text, full-message/OTP/link copy actions, bounded HTTP(S) link detection, browser-opening recovery, and native keyboard-accessible action menus. Runtime OTP/clipboard/link/keyboard acceptance remains pending. Still required: full-history search with navigation to results. See `docs/MESSAGE_INTERACTIONS.md`.
- [ ] 18. Mac lifecycle and settings. Reliable window reopening, connected Settings scene, launch-at-login, paired-device management, pause/resume, notification/privacy controls, and useful menu-bar access.
- [ ] 19. Accessibility and visual consistency. Dark mode, typography/spacing, keyboard focus, screen-reader labels, contrast, large text, localized strings/dates, and distinct empty/error states. Validate VoiceOver/TalkBack on running apps.
- [ ] 20. Clear messaging scope. Consistently describe read-only SMS and OTP support; do not imply sending, MMS attachments, or RCS. Track any scope expansion separately.

## P2 — Release infrastructure

- [ ] 21. Release packaging and updates. Optimized builds, supported Mac architectures/OS versions, app assets, Developer ID signing, hardened runtime, notarization, installer/update path, Android signing, and reproducible builds. Signing identities and store accounts are external dependencies.
- [ ] 22. Validation and support. Automated regression coverage/CI, private diagnostics, upgrade and recovery checks, privacy/data disclosures, support materials, dependency notices, and current documentation.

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
