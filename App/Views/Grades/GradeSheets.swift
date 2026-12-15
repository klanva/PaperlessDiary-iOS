import SwiftUI
import DiaryCore

// MARK: - What-If Calculator Sheet

struct GradeCalculatorSheet: View {
    let subject: SubjectGradesSummary
    let useWeights: Bool
    let thresholds: GradeThresholds
    let haptics: HapticsManager

    @Environment(\.dismiss) private var dismiss
    @State private var selectedWork: WorkWeightOption = GradeCalculator.menuWorks[0]
    @State private var addedMarks: [EvaluatedMark] = []
    @State private var targetAverage: Double

    init(subject: SubjectGradesSummary, useWeights: Bool, thresholds: GradeThresholds, haptics: HapticsManager) {
        self.subject = subject
        self.useWeights = useWeights
        self.thresholds = thresholds
        self.haptics = haptics
        let base = GradeCalculator.computeAverage(subject.evaluatedMarks, useWeights: useWeights)
        self._targetAverage = State(initialValue: thresholds.suggestedTarget(from: base))
    }

    private var baseAvg: Double? {
        GradeCalculator.computeAverage(subject.evaluatedMarks, useWeights: useWeights)
    }

    private var currentMarks: [EvaluatedMark] {
        subject.evaluatedMarks + addedMarks
    }

    private var projectedAvg: Double? {
        GradeCalculator.computeAverage(currentMarks, useWeights: useWeights)
    }

    private var sliderTicks: [Double] {
        [2, thresholds.minForThree, thresholds.minForFour, thresholds.minForFive, 5]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    GradeForecastHeroRow(
                        baseAvg: baseAvg,
                        projectedAvg: projectedAvg,
                        thresholds: thresholds,
                        canReset: !addedMarks.isEmpty,
                        onReset: {
                            haptics.trigger(.tap)
                            addedMarks.removeAll()
                        }
                    )
                }

