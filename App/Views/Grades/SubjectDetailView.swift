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

enum GradeColorPalette {
    static func color(for average: Double?, thresholds: GradeThresholds) -> Color {
        guard let average else { return .secondary }
        switch thresholds.roundedGrade(for: average) {
        case 5: return Color(red: 0.12, green: 0.65, blue: 0.34)
        case 4: return Color(red: 0.18, green: 0.48, blue: 0.88)
        case 3: return Color(red: 0.88, green: 0.56, blue: 0.12)
        default: return Color(red: 0.84, green: 0.24, blue: 0.22)
        }
    }

    static func color(forGrade grade: Int) -> Color {
        switch grade {
        case 5: return Color(red: 0.12, green: 0.65, blue: 0.34)
        case 4: return Color(red: 0.18, green: 0.48, blue: 0.88)
        case 3: return Color(red: 0.88, green: 0.56, blue: 0.12)
        default: return Color(red: 0.84, green: 0.24, blue: 0.22)
        }
    }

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

    @State private var selectedPointIndex: Int?
    @State private var showCalculator = false
    @State private var showCorrection = false
    @Namespace private var sheetMorphNamespace
    @Environment(\.dynamicTypeSize) private var typeSize

    private var useWeights: Bool { vm.preferences.isUsedWeight }
    private var thresholds: GradeThresholds { vm.preferences.gradeThresholds }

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
        let trendPoints = GradeColorPalette.trendPoints(for: summary, useWeights: useWeights)
        let activePoint = selectedPointIndex.flatMap { index -> GradeTrendPoint? in
            guard !trendPoints.isEmpty else { return nil }
            return trendPoints[min(max(1, index), trendPoints.count) - 1]
        }
        let displayedAvg = activePoint?.runningAverage ?? currentAverage
        let accent = GradeColorPalette.color(for: displayedAvg, thresholds: thresholds)

