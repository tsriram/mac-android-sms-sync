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

## Text, copying, and web links

Message bodies remain literal text, with native text selection enabled. Select
text and use the standard Copy command (Command-C); the app does not install a
global copy shortcut that could steal focus from other fields. Each message also
has a native Message actions menu and a context menu for Copy Message and, where
available, Copy Verification Code. The explicit actions copy plain text and show
success only after the pasteboard accepts it. Their two-second feedback task is
canceled with the row or replaced by another action.

A serial actor detects links off the main actor. View-owned parsing tasks reject
canceled results and old message bodies. Parsing is limited to 16,384 UTF-16 units
and 32 accepted occurrences per message; remaining text stays selectable and can
still be copied. No preview fetches, HTML/Markdown rendering, or message-text cache
outside the visible rows is added.

Only HTTP/HTTPS links with a host and without embedded credentials are activated.
The displayed link remains the original message text and is underlined, including
on outgoing bubbles. Custom/file/mail/phone schemes remain plain text. Clicking
opens the system browser; a failed launch offers Copy Link recovery. Distinct links
also appear in the Message actions menu with Open in Browser and Copy Link. Menu
titles are capped at 100 characters, with full destinations in help and accessibility
labels. Data detection can normalize a destination, for example adding a scheme
to a detected bare web address; Copy Link copies that destination while Copy Message
preserves the complete original body.

Native buttons and menus provide keyboard interaction, using the Mac’s configured
keyboard-navigation settings. Link menu actions provide an alternative to clicking
inline text. Screen-reader and rendered keyboard behavior still need acceptance.

## Remaining item 17 implementation

Full-history search with result navigation remains to be implemented.

## Acceptance pending

No tests were added or run for this change. Check keyword-before/after-code,
leading zeros, 4/8 digit limits, longer numbers, Unicode boundaries, emoji before
matches, line breaks, missing keywords, repeated and conflicting matches, oversized
legacy bodies, rapid repeated copying, clipboard failure, message edits, and thread
switching during feedback. Confirm copied content is digits rather than the keyword,
and verify keyboard/VoiceOver feedback on the running Mac app.

Message interaction acceptance also needs selected-text Command-C, whole-message
copy, multiline/Unicode text, literal Markdown/HTML, incoming/outgoing link contrast,
repeated links, malformed and custom-scheme URLs, no-browser failure, long messages,
rapid edits and paging during parsing, menu keyboard navigation, and VoiceOver.
No runtime UI or browser-opening checks have been run for this slice.
