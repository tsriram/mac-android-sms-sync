# Accessibility and visual consistency

## Mac reader improvements

Conversation rows show an explicit unread count instead of relying on a colored
dot. Their screen-reader label is the resolved contact name, with unread state,
full latest-message date/time, and preview in the value. Native List selection is
retained. Decorative avatars are hidden from accessibility because adjacent text
already names the contact.

The shared sidebar search field has an explicit accessible name, bounded input,
and a labeled clear control that restores focus. A segmented scope picker selects
Conversations or Messages. Conversation filtering does not erase the selected
conversation, and message results open beside the result list.

Sidebar dates use the SwiftUI locale/calendar/timezone environment and localized
short time/date formats. Spoken dates include the full date and time. A minute
timeline updates today-versus-older display without replacing List identity or
selection, including across midnight. Static hard-coded 12-hour and day/month
formatters were removed.

Conversation names/previews and message bodies use semantic body/callout/caption
fonts. Message timestamps use secondary contrast. Copy code uses a labeled inset button with prominent monospaced digits and a
layout that stacks when horizontal space is limited. Message
actions also have a larger label/hit area. Copy-result feedback and cancellation
behavior remain unchanged.

## Remaining work

Android now has a DayNight theme and an initial layout/TalkBack implementation pass.
App-wide reduced motion, focus order, contrast, large text, remaining
fixed-size layouts, and localization need further work. This slice does not claim
complete localization or accessibility compliance.

## Acceptance pending

No tests were added or run. Verify VoiceOver announces one useful conversation row
and its selected state, keyboard list navigation remains intact, message selection
and action menus remain independently accessible, and filter clearing has usable
focus. Check native OTP button feedback, long names/counts, narrow windows, increased
text size, light/dark appearance, increased contrast, locale/12–24-hour/calendar/
timezone changes, and an open sidebar across midnight. Build success does not
establish rendered contrast, focus behavior, or screen-reader usability.

## Android appearance and layout

The Material DayNight theme follows system appearance. Light/dark palettes cover
page/card surfaces, text, controls, dividers, and status indicators. Filled controls
use separate on-primary colors. Header gradient colors remain dark with opaque
white text in either mode; QR bitmaps retain their original white quiet zone.
The existing in-content header replaces the redundant native action bar. System
bar icon appearance follows the palette, including transparent-bar configurations.

Stats use stacked full-width rows instead of three narrow columns. Counts use the
current locale’s complete integer format rather than English k/M abbreviations;
unavailable values have descriptive text. Buttons have a 48dp minimum height,
wrapping labels, and mixed-case text. Small headings/hints were enlarged and
secondary text colors strengthened. These changes still need rendered contrast
and large-text validation; no compliance claim is made.

Setup, pairing, status, and stats headings use ViewCompat so older supported
versions can expose heading metadata. Each stat groups its label/value for
screen readers and associates the label with its value. The optional-access
expander exposes expanded/collapsed state. Decorative header art and the status
dot are hidden from TalkBack; status still has a text label. No repeating live
region was added to the one-second pairing countdown or three-second refresh.
Static labels touched here were moved into string resources, but remaining
runtime English copy and complete translation support are unfinished.

Android acceptance: light/dark and theme changes while pairing, API 26 and current
Android, system bars/gesture navigation, 200% font scale, small screens, landscape,
long translated labels and counts, button hit areas, TalkBack heading/stat traversal,
expand/collapse, status changes, and QR scanning in both modes. No emulator/device,
TalkBack, screenshot, or instrumented checks have been run for this slice.

## Mac pairing layout, focus, and reduced motion

Pairing uses a bounded, flexible-width sheet with scrollable guidance/code/camera/
error content and a separate persistent Pair/Cancel footer. Long content can scroll
instead of pushing actions below the sheet. Existing Return/Escape shortcuts and
owned cancellation remain. Focus returns to the code field after stopping/finishing
scanning, a synchronous camera-start failure, or a pairing error; the field’s
accessibility hint includes the current error. Background/dismissed scanner changes
do not request focus.

Conversation details use no spring or slide transition when Reduce Motion is on.
The details control exposes the contact and expanded/collapsed state. Details
content scrolls vertically for long names or increased text. Settings now has
minimum/ideal dimensions instead of one fixed size, and About uses the same grouped
form style as other tabs.

Acceptance pending: pairing at minimum sheet/window sizes with QR preview and long
errors, keyboard reachability of pinned actions, focus after success/failure/stop,
backgrounding and dismissal, VoiceOver error hints, settings resizing, details with
long content, and Reduce Motion on/off. No rendered or assistive-technology checks
were performed for this slice.

## Compact Mac conversation and sheet layouts

