import SwiftUI
import Charts
import DiaryCore

struct GradesTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var expandedSubjects: Set<String> = []
    @State private var calculatorSubject: SubjectGradesSummary?
    @State private var correctionSubject: SubjectGradesSummary?
    @State private var searchText = ""
    @Namespace private var periodNamespace

    private var thresholds: GradeThresholds { vm.preferences.gradeThresholds }

    private var filteredSubjects: [SubjectGradesSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return vm.subjectGrades }
        return vm.subjectGrades.filter { $0.subjectName.localizedCaseInsensitiveContains(q) }
    }

    private var overallAverage: Double? {
        let avgs = vm.subjectGrades.compactMap { $0.displayedAverage(useWeights: vm.preferences.isUsedWeight) }
        guard !avgs.isEmpty else { return nil }
        return avgs.reduce(0, +) / Double(avgs.count)
    }

    var body: some View {
        if embedInNavigationStack {
            NavigationStack {
                gradesContent
            }
        } else {
            gradesContent
        }
    }

    private var gradesContent: some View {
        @Bindable var prefs = vm.preferences

        return VStack(spacing: 0) {
            periodRibbon
            gradesList
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Оценки")
        .navigationBarTitleDisplayMode(embedInNavigationStack ? .large : .inline)
        .searchable(text: $searchText, prompt: "Поиск предмета")
        .toolbar {
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Учитывать вес оценок", isOn: $prefs.isUsedWeight)

                    Picker("Порог оценки «5»", selection: $prefs.gradeRoundingCutoff) {
                        Text("4,50").tag(0.50)
                        Text("4,55").tag(0.55)
                        Text("4,60").tag(0.60)
                        Text("4,65").tag(0.65)
                        Text("4,70").tag(0.70)
                        Text("4,75").tag(0.75)
                    }

                    Divider()

                    Button {
                        vm.haptics.trigger(.tap)
                        Task {
                            if let mode = vm.selectedGradeMode {
                                await vm.selectGradeMode(mode)
                            } else {
                                await vm.refreshAll(forceNetwork: true)
                            }
                        }
                    } label: {
                        Label("Обновить оценки", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Label("Параметры оценок", systemImage: "slider.horizontal.3")
                }
            }
        }
        .onChange(of: prefs.isUsedWeight) { _, newValue in
            vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
            vm.publishSystemSnapshot()
        }
        .onChange(of: prefs.gradeRoundingCutoff) { _, _ in
            vm.haptics.trigger(.navigation)
            vm.publishSystemSnapshot()
        }
        .sheet(item: $calculatorSubject) { subject in
            GradeCalculatorSheet(
                subject: subject,
                useWeights: prefs.isUsedWeight,
                thresholds: thresholds,
                haptics: vm.haptics
            )
            .adaptiveSheetChrome(detents: [.large])
        }
        .sheet(item: $correctionSubject) { subject in
            GradeCorrectionSheet(
                subject: subject,
                useWeights: prefs.isUsedWeight,
                thresholds: thresholds,
                haptics: vm.haptics
            )
            .adaptiveSheetChrome(detents: [.large])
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
                                .background {
                                    if !selected {
                                        Capsule().fill(Color(.secondarySystemGroupedBackground))
                                    }
                                }
                                .modifier(ConditionalGlassCapsuleSelection(
                                    isSelected: selected,
                                    id: "selectedGradePeriod",
                                    namespace: periodNamespace
                                ))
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
                            .background {
                                if !finalSelected {
                                    Capsule().fill(Color(.secondarySystemGroupedBackground))
                                }
                            }
                            .modifier(ConditionalGlassCapsuleSelection(
                                isSelected: finalSelected,
                                id: "selectedGradePeriod",
                                namespace: periodNamespace
                            ))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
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
                            Text("\(vm.preferences.isUsedWeight ? "С весом" : "Без веса") · «5» с \(GradeCalculator.formatAverage(thresholds.minForFive))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(GradeCalculator.formatAverage(overall))
                                .font(.title2.bold())
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(gradeColor(for: overall))
                            Text("→ \(thresholds.roundedGrade(for: overall))")
                                .font(.caption.bold())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(gradeColor(for: overall).opacity(0.14), in: Capsule())
                                .foregroundStyle(gradeColor(for: overall))
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 16)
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
                            useWeights: vm.preferences.isUsedWeight,
                            highlightMarks: vm.preferences.highlightMarks,
                            thresholds: thresholds,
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
                        .padding(.horizontal, 16)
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

    private func gradeColor(for val: Double) -> Color {
        switch thresholds.roundedGrade(for: val) {
        case 5: return Color(red: 0.12, green: 0.65, blue: 0.34)
        case 4: return Color(red: 0.18, green: 0.48, blue: 0.88)
        case 3: return Color(red: 0.88, green: 0.56, blue: 0.12)
        default: return Color(red: 0.84, green: 0.24, blue: 0.22)
        }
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
    let thresholds: GradeThresholds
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
        let color = avgColor(avg)

        VStack(alignment: .leading, spacing: 10) {
            Button(action: onToggleExpand) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(summary.subjectName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)

                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        }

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
                            .foregroundStyle(color)
                            .monospacedDigit()
                            .contentTransition(.numericText())

                        HStack(spacing: 4) {
                            if let avg {
                                Text("→ \(thresholds.roundedGrade(for: avg))")
                                    .font(.caption2.bold())
                                    .foregroundStyle(color)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(color.opacity(0.14), in: Capsule())
                            }
                            Text("\(summary.evaluatedMarks.count) шт.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()

                let points = chronologicalTrend
                if points.count >= 2 {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Динамика среднего балла")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("Порог «5»: \(GradeCalculator.formatAverage(thresholds.minForFive))")
                                .font(.caption2)
                                .foregroundStyle(.green)
                        }

                        Chart {
                            RuleMark(y: .value("Порог 5", thresholds.minForFive))
                                .foregroundStyle(.green.opacity(0.5))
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
                    .padding(.vertical, 2)
                }

                HStack(spacing: 8) {
                    Button(action: onOpenCalculator) {
                        Label("Калькулятор", systemImage: "plus.forwardslash.minus")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .adaptiveGlassButton(prominent: false)

                    Button(action: onOpenCorrection) {
                        Label("Исправить", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .adaptiveGlassButton(prominent: true)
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
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contextMenu {
            Button(action: onOpenCalculator) {
                Label("Калькулятор оценок", systemImage: "plus.forwardslash.minus")
            }
            Button(action: onOpenCorrection) {
                Label("Симулятор исправления", systemImage: "wand.and.stars")
            }
        }
    }

    private func shortRuDate(_ raw: String) -> String {
        if let d = CalendarDay.parse(raw) {
            return d.ruShortDateTitle
        }
        return raw
    }

    private func avgColor(_ val: Double?) -> Color {
        guard let val else { return .secondary }
        switch thresholds.roundedGrade(for: val) {
        case 5: return Color(red: 0.12, green: 0.65, blue: 0.34)
        case 4: return Color(red: 0.18, green: 0.48, blue: 0.88)
        case 3: return Color(red: 0.88, green: 0.56, blue: 0.12)
        default: return Color(red: 0.84, green: 0.24, blue: 0.22)
        }
    }
}
