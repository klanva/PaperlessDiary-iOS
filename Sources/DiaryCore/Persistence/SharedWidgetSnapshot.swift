import Foundation

public enum DiaryAppGroup {
    public static let suiteName = "group.com.andrewbpc.paperlessdiary"

    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: suiteName) ?? .standard
    }
}

public struct SharedLessonSlot: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(number)-\(startMinutes)-\(subjectName)" }
    public let number: Int
    public let subjectName: String
    public let startMinutes: Int
    public let endMinutes: Int
    public let startTimeLabel: String
    public let endTimeLabel: String

    public init(
        number: Int,
        subjectName: String,
        startMinutes: Int,
        endMinutes: Int,
        startTimeLabel: String,
        endTimeLabel: String
    ) {
        self.number = number
        self.subjectName = subjectName
        self.startMinutes = startMinutes
        self.endMinutes = endMinutes
        self.startTimeLabel = startTimeLabel
        self.endTimeLabel = endTimeLabel
    }
}

public struct SharedHomeworkPreview: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let subject: String
    public let text: String
    public let isCompleted: Bool

    public init(id: String, subject: String, text: String, isCompleted: Bool) {
        self.id = id
        self.subject = subject
        self.text = text
        self.isCompleted = isCompleted
    }
}

public struct SharedDayPreview: Codable, Hashable, Sendable {
    public let day: CalendarDay
    public let lessons: [SharedLessonSlot]
    public let due: CalendarDay
    public var tasks: [SharedHomeworkPreview]
    /// Nil for snapshots written before availability was tracked.
    public var homeworkAvailable: Bool? = nil
    public var remaining: Int { tasks.lazy.filter { !$0.isCompleted }.count }
}

extension DiaryCalendar {
    /// One projection powers app shortcuts, current widgets and their midnight rollover.
    /// Include day seven at the minimum horizon but never invent days outside the diary.
    public func snapshot(for today: CalendarDay, student: StudentProfile, completed: Set<String>,
                         grades: [SubjectGradesSummary], useWeights: Bool, thresholds: GradeThresholds,
                         reminderMinutes: Int?, updatedAt: Date = Date()) -> SharedDiarySnapshot {
        let current = preview(for: today, completed: completed)
        let upcoming = (1...7).compactMap { offset -> SharedDayPreview? in
            let day = today.addingDays(offset)
            guard days[day] != nil else { return nil }
            return preview(for: day, completed: completed)
        }
        let overall = GradeCalculator.overallAverage(grades, useWeights: useWeights)
        var averages: [String: Double] = [:]
        for subject in grades where averages.count < 12 {
            averages[subject.subjectName] = subject.displayedAverage(useWeights: useWeights)
        }
        return SharedDiarySnapshot(
            updatedAt: updatedAt, educationId: student.educationId,
            studentName: student.shortName, groupName: student.groupName,
            todayIsoDate: today.isoString, todayLessons: current.lessons,
            tomorrowTitle: current.due.ruShortDateTitle, tomorrowIsoDate: current.due.isoString,
            tomorrowRemainingCount: current.remaining, tomorrowTotalCount: current.tasks.count,
            tomorrowTasks: current.tasks, overallAverageText: overall.map { thresholds.averageLabel($0) },
            overallAverageValue: overall, topSubjectAverages: averages, gradeCutoff: thresholds.cutoff,
            reminderMinutes: reminderMinutes, upcoming: upcoming,
            homeworkAvailable: current.homeworkAvailable ?? true
        )
    }

    public func preview(for day: CalendarDay, completed: Set<String>) -> SharedDayPreview {
        let due = preparationDay(after: day)
        let tasks = (plan[due]?.tasks ?? []).map { task in
            SharedHomeworkPreview(id: task.id, subject: task.subject, text: String(task.displayText.prefix(400)),
                                  isCompleted: completed.contains(task.id))
        }
        let lessons = schedule.slots(on: day).map { slot in
            SharedLessonSlot(number: slot.number, subjectName: slot.subjectName,
                             startMinutes: slot.startMinutes, endMinutes: slot.endMinutes,
                             startTimeLabel: slot.startTimeLabel ?? "", endTimeLabel: slot.endTimeLabel ?? "")
        }
        // An inferred timetable alone is not evidence that there is no homework.
        let known = !tasks.isEmpty || (days[due] != nil && coverage.contains(due) && !schedule.slots(on: due).isEmpty)
        return SharedDayPreview(day: day, lessons: lessons, due: due, tasks: tasks, homeworkAvailable: known)
    }
}