Conversation details appear alongside messages when the reader has at least 780
points of width. In narrower readers they overlay the trailing edge, leaving the
message view mounted underneath. The covered reader is disabled and hidden from
accessibility while details are open. A labeled Close button, Escape, the existing
details toggle, and clicking the dimmed area dismiss details. Transitions continue
to respect Reduce Motion. Changing layout does not intentionally reset pagination
or the message view identity; text reflow can still affect the visible position.

Older/Newer paging controls sit at the top of the scrollable message history and
stack when space is insufficient. Jump to Latest appears while reading history or
away from the latest message. Search result dates sit below their sender; result
paging controls appear only when another page is available or a previous page can
be revisited. Local-data sheets retain bounded flexible dimensions.

Acceptance pending: minimum reader/window sizes, opening/closing details with
keyboard and VoiceOver, focus after closing, resizing across the layout threshold,
long contact names/counts, increased text size, light/dark appearance, and search/
local-data sheet sizing. No rendered UI or assistive-technology checks were run.

## Android setup text and request dates

Setup connection labels, removal confirmations, pairing recovery notices, and
operation feedback now use string resources. The retained activity worker stores
resource IDs for notices instead of resolved text, so a recreated screen resolves
them using its current resources. Cancel buttons use Android’s standard label.
Only English app translations are provided so far; service status and notification
copy still need resource extraction.

The last Mac data request shows a complete local date and time using Android’s
date formatter and the user’s 12/24-hour preference. This replaces abbreviated
English relative times and month/day-only dates, includes the year, and avoids
labeling a timestamp in the future as “Just now” after a clock change. The existing
refresh resolves the format/timezone again; it does not change the stored instant.

Acceptance pending: locale/timezone and 12/24-hour changes, retained pairing notices
after recreation, old/future request timestamps, long translated text, and TalkBack
reading of the date and recovery messages. No translations or runtime accessibility
validation are claimed by this change.

## Saved-message search polish

Search uses native List selection: selecting a result opens it in the adjacent
reader, with double-click and an Open Message accessibility action also available.
Results are not automatically selected while typing. The shared query survives
result navigation and scope changes. A labeled clear button restores input focus.
Distinct initial, searching, no-match, storage-error, and retry states remain.

Whitespace edits that leave the trimmed query unchanged retain results. New
query/page/revision loads clear selection; opening is gated during loading and
storage unavailability. Bounded results, debounce, and cancellation are retained.

The redesign was compiled and inspected through synthetic SwiftUI content renders
in light and dark appearances, including the 800-point minimum reader width,
sidebar search, menu-bar content, onboarding, Phone & Sync, and Storage. These
renders use temporary fixture services; they do not validate live sync, persisted
data, native toolbar focus, clipboard interaction, or VoiceOver. Keyboard and
assistive-technology acceptance remain pending.

## Mac visual redesign

The reader now uses a shared adaptive teal/neutral palette, rounded contact avatars,
selected conversation cards, a dedicated contact header, and larger message cards.
Verification codes have an inset copy control. The phone status card, menu bar,
and setup introduction share the same visual language. Native list selection and
message text selection are retained.

Validation: the Mac app builds and packages successfully. Synthetic SwiftUI renders
cover the reader in light/dark appearances, its 800-point minimum width, search,
menu-bar content, and onboarding. These fixture renders do not exercise live sync,
clipboard interaction, keyboard traversal, or VoiceOver.

Native-window follow-up: reproduced title-bar overlap with empty history. The empty
detail now accepts a zero minimum size, preventing its ideal size from forcing the
entire split view beyond the window bounds. Verified the loading state with native
window chrome at 920×680 and 800×592 using fixture services.

## Compact reader and unified search

The sidebar now starts with a single search field. Typing shows sender/name matches
and saved-message matches in one native selectable list; clearing restores the
conversation list. The previous Conversations/Messages scope controls are removed.
Selecting a sender opens its thread; selecting a message preserves the search and
uses the existing message-location navigation. Debounce, bounded message results,
pagination, cancellation, and storage error handling remain.

The sender identity and thread actions occupy the native toolbar. Phone status is
a toolbar popover button, separate from conversation content. The large sidebar
branding/count, duplicate sender header, and permanent reply reminder are removed;
message counts and the reply explanation remain in conversation details.

Native-window fixture renders cover minimum-width populated, unified-search,
no-result, and unselected-thread states. Build/package and whitespace checks pass.
Live phone sync, VoiceOver, and clipboard interactions were not tested in this pass.

## Stable reader toolbar

The persistent detail container owns all sender and action toolbar items, with
explicit IDs. Switching a thread replaces only its reader content. Sender and
phone labels have bounded widths; details/mark-read remain present and become
disabled when unavailable. Details state and the owned mark-read task live at the
window level. Native fixture checks verified identical item frames across four
sender switches at 1000 points, and identical frames/overflow membership at the
800-point minimum. Narrow-window overflow remains native macOS behavior.