        List {
            // Section 1: Apple Stocks Hero + Interactive Scrubbing Chart + Action Bar
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    heroHeader(displayedAvg: displayedAvg, accent: accent, activePoint: activePoint)

                    if trendPoints.count >= 2 {
                        interactiveStocksChart(accent: accent, points: trendPoints, selected: activePoint)
                    }

                    GlassControlGroup(spacing: 10) {
                        let layout = typeSize >= .xLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                        layout {
                            Button {
                                vm.haptics.trigger(.tap)
                                showCalculator = true
                            } label: {
                                Text("Калькулятор")
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1).minimumScaleFactor(0.85)
                                    .frame(maxWidth: .infinity, minHeight: 30)
                            }
                            .adaptiveGlassButton(prominent: false)
                            .adaptiveZoomTransitionSource("calcSheet", in: sheetMorphNamespace)

                            Button {
                                vm.haptics.trigger(.tap)
                                showCorrection = true
                            } label: {
                                Text("Исправить")
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1).minimumScaleFactor(0.85)
                                    .frame(maxWidth: .infinity, minHeight: 30)
                            }
                            .adaptiveGlassButton(prominent: true)
                            .adaptiveZoomTransitionSource("corrSheet", in: sheetMorphNamespace)
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.vertical, 6)
            }

            // Section 2: Quick Action Plan to Reach Target Grade
            if let avg = currentAverage, avg + 1e-6 < thresholds.minForFive, !summary.evaluatedMarks.isEmpty {
                Section("План до следующей оценки") {
                    quickTargetPlanCard(currentAvg: avg)
                }
            }

            // Section 3: Apple Health Proportional Grade Breakdown
            if !summary.evaluatedMarks.isEmpty {
                Section("Распределение оценок") {
                    distributionCard
                }
            }

            // Section 4: Chronological Marks History
            Section("Оценки (\(summary.evaluatedMarks.count))") {
                if summary.evaluatedMarks.isEmpty {
                    Text("Оценок по предмету пока нет")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(summary.evaluatedMarks) { item in
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(item.workTypeName)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)

                                    if useWeights && item.weight > 1.001 {
                                        Text("×\(GradeCalculator.formatCoefficient(item.weight))")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                                            .foregroundStyle(Color.accentColor)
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
                                            .lineLimit(2)
                                    }
                                }
                            }

                            Spacer(minLength: 8)

                            GradeBadgePill(valueText: "\(item.numericValue)", highlight: vm.preferences.highlightMarks)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Section("Уроки") {
                NavigationLink {
                    SubjectHistoryView(vm: vm, initialSubjectName: summary.subjectName)
                        .navigationTitle(summary.subjectName)
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label("История тем и ДЗ по предмету", systemImage: "books.vertical")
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
                haptics: vm.haptics
            )
            .adaptiveSheetChrome(detents: [.large])
            .adaptiveZoomSheetTransition(sourceID: "calcSheet", in: sheetMorphNamespace)
        }
        .sheet(isPresented: $showCorrection) {
            GradeCorrectionSheet(
                subject: summary,
                useWeights: useWeights,
                thresholds: thresholds,
                haptics: vm.haptics
            )
            .adaptiveSheetChrome(detents: [.large])
            .adaptiveZoomSheetTransition(sourceID: "corrSheet", in: sheetMorphNamespace)
        }
    }

    // MARK: - Hero Header (Zero vertical jump during chart scrubbing)

    private func heroHeader(displayedAvg: Double?, accent: Color, activePoint: GradeTrendPoint?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                SubjectIconBadge(subjectName: summary.subjectName, size: 42)

                Text(GradeCalculator.formatAverage(displayedAvg))
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(accent)

                if let avg = displayedAvg {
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
                    Text("\(point.workTypeName) (×\(GradeCalculator.formatCoefficient(point.weight)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(minHeight: 18, alignment: .leading)
            } else {
                Text(statusSubtitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(minHeight: 18, alignment: .leading)
            }
        }
    }

    private var statusSubtitle: String {
        guard let avg = currentAverage else {
            return "Пока нет числовых оценок"
        }
        if avg + 1e-6 >= thresholds.minForFive {
            let margin = avg - thresholds.minForFive
            if margin < 0.005 { return "Достигнут порог пятёрки" }
            return "Выше порога пятёрки на \(GradeCalculator.formatAverage(margin))"
        }
        let target = thresholds.suggestedTarget(from: avg)
        let targetGrade = thresholds.roundedGrade(for: target)
        let needed = GradeCalculator.countNeeded(
            currentMarks: summary.evaluatedMarks,
            addingGrade: 5,
            workWeight: 1.0,
            targetAverage: target,
            useWeights: useWeights
        )
        let diff = max(0, target - avg)
        if let needed, needed > 0 {
            return "До «\(targetGrade)» (\(GradeCalculator.formatAverage(target))): +\(GradeCalculator.formatAverage(diff)) · нужно \(needed) пят."
        }
        return "Порог «5»: \(GradeCalculator.formatAverage(thresholds.minForFive)) · \(useWeights ? "с весом" : "без веса")"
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
                AxisMarks(position: .trailing, values: [2.0, 3.0, 4.0, 5.0]) { value in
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

            let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
            layout {
                Text("Проведите по графику")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Порог «5» · \(GradeCalculator.formatAverage(thresholds.minForFive))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
            }
        }
    }

    // MARK: - Quick Target Plan Card

    private func quickTargetPlanCard(currentAvg: Double) -> some View {
        let target = thresholds.suggestedTarget(from: currentAvg)
        let targetGrade = thresholds.roundedGrade(for: target)
        let regularNeed = GradeCalculator.countNeeded(
            currentMarks: summary.evaluatedMarks,
            addingGrade: 5,
            workWeight: 1.0,
            targetAverage: target,
            useWeights: useWeights
        )
        let controlNeed = GradeCalculator.countNeeded(
            currentMarks: summary.evaluatedMarks,
            addingGrade: 5,
            workWeight: 1.5,
            targetAverage: target,
            useWeights: useWeights
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Цель «\(targetGrade)» (\(GradeCalculator.formatAverage(target)))", systemImage: "target")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GradeColorPalette.color(forGrade: targetGrade))
                Spacer()
                Text("+\(GradeCalculator.formatAverage(max(0, target - currentAvg)))")
                    .font(.caption.monospacedDigit().bold())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                planMetricPill(title: "Обычных «5» (×1)", count: regularNeed)
                if useWeights {
                    planMetricPill(title: "Контрольных «5» (×1,5)", count: controlNeed)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func planMetricPill(title: String, count: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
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

            HStack(spacing: 12) {
                ForEach(gradeDistribution, id: \.grade) { item in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(GradeColorPalette.color(forGrade: item.grade))
                            .frame(width: 7, height: 7)
                        Text("\(item.grade):")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("\(item.count)")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(item.count > 0 ? .primary : .tertiary)
                    }
                    if item.grade != 2 {
                        Spacer(minLength: 0)
                    }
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
