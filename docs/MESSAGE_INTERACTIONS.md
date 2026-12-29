# Message interactions and OTPs

## OTP extraction

The detector extracts a named numeric capture rather than depending on the
position of keyword capture groups. Both keyword-before-code and code-before-keyword
patterns use that same capture. Patterns are compiled once for reuse by bubbles.

Three rules run in order, and the first that matches decides:

1. The website format, `@domain #code`.
2. A direct statement: "code is 1234", "code: 1234", "1234 is your code", or
   "use 1234 as your code". Letters-and-digits codes are accepted only here.
3. A keyword within 40 non-digit characters of a number, in the same sentence.

Codes are 4–8 digits, optionally split as `123-456` or prefixed as `G-551204`; the
separator and prefix are not copied. Amounts, account endings, phone numbers, and
parts of longer numbers are rejected, as are discount messages and promo, zip, or
PIN codes. Keywords are English plus the Spanish and Italian words for "code".

If a rule finds different codes, no Copy code shortcut is offered. Bodies over
16,384 UTF-16 units are not scanned. This remains a heuristic: it does not verify
the sender, validity, or expiry. Run `bash mac/test-codes.sh` for the samples.

## Copy feedback

Copy code writes only after a click. Copied appears only if the pasteboard write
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

## Full saved-history search

The reader’s Search action (Command-F) focuses the shared sidebar field. The
Conversations scope filters names, numbers, and latest-message previews; Messages
searches bodies and stored phone numbers across all locally saved history, including
archives and other phones. Matching uses literal case/diacritic-insensitive substring
matching. Results stay beside the reader and the query is preserved when opening
messages or changing scope. Selecting a result with the mouse or keyboard opens it;
results are not automatically selected while typing. This searches local data only
and does not ask the phone to import unsaved history.

Queries are limited to 256 characters and debounced for 300 ms. A dedicated Core
Data background context serializes reads; an explicit cancellation token rejects
obsolete queued work before SQL and discards canceled results afterward. An already
running SQLite query cannot be interrupted by this token, but cannot publish into
a replacement query. Search does not change schema, checkpoints, or read status.

Each page fetches at most 51 rows and shows 50, with Previous/Next controls. Keyset
pagination orders by date, message ID, and device identity, so matching IDs/dates
from different phones have a deterministic tie-breaker. Snippets show text around
the first body match, alongside sender, date, and phone/archive identity. Empty,
loading, unavailable-storage, failed-query/retry, and vanished-conversation states
have explicit feedback. A history revision clears stale results and restarts at
page one; sustained imports can therefore delay results until revisions settle.

Choosing a result opens that phone-scoped conversation on a bounded 200-message
page ending at the result’s date/ID, highlights the message, and scrolls to the
page bottom where the match resides. Older/Newer navigate around that historical
page; Jump to Latest leaves search positioning. Reopening a result creates a fresh reader
navigation even for the same conversation. Results no longer present on that page, including removed or newly dated messages,
offer search-again/Jump to Latest guidance rather than highlighting an unrelated row. Search
highlighting applies to the whole message, not individual matching substrings.

Results contain SMS excerpts, so no query/results are logged or persisted as search
history. Substring search can scan substantial history despite bounded result pages;
large-history latency still needs profiling. No FTS index or instantaneous-search
claim is introduced.

Item 17 implementation is complete; runtime acceptance remains pending.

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

Search acceptance includes matches outside recent pages, number/body/diacritic
queries, literal wildcard characters, 50/51+ results, equal dates/IDs across phones,
archives, rapid typing/cancellation, sync and clear during search, failure/retry,
deleted/re-dated hits, repeated navigation, long message highlighting, historical
paging/Latest, Command-F/Escape, keyboard result activation, and large-history
latency. These runtime checks have not been executed.
