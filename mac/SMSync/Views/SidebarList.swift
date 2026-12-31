import SwiftUI

/// The Mac's own source list, showing conversations or search results in one row style.
struct SidebarList: NSViewRepresentable {
    @ObservedObject var reader: ReaderState
    let pairedDeviceID: String?

    func makeCoordinator() -> Coordinator { Coordinator(reader) }
    func makeNSView(context: Context) -> NSScrollView { context.coordinator.makeView() }
    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.update(reader.items, selection: reader.selection, pairedDeviceID: pairedDeviceID)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        private let reader: ReaderState
        private let table = NSTableView()
        private let scroll = NSScrollView()
        private var items: [ReaderState.Item] = []
        private var pairedDeviceID: String?
        private var updating = false

        init(_ reader: ReaderState) { self.reader = reader }

        func makeView() -> NSScrollView {
            table.addTableColumn(NSTableColumn(identifier: .init("conversation")))
            table.headerView = nil
            table.style = .sourceList
            table.backgroundColor = .clear
            table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
            table.floatsGroupRows = false
            table.dataSource = self
            table.delegate = self
            table.setAccessibilityLabel("Conversations")
            let menu = NSMenu()
            menu.delegate = self
            table.menu = menu
            scroll.documentView = table
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            scroll.contentView.postsBoundsChangedNotifications = true
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                center.addObserver(self, selector: #selector(focusChanged), name: name, object: nil)
            }
            for name in [Notification.Name.NSCalendarDayChanged, NSLocale.currentLocaleDidChangeNotification, .NSSystemTimeZoneDidChange] {
                center.addObserver(self, selector: #selector(datesChanged), name: name, object: nil)
            }
            reader.list = table
            return scroll
        }

        func update(_ updated: [ReaderState.Item], selection: String?, pairedDeviceID: String?) {
            updating = true
            defer { updating = false }
            let deviceChanged = pairedDeviceID != self.pairedDeviceID
            self.pairedDeviceID = pairedDeviceID
            if updated != items || deviceChanged {
                // Reloading draws only the visible rows. Keep the row at the top where it is.
                let top = scroll.contentView.bounds.minY
                let first = top > 10 ? table.row(at: NSPoint(x: 1, y: top + 1)) : -1
                let anchor = items.indices.contains(first) ? (items[first].id, table.rect(ofRow: first).minY - top) : nil
                items = updated
                table.reloadData()
                if let anchor, let index = items.firstIndex(where: { $0.id == anchor.0 }) {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: index).minY - anchor.1))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            } else { refreshVisible() } // A contact name may have changed.
            let index = selection.flatMap { id in items.firstIndex { $0.id == id } } ?? -1
            guard index != table.selectedRow else { return }
            if index < 0 { table.deselectAll(nil) } else {
                table.selectRowIndexes([index], byExtendingSelection: false)
                table.scrollRowToVisible(index)
            }
        }

        private func refreshVisible() {
            table.enumerateAvailableRowViews { view, index in
                if let cell = view.view(atColumn: 0) as? SidebarCell, self.items.indices.contains(index) { self.fill(cell, self.items[index]) }
            }
        }

        @objc private func focusChanged(_ note: Notification) {
            guard note.object as? NSWindow === table.window else { return }
            table.enumerateAvailableRowViews { view, _ in view.isEmphasized = view.isEmphasized; view.needsDisplay = true }
        }
        @objc private func datesChanged() { DispatchQueue.main.async { [self] in DayLabel.reset(); refreshVisible() } }
        @objc private func scrolled() {
            if !updating, scroll.contentView.bounds.maxY > table.frame.height - 600 { DispatchQueue.main.async { self.reader.loadMoreResults() } }
        }

        // MARK: Table

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }
        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { items[row].isSelectable ? 50 : 28 }
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { items[row].isSelectable }
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SidebarRowView() }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            switch items[row] {
            case .header(let title), .note(let title):
                let id = NSUserInterfaceItemIdentifier("header")
                let cell = tableView.makeView(withIdentifier: id, owner: nil) as? SidebarHeader ?? SidebarHeader()
                cell.identifier = id
                cell.label.stringValue = title
                return cell
            default:
                let id = NSUserInterfaceItemIdentifier("conversation")
                let cell = tableView.makeView(withIdentifier: id, owner: nil) as? SidebarCell ?? SidebarCell()
                cell.identifier = id
                fill(cell, items[row])
                return cell
            }
        }

        private func fill(_ cell: SidebarCell, _ item: ReaderState.Item) {
            let device: String?, legacy: Bool
            var content: SidebarCell.Content
            switch item {
            case .conversation(let conversation):
                device = conversation.deviceID
                legacy = conversation.isLegacyArchive
                content = .init(name: reader.name(of: conversation), preview: conversation.preview, date: conversation.lastMessageDate, unread: conversation.unreadCount)
            case .message(let hit):
                legacy = hit.cursor.deviceID.hasPrefix("archive:")
                device = legacy ? nil : hit.cursor.deviceID
                content = .init(name: ContactResolver.shared.displayName(for: hit.address, deviceID: hit.cursor.deviceID), preview: hit.snippet,
                                date: hit.cursor.date, unread: 0, match: reader.needle)
            default: return
            }
            content.archive = legacy ? "Archived" : device != pairedDeviceID ? "From an earlier phone" : nil
            cell.show(content)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, items.indices.contains(table.selectedRow) else { return }
            reader.choose(items[table.selectedRow].id)
        }

        // MARK: Right-click

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard items.indices.contains(table.clickedRow), case .conversation(let conversation) = items[table.clickedRow] else { return }
            let read = NSMenuItem(title: "Mark as Read", action: conversation.unreadCount > 0 ? #selector(markRead) : nil, keyEquivalent: "")
            let copy = NSMenuItem(title: conversation.contactName.contains(where: \.isLetter) ? "Copy Name" : "Copy Number", action: #selector(copyNumber), keyEquivalent: "")
            for item in [read, copy] {
                item.target = self
                item.representedObject = conversation
                menu.addItem(item)
            }
        }
        @objc private func markRead(_ item: NSMenuItem) { if let conversation = item.representedObject as? Conversation { reader.markRead(conversation) } }
        @objc private func copyNumber(_ item: NSMenuItem) { if let conversation = item.representedObject as? Conversation { MessageCell.copy(conversation.contactName) } }
    }
}

