# Conversation behavior

## Reading and incoming updates

A conversation opens at its newest 50 messages. Older ones load as the reader nears
the top, and stay loaded until another conversation is chosen. Changing conversation
keeps the previous one on screen for the few milliseconds a read takes.

Within 24 points of the end, the list follows new messages. Elsewhere, arrivals,
edits, and deletions are applied without moving the text being read, and Latest
Messages returns to the end. Only rows that differ are touched, so a text selection
in another message survives. Clearing local history closes the conversation.

## Grouping, states, and search results

Conversations group by the phone's `key` for a number, so different spellings of one
valid number join. Sender IDs, short codes, and numbers the phone cannot validate
group by exact address. Archives keep their original grouping.

Failed, sending, and draft messages appear on the outgoing side with their own label.
Current phone versions do not send drafts at all.

A search result opens centered, with up to 25 later messages. Scrolling down continues
from there without a gap. Search results refresh in place while messages are saved.

## Local read state

A conversation is acknowledged after its latest messages have been on screen in the
active window for about half a second. Older pages, search results, and background
windows do not acknowledge anything. Mark as Read does the same on request, and
Mark All as Read covers the paired phone. The menu bar shows the paired
phone's unread total, up to 99+, and can be hidden. A sidebar unread indicator means
an incoming message is unread on the phone and has not been acknowledged on this Mac.
Outgoing messages do not contribute to the indicator. No read-status write is sent to Android.

Schema 5 adds a false-by-default localRead flag to each message. Existing histories
retain their phone read status when migrated; staged migration recognizes schemas
1–4 and keeps the existing count check before replacing the live store. Sync updates
leave this flag untouched. Marking read is one SQL update on the serial database
writer; rows imported later start with no local acknowledgement, including older
history first imported after the action. This is not a timestamp watermark.

Local acknowledgement survives relaunch and phone-side unread changes. It is
removed with the message on reconciliation deletion or local-history clearing,
and is isolated by the conversation’s phone-scoped thread key. Reimporting deleted
history restores phone read status with a fresh local flag. A storage failure uses
the existing storage recovery flow and shows an error instead of optimistic success.

## Groups and dates

Messages less than 15 minutes apart, in the same direction and state and on the same
day, share one time. Rows are identified by message ID, or by the start of the day for
day names, so adding messages never replaces others. Days, times, and the calendar
follow the Mac's settings, and are refreshed at midnight and when those settings change.
