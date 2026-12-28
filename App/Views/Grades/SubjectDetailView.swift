import SwiftUI
import Charts
import DiaryCore

struct GradeTrendPoint: Identifiable, Hashable {
    let id: Int
    let runningAverage: Double
    let markValue: Int
    let workTypeName: String
    let weight: Double
    let dateText: String
}

extension GradeColorPalette {
    static func trendPoints(for summary: SubjectGradesSummary, useWeights: Bool) -> [GradeTrendPoint] {
        // The calculator already orders marks newest first.
        var total = 0.0, weights = 0.0
        return summary.evaluatedMarks.reversed().enumerated().map { idx, mark in
            let weight = useWeights ? mark.weight : 1
            total += weight * Double(mark.numericValue)
            weights += weight
            return GradeTrendPoint(id: idx + 1, runningAverage: total / weights, markValue: mark.numericValue,
                                   workTypeName: mark.workTypeName, weight: mark.weight, dateText: mark.dateText)
        }
    }
}

/// Apple Stocks + Apple Health-inspired detail view for a single subject.
struct SubjectDetailView: View {
    let summary: SubjectGradesSummary
    let vm: AppViewModel
    var focusedMarkID: Int? = nil

    @State private var selectedPointIndex: Int?
    @State private var showCalculator = false
    @State private var showAllSubjectChanges = false
    @Namespace private var sheetMorphNamespace
    @Environment(\.dynamicTypeSize) private var typeSize

    private var useWeights: Bool { vm.preferences.isUsedWeight }
    private var thresholds: GradeThresholds { vm.preferences.gradeThresholds }
    private var isFinalMode: Bool { vm.selectedGradeMode == .finalGrades }

    private var subjectChanges: [GradeChangeEvent] {
        vm.gradeChanges(forSubject: summary.subjectName, periodKey: vm.currentPeriodKey)
    }

    private var finalSubjectRow: FinalReportRow? {
        guard isFinalMode else { return nil }
        let card = FinalReportCard.build(from: summary.marks, periods: vm.periods)
        return card.rows.first
    }

    private var currentAverage: Double? {
        summary.displayedAverage(useWeights: useWeights)
    }

    private var gradeDistribution: [(grade: Int, count: Int)] {
        [5, 4, 3, 2, 1].map { g in
            let c = summary.evaluatedMarks.filter { $0.numericValue == g }.count
            return (g, c)
        }
    }

    var body: some View {
        ScrollViewReader { reader in
            detail
                .task(id: focusedMarkID) {
                    guard let focusedMarkID, let work = summary.evaluatedMarks.first(where: { $0.sourceID == focusedMarkID }) else { return }
                    await Task.yield()
                    if !Task.isCancelled { reader.scrollTo(work.id, anchor: .center) }
                }
        }
    }

