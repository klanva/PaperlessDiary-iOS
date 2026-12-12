import SwiftUI
import Charts
import DiaryCore

struct GradesTabView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var prefs: DiaryPreferences

    @State private var expandedSubjects: Set<String> = []
    @State private var calculatorSubject: SubjectGradesSummary?
    @State private var correctionSubject: SubjectGradesSummary?
    @State private var searchText = ""
    @Namespace private var periodNamespace

    init(vm: AppViewModel) {
        self.vm = vm
        self._prefs = ObservedObject(wrappedValue: vm.preferences)
    }

    private var filteredSubjects: [SubjectGradesSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return vm.subjectGrades }
        return vm.subjectGrades.filter { $0.subjectName.localizedCaseInsensitiveContains(q) }
    }

    private var overallAverage: Double? {
        let avgs = vm.subjectGrades.compactMap { $0.displayedAverage(useWeights: prefs.isUsedWeight) }
        guard !avgs.isEmpty else { return nil }
        return avgs.reduce(0, +) / Double(avgs.count)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                periodRibbon
                gradesList
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Оценки")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Поиск предмета")
            .toolbar {
                StudentHeaderToolbar(vm: vm)
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        vm.haptics.trigger(.toggle)
                        prefs.isUsedWeight.toggle()
                        vm.publishSystemSnapshot()
                    } label: {
                        Text(prefs.isUsedWeight ? "Вес вкл" : "Вес выкл")
                            .font(.caption.weight(.semibold))
                    }
                    .adaptiveGlassButton(prominent: false)
                }
            }
            .sheet(item: $calculatorSubject) { subject in
                GradeCalculatorSheet(subject: subject, useWeights: prefs.isUsedWeight, haptics: vm.haptics)
                    .adaptiveSheetChrome(detents: [.large])
            }
            .sheet(item: $correctionSubject) { subject in
                GradeCorrectionSheet(subject: subject, useWeights: prefs.isUsedWeight, haptics: vm.haptics)
                    .adaptiveSheetChrome(detents: [.large])
            }
        }
    }

    private var periodRibbon: some View {
        ScrollView(.horizontal) {
            GlassControlGroup(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(vm.periods) { period in
                        let mode = GradesSelectionMode.period(period)
                        let selected = vm.selectedGradeMode == mode
                        Button {
                            Task { await vm.selectGradeMode(mode) }
                        } label: {
                            Text(period.name)
                                .font(.subheadline.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .foregroundStyle(selected ? .white : .primary)
                                .floatingGlassCapsule(tint: selected ? Color.accentColor : nil)
                                .adaptiveGlassID(selected ? "selectedGradePeriod" : mode.id, in: periodNamespace)
                        }
                        .buttonStyle(.plain)
                    }

                    let finalSelected = vm.selectedGradeMode == .finalGrades
                    Button {
                        Task { await vm.selectGradeMode(.finalGrades) }
                    } label: {
                        Text("Итоговые")
                            .font(.subheadline.weight(finalSelected ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .foregroundStyle(finalSelected ? .white : .primary)
                            .floatingGlassCapsule(tint: finalSelected ? Color.accentColor : nil)
                            .adaptiveGlassID(finalSelected ? "selectedGradePeriod" : "finalTabChip", in: periodNamespace)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .scrollIndicators(.hidden)
    }

    private var gradesList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if let overall = overallAverage {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Общий средний балл")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(prefs.isUsedWeight ? "С учётом коэффициентов" : "Обычное среднее")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Text(GradeCalculator.formatAverage(overall))
                            .font(.title2.bold())
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(averageColor(overall))
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 14)
                }

                if vm.isLoadingMarks && vm.subjectGrades.isEmpty {
                    ProgressView("Загрузка оценок…")
                        .padding(.top, 50)
                } else if !searchText.isEmpty && filteredSubjects.isEmpty {
                    ContentUnavailableView.search
                        .padding(.top, 50)
                } else if vm.subjectGrades.isEmpty {
                    ContentUnavailableView(
                        "Оценок нет",
                        systemImage: "tray",
                        description: Text("За выбранный период оценки не выставлены")
                    )
                    .padding(.top, 50)
                } else {
                    ForEach(filteredSubjects) { summary in
                        SubjectGradeCardView(
                            summary: summary,
                            isExpanded: expandedSubjects.contains(summary.id),
                            useWeights: prefs.isUsedWeight,
                            highlightMarks: prefs.highlightMarks,
                            onToggleExpand: {
                                vm.haptics.trigger(.tap)
                                withAnimation(.spring(duration: 0.25)) {
                                    if expandedSubjects.contains(summary.id) {
                                        expandedSubjects.remove(summary.id)
                                    } else {
                                        expandedSubjects.insert(summary.id)
                                    }
                                }
                            },
                            onOpenCalculator: {
                                vm.haptics.trigger(.tap)
                                calculatorSubject = summary
                            },
                            onOpenCorrection: {
                                vm.haptics.trigger(.tap)
                                correctionSubject = summary
                            }
                        )
                        .padding(.horizontal, 14)
                    }
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
        .adaptiveSoftScrollEdge(.top)
        .refreshable {
            if let mode = vm.selectedGradeMode {
                await vm.selectGradeMode(mode)
            } else {
                await vm.refreshAll(forceNetwork: true)
            }
        }
    }

    private func averageColor(_ val: Double) -> Color {
        if val >= 4.5 { return Color(red: 0.12, green: 0.65, blue: 0.34) }
        if val >= 3.5 { return Color(red: 0.18, green: 0.48, blue: 0.88) }
        if val >= 2.5 { return Color(red: 0.88, green: 0.56, blue: 0.12) }
        return Color(red: 0.84, green: 0.24, blue: 0.22)
    }
}

private struct GradeTrendPoint: Identifiable {
    let id: Int
    let runningAverage: Double
    let markValue: Int
}

private struct SubjectGradeCardView: View {
    let summary: SubjectGradesSummary
    let isExpanded: Bool
    let useWeights: Bool
    let highlightMarks: Bool
    let onToggleExpand: () -> Void
    let onOpenCalculator: () -> Void
    let onOpenCorrection: () -> Void

    private var chronologicalTrend: [GradeTrendPoint] {
        let ordered = summary.evaluatedMarks.enumerated().sorted { lhs, rhs in
            let dl = CalendarDay.parse(lhs.element.dateText)
            let dr = CalendarDay.parse(rhs.element.dateText)
            if let dl, let dr, dl != dr {
                return dl < dr
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        var points: [GradeTrendPoint] = []
        var prefixMarks: [EvaluatedMark] = []
        for (idx, mark) in ordered.enumerated() {
            prefixMarks.append(mark)
            if let running = GradeCalculator.computeAverage(prefixMarks, useWeights: useWeights) {
                points.append(GradeTrendPoint(id: idx + 1, runningAverage: running, markValue: mark.numericValue))
            }
        }
        return points
    }

    var body: some View {
        let avg = summary.displayedAverage(useWeights: useWeights)
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onToggleExpand) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(summary.subjectName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)

                        FlowWrapStack(spacing: 4) {
                            ForEach(summary.evaluatedMarks) { mark in
                                GradeBadgePill(valueText: "\(mark.numericValue)", highlight: highlightMarks)
                            }
                        }
                    }

                    Spacer(minLength: 6)

                    VStack(alignment: .trailing, spacing: 4) {
                        Text(GradeCalculator.formatAverage(avg))
                            .font(.title3.bold())
                            .foregroundStyle(avgColor(avg))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text("\(summary.evaluatedMarks.count) шт.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Button(action: onOpenCalculator) {
                    Label("Калькулятор", systemImage: "plus.forwardslash.minus")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)

                Button(action: onOpenCorrection) {
                    Label("Исправить", systemImage: "wand.and.stars")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                Divider()

                let points = chronologicalTrend
                if points.count >= 2 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Динамика среднего балла")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)

                        Chart {
                            RuleMark(y: .value("Пятёрка", 4.5))
                                .foregroundStyle(.green.opacity(0.45))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                            ForEach(points) { pt in
                                AreaMark(
                                    x: .value("Оценка", pt.id),
                                    yStart: .value("База", 2.0),
                                    yEnd: .value("Средний", pt.runningAverage)
                                )
                                .foregroundStyle(Color.accentColor.opacity(0.14))

                                LineMark(
                                    x: .value("Оценка", pt.id),
                                    y: .value("Средний", pt.runningAverage)
                                )
                                .interpolationMethod(.catmullRom)
                                .foregroundStyle(Color.accentColor)

                                PointMark(
                                    x: .value("Оценка", pt.id),
                                    y: .value("Средний", pt.runningAverage)
                                )
                                .symbolSize(24)
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                        .chartYScale(domain: 1.8...5.2)
                        .chartXAxis(.hidden)
                        .chartYAxis {
                            AxisMarks(values: [2.0, 3.0, 4.0, 5.0])
                        }
                        .frame(height: 96)
                    }
                    .padding(.vertical, 4)
                }

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(summary.evaluatedMarks) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Text(shortRuDate(item.dateText))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 78, alignment: .leading)

                            VStack(alignment: .leading, spacing: 2) {
                                let coeff = GradeCalculator.formatCoefficient(item.weight)
                                Text("\(item.workTypeName)\u{00A0}·\u{00A0}×\(coeff)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)

                                if !item.comment.isEmpty {
                                    Text(item.comment)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            GradeBadgePill(valueText: "\(item.numericValue)", highlight: highlightMarks)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(13)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func shortRuDate(_ raw: String) -> String {
        if let d = CalendarDay.parse(raw) {
            return d.ruShortDateTitle
        }
        return raw
    }

    private func avgColor(_ val: Double?) -> Color {
        guard let val else { return .secondary }
        if val >= 4.5 { return Color(red: 0.12, green: 0.65, blue: 0.34) }
        if val >= 3.5 { return Color(red: 0.18, green: 0.48, blue: 0.88) }
        if val >= 2.5 { return Color(red: 0.88, green: 0.56, blue: 0.12) }
        return Color(red: 0.84, green: 0.24, blue: 0.22)
    }
}
