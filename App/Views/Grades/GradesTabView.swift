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

/// Apple Health + Apple Stocks-inspired Grades overview with circular GPA ring,
/// smart near-threshold insights, sorting, inline sparklines, swipe actions,
/// and native push navigation into SubjectDetailView.
struct GradesTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var calculatorSubject: SubjectGradesSummary?
    @State private var correctionSubject: SubjectGradesSummary?
    @State private var searchText = ""
    @State private var sortOrder: GradesSortOrder = .alphabetical
    @Namespace private var periodNamespace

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

    /// Subjects within 0.25 points below the next grade boundary (e.g. 4.35–4.59 for a 4.60 school).
    private var nearThresholdInsights: [(summary: SubjectGradesSummary, targetGrade: Int, neededFives: Int)] {
        let useW = vm.preferences.isUsedWeight
        var out: [(SubjectGradesSummary, Int, Int)] = []
        for s in vm.subjectGrades {
            guard !s.evaluatedMarks.isEmpty,
                  let avg = s.displayedAverage(useWeights: useW),
                  avg + 1e-6 < thresholds.minForFive else { continue }
            let target = thresholds.suggestedTarget(from: avg)
            let gap = target - avg
            guard gap > 0.001 && gap <= 0.28 else { continue }
            if let needed = GradeCalculator.countNeeded(
                currentMarks: s.evaluatedMarks,
                addingGrade: 5,
                workWeight: 1.0,
                targetAverage: target,
                useWeights: useW
            ), needed > 0 && needed <= 3 {
                out.append((s, thresholds.roundedGrade(for: target), needed))
            }
        }
        return out.sorted { $0.2 < $1.2 }.prefix(2).map { $0 }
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
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Сортировка", selection: $sortOrder) {
                        ForEach(GradesSortOrder.allCases) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }

                    Divider()

                    Toggle("Учитывать вес оценок", isOn: $prefs.isUsedWeight)

                    GradeThresholdPicker(cutoff: $prefs.gradeRoundingCutoff)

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
        let insights = searchText.isEmpty ? nearThresholdInsights : []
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
                            appleHealthHeroCard(overall: overall)
                        }
                    }

                    if !insights.isEmpty {
                        Section("Рядом с порогом") {
                            ForEach(insights, id: \.summary.id) { item in
                                NavigationLink {
                                    SubjectDetailView(summary: item.summary, vm: vm)
                                } label: {
                                    HStack(spacing: 12) {
                                        SubjectIconBadge(subjectName: item.summary.subjectName, size: 32)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.summary.subjectName)
                                                .font(.subheadline.weight(.semibold))
                                                .lineLimit(1)
                                            Text("До «\(item.targetGrade)» — \(item.neededFives == 1 ? "1 пятёрка" : "\(item.neededFives) пятёрки")")
                                                .font(.caption)
                                                .foregroundStyle(.orange)
                                        }

                                        Spacer(minLength: 6)

                                        let avg = item.summary.displayedAverage(useWeights: vm.preferences.isUsedWeight)
                                        Text(GradeCalculator.formatAverage(avg))
                                            .font(.system(size: 15, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(GradeColorPalette.color(for: avg, thresholds: thresholds))
                                            .fixedSize()
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                    }

                    Section("Предметы") {
                        ForEach(subjects) { summary in
                            NavigationLink {
                                SubjectDetailView(summary: summary, vm: vm)
                            } label: {
                                SubjectStocksRow(
                                    summary: summary,
                                    useWeights: vm.preferences.isUsedWeight,
                                    highlightMarks: vm.preferences.highlightMarks,
                                    thresholds: thresholds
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

    private func appleHealthHeroCard(overall: Double) -> some View {
        let ringColor = GradeColorPalette.color(for: overall, thresholds: thresholds)
        let progress = min(1.0, max(0.0, overall / 5.0))
        let rounded = thresholds.roundedGrade(for: overall)

        return HStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(ringColor.opacity(0.16), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(ringColor.gradient, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(duration: 0.55), value: progress)

                VStack(spacing: 0) {
                    Text(GradeCalculator.formatAverage(overall))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(ringColor)
                    Text("→ \(rounded)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 74, height: 74)

            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Средний балл")
                        .font(.headline)
                    Text(vm.preferences.isUsedWeight ? "С учётом веса работ" : "Без учёта веса работ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("На «5»")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("\(fivesSubjectCount) из \(vm.subjectGrades.filter { !$0.evaluatedMarks.isEmpty }.count)")
                            .font(.subheadline.monospacedDigit().bold())
                            .contentTransition(.numericText())
                            .foregroundStyle(Color(red: 0.12, green: 0.65, blue: 0.34))
                    }

                    Divider()
                        .frame(height: 24)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Порог «5»")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(GradeCalculator.formatAverage(thresholds.minForFive))
                            .font(.subheadline.monospacedDigit().bold())
                            .contentTransition(.numericText())
                            .foregroundStyle(Color.accentColor)
                            .accessibilityIdentifier("grades.threshold")
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Apple Stocks Row with Mini Sparkline

private struct SubjectStocksRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let summary: SubjectGradesSummary
    let useWeights: Bool
    let highlightMarks: Bool
    let thresholds: GradeThresholds

    private var avg: Double? {
        summary.displayedAverage(useWeights: useWeights)
    }

    private var trend: [GradeTrendPoint] {
        GradeColorPalette.trendPoints(for: summary, useWeights: useWeights)
    }

    var body: some View {
        let color = GradeColorPalette.color(for: avg, thresholds: thresholds)
        let recent = Array(summary.evaluatedMarks.prefix(typeSize.isAccessibilitySize ? 3 : 5))
        let points = typeSize >= .xxLarge ? [] : trend
        let minVal = points.map(\.runningAverage).min() ?? 2.0
        let maxVal = points.map(\.runningAverage).max() ?? 5.0
        let baseline = max(1.0, minVal - 0.35)
        let ceiling = min(5.15, max(baseline + 0.55, maxVal + 0.12))

        HStack(spacing: 10) {
            SubjectIconBadge(subjectName: summary.subjectName, size: 32)

            VStack(alignment: .leading, spacing: 4) {
                Text(summary.subjectName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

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
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(color)
                    .fixedSize()

                if let avg {
                    Text("→ \(thresholds.roundedGrade(for: avg))")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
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
