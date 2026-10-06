# Messaging scope

SMSync is a read-only Android-to-Mac SMS companion. This is the current product
scope; old prototype plans do not promise additional messaging features.

## Supported

- Read SMS records exposed by Android’s SMS provider on the paired phone, including
  available received and sent history. Import and reconcile them into a local Mac copy.
- Browse and search saved SMS while offline. Copy message text and recognized
  verification codes, or open supported web links with the browser.
- Match phone numbers to optionally shared contacts. Mark conversations read locally
  on the Mac; this does not change the phone’s read state.
- Clear the Mac’s saved copy without deleting messages on the phone. Sync can import
  the phone’s remaining SMS again. Later reconciliation reflects phone-side changes.

## Unsupported

- Composing, sending, replying, forwarding, or scheduling messages from SMSync.
- MMS messages, including MMS text, photos, other attachments, and MMS group chats.
- RCS chats, reactions, typing indicators, or delivery/read receipts.
- Messages or verification codes from other apps; SMSync does not mirror all Android
  notifications. OTP recognition is best effort, and full-message copying remains available.
- Writing message edits, read state, or deletions back to the phone.

A message sent by another app as an ordinary SMS can appear if it is available in
the SMS provider. That does not imply support for that app’s RCS or MMS history.
Sync requires permission and a reachable paired phone. Background/platform limits
and reconnection can delay updates; there is no instant-delivery guarantee.

## Copy review and evidence

The Android reader queries `Telephony.Sms.CONTENT_URI`. The manifest has no send-SMS
permission or default-messaging role handler. The Mac reader has no composer or send
action. Setup, About, empty states, conversation details, the Android persistent scope
note, and README describe this same boundary. Generic “messages” labels refer to
SMS within that established context.

Source review and both app builds cover this copy change. Rendered text wrapping and
user comprehension remain part of release UX acceptance, not evidence of new protocol
support.

## Future scope

Sending, MMS, RCS, and notification mirroring are outside this release. Any proposal
must be tracked separately with permission/distribution, protocol, security, storage,
and UX requirements before it is represented as a supported feature.
