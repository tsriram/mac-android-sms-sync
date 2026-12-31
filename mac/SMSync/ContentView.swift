import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var viewModel: SyncViewModel
    @ObservedObject private var reader = ReaderState.shared

    var body: some View {
        Group {
            if viewModel.showSetup { OnboardingView(viewModel: viewModel) }
            else { MainWindowView(viewModel: viewModel) }
        }
            .background(MainWindowRegistration())
            .sheet(isPresented: $reader.showsHelp) {
                VStack(spacing: 0) {
                    PhoneHelpView(viewModel: viewModel)
                    HStack { Spacer(); Button("Done") { reader.showsHelp = false }.keyboardShortcut(.defaultAction) }
                        .padding([.horizontal, .bottom], 20)
                }
            }
            .alert("Something went wrong", isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })) {
                Button("OK") { viewModel.errorMessage = nil }
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
    }
}