                Section("Добавить оценку") {
                    Picker("Тип работы", selection: $selectedWork) {
                        ForEach(GradeCalculator.menuWorks) { option in
                            Text(option.labelText).tag(option)
                        }
                    }

                    GlassControlGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach([5, 4, 3, 2], id: \.self) { val in
                                Button {
                                    let prevAvg = projectedAvg ?? 0
                                    addedMarks.append(EvaluatedMark(
                                        id: UUID().uuidString,
                                        numericValue: val,
                                        weight: selectedWork.weight,
                                        workTypeName: selectedWork.name,
                                        isHypothetical: true
                                    ))
                                    let nextAvg = GradeCalculator.computeAverage(subject.evaluatedMarks + addedMarks, useWeights: useWeights) ?? 0
                                    haptics.trigger(nextAvg > prevAvg && val >= 4 ? .gradeUpgrade : .tap)
                                } label: {
                                    Text("\(val)")
                                        .font(.headline.bold())
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 36)
                                }
                                .adaptiveGlassButton(prominent: false)
                                .accessibilityIdentifier("forecast.add.\(val)")
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    if !addedMarks.isEmpty {
                        FlowWrapStack(spacing: 6) {
                            ForEach(addedMarks) { mark in
                                Button {
                                    haptics.trigger(.tap)
                                    addedMarks.removeAll { $0.id == mark.id }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("\(mark.numericValue) (×\(GradeCalculator.formatCoefficient(mark.weight)))")
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption2)
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Section("Сколько оценок нужно до цели") {
                    VStack(alignment: .leading, spacing: 10) {
                        LabeledContent("Целевой балл") {
                            Text(GradeCalculator.formatAverage(targetAverage))
                                .font(.headline.bold())
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(Color.accentColor)
                        }

                        AdaptiveTickSlider(
                            title: "Целевой балл",
                            value: $targetAverage,
                            in: 2.0...5.0,
                            step: 0.05,
                            ticks: sliderTicks,
                            minIcon: "chart.line.flattrend.xyaxis",
                            maxIcon: "star.fill",
                            onTickChange: {
                                haptics.trigger(.sliderDetent)
                            }
                        )

                        FlowWrapStack(spacing: 8) {
                            ForEach(thresholds.quickPresets, id: \.self) { preset in
                                let isSelected = abs(targetAverage - preset) < 0.03
                                Button(GradeCalculator.formatAverage(preset)) {
                                    haptics.trigger(.navigation)
                                    withAnimation(.spring(duration: 0.2)) {
                                        targetAverage = preset
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .adaptiveGlassButton(prominent: isSelected)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    let needed5 = GradeCalculator.countNeeded(
                        currentMarks: currentMarks,
                        addingGrade: 5,
                        workWeight: selectedWork.weight,
                        targetAverage: targetAverage,
                        useWeights: useWeights
                    )
                    let needed4 = GradeCalculator.countNeeded(
                        currentMarks: currentMarks,
                        addingGrade: 4,
                        workWeight: selectedWork.weight,
                        targetAverage: targetAverage,
                        useWeights: useWeights
                    )

                    HStack {
                        Text(useWeights ? "Пятёрок (\(selectedWork.coefficientText))" : "Пятёрок")
                        Spacer()
                        Text(forecast(needed5, grade: 5))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(needed5 == 0 ? .green : .primary)
                    }
                    HStack {
                        Text(useWeights ? "Четвёрок (\(selectedWork.coefficientText))" : "Четвёрок")
                        Spacer()
                        Text(forecast(needed4, grade: 4))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(needed4 == 0 ? .green : .primary)
                    }
                }
            }
            .navigationTitle("Калькулятор · \(subject.subjectName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private func forecast(_ count: Int?, grade: Int) -> String {
        if let count { return count == 0 ? "Цель достигнута" : "\(count) шт." }
        if currentMarks.isEmpty { return "Нет оценок" }
        return targetAverage >= Double(grade) ? "Недостижимо" : "Больше 25"
    }
}

// MARK: - Multi-Correction & Exclusion Simulator Sheet

struct GradeCorrectionSheet: View {
    let subject: SubjectGradesSummary
    let useWeights: Bool
    let thresholds: GradeThresholds
    let haptics: HapticsManager

    @Environment(\.dismiss) private var dismiss
    @State private var sim = GradeSimulationState()
    @State private var newWorkType: WorkWeightOption = GradeCalculator.menuWorks[0]

    private var baseAvg: Double? {
        GradeCalculator.computeAverage(subject.evaluatedMarks, useWeights: useWeights)
    }

    private var projectedAvg: Double? {
        GradeCalculator.simulate(baseMarks: subject.evaluatedMarks, state: sim, useWeights: useWeights)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    GradeForecastHeroRow(
                        baseAvg: baseAvg,
                        projectedAvg: projectedAvg,
                        thresholds: thresholds,
                        canReset: !sim.isEmpty,
                        onReset: {
                            haptics.trigger(.tap)
                            sim.reset()
                        }
                    )
                }

                Section("Исправить существующие оценки") {
                    if subject.evaluatedMarks.isEmpty {
                        Text("Оценок пока нет")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(subject.evaluatedMarks) { mark in
                            let isExcluded = sim.excludedMarkIds.contains(mark.id)
                            let override = sim.editedMarks[mark.id]
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(mark.workTypeName)\u{00A0}·\u{00A0}×\(GradeCalculator.formatCoefficient(mark.weight))")
                                            .font(.subheadline.weight(.medium))
                                            .strikethrough(isExcluded)
                                            .foregroundStyle(isExcluded ? .secondary : .primary)
                                        Text(mark.dateText)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button {
                                        let prev = projectedAvg ?? 0
                                        if isExcluded {
                                            sim.excludedMarkIds.remove(mark.id)
                                        } else {
                                            sim.excludedMarkIds.insert(mark.id)
                                            sim.editedMarks.removeValue(forKey: mark.id)
                                        }
                                        let next = GradeCalculator.simulate(baseMarks: subject.evaluatedMarks, state: sim, useWeights: useWeights) ?? 0
                                        haptics.trigger(next > prev ? .gradeUpgrade : .toggle)
                                    } label: {
                                        Text(isExcluded ? "Вернуть" : "Исключить")
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color(.tertiarySystemFill), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }

                                if !isExcluded {
                                    HStack(spacing: 6) {
                                        Text("Было \(mark.numericValue) →")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        ForEach([5, 4, 3, 2], id: \.self) { targetVal in
                                            let selected = override == targetVal
                                            Button {
                                                let prev = projectedAvg ?? 0
                                                if selected {
                                                    sim.editedMarks.removeValue(forKey: mark.id)
                                                } else {
                                                    sim.editedMarks[mark.id] = targetVal
                                                }
                                                let next = GradeCalculator.simulate(baseMarks: subject.evaluatedMarks, state: sim, useWeights: useWeights) ?? 0
                                                haptics.trigger(next > prev ? .gradeUpgrade : .tap)
                                            } label: {
                                                Text("\(targetVal)")
                                                    .font(.subheadline.bold())
                                                    .frame(width: 36, height: 32)
                                                    .foregroundStyle(selected ? .white : .primary)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: 8)
                                                            .fill(selected ? Color.accentColor : Color(.tertiarySystemFill))
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        Spacer()
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section("Добавить новые работы в прогноз") {
                    Picker("Вид работы", selection: $newWorkType) {
                        ForEach(GradeCalculator.menuWorks) { option in
                            Text(option.labelText).tag(option)
                        }
                    }

                    GlassControlGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach([5, 4, 3, 2], id: \.self) { val in
                                Button {
                                    let prev = projectedAvg ?? 0
                                    sim.addedWorks.append(EvaluatedMark(
                                        id: UUID().uuidString,
                                        numericValue: val,
                                        weight: newWorkType.weight,
                                        workTypeName: newWorkType.name,
                                        isHypothetical: true
                                    ))
                                    let next = GradeCalculator.simulate(baseMarks: subject.evaluatedMarks, state: sim, useWeights: useWeights) ?? 0
                                    haptics.trigger(next > prev && val >= 4 ? .gradeUpgrade : .tap)
                                } label: {
                                    Text("+\(val)")
                                        .font(.headline.bold())
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 34)
                                }
                                .adaptiveGlassButton(prominent: false)
                            }
                        }
                    }

                    if !sim.addedWorks.isEmpty {
                        ForEach(sim.addedWorks) { item in
                            HStack {
                                Text("\(item.workTypeName) · ×\(GradeCalculator.formatCoefficient(item.weight))")
                                    .font(.subheadline)
                                Spacer()
                                Text("\(item.numericValue)")
                                    .font(.headline.bold())
                                    .foregroundStyle(Color.accentColor)
                                Button {
                                    haptics.trigger(.tap)
                                    sim.addedWorks.removeAll { $0.id == item.id }
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Исправление · \(subject.subjectName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}

private struct GradeForecastHeroRow: View {
    let baseAvg: Double?
    let projectedAvg: Double?
    let thresholds: GradeThresholds
    let canReset: Bool
    let onReset: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var delta: Double? {
        guard let base = baseAvg, let proj = projectedAvg else { return nil }
        let d = proj - base
        return abs(d) >= 0.005 ? d : nil
    }

    var body: some View {
        let accent = GradeColorPalette.color(for: projectedAvg ?? baseAvg, thresholds: thresholds)
        let progress = min(1.0, max(0.0, (projectedAvg ?? baseAvg ?? 0) / 5.0))

        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            ZStack {
                Circle()
                    .stroke(accent.opacity(0.16), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(accent.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(duration: 0.35), value: progress)

                if let proj = projectedAvg ?? baseAvg {
                    Text("\(thresholds.roundedGrade(for: proj))")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(accent)
                        .contentTransition(.numericText())
                } else {
                    Text("—")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 50, height: 50)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Порог «5»: \(GradeCalculator.formatAverage(thresholds.minForFive))")
                        .font(.caption).foregroundStyle(.secondary)
                    if let delta {
                        let sign = delta > 0 ? "+" : "−"
                        Text("\(sign)\(GradeCalculator.formatAverage(abs(delta)))")
                            .font(.caption2.monospacedDigit().bold())
                            .lineLimit(1).fixedSize()
                            .foregroundStyle(delta > 0 ? Color(red: 0.12, green: 0.65, blue: 0.34) : .red)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((delta > 0 ? Color.green : Color.red).opacity(0.14), in: Capsule())
                            .contentTransition(.numericText())
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if GradeCalculator.formatAverage(baseAvg) != GradeCalculator.formatAverage(projectedAvg) {
                        Text(GradeCalculator.formatAverage(baseAvg))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "arrow.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Text(GradeCalculator.formatAverage(projectedAvg))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(accent)

                }
                .lineLimit(1).minimumScaleFactor(0.8)
            }

            if typeSize < .xxLarge { Spacer(minLength: 0) }

            if canReset {
                Button("Сброс", action: onReset)
                    .font(.caption.weight(.semibold))
                    .adaptiveGlassButton(prominent: false)
            }
        }
        .padding(.vertical, 4)
    }
}