public struct SharedDiarySnapshot: Codable, Hashable, Sendable {
    public let updatedAt: Date
    public let educationId: Int
    public let studentName: String
    public let groupName: String
    public let todayIsoDate: String
    public let todayLessons: [SharedLessonSlot]
    public let tomorrowTitle: String
    public let tomorrowIsoDate: String
    public let tomorrowRemainingCount: Int
    public let tomorrowTotalCount: Int
    public let tomorrowTasks: [SharedHomeworkPreview]
    public let homeworkAvailable: Bool
    public let overallAverageText: String?
    public let overallAverageValue: Double?
    public let topSubjectAverages: [String: Double]
    public let gradeCutoff: Double
    /// Nil for disabled reminders and older snapshots that do not have a known schedule.
    public let reminderMinutes: Int?
    public let upcoming: [SharedDayPreview]

    public init(
        updatedAt: Date = Date(),
        educationId: Int = 0,
        studentName: String,
        groupName: String,
        todayIsoDate: String,
        todayLessons: [SharedLessonSlot],
        tomorrowTitle: String,
        tomorrowIsoDate: String,
        tomorrowRemainingCount: Int,
        tomorrowTotalCount: Int,
        tomorrowTasks: [SharedHomeworkPreview],
        overallAverageText: String?,
        overallAverageValue: Double?,
        topSubjectAverages: [String: Double],
        gradeCutoff: Double = GradeThresholds.defaultCutoff,
        reminderMinutes: Int? = nil,
        upcoming: [SharedDayPreview] = [],
        homeworkAvailable: Bool = true
    ) {
        self.updatedAt = updatedAt
        self.educationId = educationId
        self.studentName = studentName
        self.groupName = groupName
        self.todayIsoDate = todayIsoDate
        self.todayLessons = todayLessons
        self.tomorrowTitle = tomorrowTitle
        self.tomorrowIsoDate = tomorrowIsoDate
        self.tomorrowRemainingCount = tomorrowRemainingCount
        self.tomorrowTotalCount = tomorrowTotalCount
        self.tomorrowTasks = tomorrowTasks
        self.homeworkAvailable = homeworkAvailable
        self.overallAverageText = overallAverageText
        self.overallAverageValue = overallAverageValue
        self.topSubjectAverages = topSubjectAverages
        self.gradeCutoff = gradeCutoff
        self.reminderMinutes = reminderMinutes
        self.upcoming = upcoming
    }

    private enum CodingKeys: String, CodingKey {
        case updatedAt, educationId, studentName, groupName, todayIsoDate, todayLessons
        case tomorrowTitle, tomorrowIsoDate, tomorrowRemainingCount, tomorrowTotalCount, tomorrowTasks, homeworkAvailable
        case overallAverageText, overallAverageValue, topSubjectAverages, gradeCutoff, reminderMinutes, upcoming
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        self.educationId = try c.decodeIfPresent(Int.self, forKey: .educationId) ?? 0
        self.studentName = try c.decode(String.self, forKey: .studentName)
        self.groupName = try c.decode(String.self, forKey: .groupName)
        self.todayIsoDate = try c.decode(String.self, forKey: .todayIsoDate)
        self.todayLessons = try c.decode([SharedLessonSlot].self, forKey: .todayLessons)
        self.tomorrowTitle = try c.decode(String.self, forKey: .tomorrowTitle)
        self.tomorrowIsoDate = try c.decode(String.self, forKey: .tomorrowIsoDate)
        self.tomorrowRemainingCount = try c.decode(Int.self, forKey: .tomorrowRemainingCount)
        self.tomorrowTotalCount = try c.decode(Int.self, forKey: .tomorrowTotalCount)
        self.tomorrowTasks = try c.decode([SharedHomeworkPreview].self, forKey: .tomorrowTasks)
        self.homeworkAvailable = try c.decodeIfPresent(Bool.self, forKey: .homeworkAvailable) ?? true
        self.overallAverageText = try c.decodeIfPresent(String.self, forKey: .overallAverageText)
        self.overallAverageValue = try c.decodeIfPresent(Double.self, forKey: .overallAverageValue)
        self.topSubjectAverages = try c.decodeIfPresent([String: Double].self, forKey: .topSubjectAverages) ?? [:]
        self.gradeCutoff = try c.decodeIfPresent(Double.self, forKey: .gradeCutoff) ?? GradeThresholds.defaultCutoff
        self.reminderMinutes = try c.decodeIfPresent(Int.self, forKey: .reminderMinutes)
        self.upcoming = try c.decodeIfPresent([SharedDayPreview].self, forKey: .upcoming) ?? []
    }

