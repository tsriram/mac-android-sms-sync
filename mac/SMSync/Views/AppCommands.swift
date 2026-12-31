import SwiftUI

/// Every action is in the menu bar, with the shortcuts other Mac apps use.
struct AppCommands: Commands {
    @ObservedObject var viewModel: SyncViewModel
    @ObservedObject var reader: ReaderState
    @ObservedObject var thread: ThreadModel
    @ObservedObject private var database = SMSDatabase.shared

    private var reading: Bool { !viewModel.showSetup }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { SettingsWindow.shared.show() }.keyboardShortcut(",")
        }
        CommandGroup(after: .pasteboard) {
            Button("Copy Latest Code") {
                if let latest = LatestCode.find(in: current, now: Date()) { MessageCell.copy(latest.code) } else { NSSound.beep() }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .textEditing) {
            Button("Find") { MainWindowController.shared.show(); reader.focusSearch() }.keyboardShortcut("f").disabled(!reading)
        }
        SidebarCommands()
        CommandGroup(before: .sidebar) {
            Button("Make Text Bigger") { thread.setFontSize(thread.fontSize + 1) }.keyboardShortcut("+")
                .disabled(thread.fontSize >= ThreadModel.sizes.upperBound)
            Button("Make Text Smaller") { thread.setFontSize(thread.fontSize - 1) }.keyboardShortcut("-")
                .disabled(thread.fontSize <= ThreadModel.sizes.lowerBound)
            Button("Default Text Size") { thread.setFontSize(ThreadModel.defaultSize) }.disabled(thread.fontSize == ThreadModel.defaultSize)
            Divider()
        }
        CommandMenu("Conversation") {
            Button(reader.showsDetails ? "Hide Details" : "Show Details") { reader.showsDetails.toggle() }.keyboardShortcut("i")
                .disabled(reader.conversationID == nil || !reading)
            Button("Go to Latest Message") { thread.jumpToLatest() }.keyboardShortcut(.downArrow)
                .disabled(reader.conversationID == nil || !reading)
            Divider()
            Button("Next Conversation") { reader.chooseAdjacent(1) }.keyboardShortcut("]").disabled(!reading)
            Button("Previous Conversation") { reader.chooseAdjacent(-1) }.keyboardShortcut("[").disabled(!reading)
            Divider()
            Button("Mark as Read") { if let conversation = reader.conversation { reader.markRead(conversation) } }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled((reader.conversation?.unreadCount ?? 0) == 0)
            Button("Mark All as Read") {
                if let phone = viewModel.pairedDeviceID { Task { try? await database.markAllRead(deviceID: phone) } }
            }
            .disabled(database.conversations.unread(from: viewModel.pairedDeviceID) == 0)
        }
        CommandMenu("Phone") {
            Button("Check for New Texts") { viewModel.syncNow() }.keyboardShortcut("r")
                .disabled(viewModel.pairedDeviceID == nil || !viewModel.canSync)
            Button(viewModel.canPause || viewModel.pairedDeviceID == nil ? "Pause" : "Resume") {
                if viewModel.canPause { viewModel.pauseSync() } else { viewModel.syncNow() }
            }
            .disabled(viewModel.pairedDeviceID == nil || !viewModel.canPause && !viewModel.canSync)
            Divider()
            Button("Connect Phone…") { viewModel.beginSetup(); MainWindowController.shared.show() }
                .disabled(viewModel.pairedDeviceID != nil || viewModel.maintenanceBlocked)
        }
        CommandGroup(before: .windowList) {
            Button("Show Messages") { MainWindowController.shared.show() }.keyboardShortcut("0")
        }
        CommandGroup(replacing: .help) {
            Button("Can’t Reach Your Phone?") { reader.showHelp() }.disabled(viewModel.pairedDeviceID == nil)
            Button("Copy Technical Details") { MessageCell.copy(viewModel.technicalDetails) }
        }
    }

    private var current: [Conversation] { database.conversations.filter { $0.deviceID == viewModel.pairedDeviceID } }
}
