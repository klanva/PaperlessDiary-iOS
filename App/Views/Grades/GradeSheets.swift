import SwiftUI
import DiaryCore

/// A single in-memory scenario for additions, changes and exclusions.
struct GradeCalculatorSheet: View {
    let subject: SubjectGradesSummary
    let useWeights: Bool
    let thresholds: GradeThresholds
    let workWeights: WorkWeightConfiguration
    let haptics: HapticsManager

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTier: WorkWeightTier = .lesson
    @State private var simulation = GradeSimulationState()
    @State private var targetAverage: Double
    @State private var showingMarks = false

    init(
        subject: SubjectGradesSummary,
        useWeights: Bool,
        thresholds: GradeThresholds,
        workWeights: WorkWeightConfiguration = .standard,
        haptics: HapticsManager
    ) {
        self.subject = subject
        self.useWeights = useWeights
        self.thresholds = thresholds
        self.workWeights = workWeights
        self.haptics = haptics
        let base = subject.displayedAverage(useWeights: useWeights)
        _targetAverage = State(initialValue: thresholds.suggestedTarget(from: base))
    }

    private var selectedWeight: Double {
        useWeights ? workWeights.weight(for: selectedTier) : 1.0
    }

    private var currentMarks: [EvaluatedMark] {
        GradeCalculator.projectedMarks(baseMarks: subject.evaluatedMarks, state: simulation)
    }

    private var projectedAverage: Double? {
        GradeCalculator.computeAverage(currentMarks, useWeights: useWeights)
    }

    private func change(_ update: (inout GradeSimulationState) -> Void) {
        let before = projectedAverage
        var state = simulation
        update(&state)
        simulation = state
        let rises = before.map { (projectedAverage ?? 0) > $0 + 1e-6 } ?? false
        haptics.trigger(rises ? .gradeUpgrade : .tap)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    GradeForecastHeroRow(
                        baseAverage: subject.displayedAverage(useWeights: useWeights),
                        projectedAverage: projectedAverage,
                        thresholds: thresholds,
                        canReset: !simulation.isEmpty,
                        onReset: {
                            haptics.trigger(.tap)
                            simulation.reset()
                        }
                    )
                }

                Section("Добавить оценку") {
                    if useWeights {
                        tierStrip
                    }
                    addButtons
                    if !simulation.addedWorks.isEmpty { addedWorks }
                }

                if !subject.evaluatedMarks.isEmpty {
                    Section {
                        DisclosureGroup(isExpanded: $showingMarks) {
                            ForEach(subject.evaluatedMarks) { mark in
                                markMenu(mark)
                            }
                        } label: {
                            let changes = simulation.excludedMarkIds.count + simulation.editedMarks.count
                            Text(changes == 0 ? "Изменить оценки в расчёте" : "Изменено в расчёте: \(changes)")
                        }
                    } footer: {
                        if showingMarks { Text("Пробные изменения видны только в калькуляторе.") }
                    }
                }

