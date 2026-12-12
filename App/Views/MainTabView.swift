import SwiftUI
import DiaryCore
import QuickLook

struct MainTabView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject private var prefs: DiaryPreferences

    init(vm: AppViewModel) {
        self.vm = vm
        self._prefs = ObservedObject(wrappedValue: vm.preferences)
    }

    private var liveLessonState: LiveLessonState? {
        guard let snap = vm.latestSnapshot, !snap.todayLessons.isEmpty else { return nil }
        let live = SharedDiarySnapshotStore.computeLiveLesson(from: snap.todayLessons)
        return live.phase == .finished ? nil : live
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $vm.activeTab) {
                ForEach(prefs.visiblePrimaryTabs) { tab in
                    Tab(tab.title, systemImage: tab.systemImage, value: tab) {
                        tabContent(for: tab)
                    }
                }

                Tab(DiaryTabID.more.title, systemImage: DiaryTabID.more.systemImage, value: DiaryTabID.more) {
                    MoreAndSettingsView(vm: vm)
                }
            }
            .adaptiveTabBarMinimize()
            .adaptiveLessonBottomAccessory(
                isEnabled: prefs.showLiveLessonAccessory && liveLessonState != nil
            ) {
                if let live = liveLessonState {
                    LiveLessonAccessoryView(live: live) {
                        vm.haptics.trigger(.navigation)
                        if prefs.isTabVisible(.schedule) {
                            vm.activeTab = .schedule
                        } else {
                            Task { await vm.toggleLiveLessonActivity() }
                        }
                    }
                }
            }
            .onChange(of: vm.activeTab) { _, _ in
                vm.haptics.trigger(.navigation)
                vm.dismissCopyToastImmediately()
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
                .padding(.vertical, 10)
                .floatingGlassCapsule(tint: .accentColor, interactive: false)
                .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
                .padding(.bottom, (prefs.showLiveLessonAccessory && liveLessonState != nil) ? 108 : 68)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.28), value: vm.copyToastText)
        .quickLookPreview($vm.downloadedPreviewURL)
        .sheet(isPresented: $vm.showPlannerModal) {
            NavigationStack {
                HomeworkPlannerView(vm: vm)
            }
            .adaptiveSheetChrome(detents: [.large])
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
            if vm.activeTab != .more && !newTabs.contains(vm.activeTab) {
                vm.activeTab = newTabs.first ?? .more
            }
        }
    }

    @ViewBuilder
    private func tabContent(for tab: DiaryTabID) -> some View {
        switch tab {
        case .diary: DiaryTabView(vm: vm)
        case .grades: GradesTabView(vm: vm)
        case .schedule: ScheduleTabView(vm: vm)
        case .food: FoodTabView(vm: vm)
        case .more: MoreAndSettingsView(vm: vm)
        }
    }
}

/// Shared toolbar menu for switching students and triggering refresh across root screens.
struct StudentHeaderToolbar: ToolbarContent {
    @ObservedObject var vm: AppViewModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if vm.students.count > 1 {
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
                        Text(vm.selectedStudent?.firstName ?? "Ученик")
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                }
                .accessibilityLabel("Выбор ученика")
            } else if let name = vm.selectedStudent?.firstName {
                Text(name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                vm.haptics.trigger(.tap)
                Task { await vm.refreshAll(forceNetwork: true) }
            } label: {
                Label("Обновить", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
                    .symbolEffect(.rotate, isActive: vm.isRefreshingAll)
            }
        }
    }
}
