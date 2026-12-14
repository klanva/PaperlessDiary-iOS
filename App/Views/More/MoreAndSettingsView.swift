import SwiftUI
import DiaryCore

/// Apple Health / App Store-style Profile & Settings modal sheet.
struct MoreAndSettingsView: View {
    let vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showLogoutAlert = false

    private var hiddenTabs: [DiaryTabID] {
        DiaryTabID.allCases.filter { $0.canHide && !vm.preferences.isTabVisible($0) }
    }

    private var fivesSummaryText: String {
        let withMarks = vm.subjectGrades.filter { !$0.evaluatedMarks.isEmpty }
        guard !withMarks.isEmpty else { return "—" }
        let thresholds = vm.preferences.gradeThresholds
        let fives = withMarks.filter {
            guard let avg = $0.displayedAverage(useWeights: vm.preferences.isUsedWeight) else { return false }
            return thresholds.roundedGrade(for: avg) == 5
        }.count
        return "\(fives) из \(withMarks.count)"
    }

    var body: some View {
        @Bindable var prefs = vm.preferences
        let thresholds = prefs.gradeThresholds

        NavigationStack {
            List {
                // Apple Account-style Profile Hero Card
                if let student = vm.selectedStudent {
                    Section {
                        HStack(spacing: 14) {
                            ZStack {
                                Circle()
                                    .fill(Color.accentColor.gradient)
                                    .frame(width: 54, height: 54)
                                Text(vm.studentMonogram)
                                    .font(.system(size: 20, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(student.fullName)
                                    .font(.headline)
                                Text("\(student.groupName) · \(student.institutionName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)

                        // Clean Profile Snapshot Row
                        HStack(spacing: 12) {
                            profileStatTile(
                                title: "Средний балл",
                                value: vm.latestSnapshot?.overallAverageText ?? "—",
                                color: GradeColorPalette.color(for: vm.latestSnapshot?.overallAverageValue, thresholds: thresholds)
                            )
                            Divider().frame(height: 28)
                            profileStatTile(
                                title: "На «5»",
                                value: fivesSummaryText,
                                color: Color(red: 0.12, green: 0.65, blue: 0.34)
                            )
                            Divider().frame(height: 28)
                            profileStatTile(
                                title: "Порог «5»",
                                value: GradeCalculator.formatAverage(thresholds.minForFive),
                                color: .primary
                            )
                        }
                        .padding(.vertical, 2)

                        if vm.students.count > 1 {
                            ForEach(vm.students) { child in
                                Button {
                                    Task { await vm.selectStudent(child) }
                                } label: {
                                    HStack {
                                        Text(child.shortName)
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        if child.educationId == student.educationId {
                                            Image(systemName: "checkmark")
                                                .fontWeight(.semibold)
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Section {
                    NavigationLink {
                        NotificationsSettingsView(vm: vm)
                    } label: {
                        HStack {
                            Label("Уведомления", systemImage: "bell.badge")
                            Spacer()
                            Text(!vm.hasAnyAlertsEnabled || vm.notifications.isDenied ? "Выкл" :
                                 (vm.notifications.isAuthorized ? "Вкл" : "Настроить"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    .accessibilityIdentifier("settings.notifications")

                    NavigationLink {
                        SubjectHistoryView(vm: vm)
                            .navigationTitle("По предметам")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("История уроков по предметам", systemImage: "books.vertical")
                    }

                    ForEach(hiddenTabs) { tab in
                        NavigationLink {
                            hiddenDestinationView(tab)
                        } label: {
                            Label(tab.title, systemImage: tab.systemImage)
                        }
                    }
                }

                Section("Дневник и оценки") {
                    Toggle(isOn: $prefs.isTransferHwEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("ДЗ к следующему уроку")
                            Text("Переносит задание со дня выдачи на день сдачи")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle("Вес оценок в среднем", isOn: $prefs.isUsedWeight)
                    Toggle("Подсветка оценок цветом", isOn: $prefs.highlightMarks)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Порог оценки «5»")
                            Spacer(minLength: 6)
                            Menu {
                                GradeThresholdPicker(cutoff: $prefs.gradeRoundingCutoff)
                                    .pickerStyle(.inline)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(GradeCalculator.formatAverage(thresholds.minForFive))
                                        .font(.subheadline.monospacedDigit().bold())
                                        .contentTransition(.numericText())
                                    Image(systemName: "chevron.up.chevron.down").font(.caption2.bold())
                                }
                                .fixedSize().frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Выбрать порог оценки «5»")
                            .accessibilityValue(GradeCalculator.formatAverage(thresholds.minForFive))
                            .accessibilityIdentifier("settings.gradeThresholdMenu")
                        }

                        AdaptiveTickSlider(
                            title: "Порог округления",
                            value: $prefs.gradeRoundingCutoff,
                            in: 0.50...0.80,
                            step: 0.05,
                            ticks: GradeThresholds.choices,
                            minIcon: "4.circle",
                            maxIcon: "5.circle.fill",
                            onTickChange: {
                                vm.haptics.trigger(.sliderDetent)
                            }
                        )
                        .accessibilityIdentifier("settings.gradeThreshold")
                        .accessibilityValue(GradeCalculator.formatAverage(thresholds.minForFive))

                        Text("«5» с \(GradeCalculator.formatAverage(thresholds.minForFive)) · «4» с \(GradeCalculator.formatAverage(thresholds.minForFour)) · «3» с \(GradeCalculator.formatAverage(thresholds.minForThree))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                            .accessibilityIdentifier("settings.gradeRule")
                    }
                    .padding(.vertical, 4)

                    Picker("Выполненные задания", selection: $prefs.completedTaskBehavior) {
                        ForEach(CompletedTaskBehavior.allCases) { b in
                            Text(b.title).tag(b)
                        }
                    }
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
                }

                Section("Оформление и вкладки") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Акцент интерфейса")
                            .font(.subheadline)
                        HStack(spacing: 4) {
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
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(theme.title)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                    }
                    .padding(.vertical, 4)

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
                    Text("Нативный клиент Петербургского Дневника · dnevnik2.petersburgedu.ru")
                }
            }
            .adaptiveSoftScrollEdge(.vertical)
            .navigationTitle("Профиль")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
            .onChange(of: prefs.showLiveLessonAccessory) { _, newValue in
                vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
            }
            .onChange(of: prefs.biometricLockEnabled) { _, newValue in
                vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
            }
            .onChange(of: prefs.highlightMarks) { _, newValue in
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
                    Task {
                        dismiss()
                        await vm.logout()
                    }
                }
            } message: {
                Text("Сохранённый ключ доступа и локальный кэш будут удалены с устройства.")
            }
        }
    }

    private func profileStatTile(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.subheadline.monospacedDigit().bold())
                .contentTransition(.numericText())
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func hiddenDestinationView(_ tab: DiaryTabID) -> some View {
        switch tab {
        case .diary: DiaryTabView(vm: vm, embedInNavigationStack: false)
        case .schedule: ScheduleTabView(vm: vm, embedInNavigationStack: false)
        case .grades: GradesTabView(vm: vm, embedInNavigationStack: false)
        case .food: FoodTabView(vm: vm, embedInNavigationStack: false)
        }
    }
}
