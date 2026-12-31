import AppKit
import Combine

/// The menu bar menu: what needs attention, the latest code, what is new, then the commands.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let viewModel: SyncViewModel
    private let database = SMSDatabase.shared
    private var updates: AnyCancellable?

    init(viewModel: SyncViewModel) {
        self.viewModel = viewModel
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild(now: Date()) }

    /// A code can arrive while the menu is open. Nothing else is worth moving items under the pointer.
    func menuWillOpen(_ menu: NSMenu) {
        updates = database.$conversations.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, self.menu.highlightedItem == nil else { return }
            self.rebuild(now: Date())
        }
    }
    func menuDidClose(_ menu: NSMenu) { updates = nil }

    func rebuild(now: Date) {
        menu.removeAllItems()
        let phone = viewModel.pairedDeviceID
        let conversations = database.conversations.filter { $0.deviceID == phone }

        if database.storageError != nil || viewModel.maintenanceError != nil || viewModel.pendingRemoval != nil {
            add("SMSync needs your attention", detail: "Open SMSync to choose what to do.", symbol: "exclamationmark.triangle") { MainWindowController.shared.show() }
            menu.addItem(.separator())
        } else if let problem = viewModel.problem {
            add(problem.title, detail: "\(problem.fixTitle)", symbol: problem.isProblem ? "exclamationmark.triangle" : problem.fix == .resume ? "pause.circle" : "iphone") { [viewModel] in
                viewModel.fix(problem)
            }
            menu.addItem(.separator())
        }

        let latest = LatestCode.find(in: conversations, now: now)
        if let latest {
            let item = add("Copy \(latest.code)", detail: "\(name(latest.conversation)), \(ago(latest.conversation.lastMessageDate, now))", symbol: "doc.on.doc", large: true) {
                MessageCell.copy(latest.code)
            }
            item.setAccessibilityLabel("Copy code \(latest.code) from \(name(latest.conversation))")
            menu.addItem(.separator())
        }
        let recent = conversations.lazy.filter { $0.id != latest?.conversation.id }.prefix(3)
        for conversation in recent {
            add(short(name(conversation), 30), detail: short(conversation.preview, 44), symbol: conversation.unreadCount > 0 ? "circle.fill" : nil, dot: true) { [viewModel] in
                viewModel.leaveSetup()
                viewModel.requestedConversation = conversation.id
                MainWindowController.shared.show()
            }.setAccessibilityLabel("\(name(conversation)), \(conversation.unreadCount > 0 ? "unread, " : "")\(conversation.preview)")
        }
        if !recent.isEmpty { menu.addItem(.separator()) }

        if phone == nil, database.conversations.isEmpty {
            add("Connect Phone…") { [viewModel] in viewModel.beginSetup(); MainWindowController.shared.show() }
        } else {
            add("Open SMSync") { MainWindowController.shared.show() }
        }
        if let phone {
            if conversations.unread(from: phone) > 0 {
                add("Mark All as Read") { [database] in Task { try? await database.markAllRead(deviceID: phone) } }
            }
            if viewModel.canPause {
                add("Check for New Texts") { [viewModel] in viewModel.syncNow() }.isEnabled = viewModel.canSync
                add("Pause") { [viewModel] in viewModel.pauseSync() }
            } else if viewModel.problem?.fix != .resume {
                add("Resume") { [viewModel] in viewModel.syncNow() }.isEnabled = viewModel.canSync
            }
        }
        menu.addItem(.separator())
        add("Settings…", key: ",") { SettingsWindow.shared.show() }
        add("Quit SMSync", key: "q") { NSApp.terminate(nil) }
        if viewModel.problem == nil {
            menu.addItem(.separator())
            add(viewModel.statusLine) {}.isEnabled = false
        }
    }

    private func name(_ conversation: Conversation) -> String {
        ContactResolver.shared.displayName(for: conversation.contactName, deviceID: conversation.deviceID)
    }
    private func short(_ text: String, _ limit: Int) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        return line.count > limit ? line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…" : line
    }
    private func ago(_ date: Date, _ now: Date) -> String {
        now.timeIntervalSince(date) < 60 ? "just now" : RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
    }

    @discardableResult
    private func add(_ title: String, detail: String? = nil, symbol: String? = nil, dot: Bool = false, large: Bool = false,
                     key: String = "", action: @escaping () -> Void) -> NSMenuItem {
        let item = ActionItem(title: title, key: key, action: action)
        if let detail {
            let text = NSMutableAttributedString(string: title, attributes: [
                .font: large ? NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold) : NSFont.menuFont(ofSize: 0)])
            text.append(NSAttributedString(string: "\n" + detail, attributes: [
                .font: NSFont.menuFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
            item.attributedTitle = text
        }
        if dot {
            // Read conversations keep the same space, so names line up.
            let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
                if symbol != nil { ReaderTheme.linkColor.setFill(); NSBezierPath(ovalIn: rect).fill() }
                return true
            }
            item.image = image
        } else if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(item)
        return item
    }
}

private final class ActionItem: NSMenuItem {
    private let perform: () -> Void
    init(title: String, key: String, action: @escaping () -> Void) {
        perform = action
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func run() { perform() }
}
