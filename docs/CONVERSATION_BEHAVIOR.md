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

## Remaining implementation

Local Mac read state, stable grouping review, and calendar/day-boundary refresh
remain in item 16. Android read status is still the current source for unread
indicators; this change does not mark messages as read on either device.

## Acceptance pending

Build validation does not establish runtime scrolling behavior. Check short and
200-message pages, arrivals in the same final group and in a new day/group,
rapid arrivals while scrolling, edits/deletions, repeated refreshes, Show Updates,
Latest, Older/Newer navigation, canceled/failed page reads, conversation switching,
window resizing, details-panel expansion, and large text. Confirm following stays
at the bottom and that deferred refreshes preserve readable rows. No tests were
added or run for this implementation slice.
