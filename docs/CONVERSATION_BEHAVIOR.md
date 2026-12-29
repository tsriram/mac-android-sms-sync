# Conversation behavior

## Reading and incoming updates

Threads retain bounded 200-message pages. Opening a thread or deliberately changing
pages starts at that page’s bottom. Latest returns to the current latest page, or
scrolls to the bottom when already on it.

The latest page follows database changes while its bottom is within 24 points of
the viewport bottom. An explicit bottom sentinel also handles new messages joining
the existing final visual group, whose group ID does not change.

When reading away from the bottom, or on a historical page, changes are retained
as one pending replacement page. The displayed messages and group layout stay
unchanged so arrivals cannot evict the reader’s visible rows from the bounded
page. Show Updates applies the pending snapshot and scrolls to its bottom. On the
latest page, scrolling back to the bottom also applies it and resumes following.
On historical pages, Show Updates refreshes only that historical page; Latest
returns to the live end of the conversation.

Edits and deletions are deferred along with arrivals. The update notice therefore
says updates, not new messages. A displayed snapshot can temporarily contain a
message that has since been deleted on the phone. Clearing local history removes
the conversation through the existing database flow. Pending snapshots are cleared
on page navigation and discarded with the thread view when switching conversations.
Repeated refreshes replace the pending page rather than accumulating messages.
Unchanged results do not trigger scrolling, and progress overlays do not resize
the reading viewport.

## Grouping, states, and search results

Conversations group by the phone's `key` for a number, so different spellings of one
valid number join. Sender IDs, short codes, and numbers the phone cannot validate
group by exact address. Archives keep their original grouping.

Failed, sending, and draft messages appear on the outgoing side with their own label.
Current phone versions do not send drafts at all.

A search result opens centered, with up to 24 later messages. Newer Messages continues
from there without a gap. Search results refresh in place while messages are saved.

## Local read state

A conversation is acknowledged after its latest messages have been on screen in the
active window for about half a second. Older pages, search results, and background
windows do not acknowledge anything. Mark Read on Mac does the same on request, and
Mark All Read in the menu covers the paired phone. The menu bar shows the paired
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

## Stable groups and calendar boundaries

Group identities include the thread key and first message ID, or the local day’s
start instant for date separators. Appending to a group preserves its identity;
different phones and archived threads cannot share a group identity. Changing the
first message through an explicit page refresh can legitimately replace that group.

Groups flush at each calendar day boundary before continuing sender/time-gap
grouping. Both grouping and separator labels use the same calendar and timezone.
Yesterday is computed by calendar subtraction, not a fixed 24-hour interval.
The gap comparison converts timestamps before subtraction to avoid Int64 overflow.

An open thread refreshes relative date labels every minute even without incoming
messages. Timezone and locale notifications refresh its calendar and regroup the
currently displayed snapshot without resetting the page identity. Date formatting
uses that same calendar/timezone; Today/Yesterday strings still await the broader
localization work in item 19. A timezone change can change grouping and layout;
exact pixel preservation across such a regroup is not promised.

Item 16 implementation is complete; runtime acceptance remains outstanding.

## Acceptance pending

Build validation does not establish runtime scrolling behavior. Check short and
200-message pages, arrivals in the same final group and in a new day/group,
rapid arrivals while scrolling, edits/deletions, repeated refreshes, Show Updates,
Latest, Older/Newer navigation, canceled/failed page reads, conversation switching,
window resizing, details-panel expansion, and large text. Confirm following stays
at the bottom and that deferred refreshes preserve readable rows. No tests were
added or run for this implementation slice.

Local-read acceptance also needs schema 1–4 upgrades, relaunch, repeated sync,
phone-side read/unread changes, two phones with identical SMS IDs, backfill after
acknowledgement, deletion/reimport, failure during acknowledgement, and races with
sync or history clearing. These checks have not been run.

Calendar acceptance includes an open thread across midnight, daylight-saving
transitions (23/25-hour days), year/week boundaries, timezone and locale changes,
identical SMS IDs on different phones, and appending within the same visual group.
Verify labels refresh without resetting the thread scroll view. These runtime
checks remain pending.
