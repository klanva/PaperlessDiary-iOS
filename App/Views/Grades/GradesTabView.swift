import SwiftUI
import Charts
import DiaryCore

private enum GradesSortOrder: String, CaseIterable, Identifiable {
    case alphabetical = "А–Я"
    case newestMarks = "Сначала свежие"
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
    @State private var showGradeChanges = false
    @State private var reportCardShareItem: ReportCardImageShareItem?
    @State private var searchText = ""
    @State private var sortOrder: GradesSortOrder = .alphabetical
    @Environment(\.dynamicTypeSize) private var typeSize

    private var thresholds: GradeThresholds { vm.preferences.gradeThresholds }
    private var isFinalMode: Bool { vm.selectedGradeMode == .finalGrades }
    private var finalReportCard: FinalReportCard {
        isFinalMode ? FinalReportCard.build(from: vm.marks, periods: vm.periods) : FinalReportCard(columns: [], rows: [], activeSummaryColumn: nil, activeSummary: nil)
    }

    private var sortedSubjects: [SubjectGradesSummary] {
        let useW = vm.preferences.isUsedWeight
        switch sortOrder {
        case .alphabetical:
            return vm.subjectGrades.sorted { $0.subjectName < $1.subjectName }
        case .newestMarks:
            return vm.subjectGrades.sorted { lhs, rhs in
                let d0 = lhs.latestMarkDay ?? CalendarDay(year: 1970, month: 1, day: 1)
                let d1 = rhs.latestMarkDay ?? CalendarDay(year: 1970, month: 1, day: 1)
                if d0 != d1 { return d0 > d1 }
                let id0 = lhs.latestMark?.sourceID ?? 0
                let id1 = rhs.latestMark?.sourceID ?? 0
                if id0 != id1 { return id0 > id1 }
                return lhs.subjectName < rhs.subjectName
            }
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
        GradeCalculator.overallAverage(vm.subjectGrades, useWeights: vm.preferences.isUsedWeight)
    }

    private var fivesSubjectCount: Int {
        vm.subjectGrades.filter { summary in
            guard let avg = summary.displayedAverage(useWeights: vm.preferences.isUsedWeight) else { return false }
            return thresholds.roundedGrade(for: avg) == 5
        }.count
    }

    var body: some View {
        @Bindable var model = vm
        if embedInNavigationStack {
            NavigationStack(path: $model.gradePath) {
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
            if isFinalMode && !finalReportCard.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        vm.haptics.trigger(.tap)
                        shareReportCard(selectedColumn: finalReportCard.activeSummaryColumn)
                    } label: {
                        Label("Поделиться табелем", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("grades.shareReportToolbar")
                }
            } else if !vm.gradeChangeJournal.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    let hasRemoved = vm.gradeChangeJournal.events.contains { $0.kind == .removed }
                    Button {
                        vm.haptics.trigger(.tap)
                        showGradeChanges = true
                    } label: {
                        Label(
                            "Изменения оценок",
                            systemImage: hasRemoved ? "clock.badge.exclamationmark" : "clock.arrow.circlepath"
                        )
                    }
                    .accessibilityIdentifier("grades.changesToolbar")
                }
            }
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
                        showGradeChanges = true
                    } label: {
                        let changesCount = vm.gradeChangeJournal.count
                        Label(
                            changesCount > 0 ? "Изменения оценок (\(changesCount))" : "Изменения оценок",
                            systemImage: "clock.arrow.circlepath"
                        )
                    }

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
        .navigationDestination(for: GradeDestination.self) { target in
            GradeDestinationView(vm: vm, target: target)
        }
        .sheet(item: $calculatorSubject) { subject in
            GradeCalculatorSheet(
                subject: subject,
                useWeights: vm.preferences.isUsedWeight,
                thresholds: thresholds,
                workWeights: vm.preferences.workWeights,
                haptics: vm.haptics
            )
            .adaptiveSheetChrome(detents: [.large])
        }
        .sheet(isPresented: $showGradeChanges) {
            GradeChangesView(vm: vm) { event in
                if event.periodKey.hasPrefix("p_"), let pid = Int(event.periodKey.dropFirst(2)), pid > 0 {
                    vm.gradePath = [.subjectInPeriod(periodID: pid, subjectName: event.subjectName)]
                } else {
                    vm.gradePath = [.subject(event.subjectName)]
                }
            }
            .adaptiveSheetChrome(detents: [.large])
        }
#if canImport(UIKit)
        .sheet(item: $reportCardShareItem, onDismiss: {
            if let old = reportCardShareItem {
                try? FileManager.default.removeItem(at: old.fileURL)
            }
        }) { item in
            ActivityShareSheet(items: [item.fileURL])
                .ignoresSafeArea()
        }
#endif
        .alert(
            "Уточнить порог оценок?",
            isPresented: Binding(
                get: { vm.suggestedCutoffInference != nil },
                set: { if !$0 { vm.dismissSuggestedCutoff() } }
            ),
            presenting: vm.suggestedCutoffInference
        ) { suggestion in
            Button("Применить \(GradeCalculator.formatAverage(suggestion.minForFive))") {
                vm.acceptSuggestedCutoff()
            }
            Button("Оставить \(GradeCalculator.formatAverage(thresholds.minForFive))", role: .cancel) {
                vm.dismissSuggestedCutoff()
            }
        } message: { suggestion in
            Text("По прошлым четвертям в вашей школе «5» ставят с \(GradeCalculator.formatAverage(suggestion.minForFive)) (на основе \(suggestion.matchedPairs) оценок). Использовать этот порог?")
        }
    }

    // MARK: - Period selection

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
        if typeSize < .xxLarge && !vm.periods.isEmpty && vm.periods.count <= 5 && vm.periods.allSatisfy({ shortPeriodLabel($0.name).count <= 4 }) {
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
        } else if !vm.periods.isEmpty {
            Menu {
                Picker("Период", selection: segmentedPeriodBinding) {
                    ForEach(vm.periods) { period in
                        Text(period.name).tag(GradesSelectionMode.period(period))
                    }
                    Text("Итоговые оценки").tag(GradesSelectionMode.finalGrades)
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 8) {
                    Text(segmentedPeriodBinding.wrappedValue.title)
                        .font(.body.weight(.medium)).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Период")
            .accessibilityValue(segmentedPeriodBinding.wrappedValue.title)
            .accessibilityIdentifier("grades.periodMenu")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
        }
    }

    private func shareReportCard(selectedColumn: FinalPeriodColumn?) {
        let card = finalReportCard
        guard !card.isEmpty else { return }
        if let item = FinalReportCardRenderer.renderPNGFile(
            card: card,
            selectedColumn: selectedColumn,
            studentName: vm.selectedStudent?.shortName,
            groupName: vm.selectedStudent?.groupName,
            highlightMarks: vm.preferences.highlightMarks
        ) {
            reportCardShareItem = item
        }
    }

    // MARK: - Apple Health + Stocks List

    private var gradesList: some View {
        let subjects = filteredSubjects
        let reportCard = finalReportCard
        return Group {
            if vm.isLoadingMarks && vm.subjectGrades.isEmpty && reportCard.isEmpty {
                ProgressView("Загрузка оценок…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = vm.marksError, vm.subjectGrades.isEmpty && reportCard.isEmpty {
                ContentUnavailableView {
                    Label("Оценки недоступны", systemImage: "wifi.exclamationmark")
                } description: { Text(error) } actions: {
                    Button("Повторить") { Task { await vm.refreshAll() } }.adaptiveGlassButton(prominent: true)
                    if !vm.isSyncHubActive {
                        Button("Настроить сервер (для VPN)") {
                            vm.haptics.trigger(.tap)
                            vm.openSyncHubSettings()
                        }
                        .adaptiveGlassButton()
                    }
                }
            } else if isFinalMode && !reportCard.isEmpty {
                FinalGradesReportView(
                    vm: vm,
                    card: reportCard,
                    searchText: searchText,
                    onShare: { column in
                        shareReportCard(selectedColumn: column)
                    }
                )
            } else if !searchText.isEmpty && subjects.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.subjectGrades.isEmpty {
                ContentUnavailableView {
                    Label("Оценок нет", systemImage: "tray")
                } description: {
                    Text("За выбранный период оценки не выставлены")
                } actions: {
                    Button("Обновить") {
                        vm.haptics.trigger(.tap)
                        Task {
                            if let mode = vm.selectedGradeMode {
                                await vm.selectGradeMode(mode)
                            } else {
                                await vm.refreshAll(forceNetwork: true)
                            }
                        }
                    }
                    .adaptiveGlassButton()
                }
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
                            NavigationLink(value: GradeDestination.subject(summary.subjectName)) {
                                SubjectStocksRow(
                                    summary: summary,
                                    useWeights: vm.preferences.isUsedWeight,
                                    highlightMarks: vm.preferences.highlightMarks,
                                    thresholds: thresholds,
                                    isFinalMode: isFinalMode,
                                    hint: nearThresholdInsights(for: summary)
                                )
                            }
                            .accessibilityIdentifier("grades.subject.\(summary.subjectName)")
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if !isFinalMode {
                                    Button {
                                        vm.haptics.trigger(.tap)
                                        calculatorSubject = summary
                                    } label: {
                                        Label("Калькулятор", systemImage: "plus.forwardslash.minus")
                                    }
                                    .tint(.accentColor)
                                }
                            }
                        }
                    }

                    if searchText.isEmpty && !vm.gradeChangeJournal.isEmpty {
                        Section {
                            gradeChangesEntryRow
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

    // MARK: - Overall average for the selected period

    private func gradeSummary(overall: Double) -> some View {
        let count = vm.subjectGrades.filter { !$0.evaluatedMarks.isEmpty }.count
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Средний балл").font(.headline)
                    Text(isFinalMode ? "Итоговые оценки по периодам" : (vm.preferences.isUsedWeight ? "С учётом веса работ" : "Без учёта веса работ"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(thresholds.averageLabel(overall))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            Divider()
            layout {
                Text("На «5» — \(fivesSubjectCount) из \(count)")
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !isFinalMode {
                    HStack(spacing: 4) {
                        Text("Порог «5»").foregroundStyle(.secondary)
                        Text(GradeCalculator.formatAverage(thresholds.minForFive))
                            .fontWeight(.semibold)
                            .contentTransition(.numericText())
                            .accessibilityIdentifier("grades.threshold")
                    }
                }
            }
            .font(.subheadline.monospacedDigit())
        }
        .padding(.vertical, 4)
    }

    private var gradeChangesEntryRow: some View {
        let events = vm.gradeChangeJournal.events
        let latest = events.first
        let removedCount = events.filter { $0.kind == .removed }.count
        let deltaColor: Color = {
            guard let diff = latest?.averageDifference else { return .secondary }
            if diff > 0.004 { return GradeColorPalette.color(forGrade: 5) }
            if diff < -0.004 { return .red }
            return .secondary
        }()
        let subtitle: String = {
            guard let latest else { return "История изменений среднего балла" }
            let action: String
            switch latest.kind {
            case .added:
                action = "новая «\(latest.markValue)»"
            case .corrected:
                action = latest.previousMarkValue.map { "\($0) → \(latest.markValue)" } ?? "изменена на «\(latest.markValue)»"
            case .removed:
                action = "убрали «\(latest.markValue)»"
            }
            return "\(latest.subjectName) · \(action) (\(latest.coefficientLabel))"
        }()

        return Button {
            vm.haptics.trigger(.tap)
            showGradeChanges = true
        } label: {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            layout {
                HStack(spacing: 10) {
                    Image(systemName: removedCount > 0 ? "clock.badge.exclamationmark" : "clock.arrow.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(removedCount > 0 ? Color.red : Color.accentColor)
                        .frame(width: 28, height: 28)
                        .background((removedCount > 0 ? Color.red : Color.accentColor).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Изменения оценок")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 6) {
                    if let diffText = latest?.averageDifferenceText {
                        Text(diffText)
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(deltaColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(deltaColor.opacity(0.12), in: Capsule())
                            .fixedSize()
                    }
                    Text("\(events.count)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("grades.changesEntry")
    }
}

// MARK: - Apple Stocks Row with Mini Sparkline

private struct SubjectStocksRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let summary: SubjectGradesSummary
    let useWeights: Bool
    let highlightMarks: Bool
    let thresholds: GradeThresholds
    let isFinalMode: Bool
    let hint: String?

    private var avg: Double? {
        summary.displayedAverage(useWeights: useWeights)
    }

    private var trend: [GradeTrendPoint] {
        isFinalMode ? [] : GradeColorPalette.trendPoints(for: summary, useWeights: useWeights)
    }

    private func shortFinalTag(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "четверть", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "четв.", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "полугодие", with: "полуг.", options: .caseInsensitive)
            .replacingOccurrences(of: "триместр", with: "трим.", options: .caseInsensitive)
            .replacingOccurrences(of: "итоговая", with: "итог", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Итог" : cleaned
    }

    var body: some View {
        let color = GradeColorPalette.color(for: avg, thresholds: thresholds)
        let points = (isFinalMode || typeSize >= .xLarge || hint != nil) ? [] : trend
        let minVal = points.map(\.runningAverage).min() ?? 2.0
        let maxVal = points.map(\.runningAverage).max() ?? 5.0
        let baseline = max(1.0, minVal - 0.35)
        let ceiling = min(5.15, max(baseline + 0.55, maxVal + 0.12))

        let topLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))

        VStack(alignment: .leading, spacing: 6) {
            topLayout {
                if !typeSize.isAccessibilitySize {
                    SubjectIconBadge(subjectName: summary.subjectName, size: 32)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.subjectName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)

                    if isFinalMode {
                        finalPeriodPills
                    } else if summary.evaluatedMarks.isEmpty {
                        Text("Нет оценок")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    } else if !typeSize.isAccessibilitySize && summary.evaluatedMarks.count <= 8 {
                        allMarksFlow
                    }

                    if !isFinalMode, let hint, !typeSize.isAccessibilitySize, summary.evaluatedMarks.count <= 8 {
                        Text(hint)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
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

                let scoreLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(HStackLayout(spacing: 10))
                    : AnyLayout(VStackLayout(alignment: .trailing, spacing: 2))
                scoreLayout {
                    Text(thresholds.averageLabel(avg))
                        .font(.system(.body, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(color)
                        .fixedSize()

                    if !isFinalMode, let avg, hint == nil {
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

            if !isFinalMode && !summary.evaluatedMarks.isEmpty && (typeSize.isAccessibilitySize || summary.evaluatedMarks.count > 8) {
                allMarksFlow
                    .padding(.leading, typeSize.isAccessibilitySize ? 0 : 42)
            }

            if !isFinalMode, let hint, (typeSize.isAccessibilitySize || summary.evaluatedMarks.count > 8) {
                Text(hint)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, typeSize.isAccessibilitySize ? 0 : 42)
            }
        }
        .padding(.vertical, 3)
    }

    private var allMarksFlow: some View {
        FlowWrapStack(spacing: 5) {
            ForEach(summary.evaluatedMarks) { mark in
                Text("\(mark.numericValue)")
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(highlightMarks ? GradeColorPalette.color(forGrade: mark.numericValue) : .secondary)
            }
        }
    }

    private var finalPeriodPills: some View {
        FlowWrapStack(spacing: 5) {
            ForEach(summary.evaluatedMarks) { mark in
                let c = highlightMarks ? GradeColorPalette.color(forGrade: mark.numericValue) : .secondary
                HStack(spacing: 3) {
                    Text(shortFinalTag(mark.workTypeName))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(mark.numericValue)")
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(c)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(c.opacity(0.10), in: Capsule())
            }
        }
    }
}
