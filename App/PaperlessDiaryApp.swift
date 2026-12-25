import SwiftUI
import DiaryCore
#if canImport(UIKit)
import UIKit
#endif
#if canImport(CoreSpotlight)
import CoreSpotlight
#endif

extension Notification.Name {
    static let diaryQuickActionTriggered = Notification.Name("DiaryQuickActionTriggered")
}

#if canImport(UIKit)
final class DiaryAppDelegate: NSObject, UIApplicationDelegate {
    static var pendingQuickActionType: String?

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if let shortcut = options.shortcutItem {
            Self.pendingQuickActionType = shortcut.type
        }
        let config = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        config.delegateClass = DiarySceneDelegate.self
        return config
    }
}

final class DiarySceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        DiaryAppDelegate.pendingQuickActionType = shortcutItem.type
        NotificationCenter.default.post(name: .diaryQuickActionTriggered, object: shortcutItem.type)
        completionHandler(true)
    }
}
#endif

@main
struct PaperlessDiaryApp: App {
#if canImport(UIKit)
    @UIApplicationDelegateAdaptor(DiaryAppDelegate.self) private var appDelegate
#endif
    @State private var vm = AppViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootContainerView(vm: vm)
#if targetEnvironment(simulator)
                .preferredColorScheme(ProcessInfo.processInfo.environment["DIARY_PREVIEW"] == "live" ? .dark : nil)
#endif
                .environment(vm)
                .environment(\.locale, Locale(identifier: "ru_RU"))
                .task {
                    await vm.bootstrap()
                    processPendingQuickActionIfAny()
                }
                .onOpenURL { url in
                    vm.handleDeepLink(url)
                }
                .onReceive(NotificationCenter.default.publisher(for: .diaryQuickActionTriggered)) { note in
                    if let actionType = note.object as? String {
#if canImport(UIKit)
                        DiaryAppDelegate.pendingQuickActionType = nil
#endif
                        vm.handleQuickAction(type: actionType)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        Task {
                            await vm.resumeSchoolDay()
                        }
                        vm.syncPendingWidgetOverridesIfNeeded()
                        vm.consumePendingRouteIfNeeded()
                        vm.liveActivity.syncStatus()
                        processPendingQuickActionIfAny()
                        if vm.biometricLock.isLocked {
                            Task { await vm.biometricLock.authenticate() }
                        }
                    case .background:
                        vm.scheduleNextSchoolRefresh()
                        vm.biometricLock.lockIfEnabled(enabled: vm.isAuthenticated && vm.preferences.biometricLockEnabled)
                    default:
                        break
                    }
                }
#if canImport(CoreSpotlight)
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let uid = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                       let url = URL(string: uid) {
                        vm.handleDeepLink(url)
                    }
                }
#endif
        }
        .backgroundTask(.appRefresh(DiaryNotificationManager.backgroundRefreshTaskID)) {
            await vm.performBackgroundRefresh()
        }
    }

    private func processPendingQuickActionIfAny() {
#if canImport(UIKit)
        if let pending = DiaryAppDelegate.pendingQuickActionType {
            DiaryAppDelegate.pendingQuickActionType = nil
            vm.handleQuickAction(type: pending)
        }
#endif
    }
}

private struct RootContainerView: View {
    let vm: AppViewModel
    @State private var showAccountExit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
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
                    Group {
                        if let student = vm.selectedStudent {
                            // This resets every tab and open detail when the pupil changes.
                            MainTabView(vm: vm)
                                .id(student.educationId)
                        } else if let problem = vm.globalBannerError {
                            ContentUnavailableView {
                                Label(vm.needsSignIn ? "Нужно войти снова" : "Профиль недоступен",
                                      systemImage: vm.needsSignIn ? "person.crop.circle" : "wifi.exclamationmark")
                            } description: {
                                Text(problem)
                            } actions: {
                                Button(vm.needsSignIn ? "Войти" : "Повторить") {
                                    Task {
                                        if vm.needsSignIn { await vm.logout() } else { await vm.refreshAll() }
                                    }
                                }.adaptiveGlassButton(prominent: true)
                                if !vm.needsSignIn {
                                    Button("Выйти из аккаунта", role: .destructive) { showAccountExit = true }
                                }
                            }
                            .alert("Выйти из аккаунта?", isPresented: $showAccountExit) {
                                Button("Выйти", role: .destructive) { Task { await vm.logout() } }
                                Button("Отмена", role: .cancel) {}
                            } message: {
                                Text("Сохранённые данные дневника будут удалены с этого устройства.")
                            }
                        } else {
                            ProgressView("Загрузка профиля…")
                        }
                    }
                    .allowsHitTesting(!vm.biometricLock.isLocked)
                    .accessibilityHidden(vm.biometricLock.isLocked)
                } else {
                    LoginView(vm: vm)
                }
            }

            if vm.biometricLock.isLocked {
                BiometricLockOverlayView(lockManager: vm.biometricLock, haptics: vm.haptics)
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .tint(vm.preferences.accentTheme.color)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: vm.biometricLock.isLocked)
    }
}

private struct BiometricLockOverlayView: View {
    let lockManager: BiometricLockManager
    let haptics: HapticsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 84, height: 84)
                Image(systemName: lockManager.biometryDisplayName == "Touch ID" ? "touchid" : "lock.shield.fill")
                    .font(.system(size: 38, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .symbolEffect(.pulse, isActive: lockManager.isLocked && !reduceMotion)
            }

            VStack(spacing: 6) {
                Text("Дневник защищён")
                    .font(.title3.bold())
                Text("Подтвердите личность через \(lockManager.biometryDisplayName)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let err = lockManager.authError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            Button {
                haptics.trigger(.confirm)
                Task { await lockManager.authenticate() }
            } label: {
                Label("Разблокировать", systemImage: "lock.open.fill")
                    .fontWeight(.semibold)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
            .adaptiveGlassButton(prominent: true)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}
