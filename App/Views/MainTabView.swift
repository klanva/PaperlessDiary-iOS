import SwiftUI
import DiaryCore
import QuickLook

struct MainTabView: View {
    @Bindable var vm: AppViewModel
    @Namespace private var profileMorphNamespace

    private var bellDates: [Date] {
        SharedDiarySnapshotStore.bellBoundaryDates(from: vm.latestSnapshot?.todayLessons ?? [])
    }

    var body: some View {
        let prefs = vm.preferences
        TimelineView(.explicit(bellDates)) { context in
                let liveState = computeLive(at: context.date)

                TabView(selection: $vm.activeTab) {
                    ForEach(prefs.visiblePrimaryTabs) { tab in
                        if tab == .planner {
                            Tab(tab.title, systemImage: tab.systemImage, value: tab) {
                                HomeworkPlannerView(vm: vm, embedInNavigationStack: true, isModal: false)
                            }
                            .badge(vm.tomorrowRemainingCount)
                        } else {
                            Tab(tab.title, systemImage: tab.systemImage, value: tab) {
                                tabContent(for: tab)
                            }
                        }
                    }
                }
                .adaptiveTabBarMinimize()
                .adaptiveLessonBottomAccessory(
                    isEnabled: prefs.showLiveLessonAccessory && liveState != nil
                ) {
                    if let live = liveState {
                        LiveLessonAccessoryView(live: live) {
                            vm.openTab(.schedule, date: vm.today)
                        }
                    }
                }
            }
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
                            .lineLimit(2)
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
                        if !vm.needsSignIn {
                            Button { vm.globalBannerError = nil } label: {
                                Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.secondary)
                                    .frame(width: 36, height: 36)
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
        .animation(.spring(duration: 0.28), value: vm.copyToastText)
        .animation(.spring(duration: 0.28), value: vm.globalBannerError)
        .quickLookPreview($vm.downloadedPreviewURL)
        .sheet(item: $vm.presentedTab) { tab in
            NavigationStack {
                Group {
                    switch tab {
                    case .grades: GradesTabView(vm: vm, embedInNavigationStack: false)
                    case .schedule: ScheduleTabView(vm: vm, embedInNavigationStack: false)
                    case .food: FoodTabView(vm: vm, embedInNavigationStack: false)
                    default: EmptyView()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Готово") { vm.presentedTab = nil } }
                }
            }
            .adaptiveSheetChrome()
        }
        .sheet(isPresented: $vm.showPlannerModal) {
            NavigationStack {
                HomeworkPlannerView(vm: vm, embedInNavigationStack: false, isModal: true)
            }
            .adaptiveSheetChrome(detents: [.large])
        }
        .sheet(isPresented: $vm.showSettingsSheet) {
            MoreAndSettingsView(vm: vm)
                .adaptiveSheetChrome(detents: [.large])
                .adaptiveZoomSheetTransition(
                    sourceID: "profile_\(vm.activeTab.rawValue)",
                    in: profileMorphNamespace
                )
        }
        .alert("Вложение", isPresented: Binding(
            get: { vm.attachmentError != nil },
            set: { if !$0 { vm.attachmentError = nil } }
        )) {
            Button("ОК", role: .cancel) { vm.attachmentError = nil }
        } message: {
            Text(vm.attachmentError ?? "")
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
        .onChange(of: prefs.gradeRoundingCutoff) { _, _ in vm.publishSystemSnapshot() }
        .task(id: vm.today) {
            let midnight = vm.today.addingDays(1).toDate(hour: 0)
            try? await Task.sleep(for: .seconds(max(0, midnight.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            Task { await vm.updateSchoolDay() }
        }
    }

    private func computeLive(at date: Date) -> LiveLessonState? {
        guard let snap = vm.latestSnapshot?.forDay(CalendarDay(date: date)), !snap.todayLessons.isEmpty else { return nil }
        let live = SharedDiarySnapshotStore.computeLiveLesson(from: snap.todayLessons, now: date)
        return live.phase == .finished ? nil : live
    }

    @ViewBuilder
    private func tabContent(for tab: DiaryTabID) -> some View {
        switch tab {
        case .diary: DiaryTabView(vm: vm)
        case .planner: HomeworkPlannerView(vm: vm, embedInNavigationStack: true, isModal: false)
        case .grades: GradesTabView(vm: vm)
        case .schedule: ScheduleTabView(vm: vm)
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
                Text(vm.studentMonogram)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.accentColor)
            }
            .adaptiveZoomTransitionSource("profile_\(tab.rawValue)", in: profileMorphNamespace)
            .accessibilityLabel("Профиль и настройки")
        }
    }
}
