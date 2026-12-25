import Foundation

/// A history row is a lesson as it was taught, not the due date projection used by the diary.
public struct LessonHistoryEntry: Identifiable, Sendable {
    public let id: String
    public let date: CalendarDay
    public let number: Int
    public let topic: String
    public let details: [String]
    public let marks: [String]
    public let assignments: [Assignment]
    public let copyText: String
    private let searchKey: String
    private let start: Int

    public struct Assignment: Sendable {
        public let text: String
        public let urls: [URL]
        public let files: [AttachmentFileDTO]
    }

    private init(_ lesson: HomeworkLessonDTO, subject: StudiedSubject, date: CalendarDay) {
        self.date = date
        number = lesson.number ?? 0
        start = DiaryDates.minutesOfDay(lesson.datetimeFrom) ?? 0
        if let sourceID = lesson.identity?.id, sourceID > 0 {
            id = "lesson-\(sourceID)"
        } else {
            id = "\(subject.id)/\(date.isoString)/\(number)/\(start)"
        }

        var seen = Set<String>()
        func distinct(_ raw: String?) -> String? {
            guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  text != HomeworkTransferEngine.noDataText,
                  seen.insert(HomeworkTransferEngine.normalizeName(text)).inserted else { return nil }
            return text
        }
        topic = distinct(lesson.contentName) ?? ""
        details = [lesson.contentDescription, lesson.contentAdditionalMaterial].compactMap(distinct)
        marks = lesson.estimates?.map(\.displayText).filter { !$0.isEmpty } ?? []
        var copy = ["\(subject.name) · \(date.ruShortString)", topic] + details
        var tasks: [Assignment] = []
        var unique = Set<HomeworkTaskDTO>()
        for item in HomeworkTransferEngine.extractMeaningfulTasks(lesson.tasks) where unique.insert(item).inserted {
            let text = HomeworkTextFormatter.fixGluedURLs(item.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            let files = item.files ?? []
            let urls = HomeworkTextFormatter.extractURLs(from: text)
            let body = HomeworkTextFormatter.bodyBesideResources(text)
            tasks.append(Assignment(text: body, urls: urls, files: files))
            if text != HomeworkTransferEngine.noDataText { copy.append(text) }
            copy += files.map(\.displayName)
        }
        assignments = tasks
        copyText = copy.filter { !$0.isEmpty }.joined(separator: "\n")
        searchKey = HomeworkTransferEngine.normalizeName(copy.dropFirst().joined(separator: " "))
    }

    public static func entries(from lessons: [HomeworkLessonDTO], for subject: StudiedSubject,
                               through today: CalendarDay) -> [Self] {
        let name = HomeworkTransferEngine.normalizeName(subject.name)
        var byID: [String: Self] = [:]
        for lesson in lessons where !lesson.isCancelled {
            if let id = lesson.subjectId, id > 0, subject.id > 0 {
                guard id == subject.id else { continue }
            } else {
                guard !name.isEmpty, HomeworkTransferEngine.normalizeName(lesson.subjectName) == name else { continue }
            }
            guard let date = DiaryDates.schoolDay(lesson.datetimeFrom), date <= today else { continue }
            let entry = Self(lesson, subject: subject, date: date)
            byID[entry.id] = entry
        }
        return byID.values.filter {
            !$0.topic.isEmpty || !$0.details.isEmpty || !$0.marks.isEmpty || !$0.assignments.isEmpty
        }.sorted { ($0.date, $0.number, $0.start, $0.id) > ($1.date, $1.number, $1.start, $1.id) }
    }

    public static func search(_ query: String, in entries: [Self]) -> [Self] {
        let terms = HomeworkTransferEngine.normalizeName(query).split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return entries }
        return entries.filter { entry in terms.allSatisfy { entry.searchKey.contains($0) } }
    }
}
