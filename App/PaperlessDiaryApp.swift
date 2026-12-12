import SwiftUI

@main
struct PaperlessDiaryApp: App {
    @StateObject private var vm = AppViewModel()

    var body: some Scene {
        WindowGroup {
            RootContainerView(vm: vm)
                .task {
                    await vm.bootstrap()
                }
        }
    }
}

private struct RootContainerView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        Group {
            if vm.isLoadingSession {
                VStack(spacing: 14) {
                    ProgressView()
                    Text("Загрузка дневника…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
            } else if vm.isAuthenticated {
                MainTabView(vm: vm)
            } else {
                LoginView(vm: vm)
            }
        }
    }
}
