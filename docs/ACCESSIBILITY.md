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

## Mac setup, focus, and reduced motion

Setup scrolls when space is short, reads the code one character at a time, and describes the QR code. Its white background does not change in dark mode. Checklist items announce Done or To do.

## Mac reader

The conversation and message lists are native tables. In the list, the arrow keys
choose a conversation and typing in search followed by the down arrow moves into the
results. Each row is announced as the name, unread count, latest text, and time.
Message text is selectable and announced as sent or received. Unread is shown by a
dot and bold text, not by colour alone. Command-plus and Command-minus change the
message size from 11 to 22 points. Details open in a popover, so there is no custom
animation to reduce. Colours have separate values for Increase Contrast.

Acceptance pending: VoiceOver through both lists, setup, and Settings; Full Keyboard
Access; Increase Contrast on a real screen; and macOS 13. Off-screen renderings in
light and dark, at 1000 × 660 and the smallest window, were inspected on 2026-12-30.
