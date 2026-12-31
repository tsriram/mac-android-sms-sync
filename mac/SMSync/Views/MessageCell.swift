import AppKit

/// Sizes one message for a width. The same measurement gives the row height and the frames.
struct MessageLayout {
    static let side: CGFloat = 20
    static let padding = NSSize(width: 12, height: 7)
    static let codeBar: CGFloat = 40
    static let captionHeight: CGFloat = 15

    let text: NSSize
    let bubble: NSSize
    let height: CGFloat

    /// The bubble never fills the row, so its side shows who wrote it.
    static func textWidth(in width: CGFloat) -> CGFloat {
        max(120, min(460, floor((width - 2 * side) * 0.76)) - 2 * padding.width)
    }

    init(row: MessageRow, textWidth: CGFloat) {
        guard let content = row.content else {
            text = .zero
            bubble = .zero
            height = 38
            return
        }
        let size = Self.measure(content.text, width: textWidth)
        text = size
        bubble = NSSize(width: max(size.width, content.code == nil ? 0 : 190) + 2 * Self.padding.width,
                        height: size.height + 2 * Self.padding.height + (content.code == nil ? 0 : Self.codeBar))
        height = bubble.height + (row.caption == nil ? 3 : Self.captionHeight + 14)
    }

    // The text view uses the same TextKit objects, so measured and drawn lines always agree.
    private static let storage = NSTextStorage()
    private static let manager = NSLayoutManager()
    private static let container: NSTextContainer = {
        let container = NSTextContainer(size: .zero)
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        return container
    }()

    private static func measure(_ text: NSAttributedString, width: CGFloat) -> NSSize {
        container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        storage.setAttributedString(text)
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container)
        return NSSize(width: ceil(used.width), height: ceil(used.height))
    }
}

