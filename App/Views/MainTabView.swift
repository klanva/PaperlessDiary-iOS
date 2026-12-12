import SwiftUI
import DiaryCore
import QuickLook

struct MainTabView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $vm.activeTab) {
                ForEach(vm.preferences.visiblePrimaryTabs) { tab in
                    tabContent(for: tab)
                        .tabItem {
                            Label(tab.title, systemImage: tab.systemImage)
                        }
                        .tag(tab)
                }

                MoreAndSettingsView(vm: vm)
                    .tabItem {
                        Label(DiaryTabID.more.title, systemImage: DiaryTabID.more.systemImage)
                    }
                    .tag(DiaryTabID.more)
            }
            .onChange(of: vm.activeTab) { _, _ in
                vm.haptics.trigger(.navigation)
                vm.dismissCopyToastImmediately()
            }

            if let toast = vm.copyToastText {
                HStack(spacing: 8) {
                    Image(systemName: "doc.on.doc.fill")
                        .font(.footnote.weight(.semibold))
                    Text(toast)
                        .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.accentColor.gradient, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                .padding(.bottom, 64)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.25), value: vm.copyToastText)
        .quickLookPreview($vm.downloadedPreviewURL)
        .alert("Вложение", isPresented: Binding(
            get: { vm.attachmentError != nil },
            set: { if !$0 { vm.attachmentError = nil } }
        )) {
            Button("ОК", role: .cancel) { vm.attachmentError = nil }
        } message: {
            Text(vm.attachmentError ?? "")
        }
        .onChange(of: vm.preferences.visiblePrimaryTabs) { _, newTabs in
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
                    .background(Color(.secondarySystemFill), in: Capsule())
                }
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
                if vm.isRefreshingAll {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
    }
}
