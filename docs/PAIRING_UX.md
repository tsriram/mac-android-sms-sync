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

## Android code lifetime and regeneration

The displayed code and its original expiry are read together under the same auth
lock used for pairing and regeneration. Showing an existing code does not restart
its timer. A foreground-only one-second UI tick displays remaining time, and one
coalesced check on the security worker revalidates the displayed PIN. Auth locks
and preference reads stay off the UI thread. Expiry immediately removes the code
from the screen; server-side expiry remains authoritative. Consumed, replaced,
revoked, or attempt-exhausted codes are removed on the next completed check, with
an inactive-code explanation rather than a claim of completed pairing or sync.

Generate New Code confirms replacement of a still-valid code, invalidates the old
stored code, and starts a new two-minute lifetime. It preserves paired credential
hashes. A new generated PIN differs from the preceding stored PIN. Expired or
inactive codes offer regeneration directly; no code is regenerated automatically.

The auth store enforces both its wall-clock expiry and a monotonic deadline,
bound to a random process identifier. Moving the wall clock backward cannot
restart the monotonic countdown; moving it forward can expire a code sooner.
Codes from a previous process or older versions without this metadata are
inactive. After restarting sync, Show Pairing Code creates a fresh code. Existing
Mac credentials remain usable. This is a local auth-store change, not a change to
the SMSYNC1 wire code.

Pausing/leaving the Activity clears visible code state and invalidates late worker
results. The Activity owns and stops the display tick; security checks never
queue repeatedly behind a slow worker. Losing service readiness hides the code.
Reopening requires an explicit Show Pairing Code action and reuses only a still
active code with its original deadline.

## Remaining item 15 work

Add easier transfer of the full identity-bearing code, such as phone QR display
and Mac scan/import. Mac clipboard paste alone does not provide cross-device
clipboard transport. Do not advertise automatic clipboard sharing. Mac entry
time is not the phone code's creation time.

## Acceptance pending

No tests were added or run. Check menu/manual/onboarding entry, close/reopen,
Escape/Cancel during a delayed request, response-after-cancel and Keychain
failure, malformed and oversized input, empty/invalid clipboard, whitespace in
valid codes, wrong-phone selection, expired/consumed codes, and success followed
by a failed import. Verify focus, keyboard navigation, VoiceOver, narrow/large-text
layout, and that the sheet is visible when opened from the menu. Build success
alone does not establish these runtime behaviors.

Android acceptance also needs countdown accuracy, wall-clock changes, sleep,
expiry while visible, successful consumption, attempt exhaustion, regeneration
racing with pairing, repeat display, Activity rotation/backgrounding, process
restart, paused/lost service, and delayed preference/worker completion. Verify
existing pairings survive regeneration and restart. None of these runtime checks
were executed for this change.
