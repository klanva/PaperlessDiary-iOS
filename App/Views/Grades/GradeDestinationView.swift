import SwiftUI
import DiaryCore

/// Resolve against the live grade book instead of keeping a snapshot from the original tap.
struct GradeDestinationView: View {
    let vm: AppViewModel
    let target: GradeDestination
    @Environment(\.dismiss) private var dismiss
    @State private var resolving = true

    private var requestedPeriod: PeriodItemDTO? {
        guard case .work(let periodID, _) = target else { return nil }
        return vm.periods.first { $0.id == periodID }
    }

    private var subject: SubjectGradesSummary? {
        switch target {
        case .subject(let name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return vm.subjectGrades.first { $0.subjectName == trimmed }
                ?? vm.subjectGrades.first { $0.subjectName.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
        case .work(let periodID, let markID):
            guard case .period(let period) = vm.selectedGradeMode, period.id == periodID else { return nil }
            return vm.subjectGrades.first { $0.evaluatedMarks.contains { $0.sourceID == markID } }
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
            guard let period = requestedPeriod else { resolving = false; return }
            let mode = GradesSelectionMode.period(period)
            if vm.selectedGradeMode?.id != mode.id || (subject == nil && !vm.isLoadingMarks && !vm.isRefreshingAll) {
                await vm.selectGradeMode(mode)
            }
            if !Task.isCancelled { resolving = false }
        }
    }
}