    public func forDay(_ day: CalendarDay = .today) -> Self? {
        if todayIsoDate == day.isoString { return self }
        guard let preview = upcoming.first(where: { $0.day == day }) else { return nil }
        return Self(updatedAt: updatedAt, educationId: educationId, studentName: studentName, groupName: groupName,
                    todayIsoDate: day.isoString, todayLessons: preview.lessons, tomorrowTitle: preview.due.ruShortDateTitle,
                    tomorrowIsoDate: preview.due.isoString, tomorrowRemainingCount: preview.remaining,
                    tomorrowTotalCount: preview.tasks.count, tomorrowTasks: preview.tasks,
                    overallAverageText: overallAverageText, overallAverageValue: overallAverageValue,
                    topSubjectAverages: topSubjectAverages, gradeCutoff: gradeCutoff,
                    reminderMinutes: reminderMinutes, upcoming: upcoming.filter { $0.day > day },
                    homeworkAvailable: preview.homeworkAvailable ?? true)
    }

    /// The primary column already contains the current or next lesson, so the list starts after it.
    public func followingLessons(after active: SharedLessonSlot?, limit: Int) -> (day: CalendarDay, lessons: [SharedLessonSlot])? {
        guard limit > 0, let today = CalendarDay.parse(todayIsoDate) else { return nil }
        if let active {
            let later = todayLessons.filter { $0.startMinutes > active.startMinutes }
                .sorted { $0.startMinutes < $1.startMinutes }
            if !later.isEmpty { return (today, Array(later.prefix(limit))) }
        }
        let next = upcoming.filter { $0.day > today && !$0.lessons.isEmpty }.min { $0.day < $1.day }
        guard let next else { return nil }
        return (next.day, Array(next.lessons.sorted { $0.startMinutes < $1.startMinutes }.prefix(limit)))
    }

    /// The app and interactive widget must calculate the same date, text, count and identifier.
    public func homeworkReminder(now: Date) -> DiaryScheduledReminder? {
        let today = CalendarDay(date: now)
        guard homeworkAvailable, todayIsoDate == today.isoString, let reminderMinutes,
              let due = CalendarDay.parse(tomorrowIsoDate), tomorrowTotalCount == tomorrowTasks.count else { return nil }
        let tasks = tomorrowTasks.map { item in
            PlannerTaskItem(id: item.id, dueDate: due, subject: item.subject, text: item.text, displayText: item.text,
                            urls: [], files: [], lessonOrder: 0, isCompleted: item.isCompleted)
        }
        let summary = PlannerDaySummary(date: due, tasks: tasks, totalCount: tasks.count,
                                        remainingCount: tasks.filter { !$0.isCompleted }.count)
        return DiaryNotificationEngine.buildHomeworkReminder(summary: summary, preparationDay: due, today: today,
                                                            reminderMinutes: reminderMinutes, now: now)
    }
}

