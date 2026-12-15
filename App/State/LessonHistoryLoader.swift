import Foundation
import DiaryCore

/// Per-screen value. Loading another subject must never change a pushed history view.
struct LessonHistoryResult: Sendable {
    let entries: [LessonHistoryEntry]
    let savedOnly: Bool

    static func load(subject: StudiedSubject, student: StudentProfile, api: DiaryAPIClient,
                     today: CalendarDay, cached: [HomeworkLessonDTO]) async throws -> Self {
        let year = DiaryDates.academicYearBounds(for: today)
        let from = CalendarDay.parse(year.from) ?? today.addingDays(-365)
        try Task.checkCancellation()
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["DIARY_PREVIEW"] != nil {
            return Self(entries: LessonHistoryEntry.entries(from: cached, for: subject, through: today),
                        savedOnly: false)
        }
        #endif

        let lessons: [HomeworkLessonDTO]
        var savedOnly = false
        if subject.id > 0 {
            do {
                lessons = try await api.fetchLessonsBySubject(educationId: student.educationId,
                    groupId: student.groupId, subjectId: subject.id, fromDay: from, toDay: today)
            } catch {
                try Task.checkCancellation()
                lessons = cached
                savedOnly = true
            }
        } else {
            lessons = cached
            savedOnly = true
        }
        try Task.checkCancellation()
        let entries = LessonHistoryEntry.entries(from: lessons, for: subject, through: today)
            .filter { $0.date >= from }
        return Self(entries: entries, savedOnly: savedOnly)
    }
}
