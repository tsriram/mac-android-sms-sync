import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var viewModel: SyncViewModel

    var body: some View {
        Group {
            if viewModel.showSetup { OnboardingView(viewModel: viewModel) }
            else { MainWindowView(viewModel: viewModel) }
        }
            .background(MainWindowRegistration())
            .alert("Something went wrong", isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })) {
                Button("OK") { viewModel.errorMessage = nil }
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
    }
}
