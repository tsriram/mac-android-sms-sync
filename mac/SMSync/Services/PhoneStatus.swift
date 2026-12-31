import SwiftUI

/// The one thing worth telling the user about, with the one thing that helps.
struct PhoneProblem: Equatable {
    enum Fix: Equatable { case connect, resume, retry, help }
    let title: String
    let detail: String
    let fix: Fix
    var isProblem = true

    var fixTitle: String {
        switch fix {
        case .connect: return isProblem ? "Connect Again" : "Connect Phone"
        case .resume: return "Resume"
        case .retry: return "Try Again"
        case .help: return "Help Me Fix It"
        }
    }
}

extension SyncViewModel {
    var phoneName: String { deviceName ?? pairedPhone?.name ?? "Your phone" }

    /// Storage trouble and a large disappearance have their own notices, which ask their own questions.
    var problem: PhoneProblem? {
        guard pairingOffer == nil, pendingRemoval == nil else { return nil }
        if removedByPhone {
            return .init(title: "Your phone removed this Mac", detail: "Your saved messages are still here. Connect again to get new ones.", fix: .connect)
        }
        guard !maintenanceBlocked, !isRevokingAccess, !isClearingHistory else { return nil }
        guard pairedDeviceID != nil else {
            // Setup explains itself; saved messages without a phone would otherwise just stop growing.
            guard !showSetup, SMSDatabase.shared.isReady, !SMSDatabase.shared.conversations.isEmpty else { return nil }
            return .init(title: "No phone connected", detail: "Your saved messages are here. Connect your phone to get new ones.", fix: .connect, isProblem: false)
        }
        if let phone = repairCandidate {
            return .init(title: "Did you reset your phone?",
                detail: "\(phone.name) has SMSync, but not the copy you connected. If it’s yours, connect it again. Your saved messages stay.", fix: .connect)
        }
        switch connectionState {
        case .disconnected:
            return .init(title: "Paused", detail: "New texts arrive after you resume. Nothing is lost.", fix: .resume, isProblem: false)
        case .error(let message):
            return .init(title: "\(phoneName) needs attention", detail: message, fix: .retry)
        case .recovering, .discovering, .connecting:
            guard phoneUnreachable else { return nil }
            if let networkNotice { return .init(title: "Can’t look for your phone", detail: networkNotice, fix: .retry) }
            return .init(title: "Can’t reach your phone", detail: "It’s probably off this Wi-Fi. New texts catch up by themselves.", fix: .help)
        default: return nil
        }
    }

    /// One short line for the sidebar, menu, and settings.
    var statusLine: String {
        if isRevokingAccess { return "Removing your phone…" }
        if isClearingHistory { return "Deleting messages…" }
        guard pairedDeviceID != nil else { return pairingOffer == nil ? "No phone connected" : "Waiting for your phone" }
        switch connectionState {
        case .connected, .polling: return "\(phoneName) is connected"
        case .syncing: return importProgress == nil ? "Checking for new texts…" : "Copying messages…"
        case .disconnected: return "Paused"
        case .error: return "Needs attention"
        case .pairing: return "Waiting for your phone"
        default: return phoneUnreachable ? "\(phoneName) is out of reach" : "Connecting to \(phoneName)…"
        }
    }

    var statusColor: Color {
        guard pairedDeviceID != nil else { return .gray }
        switch connectionState {
        case .connected, .polling, .syncing: return .green
        case .disconnected: return .gray
        case .error: return .orange
        default: return phoneUnreachable ? .orange : .gray
        }
    }

    func fix(_ problem: PhoneProblem) {
        switch problem.fix {
        case .connect:
            if repairCandidate != nil { pairAgain() } else { beginSetup() }
            MainWindowController.shared.show()
        case .resume, .retry: syncNow()
        case .help: ReaderState.shared.showHelp()
        }
    }

    /// For a support request: no messages, names, or numbers.
    var technicalDetails: String {
        var lines = ["SMSync \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development build")",
                     "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", "Status: \(statusLine)"]
        if let phone = pairedPhone {
            lines.append("Phone identity: \(phone.id)")
            if let host = phone.lastKnownHost { lines.append("Phone address: \(host):\(phone.port)") }
        }
        lines.append("Messages: \(messagesSynced)")
        lines.append("Last complete check: \(lastSyncDate.map { ISO8601DateFormatter().string(from: $0) } ?? "never")")
        if pairingUsesFileStorage { lines.append("Test build: the connection is kept in a file.") }
        return lines.joined(separator: "\n")
    }
}