public struct LiveLessonState: Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case inProgress
        case upcoming
        case finished
    }

    public let phase: Phase
    public let lesson: SharedLessonSlot?
    public let nextLesson: SharedLessonSlot?
    public let startDate: Date?
    public let endDate: Date?
    public let progress: Double

    /// A timetable remains useful all day. A floating countdown is useful only close to the bell.
    public static let accessoryLeadTime: TimeInterval = 15 * 60

    public var showsAccessory: Bool {
        guard lesson != nil, let startDate, let endDate, endDate > startDate else { return false }
        switch phase {
        case .inProgress: return true
        case .upcoming: return endDate.timeIntervalSince(startDate) <= Self.accessoryLeadTime
        case .finished: return false
        }
    }

    public init(
        phase: Phase,
        lesson: SharedLessonSlot?,
        nextLesson: SharedLessonSlot?,
        startDate: Date?,
        endDate: Date?,
        progress: Double
    ) {
        self.phase = phase
        self.lesson = lesson
        self.nextLesson = nextLesson
        self.startDate = startDate
        self.endDate = endDate
        self.progress = progress
    }
}

public enum SharedDiarySnapshotStore {
    private static let snapshotKey = "shared_diary_snapshot_v1"
    private static let pendingRouteKey = "pending_deep_link_v1"
    private static let pendingWidgetOverridesKey = "pending_widget_task_overrides_v1"

