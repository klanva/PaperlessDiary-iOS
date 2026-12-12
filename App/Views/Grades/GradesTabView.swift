import SwiftUI
import Charts
import DiaryCore

/// Apple Health + Apple Stocks-inspired Grades overview with circular GPA ring,
/// inline sparklines, swipe actions, and native push navigation into SubjectDetailView.
struct GradesTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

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
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm)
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

    // MARK: - Single-Selection Liquid Glass Period Ribbon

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

    // MARK: - Apple Health + Stocks List

    private var gradesList: some View {
        Group {
            if vm.isLoadingMarks && vm.subjectGrades.isEmpty {
                ProgressView("Загрузка оценок…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !searchText.isEmpty && filteredSubjects.isEmpty {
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
                    if searchText.isEmpty, let overall = overallAverage {
                        Section {
                            appleHealthHeroCard(overall: overall)
                        }
                    }

                    Section("Предметы") {
                        ForEach(filteredSubjects) { summary in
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
                        Text("\(fivesSubjectCount) из \(vm.subjectGrades.count)")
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
        let recent = Array(summary.evaluatedMarks.prefix(5))

        HStack(spacing: 10) {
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

            if trend.count >= 2 {
                Chart(trend) { pt in
                    AreaMark(
                        x: .value("i", pt.id),
                        yStart: .value("min", 2.0),
                        yEnd: .value("avg", pt.runningAverage)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(color.opacity(0.16))

                    LineMark(
                        x: .value("i", pt.id),
                        y: .value("avg", pt.runningAverage)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .foregroundStyle(color)
                }
                .chartYScale(domain: 2.0...5.05)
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
