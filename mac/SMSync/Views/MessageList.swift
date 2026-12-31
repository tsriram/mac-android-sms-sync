import SwiftUI

/// A native table: rows are reused between conversations, and their heights are known in advance,
/// so opening a conversation and adding older messages never move what is on screen.
struct MessageList: NSViewRepresentable {
    @ObservedObject var model: ThreadModel

    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeNSView(context: Context) -> NSScrollView { context.coordinator.makeView() }
    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.update(rows: model.rows, placement: model.placement)
    }
    static func dismantleNSView(_ view: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private final class Table: NSTableView {
            var widthChanged: (() -> Void)?
            override func setFrameSize(_ size: NSSize) {
                let old = frame.width
                super.setFrameSize(size)
                if old != size.width { widthChanged?() }
            }
            // Text selection belongs to the message, not the row.
            override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { true }
        }

        private let model: ThreadModel
        private let table = Table()
        private let scroll = NSScrollView()
        private var rows: [MessageRow] = []
        private var placement: ThreadModel.Placement?
        private var layouts: [MessageRow.ID: (row: MessageRow, width: CGFloat, layout: MessageLayout)] = [:]
        private var highlighted: Int64?
        private var pinned = true
        private var measuredWidth: CGFloat = 0
        private var settledSize = NSSize.zero
        private var changing = false
        private var spare: [MessageCell] = []

        init(_ model: ThreadModel) { self.model = model }

        func makeView() -> NSScrollView {
            let column = NSTableColumn(identifier: .init("message"))
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
            table.headerView = nil
            table.style = .plain
            table.backgroundColor = .clear
            table.intercellSpacing = .zero
            table.selectionHighlightStyle = .none
            table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
            table.dataSource = self
            table.delegate = self
            table.setAccessibilityLabel("Messages")
            table.widthChanged = { [weak self] in self?.widthChanged() }
            scroll.documentView = table
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            scroll.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll.contentView)
            scroll.contentView.postsFrameChangedNotifications = true
            warmUp(14)
            return scroll
        }

        /// Makes the first screenful of cells one at a time, so the first conversation opens as fast as the rest.
        private func warmUp(_ count: Int) {
            guard count > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                guard let self, self.rows.isEmpty else { return }
                self.spare.append(MessageCell(frame: .zero))
                self.warmUp(count - 1)
            }
        }

        func update(rows updated: [MessageRow], placement target: ThreadModel.Placement) {
            if placement != target {
                placement = target
                highlighted = target.messageID
                pinned = target.messageID == nil
                rows = updated
                changing = true
                measuredWidth = MessageLayout.textWidth(in: table.bounds.width)
                table.reloadData()
                if let index = rows.firstIndex(where: { $0.messageID != nil && $0.messageID == highlighted }) { center(index) }
                else { toBottom() }
                changing = false
                widthChanged() // The table can take its width while it reloads.
                settled()
            } else if rows != updated {
                changing = true
                if pinned { apply(updated); toBottom() } else { keepingPosition { apply(updated) } }
                changing = false
                widthChanged()
                settled()
            }
        }

        /// Touches only rows that differ, which also keeps a text selection alive.
        private func apply(_ updated: [MessageRow]) {
            let old = rows
            rows = updated
            guard !old.isEmpty, !updated.isEmpty else { table.reloadData(); return }
            let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var changes = IndexSet()
            for (index, row) in updated.enumerated() where before[row.id].map({ $0 != row }) == true { changes.insert(index) }
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            table.beginUpdates()
            for change in updated.map(\.id).difference(from: old.map(\.id)) {
                switch change {
                case .remove(let offset, _, _): table.removeRows(at: [offset])
                case .insert(let offset, _, _): table.insertRows(at: [offset])
                }
            }
            table.endUpdates()
            if !changes.isEmpty {
                table.noteHeightOfRows(withIndexesChanged: changes)
                table.reloadData(forRowIndexes: changes, columnIndexes: [0])
            }
            NSAnimationContext.endGrouping()
        }

        private func keepingPosition(_ change: () -> Void) {
            let visible = table.rows(in: scroll.contentView.bounds)
            let top = scroll.contentView.bounds.minY
            let anchors = visible.length == 0 ? [] : (visible.location..<min(rows.count, visible.location + visible.length))
                .filter { rows[$0].messageID != nil }.map { (rows[$0].id, table.rect(ofRow: $0).minY - top) }
            change()
            for (id, offset) in anchors {
                guard let index = rows.firstIndex(where: { $0.id == id }) else { continue }
                move(to: table.rect(ofRow: index).minY - offset)
                return
            }
        }

        private var insets: NSEdgeInsets { scroll.contentView.contentInsets }
        private var bottomY: CGFloat { max(-insets.top, table.frame.height + insets.bottom - scroll.contentView.bounds.height) }
        private func toBottom() { table.layoutSubtreeIfNeeded(); move(to: bottomY) }
        private func center(_ row: Int) {
            let rect = table.rect(ofRow: row)
            move(to: rect.midY - scroll.contentView.bounds.height / 2)
        }
        private func move(to y: CGFloat) {
            let limited = min(max(y, -insets.top), bottomY)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: limited))
            scroll.reflectScrolledClipView(scroll.contentView)
        }

        private func widthChanged() {
            guard !rows.isEmpty, !changing else { return }
            changing = true
            let width = MessageLayout.textWidth(in: table.bounds.width)
            // Bubbles stop growing at a comfortable reading width, so most resizing measures nothing.
            if measuredWidth != width {
                measuredWidth = width
                let update = { self.table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<self.rows.count)); self.refreshVisible() }
                NSAnimationContext.beginGrouping()
                NSAnimationContext.current.duration = 0
                if pinned { update(); toBottom() } else { keepingPosition(update) }
                NSAnimationContext.endGrouping()
            }
            changing = false
        }

        private func refreshVisible() {
            table.enumerateAvailableRowViews { view, index in
                guard index >= 0, index < self.rows.count, let cell = view.view(atColumn: 0) as? MessageCell else { return }
                cell.show(self.rows[index], layout: self.layout(index), highlighted: self.rows[index].messageID == self.highlighted && self.highlighted != nil)
            }
        }

        /// Resizing also moves the visible area. That is not the reader leaving the end.
        @objc private func resized() { scrolled() }
        @objc private func scrolled() {
            guard !changing else { return }
            let size = NSSize(width: scroll.contentView.bounds.height, height: table.frame.height)
            if size != settledSize, pinned, !rows.isEmpty {
                changing = true
                toBottom()
                changing = false
            }
            settled()
        }

        private func settled() {
            guard !rows.isEmpty else { return }
            let bounds = scroll.contentView.bounds
            settledSize = NSSize(width: bounds.height, height: table.frame.height)
            pinned = bounds.minY >= bottomY - 24
            let model = model, atEnd = pinned
            let nearTop = bounds.minY < bounds.height, nearBottom = bottomY - bounds.minY < bounds.height
            // Not during a SwiftUI update, which must not publish changes.
            DispatchQueue.main.async {
                if model.atBottom != atEnd { model.atBottom = atEnd }
                if nearTop { model.loadOlder() }
                if nearBottom { model.loadNewer() }
            }
        }

        private func layout(_ index: Int) -> MessageLayout {
            let row = rows[index], width = measuredWidth
            if let known = layouts[row.id], known.width == width, known.row == row { return known.layout }
            if layouts.count > 2_000 { layouts.removeAll() }
            let layout = MessageLayout(row: row, textWidth: width)
            layouts[row.id] = (row, width, layout)
            return layout
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { layout(row).height }
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier("message")
            let cell = tableView.makeView(withIdentifier: id, owner: nil) as? MessageCell ?? spare.popLast() ?? MessageCell(frame: .zero)
            cell.identifier = id
            cell.show(rows[row], layout: layout(row), highlighted: highlighted != nil && rows[row].messageID == highlighted)
            return cell
        }
    }
}