/// Selection in the app's accent while the window is in use, and grey otherwise.
private final class SidebarRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { window?.isKeyWindow ?? false }
        set { super.isEmphasized = newValue; matchCell() }
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected && isEmphasized ? .emphasized : .normal }
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        matchCell()
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); matchCell() }
    override var isSelected: Bool { didSet { matchCell() } }
    private func matchCell() { for case let cell as NSTableCellView in subviews { cell.backgroundStyle = interiorBackgroundStyle } }
    override func drawSelection(in dirtyRect: NSRect) {
        (isEmphasized ? ReaderTheme.accentColor : .unemphasizedSelectedContentBackgroundColor).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 0), xRadius: 8, yRadius: 8).fill()
    }
}

private final class SidebarHeader: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    init() {
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        label.frame = NSRect(x: 14, y: 5, width: max(0, bounds.width - 18), height: 15)
    }
}

final class SidebarCell: NSTableCellView {
    struct Content: Equatable {
        let name: String
        let preview: String
        let date: Date
        let unread: Int
        var match: String?
        var archive: String?
    }

    private let avatar = AvatarBadge()
    private let name = NSTextField(labelWithString: "")
    private let time = NSTextField(labelWithString: "")
    private let preview = NSTextField(labelWithString: "")
    private let archive = NSImageView()
    private let dot = NSView()
    private var content: Content?
    private var shownTime = ""

    override var isFlipped: Bool { true }
    override var backgroundStyle: NSView.BackgroundStyle { didSet { if oldValue != backgroundStyle { colour() } } }

    init() {
        super.init(frame: .zero)
        time.font = .systemFont(ofSize: 11)
        for label in [name, time, preview] { label.lineBreakMode = .byTruncatingTail; label.maximumNumberOfLines = 1 }
        archive.image = NSImage(systemSymbolName: "archivebox", accessibilityDescription: nil)
        archive.symbolConfiguration = .init(pointSize: 10, weight: .regular)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        for view in [avatar, name, time, preview, archive, dot] as [NSView] { addSubview(view) }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ updated: Content) {
        let calendar = Calendar.current, now = Date()
        let when = calendar.isDate(updated.date, inSameDayAs: now) ? DayLabel.time(updated.date, calendar: calendar)
            : DayLabel.text(for: updated.date, now: now, calendar: calendar, short: true)
        guard content != updated || shownTime != when else { return }
        content = updated
        shownTime = when
        name.stringValue = updated.name
        name.font = .systemFont(ofSize: 13, weight: updated.unread > 0 ? .bold : .medium)
        time.stringValue = when
        avatar.name = updated.name
        dot.isHidden = updated.unread == 0
        archive.isHidden = updated.archive == nil
        toolTip = updated.archive
        colour()
        let parts = [updated.name, updated.unread > 0 ? "\(updated.unread.formatted()) unread" : nil, updated.archive, updated.preview, when]
        setAccessibilityLabel(parts.compactMap { $0 }.joined(separator: ", "))
        needsLayout = true
    }

