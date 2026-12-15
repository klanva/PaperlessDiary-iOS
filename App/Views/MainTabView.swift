import SwiftUI
import DiaryCore

struct MainTabView: View {
    @Bindable var vm: AppViewModel
    @Namespace private var profileMorphNamespace
    @State private var auxiliaryPath: [GradeDestination] = []

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private struct BellSchedule: Equatable {
        let today: CalendarDay
        let lessons: [SharedLessonSlot]
        let active: Bool
    }

    private var showsBellPanel: Bool {
        vm.preferences.showLiveLessonAccessory && vm.presentedTab == nil
            && vm.activeTab == .diary && vm.diaryViewMode == .day && vm.selectedDiaryDate == vm.today
    }

    var body: some View {
        let prefs = vm.preferences
        let schedule = BellSchedule(today: vm.today, lessons: vm.latestSnapshot?.todayLessons ?? [], active: scenePhase == .active)
        let live = vm.liveLesson
        TabView(selection: $vm.activeTab) {
            ForEach(prefs.visiblePrimaryTabs) { tab in
                Tab(tab.title, systemImage: tab.systemImage, value: tab) {
                    tabContent(for: tab)
                }
            }
        }
        // A detail stack belongs to one pupil, even when its tab is in the background.
        .id(vm.selectedStudent?.educationId)
        .adaptiveTabBarMinimize()
        .adaptiveLessonBottomAccessory(isEnabled: showsBellPanel && live?.showsAccessory == true) {
            if let live {
                LiveLessonAccessoryView(live: live) { vm.openTab(.schedule, date: vm.today) }
            }
        }
        .task(id: schedule) { if schedule.active { await vm.followBells() } }
        .onChange(of: vm.activeTab) { _, _ in
            vm.haptics.trigger(.navigation)
            vm.dismissCopyToastImmediately()
        }
        .environment(\.profileMorphNamespace, profileMorphNamespace)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 8) {
                if let err = vm.globalBannerError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button(vm.needsSignIn ? "Войти" : "Повторить") {
                            vm.haptics.trigger(.tap)
                            Task {
                                if vm.needsSignIn { await vm.logout() }
                                else { await vm.refreshAll(forceNetwork: true) }
                            }
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .frame(minHeight: 44)
                        if !vm.needsSignIn {
                            Button { vm.globalBannerError = nil } label: {
                                Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.secondary)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel("Закрыть")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .floatingGlassRounded(cornerRadius: 18, interactive: false)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let toast = vm.copyToastText {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.footnote.weight(.semibold))
                        Text(toast)
                            .font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .floatingGlassCapsule(tint: .accentColor, interactive: false)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.vertical, vm.globalBannerError != nil || vm.copyToastText != nil ? 4 : 0)
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.28), value: vm.copyToastText)
        .animation(reduceMotion ? nil : .spring(duration: 0.28), value: vm.globalBannerError)
        .sheet(item: $vm.presentedTab) { tab in
            NavigationStack(path: tab == .grades ? $vm.gradePath : $auxiliaryPath) {
                Group {
                    switch tab {
                    case .grades: GradesTabView(vm: vm, embedInNavigationStack: false)
                    case .schedule: ScheduleTabView(vm: vm, embedInNavigationStack: false)
                    case .food: FoodTabView(vm: vm, embedInNavigationStack: false)
                    case .diary: DiaryTabView(vm: vm, embedInNavigationStack: false)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Готово") { vm.presentedTab = nil } }
                }
            }
            .adaptiveSheetChrome()
        }
        .sheet(isPresented: $vm.showGatewayHistory) {
            GatewayHistoryView(vm: vm)
                .adaptiveSheetChrome(detents: [.medium, .large])
        }
        .sheet(isPresented: $vm.showSettingsSheet) {
            MoreAndSettingsView(vm: vm)
                .adaptiveSheetChrome(detents: [.large])
                .adaptiveZoomSheetTransition(
                    sourceID: "profile_\(vm.activeTab.rawValue)",
                    in: profileMorphNamespace
                )
        }
        .onChange(of: prefs.visiblePrimaryTabs) { _, newTabs in
            if !newTabs.contains(vm.activeTab) {
                vm.activeTab = newTabs.first ?? .diary
            }
        }
        .onChange(of: prefs.isTransferHwEnabled) { _, enabled in
            vm.haptics.trigger(enabled ? .toggleOn : .toggleOff)
            Task { await vm.rebuildHomeworkAndSchedule() }
        }
        .onChange(of: prefs.isUsedWeight) { _, enabled in
            vm.haptics.trigger(enabled ? .toggleOn : .toggleOff)
            vm.publishSystemSnapshot(reindexSpotlight: true)
        }
        .task(id: prefs.gradeRoundingCutoff) {
            // Update the visible forecast immediately and coalesce widget writes during a drag.
            guard let current = vm.latestSnapshot, current.gradeCutoff != prefs.gradeRoundingCutoff else { return }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard !Task.isCancelled, vm.latestSnapshot?.gradeCutoff != prefs.gradeRoundingCutoff else { return }
            vm.publishSystemSnapshot()
        }
    }

    @ViewBuilder
    private func tabContent(for tab: DiaryTabID) -> some View {
        switch tab {
        case .diary: DiaryTabView(vm: vm)
        case .schedule: ScheduleTabView(vm: vm)
        case .grades: GradesTabView(vm: vm)
        case .food: FoodTabView(vm: vm)
        }
    }
}

/// Apple Health / App Store-style profile monogram button seated directly inside the native
/// iOS 26/27 Liquid Glass toolbar platter, plus optional multi-student switcher.
struct StudentHeaderToolbar: ToolbarContent {
    let vm: AppViewModel
    var tab: DiaryTabID = .diary
    @Environment(\.profileMorphNamespace) private var profileMorphNamespace

    var body: some ToolbarContent {
        if vm.students.count > 1 {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    ForEach(vm.students) { student in
                        Button {
                            Task { await vm.selectStudent(student) }
                        } label: {
                            if student.educationId == vm.selectedStudent?.educationId {
                                Label(student.shortName, systemImage: "checkmark")
                            } else {
                                Text(student.shortName)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(vm.studentMonogram)
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                }
                .accessibilityLabel("Выбор ученика")
            }
        }

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                vm.haptics.trigger(.tap)
                vm.showSettingsSheet = true
            } label: {
                Image(systemName: "person.crop.circle")
            }
            .adaptiveZoomTransitionSource("profile_\(tab.rawValue)", in: profileMorphNamespace)
            .accessibilityLabel("Профиль и настройки")
        }
    }
}
