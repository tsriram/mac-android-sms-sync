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

The theme is Material 3 with fixed colours that match the Mac app: neutral pages and
cards, and Pine for actions. Light and dark follow the system. Wallpaper colours are
not used.

Text sizes follow the system setting; screens scroll and buttons wrap to a second line.
Buttons and rows are at least 48dp tall. Content is at most 600dp wide, so it stays
readable in landscape and on tablets. The short fade between screens follows Android's
animation setting.

For TalkBack, each screen has a pane title and heading, a row with a switch is announced
as one switch with its state, decorative icons are hidden, and changes to the status or a
problem are announced once. The remove button names its Mac.

Checked on an API 37 emulator on 2026-12-31: light and dark, 200% text in setup and on the
main screen, landscape, and the switch role and state in the accessibility tree.
Acceptance pending: listening with TalkBack, contrast measurements, small screens,
translated labels, and a look at API 26.

## Mac setup, focus, and reduced motion

Setup scrolls when space is short, reads the code one character at a time, and describes the QR code. Its white background does not change in dark mode. Checklist items announce Done or To do.

## Mac reader

The conversation and message lists are native tables. In the list, the arrow keys
choose a conversation and typing in search followed by the down arrow moves into the
results. Each row is announced as the name, unread count, latest text, and time.
Message text is selectable and announced as sent or received. Unread is shown by a
dot and bold text, not by colour alone. Command-plus and Command-minus change the
message size from 11 to 22 points. Colours have separate values for Increase Contrast.

Acceptance pending: VoiceOver through both lists, setup, and Settings; Full Keyboard
Access; Increase Contrast on a real screen; and macOS 13. Off-screen renderings in
light and dark, at 1000 × 660 and the smallest window, were inspected on 2026-12-30.