    public static func save(_ snapshot: SharedDiarySnapshot, defaults: UserDefaults = DiaryAppGroup.sharedDefaults) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        defaults.set(data, forKey: snapshotKey)
    }

    public static func load(defaults: UserDefaults = DiaryAppGroup.sharedDefaults) -> SharedDiarySnapshot? {
        guard let data = defaults.data(forKey: snapshotKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SharedDiarySnapshot.self, from: data)
    }

    public static func clear(defaults: UserDefaults = DiaryAppGroup.sharedDefaults) {
        defaults.removeObject(forKey: snapshotKey)
        defaults.removeObject(forKey: pendingRouteKey)
        defaults.removeObject(forKey: pendingWidgetOverridesKey)
    }

    public static func savePendingRoute(_ urlString: String, defaults: UserDefaults = DiaryAppGroup.sharedDefaults) {
        defaults.set(urlString, forKey: pendingRouteKey)
    }

    public static func consumePendingRoute(defaults: UserDefaults = DiaryAppGroup.sharedDefaults) -> URL? {
        guard let raw = defaults.string(forKey: pendingRouteKey), !raw.isEmpty else { return nil }
        defaults.removeObject(forKey: pendingRouteKey)
        return URL(string: raw)
    }

    /// Toggles a homework item directly from an interactive Home Screen widget and records
    /// the override for the main app to merge on next activation.
    @discardableResult
    public static func toggleTaskCompletion(
        taskId: String,
        day: CalendarDay = .today,
        defaults: UserDefaults = DiaryAppGroup.sharedDefaults
    ) -> SharedDiarySnapshot? {
        guard let current = load(defaults: defaults)?.forDay(day),
              let idx = current.tomorrowTasks.firstIndex(where: { $0.id == taskId }) else {
            return nil
        }

        var updatedTasks = current.tomorrowTasks
        let target = updatedTasks[idx]
        let newCompleted = !target.isCompleted
        updatedTasks[idx] = SharedHomeworkPreview(
            id: target.id,
            subject: target.subject,
            text: target.text,
            isCompleted: newCompleted
        )

        let delta = newCompleted ? -1 : 1
        let newRemaining = min(current.tomorrowTotalCount, max(0, current.tomorrowRemainingCount + delta))

        var upcoming = current.upcoming
        for i in upcoming.indices {
            if let task = upcoming[i].tasks.firstIndex(where: { $0.id == taskId }) {
                upcoming[i].tasks[task] = updatedTasks[idx]
            }
        }
        let updated = SharedDiarySnapshot(
            updatedAt: Date(),
            educationId: current.educationId,
            studentName: current.studentName,
            groupName: current.groupName,
            todayIsoDate: current.todayIsoDate,
            todayLessons: current.todayLessons,
            tomorrowTitle: current.tomorrowTitle,
            tomorrowIsoDate: current.tomorrowIsoDate,
            tomorrowRemainingCount: newRemaining,
            tomorrowTotalCount: current.tomorrowTotalCount,
            tomorrowTasks: updatedTasks,
            overallAverageText: current.overallAverageText,
            overallAverageValue: current.overallAverageValue,
            topSubjectAverages: current.topSubjectAverages,
            gradeCutoff: current.gradeCutoff,
            reminderMinutes: current.reminderMinutes,
            upcoming: upcoming,
            homeworkAvailable: current.homeworkAvailable
        )
        save(updated, defaults: defaults)

        var overrides = loadPendingWidgetOverrides(defaults: defaults)
        var eduMap = overrides[String(current.educationId)] ?? [:]
        eduMap[taskId] = newCompleted
        overrides[String(current.educationId)] = eduMap
        if let data = try? JSONEncoder().encode(overrides) {
            defaults.set(data, forKey: pendingWidgetOverridesKey)
        }
        return updated
    }

    public static func consumePendingWidgetOverrides(
        defaults: UserDefaults = DiaryAppGroup.sharedDefaults
    ) -> [Int: [String: Bool]] {
        let raw = loadPendingWidgetOverrides(defaults: defaults)
        guard !raw.isEmpty else { return [:] }
        defaults.removeObject(forKey: pendingWidgetOverridesKey)
        var result: [Int: [String: Bool]] = [:]
        for (eduKey, map) in raw {
            if let eduId = Int(eduKey) {
                result[eduId] = map
            }
        }
        return result
    }

    private static func loadPendingWidgetOverrides(defaults: UserDefaults) -> [String: [String: Bool]] {
        guard let data = defaults.data(forKey: pendingWidgetOverridesKey),
              let decoded = try? JSONDecoder().decode([String: [String: Bool]].self, from: data) else {
            return [:]
        }
        return decoded
    }

    /// Shared boundaries for the app clock and WidgetKit timelines.
    public static func bellBoundaryDates(
        from slots: [SharedLessonSlot],
        now: Date = Date(),
        calendar: Calendar = DiaryDates.moscowCalendar,
        includeAccessory: Bool = false
    ) -> [Date] {
        var dates: [Date] = [now]
        let day = CalendarDay(date: now, calendar: calendar)
        for slot in slots {
            if slot.startMinutes > 0 {
                let startDt = day.toDate(hour: slot.startMinutes / 60, minute: slot.startMinutes % 60, calendar: calendar)
                if startDt > now { dates.append(startDt) }
                if includeAccessory {
                    let lead = startDt.addingTimeInterval(-LiveLessonState.accessoryLeadTime)
                    if lead > now { dates.append(lead) }
                }
            }
            let effectiveEnd = slot.endMinutes > slot.startMinutes ? slot.endMinutes : (slot.startMinutes + 45)
            if effectiveEnd > 0 {
                let endDt = day.toDate(hour: effectiveEnd / 60, minute: effectiveEnd % 60, calendar: calendar)
                if endDt > now { dates.append(endDt) }
            }
        }
        let nextMidnight = day.addingDays(1).toDate(hour: 0, minute: 0, calendar: calendar)
        if nextMidnight > now { dates.append(nextMidnight) }
        return Array(Set(dates)).sorted()
    }

    public static func computeLiveLesson(
        from slots: [SharedLessonSlot],
        now: Date = Date(),
        calendar: Calendar = DiaryDates.moscowCalendar
    ) -> LiveLessonState {
        let sorted = slots
            .filter { $0.startMinutes > 0 || $0.endMinutes > 0 }
            .sorted {
                if $0.startMinutes != $1.startMinutes { return $0.startMinutes < $1.startMinutes }
                return $0.number < $1.number
            }

        guard !sorted.isEmpty else {
            return LiveLessonState(phase: .finished, lesson: nil, nextLesson: nil, startDate: nil, endDate: nil, progress: 1.0)
        }

        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let nowSeconds = nowMinutes * 60 + (comps.second ?? 0)
        let day = CalendarDay(year: comps.year ?? 1970, month: comps.month ?? 1, day: comps.day ?? 1)

        for (index, slot) in sorted.enumerated() {
            let effectiveEnd = slot.endMinutes > slot.startMinutes ? slot.endMinutes : (slot.startMinutes + 45)
            let nextSlot = (index + 1 < sorted.count) ? sorted[index + 1] : nil

            if nowMinutes >= slot.startMinutes && nowMinutes < effectiveEnd {
                let startDt = day.toDate(hour: slot.startMinutes / 60, minute: slot.startMinutes % 60, calendar: calendar)
                let endDt = day.toDate(hour: effectiveEnd / 60, minute: effectiveEnd % 60, calendar: calendar)
                let totalSec = max(60, (effectiveEnd - slot.startMinutes) * 60)
                let elapsedSec = max(0, nowSeconds - slot.startMinutes * 60)
                let progress = min(1.0, max(0.0, Double(elapsedSec) / Double(totalSec)))
                return LiveLessonState(
                    phase: .inProgress,
                    lesson: slot,
                    nextLesson: nextSlot,
                    startDate: startDt,
                    endDate: endDt,
                    progress: progress
                )
            }

            if nowMinutes < slot.startMinutes {
                let startDt = now
                let targetDt = day.toDate(hour: slot.startMinutes / 60, minute: slot.startMinutes % 60, calendar: calendar)
                return LiveLessonState(
                    phase: .upcoming,
                    lesson: slot,
                    nextLesson: nextSlot,
                    startDate: startDt,
                    endDate: targetDt,
                    progress: 0.0
                )
            }
        }

        return LiveLessonState(phase: .finished, lesson: nil, nextLesson: nil, startDate: nil, endDate: nil, progress: 1.0)
    }
}

