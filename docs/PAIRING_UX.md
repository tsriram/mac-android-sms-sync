# Pairing experience

## Mac implementation

Menu selection, manual connection, and onboarding use one pairing sheet in the
main window. The menu opens that window or offers Enter Pairing Code; it no longer
hosts a second form with independent input. The sheet shows the selected phone's
name and endpoint while explaining that the full phone-displayed code verifies
identity. It retains the existing certificate pinning, Keychain storage, request
ownership, and abandoned-token cleanup.

The coordinator owns the input in memory, bounded to 512 UTF-8 input bytes. Paste Pairing
Code reads the clipboard only after a click, accepts a complete bounded code, and
leaves the existing draft unchanged if the clipboard is invalid. There is no
clipboard polling, persistence, or logging. Standard secure-field keyboard paste
is also available. Validation distinguishes syntactically complete input from
verified pairing; Pair remains disabled until input is complete.

Submitting clears the draft and shows verification/storage progress. Failure
keeps the sheet open with the existing error details and code-expiry guidance.
Cancel, interactive dismissal, and closing the main window cancel the owned
request through the coordinator. Connection replacement, network loss, and sleep
also clear the draft. Interactive sheet dismissal during a request is disabled;
the explicit Cancel button remains available. As with the existing protocol,
cancellation cannot undo an unknown server-issued token when its response was
lost; the phone's Remove All Paired Macs control remains the recovery route.

A success confirmation is shown only after the pinned pairing response is
accepted and the credential is saved to Keychain. It is distinct from sync
completion, is dismissible, and appears in the menu, onboarding, or reader.
Unpairing/replacement clears it. No success notice or code is persisted.

## Remaining item 15 work

The phone still needs accurate remaining-time/consumed-code feedback and an
explicit regeneration action. Add easier transfer of the full identity-bearing
code, such as phone QR display and Mac scan/import. Mac clipboard paste alone
does not provide cross-device clipboard transport. Do not advertise automatic
clipboard sharing. Validate code expiry using phone authority; local Mac entry
time is not the code's creation time.

## Acceptance pending

No tests were added or run. Check menu/manual/onboarding entry, close/reopen,
Escape/Cancel during a delayed request, response-after-cancel and Keychain
failure, malformed and oversized input, empty/invalid clipboard, whitespace in
valid codes, wrong-phone selection, expired/consumed codes, and success followed
by a failed import. Verify focus, keyboard navigation, VoiceOver, narrow/large-text
layout, and that the sheet is visible when opened from the menu. Build success
alone does not establish these runtime behaviors.
