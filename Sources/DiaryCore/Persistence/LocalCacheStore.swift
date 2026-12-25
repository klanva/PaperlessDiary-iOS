import Foundation

/// Atomic per-student disk cache matching scoped Android cache files (`childs.json`, `scope2_*_<eduId>.json`).
public actor LocalCacheStore {
    private let baseDirectory: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.baseDirectory = caches.appendingPathComponent("PaperlessDiaryCache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.baseDirectory, withIntermediateDirectories: true)
    }

    public func saveStudents(_ students: [StudentProfile]) {
        write(students, fileName: "students_v1.json")
    }

    public func loadStudents() -> [StudentProfile]? {
        read([StudentProfile].self, fileName: "students_v1.json")
    }

    public struct StudentData: Sendable {
        public let lessons: [HomeworkLessonDTO]
        public let coverage: LessonCoverage
        public let schedule: [TimetableItem]
        public let subjects: [StudiedSubject]
        public let periods: [PeriodItemDTO]
        public let accounts: [FoodAccountDTO]
        public let sales: [FoodSaleDTO]
        public let events: [GatewayItemDTO]
    }

    public func studentData(educationId id: Int) -> StudentData {
        let diary = lessonRecord(educationId: id)
        return StudentData(lessons: diary?.lessons ?? [], coverage: diary?.coverage ?? LessonCoverage(),
                    schedule: loadTimetable(educationId: id) ?? [],
                    subjects: loadSubjects(educationId: id) ?? [], periods: loadPeriods(educationId: id) ?? [],
                    accounts: loadFoodAccounts(educationId: id) ?? [], sales: loadFoodSales(educationId: id) ?? [],
                    events: loadGateway(educationId: id) ?? [])
    }

    public func savePeriods(_ periods: [PeriodItemDTO], educationId: Int) {
        write(periods, fileName: "scope_periods_\(educationId).json")
    }

    public func loadPeriods(educationId: Int) -> [PeriodItemDTO]? {
        read([PeriodItemDTO].self, fileName: "scope_periods_\(educationId).json")
    }

    public func saveSubjects(_ subjects: [StudiedSubject], educationId: Int) {
        write(subjects, fileName: "scope_subjects_\(educationId).json")
    }

    public func loadSubjects(educationId: Int) -> [StudiedSubject]? {
        read([StudiedSubject].self, fileName: "scope_subjects_\(educationId).json")
    }

    public func saveTimetable(_ items: [TimetableItem], educationId: Int) {
        write(items, fileName: "scope_timetable_\(educationId).json")
    }

    public func loadTimetable(educationId: Int) -> [TimetableItem]? {
        read([TimetableItem].self, fileName: "scope_timetable_\(educationId).json")
    }

    /// Store the records and their dates in one atomic write. Older installations
    /// stored just an array. They can still show those lessons while offline.
    private struct LessonRecord: Codable {
        let lessons: [HomeworkLessonDTO]
        let coverage: LessonCoverage
    }

    public func saveLessons(_ lessons: [HomeworkLessonDTO], educationId: Int,
                            coverage: LessonCoverage = LessonCoverage()) {
        write(LessonRecord(lessons: lessons, coverage: coverage), fileName: "scope_lessons_\(educationId).json")
    }

    public func loadLessons(educationId: Int) -> [HomeworkLessonDTO]? {
        lessonRecord(educationId: educationId)?.lessons
    }

    private func lessonRecord(educationId: Int) -> LessonRecord? {
        let fileName = "scope_lessons_\(educationId).json"
        if let record = read(LessonRecord.self, fileName: fileName) { return record }
        guard let old = read([HomeworkLessonDTO].self, fileName: fileName) else { return nil }
        return LessonRecord(lessons: old, coverage: LessonCoverage())
    }

    public func saveMarks(_ marks: [MarkItemDTO], educationId: Int, periodKey: String) {
        let safeKey = periodKey.replacingOccurrences(of: "/", with: "_")
        write(marks, fileName: "scope_marks_\(educationId)_\(safeKey).json")
    }

    public func loadMarks(educationId: Int, periodKey: String) -> [MarkItemDTO]? {
        let safeKey = periodKey.replacingOccurrences(of: "/", with: "_")
        return read([MarkItemDTO].self, fileName: "scope_marks_\(educationId)_\(safeKey).json")
    }

    public func saveGradeJournal(_ journal: GradeChangeJournal, educationId: Int) {
        write(journal, fileName: "scope_grade_journal_\(educationId).json")
    }

    public func loadGradeJournal(educationId: Int) -> GradeChangeJournal {
        read(GradeChangeJournal.self, fileName: "scope_grade_journal_\(educationId).json") ?? GradeChangeJournal()
    }

    public func saveFoodAccounts(_ accounts: [FoodAccountDTO], educationId: Int) {
        write(accounts, fileName: "scope_food_accounts_\(educationId).json")
    }

    public func loadFoodAccounts(educationId: Int) -> [FoodAccountDTO]? {
        read([FoodAccountDTO].self, fileName: "scope_food_accounts_\(educationId).json")
    }

    public func saveFoodSales(_ sales: [FoodSaleDTO], educationId: Int) {
        write(sales, fileName: "scope_food_sales_\(educationId).json")
    }

    public func loadFoodSales(educationId: Int) -> [FoodSaleDTO]? {
        read([FoodSaleDTO].self, fileName: "scope_food_sales_\(educationId).json")
    }

    public func saveGateway(_ events: [GatewayItemDTO], educationId: Int) {
        write(events, fileName: "scope_gateway_\(educationId).json")
    }

    public func loadGateway(educationId: Int) -> [GatewayItemDTO]? {
        read([GatewayItemDTO].self, fileName: "scope_gateway_\(educationId).json")
    }

    public func clearAll() {
        try? FileManager.default.removeItem(at: baseDirectory)
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
    }

    private func write<T: Encodable>(_ value: T, fileName: String) {
        let target = baseDirectory.appendingPathComponent(fileName)
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: target, options: .atomic)
    }

    private func read<T: Decodable>(_ type: T.Type, fileName: String) -> T? {
        let target = baseDirectory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: target) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }
}