public enum DiaryDeepLink {
    public enum Route: Equatable, Sendable {
        case diary(CalendarDay?)
        case planner
        case grades
        case grade(periodID: Int, markID: Int)
        case gradeSubject(String)
        case schedule
        case scheduleDay(CalendarDay)
        case food
        case gateway
        case more
        case notifications
        case toggleLiveActivity
    }

    /// Avoid including the pupil's name, scores and teacher comments in the URL.
    public static func grade(periodKey: String, markID: Int) -> String {
        guard periodKey.hasPrefix("p_"), let periodID = Int(periodKey.dropFirst(2)),
              periodID > 0, markID > 0 else { return "paperlessdiary://grades" }
        return "paperlessdiary://grades?period=\(periodID)&mark=\(markID)"
    }

    public static func gradeSubject(_ subjectName: String) -> String {
        let cleaned = subjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "paperlessdiary://grades" }
        var comps = URLComponents()
        comps.scheme = "paperlessdiary"
        comps.host = "grades"
        comps.queryItems = [URLQueryItem(name: "subject", value: cleaned)]
        return comps.url?.absoluteString ?? "paperlessdiary://grades"
    }

    public static func parse(_ url: URL) -> Route? {
        guard let scheme = url.scheme?.lowercased(), scheme == "paperlessdiary" else {
            return nil
        }

        let host = (url.host ?? "").lowercased()
        let pathParts = url.pathComponents.filter { $0 != "/" }.map { $0.lowercased() }

        switch host {
        case "diary":
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let dateVal = comps.queryItems?.first(where: { $0.name == "date" })?.value,
               let day = CalendarDay.parse(dateVal) {
                return .diary(day)
            }
            return .diary(nil)
        case "planner":
            return .planner
        case "grades":
            if let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
                if let period = query.first(where: { $0.name == "period" })?.value.flatMap(Int.init),
                   let mark = query.first(where: { $0.name == "mark" })?.value.flatMap(Int.init),
                   period > 0, mark > 0 {
                    return .grade(periodID: period, markID: mark)
                }
                if let rawSubject = query.first(where: { $0.name == "subject" })?.value {
                    let subject = rawSubject.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !subject.isEmpty {
                        return .gradeSubject(subject)
                    }
                }
            }
            return .grades
        case "schedule":
            if let date = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "date" })?.value,
               let day = CalendarDay.parse(date) { return .scheduleDay(day) }
            return .schedule
        case "gateway":
            return .gateway
        case "food":
            return .food
        case "more":
            return .more
        case "notifications", "bark":
            return .notifications
        case "live-activity":
            if pathParts.first == "toggle" || pathParts.isEmpty {
                return .toggleLiveActivity
            }
            return .schedule
        default:
            return nil
        }
    }
}