    private func colour() {
        guard let content else { return }
        let selected = backgroundStyle == .emphasized
        name.textColor = selected ? .white : .labelColor
        let quiet: NSColor = selected ? .white.withAlphaComponent(0.88) : .secondaryLabelColor
        time.textColor = quiet
        archive.contentTintColor = quiet
        let line = content.preview.replacingOccurrences(of: "\n", with: " ")
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSMutableAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: quiet, .paragraphStyle: paragraph])
        if let match = content.match, let range = line.range(of: match, options: [.caseInsensitive, .diacriticInsensitive]) {
            text.addAttributes([.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: selected ? NSColor.white : .labelColor],
                               range: NSRange(range, in: line))
        }
        preview.attributedStringValue = text
        needsDisplay = true
        updateDot()
    }

    private func updateDot() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = (backgroundStyle == .emphasized ? NSColor.white : ReaderTheme.linkColor).cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateDot() }

    override func layout() {
        super.layout()
        let left: CGFloat = 50, right = bounds.width - 4
        dot.frame = NSRect(x: 0, y: 21, width: 8, height: 8)
        avatar.frame = NSRect(x: 12, y: 9, width: 32, height: 32)
        let timeWidth = ceil(time.intrinsicContentSize.width) + 4
        time.frame = NSRect(x: right - timeWidth, y: 9, width: timeWidth, height: 14)
        archive.frame = NSRect(x: time.frame.minX - 17, y: 9, width: 14, height: 14)
        let nameEnd = (archive.isHidden ? time.frame.minX : archive.frame.minX) - 6
        name.frame = NSRect(x: left, y: 7, width: max(0, nameEnd - left), height: 17)
        preview.frame = NSRect(x: left, y: 25, width: max(0, right - left), height: 16)
    }
}

/// Initials, or a person for a plain number.
final class AvatarBadge: NSView {
    var name = "" { didSet { if name != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }

    static func initials(_ name: String) -> String? {
        let words = name.split { !$0.isLetter }
        guard let first = words.first else { return nil }
        if let last = words.last, words.count > 1 { return (String(first.prefix(1)) + last.prefix(1)).uppercased() }
        return String(first.prefix(2)).uppercased()
    }

    override func draw(_ dirtyRect: NSRect) {
        ReaderTheme.avatarColor.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        if let initials = Self.initials(name) {
            let text = NSAttributedString(string: initials, attributes: [
                .font: NSFont.systemFont(ofSize: bounds.height * 0.38, weight: .semibold), .foregroundColor: NSColor.white])
            let size = text.size()
            text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
        } else if let person = NSImage(systemSymbolName: "person.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: bounds.height * 0.44, weight: .regular).applying(.init(paletteColors: [.white]))) {
            person.draw(in: NSRect(x: (bounds.width - person.size.width) / 2, y: (bounds.height - person.size.height) / 2,
                                   width: person.size.width, height: person.size.height))
        }
    }
}

struct AvatarView: NSViewRepresentable {
    let name: String
    func makeNSView(context: Context) -> AvatarBadge { AvatarBadge() }
    func updateNSView(_ view: AvatarBadge, context: Context) { view.name = name }
}

/// The system search field. The down arrow moves into the results.
struct SidebarSearch: NSViewRepresentable {
    @ObservedObject var reader: ReaderState

    func makeCoordinator() -> Coordinator { Coordinator(reader) }
    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Search conversations and messages")
        reader.searchField = field
        return field
    }
    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != reader.query { field.stringValue = reader.query }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        private let reader: ReaderState
        init(_ reader: ReaderState) { self.reader = reader }
        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSSearchField { reader.query = field.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.moveDown) || command == #selector(NSResponder.insertNewline) else { return false }
            guard let list = reader.list, reader.items.contains(where: \.isSelectable) else { return true }
            if !reader.items.contains(where: { $0.id == reader.selection }) || !reader.needle.isEmpty && command == #selector(NSResponder.insertNewline) {
                reader.choose(reader.items.first(where: \.isSelectable)?.id)
            }
            control.window?.makeFirstResponder(list)
            return true
        }
    }
}