                if !currentMarks.isEmpty {
                    Section {
                        goalPicker
                        goalResult
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(16)
            .adaptiveSoftScrollEdge()
            .navigationTitle("Калькулятор · \(subject.subjectName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private var tierStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(WorkWeightTier.allCases) { tier in
                    let active = selectedTier == tier
                    let coeff = "×\(GradeCalculator.formatCoefficient(workWeights.weight(for: tier), alwaysShowDecimal: true))"
                    Button {
                        guard selectedTier != tier else { return }
                        haptics.trigger(.navigation)
                        selectedTier = tier
                    } label: {
                        HStack(spacing: 5) {
                            Text(tier.title)
                                .font(.caption.weight(active ? .semibold : .medium))
                            Text(coeff)
                                .font(.caption.monospacedDigit().weight(.bold))
                                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                        }
                        .foregroundStyle(active ? Color.accentColor : Color.primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            active ? Color.accentColor.opacity(0.14) : Color(.tertiarySystemGroupedBackground),
                            in: Capsule()
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private var addButtons: some View {
        GlassControlGroup(spacing: 8) {
            HStack(spacing: 8) {
                ForEach([5, 4, 3, 2], id: \.self) { value in
                    Button {
                        let mark = EvaluatedMark(
                            id: UUID().uuidString, numericValue: value,
                            weight: selectedWeight,
                            workTypeName: useWeights ? selectedTier.primaryWorkName : "Оценка",
                            isHypothetical: true
                        )
                        change { $0.addedWorks.append(mark) }
                    } label: {
                        Text("\(value)").font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .adaptiveGlassButton(prominent: false)
                    .accessibilityLabel("Добавить \(value)")
                    .accessibilityIdentifier("forecast.add.\(value)")
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var addedWorks: some View {
        FlowWrapStack(spacing: 6) {
            ForEach(simulation.addedWorks) { mark in
                let label = useWeights && mark.weight != 1
                    ? "\(mark.numericValue) ×\(GradeCalculator.formatCoefficient(mark.weight))"
                    : "\(mark.numericValue)"
                Button {
                    change { state in state.addedWorks.removeAll { $0.id == mark.id } }
                } label: {
                    HStack(spacing: 6) {
                        Text(label).font(.subheadline.weight(.semibold)).monospacedDigit()
                        Image(systemName: "xmark.circle.fill").font(.caption)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.10), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Убрать \(label), \(mark.workTypeName)")
            }
        }
    }

    private func markMenu(_ mark: EvaluatedMark) -> some View {
        let excluded = simulation.excludedMarkIds.contains(mark.id)
        let replacement = simulation.editedMarks[mark.id]
        let date = CalendarDay.parse(mark.dateText)?.ruShortDateTitle ?? mark.dateText
        let subtitle = useWeights && mark.weight != 1
            ? "\(date) · ×\(GradeCalculator.formatCoefficient(mark.weight))" : date
        return Menu {
            if excluded || replacement != nil {
                Button("Вернуть \(mark.numericValue)", systemImage: "arrow.uturn.backward") {
                    change { $0.setGrade(mark.numericValue, for: mark) }
                }
            }
            ForEach([5, 4, 3, 2, 1].filter { $0 != mark.numericValue && $0 != replacement }, id: \.self) { grade in
                Button("Заменить на \(grade)") {
                    change { $0.setGrade(grade, for: mark) }
                }
            }
            if !excluded {
                Divider()
                Button("Исключить из расчёта", systemImage: "minus.circle") {
                    change { $0.setGrade(nil, for: mark) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(mark.workTypeName)
                        .font(.subheadline.weight(.medium))
                        .strikethrough(excluded)
                        .foregroundStyle(excluded ? .secondary : .primary)
                    if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if excluded {
                    Text("Исключена").font(.footnote).foregroundStyle(.secondary)
                } else {
                    if replacement != nil {
                        Text("\(mark.numericValue)").strikethrough().foregroundStyle(.secondary)
                    }
                    GradeBadgePill(valueText: "\(replacement ?? mark.numericValue)", highlight: true)
                }
                Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("forecast.mark.\(mark.id)")
    }

    private var goalPicker: some View {
        VStack(spacing: 8) {
            LabeledContent("Целевой балл") {
                Menu {
                    ForEach(thresholds.quickPresets, id: \.self) { preset in
                        Button {
                            targetAverage = preset
                        } label: {
                            if abs(targetAverage - preset) < 0.001 {
                                Label(GradeCalculator.formatAverage(preset), systemImage: "checkmark")
                            } else {
                                Text(GradeCalculator.formatAverage(preset))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(GradeCalculator.formatAverage(targetAverage))
                            .font(.headline.monospacedDigit())
                            .contentTransition(.numericText())
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("Выбрать целевой балл")
                .accessibilityValue(GradeCalculator.formatAverage(targetAverage))
            }
            AdaptiveTickSlider(
                title: "Целевой балл", value: $targetAverage, in: 2...5, step: 0.05,
                ticks: [2, thresholds.minForThree, thresholds.minForFour, thresholds.minForFive, 5],
                onTickChange: { haptics.trigger(.sliderDetent) }
            )
            .accessibilityValue(GradeCalculator.formatAverage(targetAverage))
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder private var goalResult: some View {
        if let average = projectedAverage, average + 1e-6 >= targetAverage {
            Label("Цель достигнута", systemImage: "checkmark.circle")
                .foregroundStyle(GradeColorPalette.color(forGrade: 5))
                .accessibilityIdentifier("forecast.reached")
        } else if targetAverage >= 5 {
            Text("При текущих оценках средний балл 5,00 недостижим.")
                .font(.subheadline).foregroundStyle(.secondary)
        } else {
            neededRow(5, title: "Нужно пятёрок")
            if targetAverage < 4 { neededRow(4, title: "Или четвёрок") }
        }
    }

    private func neededRow(_ grade: Int, title: String) -> some View {
        let count = GradeCalculator.countNeeded(currentMarks: currentMarks, addingGrade: grade,
            workWeight: selectedWeight, targetAverage: targetAverage, useWeights: useWeights)
        return LabeledContent(title) {
            Text(count.map(String.init) ?? "Больше 25")
                .fontWeight(.semibold)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.primary)
                .accessibilityIdentifier("forecast.needed.\(grade)")
        }
    }
}

private struct GradeForecastHeroRow: View {
    let baseAverage: Double?
    let projectedAverage: Double?
    let thresholds: GradeThresholds
    let canReset: Bool
    let onReset: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let accent = GradeColorPalette.color(for: projectedAverage, thresholds: thresholds)
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            VStack(alignment: .leading, spacing: 5) {
                if let projectedAverage {
                    Text("Прогноз за период · \(thresholds.roundedGrade(for: projectedAverage))")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    let base = thresholds.averageLabel(baseAverage)
                    let value = thresholds.averageLabel(projectedAverage)
                    let valuesLayout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                    valuesLayout {
                        if baseAverage != nil && base != value {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(base).font(.title3.monospacedDigit())
                                Image(systemName: "arrow.right").font(.subheadline)
                            }
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Было \(base)")
                        }
                        Text(value)
                            .font(.system(.title, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(accent)
                            .accessibilityIdentifier("forecast.average")
                        if let baseAverage, abs(projectedAverage - baseAverage) >= 0.005 {
                            let diff = projectedAverage - baseAverage
                            let diffColor: Color = diff > 0 ? GradeColorPalette.color(forGrade: 5) : .red
                            let sign = diff > 0 ? "+" : "−"
                            Text("\(sign)\(GradeCalculator.formatAverage(abs(diff)))")
                                .font(.caption.monospacedDigit().bold())
                                .foregroundStyle(diffColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(diffColor.opacity(0.12), in: Capsule())
                                .contentTransition(.numericText())
                                .fixedSize()
                        }
                    }
                } else {
                    Text("Нет оценок для расчёта")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if canReset {
                Button("Сброс", action: onReset)
                    .font(.subheadline.weight(.medium))
                    .adaptiveGlassButton(prominent: false)
                    .fixedSize()
            }
        }
        .padding(.vertical, 4)
    }
}
