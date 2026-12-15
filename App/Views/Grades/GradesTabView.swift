import SwiftUI
import Charts
import DiaryCore

private enum GradesSortOrder: String, CaseIterable, Identifiable {
    case alphabetical = "А–Я"
    case lowestFirst = "Сначала подтянуть"
    case highestFirst = "Сначала лучшие"
    case mostMarks = "Больше оценок"
    var id: String { rawValue }
}

/// One row per subject. A reachable grade target is shown in that row.
struct GradesTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var calculatorSubject: SubjectGradesSummary?
    @State private var correctionSubject: SubjectGradesSummary?
    @State private var searchText = ""
    @State private var sortOrder: GradesSortOrder = .alphabetical
    @Namespace private var periodNamespace
    @Environment(\.dynamicTypeSize) private var typeSize

    private var thresholds: GradeThresholds { vm.preferences.gradeThresholds }

    private var sortedSubjects: [SubjectGradesSummary] {
        let useW = vm.preferences.isUsedWeight
        switch sortOrder {
        case .alphabetical:
            return vm.subjectGrades.sorted { $0.subjectName < $1.subjectName }
        case .lowestFirst:
            return vm.subjectGrades.sorted {
                let a = $0.displayedAverage(useWeights: useW) ?? 6.0
                let b = $1.displayedAverage(useWeights: useW) ?? 6.0
                return a != b ? a < b : $0.subjectName < $1.subjectName
            }
        case .highestFirst:
            return vm.subjectGrades.sorted {
                let a = $0.displayedAverage(useWeights: useW) ?? -1.0
                let b = $1.displayedAverage(useWeights: useW) ?? -1.0
                return a != b ? a > b : $0.subjectName < $1.subjectName
            }
        case .mostMarks:
            return vm.subjectGrades.sorted {
                let c0 = $0.evaluatedMarks.count
                let c1 = $1.evaluatedMarks.count
                return c0 != c1 ? c0 > c1 : $0.subjectName < $1.subjectName
            }
        }
    }

    private var filteredSubjects: [SubjectGradesSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return sortedSubjects }
        return sortedSubjects.filter { $0.subjectName.localizedCaseInsensitiveContains(q) }
    }

    private func nearThresholdInsights(for subject: SubjectGradesSummary) -> String? {
        let weighted = vm.preferences.isUsedWeight
        guard vm.selectedGradeMode != .finalGrades,
              let average = subject.displayedAverage(useWeights: weighted), average < thresholds.minForFive else { return nil }
        let target = thresholds.suggestedTarget(from: average)
        guard target - average <= 0.28,
              let count = GradeCalculator.countNeeded(currentMarks: subject.evaluatedMarks,
                  addingGrade: 5, workWeight: 1, targetAverage: target, useWeights: weighted),
              (1...3).contains(count) else { return nil }
        let work = count == 1 ? "1 пятёрка" : "\(count) пятёрки"
        return "До «\(thresholds.roundedGrade(for: target))» — \(work)"
    }

    private var overallAverage: Double? {
        let avgs = vm.subjectGrades.compactMap { $0.displayedAverage(useWeights: vm.preferences.isUsedWeight) }
        guard !avgs.isEmpty else { return nil }
        return avgs.reduce(0, +) / Double(avgs.count)
    }

    private var fivesSubjectCount: Int {
        vm.subjectGrades.filter { summary in
            guard let avg = summary.displayedAverage(useWeights: vm.preferences.isUsedWeight) else { return false }
            return thresholds.roundedGrade(for: avg) == 5
        }.count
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
        VStack(spacing: 0) {
            periodRibbon
            gradesList
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Оценки")
        .navigationBarTitleDisplayMode(embedInNavigationStack ? .large : .inline)
        .searchable(text: $searchText, prompt: "Поиск предмета")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Сортировка", selection: $sortOrder) {
                        ForEach(GradesSortOrder.allCases) { order in
                            Text(order.rawValue).tag(order)
                        }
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
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm, tab: .grades)
            }
        }
        .sheet(item: $calculatorSubject) { subject in
            GradeCalculatorSheet(
                subject: subject,
                useWeights: vm.preferences.isUsedWeight,
                thresholds: thresholds,
                haptics: vm.haptics
            )
            .adaptiveSheetChrome(detents: [.large])
        }
        .sheet(item: $correctionSubject) { subject in
            GradeCorrectionSheet(
                subject: subject,
                useWeights: vm.preferences.isUsedWeight,
                thresholds: thresholds,
                haptics: vm.haptics
            )
            .adaptiveSheetChrome(detents: [.large])
        }
    }

    // MARK: - Native Draggable Liquid Glass Segmented Lens (<=4 periods) / Morphing Ribbon Fallback

    private var segmentedPeriodBinding: Binding<GradesSelectionMode> {
        Binding(
            get: {
                vm.selectedGradeMode ?? vm.periods.first.map { .period($0) } ?? .finalGrades
            },
            set: { newMode in
                guard newMode != vm.selectedGradeMode else { return }
                Task { await vm.selectGradeMode(newMode) }
            }
        )
    }

    private func shortPeriodLabel(_ raw: String) -> String {
        raw.replacingOccurrences(of: "четверть", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "полугодие", with: "полуг.", options: .caseInsensitive)
            .replacingOccurrences(of: "триместр", with: "трим.", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder
    private var periodRibbon: some View {
        if !vm.periods.isEmpty && vm.periods.count <= 5 && vm.periods.allSatisfy({ shortPeriodLabel($0.name).count <= 4 }) {
            Picker("Период", selection: segmentedPeriodBinding) {
                ForEach(vm.periods) { period in
                    Text(shortPeriodLabel(period.name))
                        .accessibilityLabel(period.name)
                        .tag(GradesSelectionMode.period(period))
                }
                Text("Итог")
                    .tag(GradesSelectionMode.finalGrades)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        } else {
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
                                    .padding(.horizontal, 13)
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
                                .padding(.horizontal, 13)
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
    }

    // MARK: - Apple Health + Stocks List

    private var gradesList: some View {
        let subjects = filteredSubjects
        return Group {
            if vm.isLoadingMarks && vm.subjectGrades.isEmpty {
                ProgressView("Загрузка оценок…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = vm.marksError, vm.subjectGrades.isEmpty {
                ContentUnavailableView {
                    Label("Оценки недоступны", systemImage: "wifi.exclamationmark")
                } description: { Text(error) } actions: {
                    Button("Повторить") { Task { await vm.refreshAll() } }.adaptiveGlassButton()
                }
            } else if !searchText.isEmpty && subjects.isEmpty {
                ContentUnavailableView.search
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.subjectGrades.isEmpty {
                ContentUnavailableView(
                    "Оценок нет",
                    systemImage: "tray",
                    description: Text("За выбранный период оценки не выставлены")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if let error = vm.marksError { Label(error, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.secondary) }
                    if searchText.isEmpty, let overall = overallAverage {
                        Section {
                            gradeSummary(overall: overall)
                        }
                    }

                    Section {
                        ForEach(subjects) { summary in
                            NavigationLink {
                                SubjectDetailView(summary: summary, vm: vm)
                            } label: {
                                SubjectStocksRow(
                                    summary: summary,
                                    useWeights: vm.preferences.isUsedWeight,
                                    highlightMarks: vm.preferences.highlightMarks,
                                    thresholds: thresholds,
                                    hint: nearThresholdInsights(for: summary)
                                )
                            }
                            .accessibilityIdentifier("grades.subject.\(summary.subjectName)")
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    vm.haptics.trigger(.tap)
                                    correctionSubject = summary
                                } label: {
                                    Label("Исправить", systemImage: "wand.and.stars")
                                }
                                .tint(.indigo)

                                Button {
                                    vm.haptics.trigger(.tap)
                                    calculatorSubject = summary
                                } label: {
                                    Label("Калькулятор", systemImage: "plus.forwardslash.minus")
                                }
                                .tint(.accentColor)
                            }
                            .contextMenu {
                                Button {
                                    vm.haptics.trigger(.tap)
                                    calculatorSubject = summary
                                } label: {
                                    Label("Калькулятор оценок", systemImage: "plus.forwardslash.minus")
                                }
                                Button {
                                    vm.haptics.trigger(.tap)
                                    correctionSubject = summary
                                } label: {
                                    Label("Симулятор исправления", systemImage: "wand.and.stars")
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(14)
                .contentMargins(.top, 8, for: .scrollContent)
                .adaptiveSoftScrollEdge(.vertical)
                .refreshable {
                    if let mode = vm.selectedGradeMode {
                        await vm.selectGradeMode(mode)
                    } else {
                        await vm.refreshAll(forceNetwork: true)
                    }
                }
            }
        }
    }

    // MARK: - Apple Health Circular GPA Hero Card

    private func gradeSummary(overall: Double) -> some View {
        let count = vm.subjectGrades.filter { !$0.evaluatedMarks.isEmpty }.count
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Средний балл").font(.headline)
                    Text(vm.preferences.isUsedWeight ? "С учётом веса работ" : "Без учёта веса работ")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(GradeCalculator.formatAverage(overall))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            Divider()
            layout {
                Text("На «5» — \(fivesSubjectCount) из \(count)")
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Text("Порог «5»").foregroundStyle(.secondary)
                    Text(GradeCalculator.formatAverage(thresholds.minForFive))
                        .fontWeight(.semibold)
                        .contentTransition(.numericText())
                        .accessibilityIdentifier("grades.threshold")
                }
            }
            .font(.subheadline.monospacedDigit())
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Apple Stocks Row with Mini Sparkline

private struct SubjectStocksRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let summary: SubjectGradesSummary
    let useWeights: Bool
    let highlightMarks: Bool
    let thresholds: GradeThresholds
    let hint: String?

    private var avg: Double? {
        summary.displayedAverage(useWeights: useWeights)
    }

    private var trend: [GradeTrendPoint] {
        GradeColorPalette.trendPoints(for: summary, useWeights: useWeights)
    }

    var body: some View {
        let color = GradeColorPalette.color(for: avg, thresholds: thresholds)
        let recent = Array(summary.evaluatedMarks.prefix(typeSize.isAccessibilitySize ? 3 : 5))
        let points = typeSize >= .xLarge || hint != nil ? [] : trend
        let minVal = points.map(\.runningAverage).min() ?? 2.0
        let maxVal = points.map(\.runningAverage).max() ?? 5.0
        let baseline = max(1.0, minVal - 0.35)
        let ceiling = min(5.15, max(baseline + 0.55, maxVal + 0.12))

        HStack(spacing: 10) {
            if !typeSize.isAccessibilitySize { SubjectIconBadge(subjectName: summary.subjectName, size: 32) }

            VStack(alignment: .leading, spacing: 4) {
                Text(summary.subjectName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)

                if let hint {
                    Text(hint).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 5) {
                        if recent.isEmpty {
                            Text("Нет оценок")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        } else {
                            ForEach(recent) { mark in
                                Text("\(mark.numericValue)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(highlightMarks ? GradeColorPalette.color(forGrade: mark.numericValue) : .secondary)
                            }
                            if summary.evaluatedMarks.count > recent.count {
                                Text("+\(summary.evaluatedMarks.count - recent.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if points.count >= 2 {
                Chart {
                    if thresholds.minForFive >= baseline && thresholds.minForFive <= ceiling {
                        RuleMark(y: .value("Порог", thresholds.minForFive))
                            .lineStyle(StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
                            .foregroundStyle(Color.accentColor.opacity(0.28))
                    }

                    ForEach(points) { pt in
                        AreaMark(
                            x: .value("i", pt.id),
                            yStart: .value("min", baseline),
                            yEnd: .value("avg", pt.runningAverage)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [color.opacity(0.22), color.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("i", pt.id),
                            y: .value("avg", pt.runningAverage)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .foregroundStyle(color)
                    }
                }
                .chartYScale(domain: baseline...ceiling)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(width: 50, height: 24)
                .accessibilityHidden(true)
            }

            VStack(alignment: .trailing, spacing: 2) {
                Text(GradeCalculator.formatAverage(avg))
                    .font(.system(.body, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(color)
                    .fixedSize()

                if let avg, hint == nil {
                    Text("→ \(thresholds.roundedGrade(for: avg))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(color.opacity(0.14), in: Capsule())
                        .fixedSize()
                }
            }
        }
        .padding(.vertical, 3)
    }
}
