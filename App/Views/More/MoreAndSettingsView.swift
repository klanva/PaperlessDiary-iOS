import SwiftUI
import DiaryCore

struct MoreAndSettingsView: View {
    let vm: AppViewModel
    @State private var showLogoutAlert = false

    private var hiddenTabs: [DiaryTabID] {
        DiaryTabID.allCases.filter { $0.canHide && !vm.preferences.isTabVisible($0) }
    }

    private var horizonBinding: Binding<Double> {
        Binding(
            get: { Double(vm.preferences.diaryHorizonDays) },
            set: { newVal in
                let snapped = min(28, max(7, Int((newVal / 7.0).rounded()) * 7))
                if vm.preferences.diaryHorizonDays != snapped {
                    vm.preferences.diaryHorizonDays = snapped
                }
            }
        )
    }

    var body: some View {
        @Bindable var prefs = vm.preferences
        let thresholds = prefs.gradeThresholds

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

                Section("Оформление") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Акцент интерфейса")
                            .font(.subheadline)
                        HStack(spacing: 12) {
                            ForEach(DiaryAccentTheme.allCases) { theme in
                                let selected = prefs.accentTheme == theme
                                Button {
                                    vm.haptics.trigger(.navigation)
                                    withAnimation(.spring(duration: 0.25)) {
                                        prefs.accentTheme = theme
                                    }
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(theme.color.gradient)
                                            .frame(width: 30, height: 30)
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.caption.bold())
                                                .foregroundStyle(.white)
                                                .symbolEffect(.bounce, value: selected)
                                        }
                                    }
                                    .frame(width: 38, height: 38)
                                    .overlay {
                                        Circle()
                                            .strokeBorder(selected ? theme.color : Color.clear, lineWidth: 2)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(theme.title)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("Глубина дневника") {
                            Text("±\(prefs.diaryHorizonDays) дн.")
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .contentTransition(.numericText())
                                .foregroundStyle(Color.accentColor)
                        }

                        AdaptiveTickSlider(
                            title: "Глубина дневника",
                            value: horizonBinding,
                            in: 7...28,
                            step: 7,
                            ticks: [7, 14, 21, 28],
                            minIcon: "calendar",
                            maxIcon: "calendar.badge.clock",
                            onTickChange: {
                                vm.haptics.trigger(.sliderDetent)
                                Task { await vm.applyDiaryHorizonChange() }
                            }
                        )
                    }
                    .padding(.vertical, 4)
                }