/// A bubble with selectable text, or a day label.
final class MessageCell: NSTableCellView, NSTextViewDelegate {
    private final class Bubble: NSView {
        var fill = NSColor.clear { didSet { needsDisplay = true } }
        var outline = false { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: outline ? 1 : 0, dy: outline ? 1 : 0), xRadius: 15, yRadius: 15)
            fill.setFill()
            path.fill()
            if outline {
                ReaderTheme.accentColor.setStroke()
                path.lineWidth = 2
                path.stroke()
            }
        }
    }

    private let bubble = Bubble()
    private let textView: NSTextView
    private let caption = NSTextField(labelWithString: "")
    // Few messages hold a code, and these controls are the costly part of a new cell.
    private lazy var code = NSTextField(labelWithString: "")
    private lazy var copyButton: NSButton = {
        let button = NSButton(title: "Copy", target: self, action: #selector(copyCode))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        return button
    }()
    private lazy var divider: NSBox = {
        let divider = NSBox()
        divider.boxType = .separator
        return divider
    }()
    private var hasCodeViews = false
    private var row: MessageRow?
    private var measured: MessageLayout?
    private var copied = 0

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        let storage = NSTextStorage(), manager = NSLayoutManager(), container = NSTextContainer(size: .zero)
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        textView = NSTextView(frame: .zero, textContainer: container)
        super.init(frame: frame)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.delegate = self
        caption.font = .systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor
        bubble.addSubview(textView)
        addSubview(bubble)
        addSubview(caption)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ row: MessageRow, layout: MessageLayout, highlighted: Bool) {
        if self.row?.id != row.id { textView.setSelectedRange(NSRange(location: 0, length: 0)) }
        let sameText = self.row?.content == row.content && self.row?.isOutgoing == row.isOutgoing
        self.row = row
        measured = layout
        caption.stringValue = row.caption ?? ""
        caption.isHidden = row.caption == nil
        caption.textColor = row.failed ? .systemRed : .secondaryLabelColor
        caption.font = .systemFont(ofSize: 11, weight: row.content == nil ? .medium : .regular)
        bubble.isHidden = row.content == nil
        setAccessibilityElement(false)
        if let content = row.content {
            if !sameText {
                textView.linkTextAttributes = [
                    .foregroundColor: row.isOutgoing ? NSColor.white : ReaderTheme.linkColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand
                ]
                textView.selectedTextAttributes = row.isOutgoing
                    ? [.backgroundColor: NSColor.white.withAlphaComponent(0.35)] : [.backgroundColor: NSColor.selectedTextBackgroundColor]
                textView.textStorage?.setAttributedString(content.text)
                copied += 1
                if hasCodeViews { copyButton.title = "Copy" }
            }
            textView.setAccessibilityLabel(row.isOutgoing ? "Sent message" : "Received message")
            bubble.fill = row.isOutgoing ? ReaderTheme.outgoingColor : ReaderTheme.incomingColor
            bubble.outline = highlighted
            if content.code != nil, !hasCodeViews {
                hasCodeViews = true
                for view in [divider, code, copyButton] as [NSView] { bubble.addSubview(view) }
            }
            if hasCodeViews { for view in [divider, code, copyButton] as [NSView] { view.isHidden = content.code == nil } }
            if let value = content.code {
                code.attributedStringValue = NSAttributedString(string: value, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 19, weight: .semibold), .kern: 1.5,
                    .foregroundColor: row.isOutgoing ? NSColor.white : NSColor.labelColor
                ])
                copyButton.setAccessibilityLabel("Copy code \(value)")
            }
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let row, let layout = measured else { return }
        let captionSize = caption.intrinsicContentSize // Plus the label's own margins.
        guard let content = row.content else {
            caption.frame = NSRect(x: ((bounds.width - captionSize.width) / 2).rounded(), y: 15,
                                   width: ceil(captionSize.width) + 4, height: MessageLayout.captionHeight)
            return
        }
        let x = row.isOutgoing ? bounds.width - MessageLayout.side - layout.bubble.width : MessageLayout.side
        bubble.frame = NSRect(origin: NSPoint(x: x, y: 0), size: layout.bubble)
        textView.textContainer?.size = NSSize(width: layout.text.width + 1, height: layout.text.height + 1)
        textView.frame = NSRect(x: MessageLayout.padding.width, y: MessageLayout.padding.height,
                                width: layout.text.width + 1, height: layout.text.height)
        if content.code != nil {
            let y = MessageLayout.padding.height + layout.text.height
            let inner = layout.bubble.width - 2 * MessageLayout.padding.width
            divider.frame = NSRect(x: MessageLayout.padding.width, y: y + 6, width: inner, height: 1)
            let size = code.intrinsicContentSize
            code.frame = NSRect(x: MessageLayout.padding.width - 2, y: y + 13, width: ceil(size.width) + 6, height: ceil(size.height))
            let button = copyButton.fittingSize
            let width = max(button.width, 64)
            copyButton.frame = NSRect(x: layout.bubble.width - MessageLayout.padding.width - width,
                                      y: code.frame.midY - button.height / 2, width: width, height: button.height)
        }
        let width = ceil(captionSize.width) + 4
        caption.frame = NSRect(x: row.isOutgoing ? bounds.width - MessageLayout.side - width - 2 : MessageLayout.side + 2,
                               y: layout.bubble.height + 2, width: width, height: MessageLayout.captionHeight)
    }

    // MARK: Actions

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func copyCode() {
        guard let value = row?.content?.code else { return }
        Self.copy(value)
        copied += 1
        let ticket = copied
        copyButton.title = "Copied"
        NSAccessibility.post(element: copyButton, notification: .announcementRequested, userInfo: [.announcement: "Copied"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.copied == ticket else { return }
            self.copyButton.title = "Copy"
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard row?.content != nil, bubble.frame.contains(convert(event.locationInWindow, from: nil)) else { return nil }
        return actions(selection: nil)
    }

    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        let range = view.selectedRange()
        return actions(selection: range.length > 0 && NSLocationInRange(charIndex, range) ? (view.string as NSString).substring(with: range) : nil)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = link as? URL { open(url) }
        return true
    }

    private func actions(selection: String?) -> NSMenu? {
        guard let content = row?.content else { return nil }
        let menu = NSMenu()
        func add(_ title: String, to menu: NSMenu, _ value: Any, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value
            menu.addItem(item)
        }
        if let selection { add("Copy Selection", to: menu, selection, #selector(copyItem)) }
        add("Copy Message", to: menu, content.source, #selector(copyItem))
        if let code = content.code { add("Copy Code", to: menu, code, #selector(copyItem)) }
        for url in content.links {
            menu.addItem(.separator())
            if content.links.count > 1 { menu.addItem(withTitle: String(url.absoluteString.prefix(60)), action: nil, keyEquivalent: "") }
            add("Open Link", to: menu, url, #selector(openItem))
            add("Copy Link", to: menu, url.absoluteString, #selector(copyItem))
        }
        return menu
    }

    @objc private func copyItem(_ item: NSMenuItem) { if let text = item.representedObject as? String { Self.copy(text) } }
    @objc private func openItem(_ item: NSMenuItem) { if let url = item.representedObject as? URL { open(url) } }

    private func open(_ url: URL) {
        guard WebLink.allows(url), !NSWorkspace.shared.open(url), let window else { return }
        let alert = NSAlert()
        alert.messageText = "This link couldn’t be opened"
        alert.informativeText = "Right-click the message and choose Copy Link, then paste it into your browser."
        alert.beginSheetModal(for: window)
    }
}
