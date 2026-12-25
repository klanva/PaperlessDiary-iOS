import SwiftUI
import DiaryCore

/// Resolve against the live grade book instead of keeping a snapshot from the original tap.
struct GradeDestinationView: View {
    let vm: AppViewModel
    let target: GradeDestination
    @Environment(\.dismiss) private var dismiss
    @State private var resolving = true

    private var requestedPeriod: PeriodItemDTO? {
        switch target {
        case .work(let periodID, _), .subjectInPeriod(let periodID, _):
            return vm.periods.first { $0.id == periodID }
        case .subject:
            return nil
        }
    }

    private var subject: SubjectGradesSummary? {
        switch target {
        case .subject(let name):
            return matchSubject(named: name)
        case .subjectInPeriod(let periodID, let name):
            guard case .period(let period) = vm.selectedGradeMode, period.id == periodID else { return nil }
            return matchSubject(named: name)
        case .work(let periodID, let markID):
            guard case .period(let period) = vm.selectedGradeMode, period.id == periodID else { return nil }
            return vm.subjectGrades.first { $0.evaluatedMarks.contains { $0.sourceID == markID } }
        }
    }

    /// If all marks in a subject were removed, still show its change history instead of an empty error screen.
    private var removedSubjectHistory: (name: String, events: [GradeChangeEvent])? {
        let subjectName: String
        let periodKey: String?
        switch target {
        case .subject(let name):
            subjectName = name
            periodKey = vm.currentPeriodKey
        case .subjectInPeriod(let periodID, let name):
            subjectName = name
            periodKey = "p_\(periodID)"
        case .work:
            return nil
        }
        let cleaned = subjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let scoped = vm.gradeChanges(forSubject: cleaned, periodKey: periodKey)
        let events = scoped.isEmpty ? vm.gradeChanges(forSubject: cleaned, periodKey: nil) : scoped
        guard !events.isEmpty else { return nil }
        return (cleaned, events)
    }

    private func matchSubject(named raw: String) -> SubjectGradesSummary? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = vm.subjectGrades.first(where: { $0.subjectName == trimmed }) {
            return exact
        }
        if let insensitive = vm.subjectGrades.first(where: {
            $0.subjectName.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return insensitive
        }
        let norm = HomeworkTransferEngine.normalizeName(trimmed)
        return vm.subjectGrades.first {
            HomeworkTransferEngine.normalizeName($0.subjectName) == norm
        }
    }

    private var focus: Int? {
        if case .work(_, let markID) = target { return markID }
        return nil
    }

    var body: some View {
        Group {
            if let subject {
                SubjectDetailView(summary: subject, vm: vm, focusedMarkID: focus)
            } else if resolving || vm.isRefreshingAll || vm.isLoadingMarks {
                ProgressView("Загрузка оценок…")
            } else if let history = removedSubjectHistory {
                List {
                    Section {
                        Label("Текущих оценок по предмету за выбранный период нет.", systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Section("История изменений") {
                        ForEach(history.events) { event in
                            GradeChangeEventRow(
                                event: event,
                                thresholds: vm.preferences.gradeThresholds,
                                highlightMarks: vm.preferences.highlightMarks,
                                showSubject: false,
                                showDateInTimestamp: true,
                                referenceToday: vm.today
                            )
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .adaptiveSoftScrollEdge(.vertical)
                .navigationTitle(history.name)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                ContentUnavailableView {
                    Label("Оценка недоступна", systemImage: "book.closed")
                } description: {
                    Text(vm.marksError ?? "В журнале больше нет этой записи для выбранного ученика.")
                } actions: {
                    if vm.marksError != nil {
                        Button("Повторить") { Task { await vm.refreshAll() } }
                    }
                    Button("К списку оценок") { dismiss() }
                }
            }
        }
        .task(id: requestedPeriod) {
            guard let period = requestedPeriod else {
                if !vm.periods.isEmpty || (!vm.isRefreshingAll && !vm.isLoadingMarks) {
                    resolving = false
                }
                return
            }
            resolving = true
            let mode = GradesSelectionMode.period(period)
            if vm.selectedGradeMode?.id != mode.id || (subject == nil && !vm.isLoadingMarks && !vm.isRefreshingAll) {
                await vm.selectGradeMode(mode)
            }
            if !Task.isCancelled { resolving = false }
        }
    }
}