                Section("Возможности системы") {
                    Toggle(isOn: $prefs.showLiveLessonAccessory) {
                        Label("Живая панель урока внизу", systemImage: "dock.rectangle")
                    }

                    Button {
                        Task { await vm.toggleLiveLessonActivity() }
                    } label: {
                        HStack {
                            Label(
                                vm.liveActivity.isActive ? "Остановить живой урок" : "Живой урок на экране блокировки",
                                systemImage: vm.liveActivity.isActive ? "stop.circle.fill" : "timer.circle.fill"
                            )
                            Spacer()
                            if vm.liveActivity.isActive {
                                Text("Активен")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                            }
                        }
                    }

                    Toggle(isOn: $prefs.biometricLockEnabled) {
                        Label("Защита (\(vm.biometricLock.biometryDisplayName))", systemImage: "faceid")
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Label("Виджеты, Пункт управления и Сири", systemImage: "sparkles")
                            .font(.subheadline.weight(.medium))
                        Text("Доступны виджеты «Следующий урок» и «Домашка» (экран «Домой» и экран блокировки), кнопки в Пункте управления и голосовые команды Сири «Что задано на завтра в Дневнике».")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }

                Section("Дневник и оценки") {
                    Toggle("ДЗ на следующий урок", isOn: $prefs.isTransferHwEnabled)
                    Toggle("Вес оценок в среднем", isOn: $prefs.isUsedWeight)
                    Toggle("Подсветка оценок цветом", isOn: $prefs.highlightMarks)
                    Toggle("Всплывашка «ДЗ скопировано»", isOn: $prefs.showCopyToast)

                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("Порог оценки «5»") {
                            Text(GradeCalculator.formatAverage(thresholds.minForFive))
                                .font(.subheadline.monospacedDigit().bold())
                                .contentTransition(.numericText())
                                .foregroundStyle(Color.accentColor)
                        }

                        AdaptiveTickSlider(
                            title: "Порог округления",
                            value: $prefs.gradeRoundingCutoff,
                            in: 0.50...0.80,
                            step: 0.05,
                            ticks: [0.50, 0.60, 0.65, 0.70, 0.75],
                            minIcon: "4.circle",
                            maxIcon: "5.circle.fill",
                            onTickChange: {
                                vm.haptics.trigger(.sliderDetent)
                                vm.publishSystemSnapshot()
                            }
                        )

                        Text("«5» с \(GradeCalculator.formatAverage(thresholds.minForFive)) · «4» с \(GradeCalculator.formatAverage(thresholds.minForFour)) · «3» с \(GradeCalculator.formatAverage(thresholds.minForThree))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                    .padding(.vertical, 4)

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
                                vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
                                prefs.setTabVisible(tab, visible: newValue)
                            }
                        )) {
                            Label(tab.title, systemImage: tab.systemImage)
                        }
                    }
                }

                Section("Тактильный отклик") {
                    Toggle("Виброотклик", isOn: $prefs.hapticsEnabled)
                    if prefs.hapticsEnabled {
                        Picker("Характер", selection: $prefs.hapticsProfile) {
                            ForEach(HapticsProfile.allCases) { p in
                                Text(p.title).tag(p)
                            }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            LabeledContent("Интенсивность") {
                                Text("\(Int((prefs.hapticsIntensity * 100).rounded()))%")
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .contentTransition(.numericText())
                                    .foregroundStyle(Color.accentColor)
                            }

                            AdaptiveTickSlider(
                                title: "Интенсивность",
                                value: $prefs.hapticsIntensity,
                                in: 0.30...1.0,
                                step: 0.05,
                                ticks: [0.35, 0.70, 1.0],
                                minIcon: "hand.tap",
                                maxIcon: "iphone.radiowaves.left.and.right",
                                onTickChange: {
                                    vm.haptics.trigger(.sliderDetent)
                                }
                            )
                        }
                        .padding(.vertical, 4)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Тест отклика")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                hapticTestPill("Клик", event: .tap)
                                hapticTestPill("ДЗ ✓", event: .taskComplete)
                                hapticTestPill("Оценка 5", event: .gradeUpgrade)
                                hapticTestPill("Удар", event: .confirm)
                            }
                        }
                        .padding(.vertical, 4)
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
                    Text("Нативный клиент для dnevnik2.petersburgedu.ru · оптимизирован для iPhone 13 mini.")
                }
            }
            .adaptiveSoftScrollEdge(.top)
            .navigationTitle("Ещё и настройки")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                StudentHeaderToolbar(vm: vm)
            }
            .onChange(of: prefs.showLiveLessonAccessory) { _, newValue in
                vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
            }
            .onChange(of: prefs.biometricLockEnabled) { _, newValue in
                vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
            }
            .onChange(of: prefs.isTransferHwEnabled) { _, newValue in
                vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
                vm.rebuildHomeworkAndSchedule()
            }
            .onChange(of: prefs.isUsedWeight) { _, newValue in
                vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
                vm.publishSystemSnapshot()
            }
            .onChange(of: prefs.highlightMarks) { _, newValue in
                vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
            }
            .onChange(of: prefs.showCopyToast) { _, newValue in
                vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
            }
            .onChange(of: prefs.hapticsEnabled) { _, newValue in
                if newValue { vm.haptics.trigger(.toggleOn) }
            }
            .onChange(of: prefs.hapticsProfile) { _, _ in
                vm.haptics.trigger(.navigation)
            }
            .alert("Выйти из аккаунта?", isPresented: $showLogoutAlert) {
                Button("Остаться", role: .cancel) {}
                Button("Выйти", role: .destructive) {
                    Task { await vm.logout() }
                }
            } message: {
                Text("Сохранённый ключ доступа и локальный кэш будут удалены с устройства.")
            }
        }
    }

    private func hapticTestPill(_ title: String, event: HapticEventKind) -> some View {
        Button(title) {
            vm.haptics.trigger(event)
        }
        .font(.caption.weight(.semibold))
        .adaptiveGlassButton(prominent: false)
    }

    @ViewBuilder
    private func hiddenDestinationView(_ tab: DiaryTabID) -> some View {
        switch tab {
        case .diary: DiaryTabView(vm: vm, embedInNavigationStack: false)
        case .grades: GradesTabView(vm: vm, embedInNavigationStack: false)
        case .schedule: ScheduleTabView(vm: vm, embedInNavigationStack: false)
        case .food: FoodTabView(vm: vm, embedInNavigationStack: false)
        case .more: EmptyView()
        }
    }
}
