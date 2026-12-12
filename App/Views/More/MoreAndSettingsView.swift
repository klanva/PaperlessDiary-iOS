import SwiftUI
import DiaryCore

struct MoreAndSettingsView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var prefs: DiaryPreferences

    @State private var showPlanner = false
    @State private var showLogoutAlert = false

    init(vm: AppViewModel) {
        self.vm = vm
        self._prefs = ObservedObject(wrappedValue: vm.preferences)
    }

    private var hiddenTabs: [DiaryTabID] {
        DiaryTabID.allCases.filter { $0.canHide && !prefs.isTabVisible($0) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let student = vm.selectedStudent {
                    Section("Ученик") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(student.fullName)
                                .font(.headline)
                            Text("\(student.groupName) · \(student.institutionName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section("Инструменты") {
                    NavigationLink {
                        HomeworkPlannerView(vm: vm)
                    } label: {
                        Label("План ДЗ", systemImage: "checklist")
                    }

                    NavigationLink {
                        SubjectHistoryView(vm: vm)
                            .navigationTitle("По предметам")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("История по предметам", systemImage: "books.vertical")
                    }
                }

                if !hiddenTabs.isEmpty {
                    Section("Скрытые разделы") {
                        ForEach(hiddenTabs) { tab in
                            NavigationLink {
                                hiddenDestinationView(tab)
                            } label: {
                                Label(tab.title, systemImage: tab.systemImage)
                            }
                        }
                    }
                }

                Section("Дневник и оценки") {
                    Toggle("ДЗ на следующий урок", isOn: Binding(
                        get: { prefs.isTransferHwEnabled },
                        set: { newValue in
                            vm.haptics.trigger(.toggle)
                            prefs.isTransferHwEnabled = newValue
                            vm.rebuildHomeworkAndSchedule()
                        }
                    ))

                    Toggle("Вес оценок в среднем", isOn: Binding(
                        get: { prefs.isUsedWeight },
                        set: { newValue in
                            vm.haptics.trigger(.toggle)
                            prefs.isUsedWeight = newValue
                        }
                    ))

                    Toggle("Подсветка оценок цветом", isOn: Binding(
                        get: { prefs.highlightMarks },
                        set: { newValue in
                            vm.haptics.trigger(.toggle)
                            prefs.highlightMarks = newValue
                        }
                    ))

                    Toggle("Всплывашка «ДЗ скопировано»", isOn: Binding(
                        get: { prefs.showCopyToast },
                        set: { newValue in
                            vm.haptics.trigger(.toggle)
                            prefs.showCopyToast = newValue
                        }
                    ))

                    Picker("Выполненные в плане", selection: $prefs.completedTaskBehavior) {
                        ForEach(CompletedTaskBehavior.allCases) { b in
                            Text(b.title).tag(b)
                        }
                    }
                }

                Section("Нижняя панель") {
                    ForEach(DiaryTabID.allCases.filter(\.canHide)) { tab in
                        Toggle(isOn: Binding(
                            get: { prefs.isTabVisible(tab) },
                            set: { newValue in
                                vm.haptics.trigger(.toggle)
                                prefs.setTabVisible(tab, visible: newValue)
                            }
                        )) {
                            Label(tab.title, systemImage: tab.systemImage)
                        }
                    }
                }

                Section("Тактильный отклик") {
                    Toggle("Виброотклик (Taptic Engine)", isOn: $prefs.hapticsEnabled)
                    if prefs.hapticsEnabled {
                        Picker("Характер", selection: $prefs.hapticsProfile) {
                            ForEach(HapticsProfile.allCases) { p in
                                Text(p.title).tag(p)
                            }
                        }
                        Picker("Сила", selection: $prefs.hapticsStrength) {
                            Text("Лёгкий").tag(1)
                            Text("Средний").tag(2)
                            Text("Сильный").tag(3)
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Section {
                    Button(role: .destructive) {
                        vm.haptics.trigger(.warning)
                        showLogoutAlert = true
                    } label: {
                        Label("Выйти из аккаунта", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } footer: {
                    Text("Нативный SwiftUI-клиент для dnevnik2.petersburgedu.ru · оптимизирован под 5.4\" iPhone 13 mini.")
                }
            }
            .navigationTitle("Ещё и настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                StudentHeaderToolbar(vm: vm)
            }
            .alert("Выйти из аккаунта?", isPresented: $showLogoutAlert) {
                Button("Остаться", role: .cancel) {}
                Button("Выйти", role: .destructive) {
                    Task { await vm.logout() }
                }
            } message: {
                Text("Сохранённый токен и локальный кэш будут удалены с устройства.")
            }
        }
    }

    @ViewBuilder
    private func hiddenDestinationView(_ tab: DiaryTabID) -> some View {
        switch tab {
        case .diary: DiaryTabView(vm: vm)
        case .grades: GradesTabView(vm: vm)
        case .schedule: ScheduleTabView(vm: vm)
        case .food: FoodTabView(vm: vm)
        case .more: EmptyView()
        }
    }
}
