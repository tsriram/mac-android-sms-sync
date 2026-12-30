import SwiftUI

/// At most one notice, with one button. Routine activity belongs in the status line.
struct ProblemBanner: View {
    @ObservedObject var viewModel: SyncViewModel
    /// Puts the button below the text, for the narrow menu.
    var compact = false
    @State private var confirmRemove = false
    @State private var showsHelp = false
    @AppStorage("codes.dismissedDevice") private var codesDismissedFor = ""

    var body: some View {
        if let removal = viewModel.pendingRemoval {
            removalNotice(removal)
        } else if let problem = viewModel.problem {
            notice(problem.title, problem.detail, icon: problem.isProblem ? "exclamationmark.triangle" : problem.fix == .resume ? "pause.circle" : "iphone", warns: problem.isProblem) {
                Button(problem.fixTitle) {
                    if problem.fix == .help { showsHelp = true } else { viewModel.fix(problem) }
                }
                .popover(isPresented: $showsHelp) { PhoneHelpView(viewModel: viewModel) }
            }
        } else if viewModel.codesDelayed, !viewModel.showSetup, let phone = viewModel.pairedDeviceID, codesDismissedFor != phone {
            codesNotice(phone)
        }
    }

    private func codesNotice(_ phone: String) -> some View {
        var detail = "Android holds them back for up to three hours. On your phone, open SMSync and tap Login codes."
        switch viewModel.companionAdvertiser.state {
        case .failed(let message): detail = message
        case .visible, .starting: detail = "Your phone is looking for this Mac. Keep them close together, and tap Allow on your phone."
        case .idle: break
        }
        return notice("Login codes arrive late", detail, icon: "clock", warns: false) {
            Button("Not Now") { codesDismissedFor = phone }
        }
    }

    private func notice<Action: View>(_ title: String, _ detail: String, icon: String, warns: Bool,
                                      @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: compact ? .top : .center, spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(warns ? Color.orange : ReaderTheme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.bold())
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if compact { action().padding(.top, 6) }
            }
            Spacer(minLength: compact ? 0 : 8)
            if !compact { action() }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(warns ? ReaderTheme.attentionWash : ReaderTheme.accentWash, ignoresSafeAreaEdges: [])
    }

    private func removalNotice(_ removal: SyncViewModel.PendingRemoval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Many messages are missing from your phone", systemImage: "exclamationmark.triangle")
                .font(.headline)
            Text("At least \(removal.removed.formatted()) of \(removal.saved.formatted()) saved messages are no longer listed by your phone. If you didn’t delete them, the phone may be having a temporary problem. Sync is paused and these messages are still on this Mac.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack { removalButtons }
                VStack(alignment: .leading) { removalButtons }
            }
            .disabled(!viewModel.canSync)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .alert("Remove these messages from this Mac?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { viewModel.resolveRemoval(keepOnMac: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every saved message that this phone no longer lists will be permanently removed from this Mac.")
        }
    }

    @ViewBuilder private var removalButtons: some View {
        Button("Check Again") { viewModel.syncNow() }
        Button("Keep as Archive") { viewModel.resolveRemoval(keepOnMac: true) }
            .help("Keep these messages on this Mac as archived conversations and continue syncing")
        Button("Remove from Mac…", role: .destructive) { confirmRemove = true }
    }
}
