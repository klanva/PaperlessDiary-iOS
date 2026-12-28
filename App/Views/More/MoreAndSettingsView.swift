import SwiftUI
import DiaryCore

private enum SettingsRoute: Hashable {
    case notifications
    case workWeights
    case syncHub
}

/// Apple Health / App Store-style Profile & Settings modal sheet.
struct MoreAndSettingsView: View {
    let vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showLogoutAlert = false
    @State private var path: [SettingsRoute] = []

    private var hiddenTabs: [DiaryTabID] {
        DiaryTabID.allCases.filter { $0.canHide && !vm.preferences.isTabVisible($0) }
    }

    var body: some View {
        @Bindable var prefs = vm.preferences
        let thresholds = prefs.gradeThresholds

        NavigationStack(path: $path) {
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
                                    .foregroundStyle(prefs.accentTheme.inkOnAccent)
                            }
                            .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(student.fullName)
                                    .font(.headline)
                                let details = [student.groupName, student.institutionName]
                                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                    .filter { !$0.isEmpty }
                                    .joined(separator: " · ")
                                if !details.isEmpty {
                                    Text(details)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 4)

                        if vm.students.count > 1 {
                            ForEach(vm.students.filter { $0.educationId != student.educationId }) { child in
                                Button {
                                    Task { await vm.selectStudent(child) }
                                } label: {
                                    Label("Переключиться на \(child.shortName)", systemImage: "person.2")
                                }
                                .accessibilityIdentifier("settings.switch.\(child.educationId)")
                            }
                        }
                    }
                }

                Section {
                    NavigationLink(value: SettingsRoute.notifications) {
                        HStack {
                            Label("Уведомления", systemImage: "bell.badge")
                            Spacer()
                            Text(vm.notificationsStatusLabel)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.notifications")

                    NavigationLink {
                        SubjectDirectoryView(vm: vm)
                    } label: {
                        Label("История уроков", systemImage: "books.vertical")
                    }
                    .accessibilityIdentifier("settings.history")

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
                            title: "Порог оценки «5»",
                            value: $prefs.gradeRoundingCutoff,
                            in: 0.50...0.80,
                            step: 0.05,
                            ticks: GradeThresholds.choices,
                            onTickChange: {
                                vm.haptics.trigger(.sliderDetent)
                            }
                        )
                        .accessibilityIdentifier("settings.gradeThreshold")
                        .accessibilityValue(GradeCalculator.formatAverage(thresholds.minForFive))

                        Text("«4» с \(GradeCalculator.formatAverage(thresholds.minForFour)) · «3» с \(GradeCalculator.formatAverage(thresholds.minForThree))")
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

                    if prefs.isUsedWeight {
                        NavigationLink(value: SettingsRoute.workWeights) {
                            HStack {
                                Text("Коэффициенты работ")
                                Spacer()
                                Text(prefs.workWeights.isCustom ? "Свои" : "Стандартные")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("settings.workWeights")
                    }
                }

                Section("Возможности системы") {
                    Toggle(isOn: $prefs.showLiveLessonAccessory) {
                        Label("Таймер в дневнике", systemImage: "timer")
                    }

                    if vm.liveActivity.isActive && vm.liveLesson == nil {
                        Button {
                            Task { await vm.toggleLiveLessonActivity() }
                        } label: {
                            Label("Убрать урок с экрана блокировки", systemImage: "stop.circle")
                        }
                    }

                    Toggle(isOn: $prefs.biometricLockEnabled) {
                        let icon: String = {
                            switch vm.biometricLock.biometryDisplayName {
                            case "Touch ID": return "touchid"
                            case "Face ID": return "faceid"
                            default: return "lock.shield"
                            }
                        }()
                        Label("Защита (\(vm.biometricLock.biometryDisplayName))", systemImage: icon)
                    }

                    NavigationLink(value: SettingsRoute.syncHub) {
                        HStack {
                            Label("Сервер синхронизации", systemImage: "bolt.horizontal.icloud")
                            Spacer()
                            Text(vm.syncHubStatusLabel)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.syncHub")
                }

                Section("Оформление и вкладки") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Акцент интерфейса")
                            .font(.subheadline)
                        HStack(spacing: 4) {
                            ForEach(DiaryAccentTheme.allCases) { theme in
                                let selected = prefs.accentTheme == theme
                                Button {
                                    guard !selected else { return }
                                    vm.haptics.trigger(.navigation)
                                    withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) {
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
                                                .foregroundStyle(theme.inkOnAccent)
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
                            let intensity = "\(Int((prefs.hapticsIntensity * 100).rounded()))%"
                            LabeledContent("Интенсивность") {
                                Text(intensity)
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
                            .accessibilityValue(intensity)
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
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .notifications:
                    NotificationsSettingsView(vm: vm)
                case .workWeights:
                    WorkWeightsSettingsView(vm: vm)
                case .syncHub:
                    SyncHubSettingsView(vm: vm)
                }
            }
            .onAppear {
                if vm.openNotificationsOnSettingsAppear {
                    vm.openNotificationsOnSettingsAppear = false
                    if path != [.notifications] {
                        path = [.notifications]
                    }
                } else if vm.openSyncHubOnSettingsAppear {
                    vm.openSyncHubOnSettingsAppear = false
                    if path != [.syncHub] {
                        path = [.syncHub]
                    }
                }
            }
            .onChange(of: vm.openNotificationsOnSettingsAppear) { _, shouldOpen in
                if shouldOpen {
                    vm.openNotificationsOnSettingsAppear = false
                    if path != [.notifications] {
                        path = [.notifications]
                    }
                }
            }
            .onChange(of: vm.openSyncHubOnSettingsAppear) { _, shouldOpen in
                if shouldOpen {
                    vm.openSyncHubOnSettingsAppear = false
                    if path != [.syncHub] {
                        path = [.syncHub]
                    }
                }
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

/// Native iOS 26 editor for the 5 school work-weight tiers (`×0,50`..`×3,00`).
private struct WorkWeightsSettingsView: View {
    let vm: AppViewModel

    private func binding(for tier: WorkWeightTier) -> Binding<Double> {
        Binding(
            get: { vm.preferences.workWeights.weight(for: tier) },
            set: { newValue in
                var next = vm.preferences.workWeights
                next.setWeight(newValue, for: tier)
                vm.preferences.workWeights = next
                vm.haptics.trigger(.sliderDetent)
            }
        )
    }

    var body: some View {
        List {
            Section {
                ForEach(WorkWeightTier.allCases) { tier in
                    let current = vm.preferences.workWeights.weight(for: tier)
                    VStack(alignment: .leading, spacing: 6) {
                        Stepper(
                            value: binding(for: tier),
                            in: WorkWeightConfiguration.minWeight...WorkWeightConfiguration.maxWeight,
                            step: 0.05
                        ) {
                            HStack(spacing: 8) {
                                Text(tier.title)
                                    .font(.body.weight(.medium))
                                Spacer(minLength: 4)
                                Text("×\(GradeCalculator.formatCoefficient(current, alwaysShowDecimal: true))")
                                    .font(.subheadline.monospacedDigit().bold())
                                    .foregroundStyle(Color.accentColor)
                                    .contentTransition(.numericText())
                            }
                        }
                        Text(tier.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            } footer: {
                Text("Коэффициенты применяются к расчёту среднего балла по всем предметам и в калькуляторе оценок.")
            }

            if vm.preferences.workWeights.isCustom {
                Section {
                    Button("Сбросить по умолчанию", role: .destructive) {
                        vm.haptics.trigger(.confirm)
                        var next = vm.preferences.workWeights
                        next.reset()
                        vm.preferences.workWeights = next
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .adaptiveSoftScrollEdge(.vertical)
        .navigationTitle("Коэффициенты работ")
        .navigationBarTitleDisplayMode(.inline)
    }
}
