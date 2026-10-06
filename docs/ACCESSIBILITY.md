# Accessibility and visual consistency

## Mac reader improvements

Conversation rows show an explicit unread count instead of relying on a colored
dot. Their screen-reader label is the resolved contact name, with unread state,
full latest-message date/time, and preview in the value. Native List selection is
retained. Decorative avatars are hidden from accessibility because adjacent text
already names the contact.

The conversation filter has an explicit accessible name, help distinguishing it
from full-history search, bounded input, a labeled clear control with a larger hit
area, and a no-match message with Clear Filter recovery. The list is labeled as
Conversations. Filtering does not erase the selected conversation.

Sidebar dates use the SwiftUI locale/calendar/timezone environment and localized
short time/date formats. Spoken dates include the full date and time. A minute
timeline updates today-versus-older display without replacing List identity or
selection, including across midnight. Static hard-coded 12-hour and day/month
formatters were removed.

Conversation names/previews and message bodies use semantic body/callout/caption
fonts. Message timestamps use secondary contrast. Copy OTP uses a standard bordered
button with an unconstrained label width and a larger minimum label height; the
fixed 20-point gradient capsule and explicit copy animation were removed. Message
actions also have a larger label/hit area. Copy-result feedback and cancellation
behavior remain unchanged.

## Remaining work

Android currently has a light-only theme and needs a dark palette plus a layout/
TalkBack pass. App-wide reduced motion, focus order, contrast, large text, remaining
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
