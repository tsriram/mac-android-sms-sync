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

## Text, copying, and web links

Codes and messages are copied only after a click or a command. The Copy button in a
message says Copied for 1.2 seconds. Clipboard contents are never read or logged.

Message bodies are literal text in selectable native text views; nothing is read as
HTML or Markdown. Right-clicking offers Copy Selection, Copy Message, Copy Code, and
Open Link and Copy Link for each web link. Copy Latest Code (Shift-Command-C) copies a
code from the past ten minutes.

`MessageRow.build` finds links, codes, and groups off the main thread and reuses the
result while a message is unchanged. Bodies over 16,384 UTF-16 units are not scanned,
and at most 32 links per message are recognized.

Only HTTP/HTTPS links with a host and without embedded credentials are activated.
The displayed link remains the original message text and is underlined, including
on outgoing bubbles. Custom/file/mail/phone schemes remain plain text. Clicking
opens the system browser; if that fails, the app says how to copy the link instead.

## Full saved-history search

Command-F moves to the one search field above the conversation list. Matching people
and numbers appear at once, and matching messages 40 ms after the last keystroke,
in the same list and row style. All locally saved history is searched, including
archives and earlier phones, by case- and diacritic-insensitive substring. The down
arrow moves into the results and Return opens the first one.

Queries are limited to 256 characters. A dedicated Core Data context serializes reads,
and a replaced query is canceled and cannot publish. Each page holds 50 results, and
the next loads while scrolling. Pages are ordered by date, message ID, and phone, so
none is skipped or repeated. While the first page is showing, saved messages refresh it.

Choosing a result opens its conversation around that message, outlined and centered.
Newer messages load while scrolling down, and Latest Messages goes to the end. If the
message was removed meanwhile, the app says so. Queries and results are never logged
or stored. With 24,943 messages a search took about 50 ms.

## Acceptance pending

`bash mac/test-reader.sh` covers rows, links, codes, paging, search, and reading
position. Still to check by hand: VoiceOver, a Mac without a browser, and very long
messages.
