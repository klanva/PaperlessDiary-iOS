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
        let ordered = summary.evaluatedMarks.enumerated().sorted { lhs, rhs in
            let dl = CalendarDay.parse(lhs.element.dateText)
            let dr = CalendarDay.parse(rhs.element.dateText)
            if let dl, let dr, dl != dr {
                return dl < dr
            }
            return lhs.offset > rhs.offset
        }.map(\.element)

        var points: [GradeTrendPoint] = []
        var prefixMarks: [EvaluatedMark] = []
        for (idx, mark) in ordered.enumerated() {
            prefixMarks.append(mark)
            if let running = GradeCalculator.computeAverage(prefixMarks, useWeights: useWeights) {
                points.append(GradeTrendPoint(
                    id: idx + 1,
                    runningAverage: running,
                    markValue: mark.numericValue,
                    workTypeName: mark.workTypeName,
                    weight: mark.weight,
                    dateText: mark.dateText
                ))
            }
        }
        return points
    }
}

/// Apple Stocks + Apple Health-inspired detail view for a single subject.
struct SubjectDetailView: View {
    let summary: SubjectGradesSummary
    let vm: AppViewModel

    @State private var selectedPointIndex: Int?
    @State private var showCalculator = false
    @State private var showCorrection = false

    private var useWeights: Bool { vm.preferences.isUsedWeight }
    private var thresholds: GradeThresholds { vm.preferences.gradeThresholds }

    private var currentAverage: Double? {
        summary.displayedAverage(useWeights: useWeights)
    }

    private var trendPoints: [GradeTrendPoint] {
        GradeColorPalette.trendPoints(for: summary, useWeights: useWeights)
    }

    private var activePoint: GradeTrendPoint? {
        guard let idx = selectedPointIndex else { return nil }
        let clamped = min(max(1, idx), trendPoints.count)
        return trendPoints.first(where: { $0.id == clamped })
    }

    private var gradeDistribution: [(grade: Int, count: Int)] {
        [5, 4, 3, 2].map { g in
            let c = summary.evaluatedMarks.filter { $0.numericValue == g }.count
            return (g, c)
        }
    }

    var body: some View {
        let displayedAvg = activePoint?.runningAverage ?? currentAverage
        let accent = GradeColorPalette.color(for: displayedAvg, thresholds: thresholds)

        List {
            // Section 1: Apple Stocks Hero + Interactive Scrubbing Chart + Action Bar
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    heroHeader(displayedAvg: displayedAvg, accent: accent)

                    if trendPoints.count >= 2 {
                        interactiveStocksChart(accent: accent)
                    }

                    HStack(spacing: 10) {
                        Button {
                            vm.haptics.trigger(.tap)
                            showCalculator = true
                        } label: {
                            Label("Калькулятор", systemImage: "plus.forwardslash.minus")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .adaptiveGlassButton(prominent: false)

                        Button {
                            vm.haptics.trigger(.tap)
                            showCorrection = true
                        } label: {
                            Label("Исправить", systemImage: "wand.and.stars")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .adaptiveGlassButton(prominent: true)
                    }
                    .padding(.top, 2)
                }
                .padding(.vertical, 6)
            }

            // Section 2: Apple Health Proportional Grade Breakdown
            if !summary.evaluatedMarks.isEmpty {
                Section("Распределение оценок") {
                    distributionCard
                }
            }

            // Section 3: Chronological Marks History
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
        }
        .sheet(isPresented: $showCorrection) {
            GradeCorrectionSheet(
                subject: summary,
                useWeights: useWeights,
                thresholds: thresholds,
                haptics: vm.haptics
            )
            .adaptiveSheetChrome(detents: [.large])
        }
    }

    // MARK: - Hero Header (Zero vertical jump during chart scrubbing)

    private func heroHeader(displayedAvg: Double?, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(GradeCalculator.formatAverage(displayedAvg))
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(accent)

                if let avg = displayedAvg {
                    Text("Итог: \(thresholds.roundedGrade(for: avg))")
                        .font(.subheadline.bold())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(accent.opacity(0.14), in: Capsule())
                        .contentTransition(.numericText())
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
            return "Порог «5» (\(GradeCalculator.formatAverage(thresholds.minForFive))) выполнен · запас +\(GradeCalculator.formatAverage(margin))"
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

    private func interactiveStocksChart(accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Chart {
                RuleMark(y: .value("Порог 5", thresholds.minForFive))
                    .foregroundStyle(Color.green.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                ForEach(trendPoints) { pt in
                    AreaMark(
                        x: .value("Оценка", pt.id),
                        yStart: .value("База", 2.0),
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
                    .symbolSize(activePoint?.id == pt.id ? 64 : 22)
                    .foregroundStyle(accent)
                }

                if let active = activePoint {
                    RuleMark(x: .value("Выбрано", active.id))
                        .foregroundStyle(accent.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }
            }
            .chartYScale(domain: 1.9...5.15)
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

            HStack {
                Text("Проведите пальцем по графику для деталей")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("— — «5» (\(GradeCalculator.formatAverage(thresholds.minForFive)))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
            }
        }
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
