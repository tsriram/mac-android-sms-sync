# Message interactions and OTPs

## OTP extraction

The detector extracts a named numeric capture rather than depending on the
position of keyword capture groups. Both keyword-before-code and code-before-keyword
patterns use that same capture. Patterns are compiled once for reuse by bubbles.

Detection requires a recognized English OTP keyword near an isolated 4–8 digit
ASCII number. Leading zeros are preserved. Numbers embedded in longer numeric or
alphanumeric tokens are rejected; the intervening gap is limited to 20 characters,
contains no numbers, and cannot cross a line break. Recognized keywords include
OTP, one-time password/code/PIN/pass, verification code, security code, passcode,
login code, registration code, and activation code. There is no bare-number fallback.

If the patterns find distinct candidate codes, no Copy OTP shortcut is offered.
Repeated matches of the same code are allowed. Bodies over 16,384 UTF-16 units are
not scanned, bounding work for older imported archives as well as current messages.
This remains a heuristic: it does not verify sender identity, code validity, or
expiry, and it does not support every language or alphanumeric code format.

## Copy feedback

Copy OTP writes only after a click. Copied appears only if the pasteboard write
succeeds; otherwise Try Again and failure help/accessibility text are shown. A
view-owned task resets successful feedback after 1.2 seconds and is canceled when
the view disappears or another copy occurs. Changing the detected code resets
feedback. Clipboard contents are not read, logged, polled, or automatically cleared.

## Remaining item 17 implementation

Selectable message text, copying whole messages, links, keyboard actions, and
full-history search with result navigation remain to be implemented.

## Acceptance pending

No tests were added or run for this change. Check keyword-before/after-code,
leading zeros, 4/8 digit limits, longer numbers, Unicode boundaries, emoji before
matches, line breaks, missing keywords, repeated and conflicting matches, oversized
legacy bodies, rapid repeated copying, clipboard failure, message edits, and thread
switching during feedback. Confirm copied content is digits rather than the keyword,
and verify keyboard/VoiceOver feedback on the running Mac app.