    private var detail: some View {
        let trendPoints = GradeColorPalette.trendPoints(for: summary, useWeights: useWeights)
        let activePoint = selectedPointIndex.flatMap { index -> GradeTrendPoint? in
            guard !trendPoints.isEmpty else { return nil }
            return trendPoints[min(max(1, index), trendPoints.count) - 1]
        }
        let displayedAvg = activePoint?.runningAverage ?? currentAverage
        let accent = GradeColorPalette.color(for: displayedAvg, thresholds: thresholds)

        return List {
            if isFinalMode {
                finalGradesSections
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        heroHeader(displayedAvg: displayedAvg, accent: accent, activePoint: activePoint)

                        if trendPoints.count >= 2 {
                            interactiveStocksChart(accent: accent, points: trendPoints, selected: activePoint)
                        }

                        Button {
                            vm.haptics.trigger(.tap)
                            showCalculator = true
                        } label: {
                            Text("Калькулятор")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .adaptiveGlassButton(prominent: true)
                        .adaptiveZoomTransitionSource("calcSheet", in: sheetMorphNamespace)
                        .padding(.top, 2)
                    }
                    .padding(.vertical, 6)
                }

                // Section 2: Quick Action Plan to Reach Target Grade
                if let avg = currentAverage, avg + 1e-6 < thresholds.minForFive, !summary.evaluatedMarks.isEmpty {
                    Section {
                        quickTargetPlanCard(currentAvg: avg)
                    }
                }

                // Section 3: Apple Health Proportional Grade Breakdown
                if summary.evaluatedMarks.count > 1 && gradeDistribution.filter({ $0.count > 0 }).count > 1 {
                    Section("Распределение оценок") {
                        distributionCard
                    }
                }

                // Section 3.5: Grade Change & Removal History for this Subject
                if !subjectChanges.isEmpty {
                    Section("История изменений") {
                        ForEach(Array(subjectChanges.prefix(3))) { event in
                            GradeChangeEventRow(
                                event: event,
                                thresholds: thresholds,
                                highlightMarks: vm.preferences.highlightMarks,
                                showSubject: false,
                                showDateInTimestamp: true,
                                referenceToday: vm.today
                            )
                        }
                        if subjectChanges.count > 3 {
                            Button {
                                vm.haptics.trigger(.tap)
                                showAllSubjectChanges = true
                            } label: {
                                HStack {
                                    Text("Показать все изменения (\(subjectChanges.count))")
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }

                // Section 4: Chronological Marks History
                Section("Оценки (\(summary.evaluatedMarks.count))") {
                    if summary.evaluatedMarks.isEmpty {
                        Text("Оценок по предмету пока нет")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(summary.evaluatedMarks) { item in
                            let focused = focusedMarkID != nil && item.sourceID == focusedMarkID
                            HStack(alignment: .center, spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(item.workTypeName)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(focused || typeSize.isAccessibilitySize ? nil : 2)

                                        if useWeights {
                                            let isElevated = item.weight > 1.001
                                            Text("×\(GradeCalculator.formatCoefficient(item.weight, alwaysShowDecimal: true))")
                                                .font(.caption2.monospacedDigit().weight(isElevated ? .bold : .medium))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(
                                                    (isElevated ? Color.accentColor : Color.secondary).opacity(isElevated ? 0.12 : 0.10),
                                                    in: Capsule()
                                                )
                                                .foregroundStyle(isElevated ? Color.accentColor : Color.secondary)
                                                .fixedSize()
                                        }
                                    }

                                    HStack(spacing: 6) {
                                        Text(shortRuDate(item.dateText))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)

                                        if !item.comment.isEmpty {
                                            Text("· \(item.comment)")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(focused || typeSize.isAccessibilitySize ? nil : 2)
                                        }
                                    }
                                }

                                Spacer(minLength: 8)

                                GradeBadgePill(valueText: "\(item.numericValue)", highlight: vm.preferences.highlightMarks)
                            }
                            .padding(.vertical, 2)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(focused ? .isSelected : [])
                            .accessibilityIdentifier(focused ? "grade.focused" : "grade.work.\(item.id)")
                            .listRowBackground(focused ? Color.accentColor.opacity(0.13) : Color(.secondarySystemGroupedBackground))
                            .id(item.id)
                        }
                    }
                }
            }

            Section("Уроки") {
                NavigationLink {
                    SubjectHistoryView(vm: vm, initialSubjectName: summary.subjectName, subjectID: summary.subjectId)
                } label: {
                    Label("Темы и задания", systemImage: "books.vertical")
                }
            }
        }
        .listStyle(.insetGrouped)
        .adaptiveSoftScrollEdge(.vertical)
        .navigationTitle(summary.subjectName)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selectedPointIndex) { oldVal, newVal in
            if let newVal, newVal != oldVal {
                vm.haptics.trigger(.sliderDetent)
            }
        }
        .sheet(isPresented: $showCalculator) {
            GradeCalculatorSheet(
                subject: summary,
                useWeights: useWeights,
                thresholds: thresholds,
                workWeights: vm.preferences.workWeights,
                haptics: vm.haptics
            )
            .adaptiveSheetChrome(detents: [.large])
            .adaptiveZoomSheetTransition(sourceID: "calcSheet", in: sheetMorphNamespace)
        }
        .sheet(isPresented: $showAllSubjectChanges) {
            GradeChangesView(vm: vm, initialSubjectFilter: summary.subjectName)
                .adaptiveSheetChrome(detents: [.large])
        }
    }

    // MARK: - Clean Final Report Sections (Zero charts, zero blended average)

    @ViewBuilder
    private var finalGradesSections: some View {
        let row = finalSubjectRow
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    if typeSize < .xxLarge {
                        SubjectIconBadge(subjectName: summary.subjectName, size: 42)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(summary.subjectName)
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Итоговые оценки по периодам")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if let delta = row?.trendDelta, delta != 0 {
                        let up = delta > 0
                        let color: Color = up ? GradeColorPalette.color(forGrade: 5) : .red
                        Label(up ? "Выросла на +\(delta)" : "Снизилась на \(delta)", systemImage: up ? "arrow.up.right" : "arrow.down.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(color)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(color.opacity(0.13), in: Capsule())
                            .fixedSize()
                    }
                }

                if !vm.periods.isEmpty {
                    Button {
                        vm.openCurrentPeriodFromFinalGrades(subjectName: summary.subjectName)
                    } label: {
                        Text("Открыть текущую четверть")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .adaptiveGlassButton(prominent: true)
                }
            }
            .padding(.vertical, 4)
        }

        Section("По четвертям и периодам") {
            if let cells = row?.orderedCells, !cells.isEmpty {
                ForEach(cells, id: \.column) { cell in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cell.column.fullTitle)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            if !cell.mark.date.isEmpty {
                                Text(shortRuDate(cell.mark.date))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        GradeBadgePill(valueText: cell.displayText, highlight: vm.preferences.highlightMarks)
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            } else if !summary.evaluatedMarks.isEmpty {
                ForEach(summary.evaluatedMarks) { item in
                    HStack(spacing: 12) {
                        Text(item.workTypeName)
                            .font(.body.weight(.medium))
                        Spacer(minLength: 8)
                        GradeBadgePill(valueText: "\(item.numericValue)", highlight: vm.preferences.highlightMarks)
                    }
                    .padding(.vertical, 2)
                }
            } else {
                Text("Итоговых оценок пока нет")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Hero Header (Zero vertical jump during chart scrubbing)

    private func heroHeader(displayedAvg: Double?, accent: Color, activePoint: GradeTrendPoint?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                if typeSize < .xxLarge {
                    SubjectIconBadge(subjectName: summary.subjectName, size: 42).accessibilityHidden(true)
                }

                Text(thresholds.averageLabel(displayedAvg))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(accent)

                if !isFinalMode, let avg = displayedAvg {
                    Text("→ \(thresholds.roundedGrade(for: avg))")
                        .font(.subheadline.bold())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(accent.opacity(0.14), in: Capsule())
                        .contentTransition(.numericText())
                        .fixedSize()
                }

                Spacer(minLength: 4)

                if let point = activePoint {
                    GradeBadgePill(valueText: "\(point.markValue)", highlight: vm.preferences.highlightMarks)
                }
            }

            if let point = activePoint {
                HStack(spacing: 6) {
                    Text(shortRuDate(point.dateText))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(useWeights && point.weight != 1
                         ? "\(point.workTypeName) (×\(GradeCalculator.formatCoefficient(point.weight)))"
                         : point.workTypeName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(typeSize >= .xxLarge ? nil : 2)
                }
                .frame(minHeight: 18, alignment: .leading)
            } else {
                Text(statusSubtitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize >= .xxLarge ? nil : 2)
                    .frame(minHeight: 18, alignment: .leading)
            }
        }
    }

    private var statusSubtitle: String {
        if isFinalMode {
            return "Итоговые оценки по периодам"
        }
        guard let avg = currentAverage else {
            return "Пока нет числовых оценок"
        }
        if avg + 1e-6 >= thresholds.minForFive {
            let margin = avg - thresholds.minForFive
            let baseText = margin < 0.005
                ? "Достигнут порог пятёрки"
                : "Выше порога пятёрки на \(GradeCalculator.formatAverage(margin))"
            let lessonWeight = vm.preferences.workWeights.weight(for: .lesson)
            let safe = GradeCalculator.safeThreesCount(
                currentMarks: summary.evaluatedMarks,
                thresholds: thresholds,
                useWeights: useWeights,
                workWeight: lessonWeight
            )
            if let safeLabel = GradeCalculator.safeThreesLabel(count: safe) {
                return "\(baseText) · \(safeLabel.lowercased())"
            }
            return baseText
        }
        return useWeights ? "Средний балл с учётом веса работ" : "Средний балл без учёта веса работ"
    }

    // MARK: - Interactive Apple Stocks Chart

    private func interactiveStocksChart(accent: Color, points: [GradeTrendPoint], selected: GradeTrendPoint?) -> some View {
        let base = points.contains { $0.runningAverage < 2 } ? 1.0 : 2.0
        return VStack(alignment: .leading, spacing: 6) {
            Chart {
                RuleMark(y: .value("Порог 5", thresholds.minForFive))
                    .foregroundStyle(Color.green.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                ForEach(points) { pt in
                    AreaMark(
                        x: .value("Оценка", pt.id),
                        yStart: .value("База", base),
                        yEnd: .value("Средний", pt.runningAverage)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [accent.opacity(0.24), accent.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Оценка", pt.id),
                        y: .value("Средний", pt.runningAverage)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .foregroundStyle(accent)

                    PointMark(
                        x: .value("Оценка", pt.id),
                        y: .value("Средний", pt.runningAverage)
                    )
                    .symbolSize(selected?.id == pt.id ? 64 : 22)
                    .foregroundStyle(accent)
                }

                if let active = selected {
                    RuleMark(x: .value("Выбрано", active.id))
                        .foregroundStyle(accent.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }
            }
            .chartYScale(domain: (base - 0.1)...5.15)
            .chartXAxis(.hidden)
            .chartYAxis {
                let yTicks = base < 2 ? [1.0, 2.0, 3.0, 4.0, 5.0] : [2.0, 3.0, 4.0, 5.0]
                AxisMarks(position: .trailing, values: yTicks) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.secondary.opacity(0.2))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text("\(Int(v))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartXSelection(value: $selectedPointIndex)
            .frame(height: 152)
            .accessibilityLabel("График среднего балла по предмету \(summary.subjectName)")

        }
    }

    // MARK: - Quick Target Plan Card

    private func quickTargetPlanCard(currentAvg: Double) -> some View {
        let target = thresholds.suggestedTarget(from: currentAvg)
        let targetGrade = thresholds.roundedGrade(for: target)
        let regularWeight = vm.preferences.workWeights.weight(for: .lesson)
        let examWeight = vm.preferences.workWeights.weight(for: .exam)
        let regularPlan = GradeCalculator.targetPlan(
            currentMarks: summary.evaluatedMarks,
            targetAverage: target,
            thresholds: thresholds,
            useWeights: useWeights,
            workWeight: regularWeight
        )
        let controlNeed = GradeCalculator.countNeeded(
            currentMarks: summary.evaluatedMarks,
            addingGrade: 5,
            workWeight: examWeight,
            targetAverage: target,
            useWeights: useWeights
        )
        let regularNeed = regularPlan.fivesNeeded
        let regularCoeff = GradeCalculator.formatCoefficient(regularWeight)
        let examCoeff = GradeCalculator.formatCoefficient(examWeight, alwaysShowDecimal: true)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("До «\(targetGrade)» · порог \(GradeCalculator.formatAverage(target))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GradeColorPalette.color(forGrade: targetGrade))
                Spacer()
                Text(thresholds.remainingLabel(from: currentAvg, to: target))
                    .font(.caption.monospacedDigit().bold())
                    .foregroundStyle(.secondary)
            }

            let layout = typeSize >= .xLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                planMetricPill(title: useWeights && controlNeed != regularNeed ? "Обычных «5» (×\(regularCoeff))" : "Нужно пятёрок", count: regularNeed)
                if useWeights && controlNeed != regularNeed {
                    planMetricPill(title: "Контрольных «5» (×\(examCoeff))", count: controlNeed)
                }
            }

            if let altFours = regularPlan.alternativeFoursLabel {
                Text("Альтернатива: \(altFours)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func planMetricPill(title: String, count: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(count.map { $0 == 0 ? "Готово" : "\($0) шт." } ?? "> 25")
                .font(.subheadline.monospacedDigit().bold())
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Apple Health Grade Distribution

    private var distributionCard: some View {
        let total = max(1, summary.evaluatedMarks.count)
        let nonZero = gradeDistribution.filter { $0.count > 0 }

        return VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                let gap: CGFloat = 3
                let totalGap = CGFloat(max(0, nonZero.count - 1)) * gap
                let usableW = max(1, geo.size.width - totalGap)
                let rawWidths = nonZero.map { max(8.0, usableW * CGFloat($0.count) / CGFloat(total)) }
                let sumW = max(1.0, rawWidths.reduce(0, +))

                HStack(spacing: gap) {
                    ForEach(Array(nonZero.enumerated()), id: \.element.grade) { idx, item in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(GradeColorPalette.color(forGrade: item.grade))
                            .frame(width: rawWidths[idx] * (usableW / sumW), height: 10)
                    }
                }
            }
            .frame(height: 10)
            .accessibilityHidden(true)

            FlowWrapStack(spacing: 12) {
                ForEach(nonZero, id: \.grade) { item in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(GradeColorPalette.color(forGrade: item.grade))
                            .frame(width: 7, height: 7)
                        Text("\(item.grade):")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("\(item.count)")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(.primary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Оценок \(item.grade): \(item.count)")
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func shortRuDate(_ raw: String) -> String {
        if let d = CalendarDay.parse(raw) {
            return d.ruShortDateTitle
        }
        return raw
    }
}
