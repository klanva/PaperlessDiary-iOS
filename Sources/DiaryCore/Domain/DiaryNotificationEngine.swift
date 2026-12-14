import Foundation

public enum DiaryNotificationCategory: String, Codable, Hashable, Sendable {
    case grade = "DIARY_GRADE"
    case gateway = "DIARY_GATEWAY"
    case homeworkReminder = "DIARY_HOMEWORK_REMINDER"
    case lowBalance = "DIARY_LOW_BALANCE"
}

public struct DiaryNotificationPayload: Equatable, Hashable, Sendable {
    public let id: String
    public let category: DiaryNotificationCategory
    public let threadIdentifier: String
    public let title: String
    public let subtitle: String?
    public let body: String
    public let deepLink: String
    public let isTimeSensitive: Bool

    public init(
        id: String,
        category: DiaryNotificationCategory,
        threadIdentifier: String,
        title: String,
        subtitle: String? = nil,
        body: String,
        deepLink: String,
        isTimeSensitive: Bool = false
    ) {
        self.id = id
        self.category = category
        self.threadIdentifier = threadIdentifier
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.deepLink = deepLink
        self.isTimeSensitive = isTimeSensitive
    }
}

public struct DiaryScheduledReminder: Equatable, Sendable {
    public let payload: DiaryNotificationPayload
    public let fireDate: Date

    public init(payload: DiaryNotificationPayload, fireDate: Date) {
        self.payload = payload
        self.fireDate = fireDate
    }
}

public struct DiaryNotificationState: Codable, Equatable, Sendable {
    public var markBaselines: [String: Set<Int>]
    public var hasGatewayBaseline: Bool
    public var seenGatewayIDs: Set<String>
    public var lastLowBalanceAlertDay: String?

    public init(
        markBaselines: [String: Set<Int>] = [:],
        hasGatewayBaseline: Bool = false,
        seenGatewayIDs: Set<String> = [],
        lastLowBalanceAlertDay: String? = nil
    ) {
        self.markBaselines = markBaselines
        self.hasGatewayBaseline = hasGatewayBaseline
        self.seenGatewayIDs = seenGatewayIDs
        self.lastLowBalanceAlertDay = lastLowBalanceAlertDay
    }
}

/// Pure, deterministic notification diffing, threshold-impact copy, and adaptive BGAppRefresh scheduling.
public enum DiaryNotificationEngine {

    // MARK: - 1. Smart Grade Notifications (with live average & threshold impact)

    public static func evaluateNewMarks(
        previousState: DiaryNotificationState,
        periodKey: String,
        marks: [MarkItemDTO],
        useWeights: Bool,
        thresholds: GradeThresholds
    ) -> (state: DiaryNotificationState, notifications: [DiaryNotificationPayload]) {
        var nextState = previousState
        var ids = Set<Int>()
        let marks = marks.filter {
            $0.id > 0 && $0.numericValue != nil && !$0.isPeriodSummaryGrade && ids.insert($0.id).inserted
        }
        let currentIDs = ids

        // First load for this period establishes a silent baseline (zero historical spam).
        guard let seenIDs = previousState.markBaselines[periodKey] else {
            nextState.markBaselines[periodKey] = currentIDs
            return (nextState, [])
        }

        let newMarks = marks
            .filter { !seenIDs.contains($0.id) && $0.numericValue != nil }
            .sorted { ($0.day ?? .today, $0.id) < ($1.day ?? .today, $1.id) }

        nextState.markBaselines[periodKey] = seenIDs.union(currentIDs)
        guard !newMarks.isEmpty else { return (nextState, []) }

        // Batch 3+ simultaneous grades into one clean digest instead of spamming Lock Screen.
        if newMarks.count >= 3 {
            let summaryLine = newMarks.prefix(6).compactMap { mark -> String? in
                guard let val = mark.numericValue else { return nil }
                return "\(shortSubject(mark.subjectName)) \(val)"
            }.joined(separator: " · ")
            let extra = newMarks.count > 6 ? " и ещё \(newMarks.count - 6)" : ""
            let digest = DiaryNotificationPayload(
                id: "grades-batch-\(periodKey)-\(newMarks.map(\.id).sorted().last ?? 0)",
                category: .grade,
                threadIdentifier: "diary.grades",
                title: "Новые оценки (\(newMarks.count))",
                subtitle: nil,
                body: summaryLine + extra,
                deepLink: "paperlessdiary://grades",
                isTimeSensitive: false
            )
            return (nextState, [digest])
        }

        let oldMarks = marks.filter { seenIDs.contains($0.id) }
        let oldGrouped = Dictionary(uniqueKeysWithValues: GradeCalculator.groupBySubject(oldMarks).map { ($0.subjectName, $0) })
        let newGrouped = Dictionary(uniqueKeysWithValues: GradeCalculator.groupBySubject(marks).map { ($0.subjectName, $0) })

        var alerts: [DiaryNotificationPayload] = []
        for mark in newMarks {
            guard let val = mark.numericValue else { continue }
            let weight = GradeCalculator.weight(for: mark.estimateTypeName)
            let weightBadge = (useWeights && weight > 1.001) ? " (×\(GradeCalculator.formatCoefficient(weight)))" : ""
            let title = "\(mark.subjectName) · \(val)\(weightBadge)"

            let workType = mark.estimateTypeName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let comment = mark.estimateComment?.trimmingCharacters(in: .whitespacesAndNewlines)
            let subtitle: String? = {
                switch (workType?.isEmpty == false ? workType : nil, comment?.isEmpty == false ? comment : nil) {
                case (let w?, let c?): return "\(w) — \(c)"
                case (let w?, nil): return w
                case (nil, let c?): return c
                case (nil, nil): return nil
                }
            }()

            let body = gradeImpactText(
                oldSummary: oldGrouped[mark.subjectName],
                newSummary: newGrouped[mark.subjectName],
                useWeights: useWeights,
                thresholds: thresholds
            )

            alerts.append(DiaryNotificationPayload(
                id: "grade-\(periodKey)-\(mark.id)",
                category: .grade,
                threadIdentifier: "diary.grades",
                title: title,
                subtitle: subtitle,
                body: body,
                deepLink: "paperlessdiary://grades",
                isTimeSensitive: false
            ))
        }
        return (nextState, alerts)
    }

    private static func gradeImpactText(
        oldSummary: SubjectGradesSummary?,
        newSummary: SubjectGradesSummary?,
        useWeights: Bool,
        thresholds: GradeThresholds
    ) -> String {
        guard let newSummary, let newAvg = newSummary.displayedAverage(useWeights: useWeights) else {
            return "Новая оценка выставлена в журнале."
        }
        let newText = GradeCalculator.formatAverage(newAvg)
        let newRounded = thresholds.roundedGrade(for: newAvg)

        if let oldAvg = oldSummary?.displayedAverage(useWeights: useWeights) {
            let oldText = GradeCalculator.formatAverage(oldAvg)
            let oldRounded = thresholds.roundedGrade(for: oldAvg)

            if newRounded > oldRounded {
                return "Вышел на «\(newRounded)»! Средний: \(oldText) → \(newText)"
            }
            if newRounded < oldRounded {
                return "Средний: \(oldText) → \(newText) · Ниже порога «\(oldRounded)»"
            }
            if newAvg + 1e-6 < thresholds.minForFive {
                let target = thresholds.suggestedTarget(from: newAvg)
                let targetGrade = thresholds.roundedGrade(for: target)
                if let needed = GradeCalculator.countNeeded(
                    currentMarks: newSummary.evaluatedMarks,
                    addingGrade: 5,
                    workWeight: 1.0,
                    targetAverage: target,
                    useWeights: useWeights
                ), needed > 0 && needed <= 3 {
                    let word = needed == 1 ? "1 пятёрка" : "\(needed) пятёрки"
                    return "Средний: \(oldText) → \(newText) · До «\(targetGrade)» ещё \(word)"
                }
            }
            return "Средний балл: \(oldText) → \(newText) (идёт на «\(newRounded)»)"
        }
        return "Средний балл: \(newText) (идёт на «\(newRounded)»)"
    }

    // MARK: - 2. Turnstile / Gateway Notifications (Entry & Exit — Today Only)

    public static func evaluateNewGatewayEvents(
        previousState: DiaryNotificationState,
        events: [GatewayItemDTO],
        today: CalendarDay,
        schoolName: String,
        todayLessons: [SharedLessonSlot],
        tomorrowRemainingCount: Int?,
        tomorrowTitle: String
    ) -> (state: DiaryNotificationState, notifications: [DiaryNotificationPayload]) {
        var nextState = previousState
        let events = gatewayTimeline(events).filter { parseGatewayDay($0.datetime) == today }
        let currentIDs = Set(events.map(\.id))

        if !previousState.hasGatewayBaseline {
            nextState.hasGatewayBaseline = true
            nextState.seenGatewayIDs = currentIDs
            return (nextState, [])
        }

        let freshEvents = events.filter { !previousState.seenGatewayIDs.contains($0.id) && exitStatus($0.direction) != nil }
        // Keep only today's IDs even when the server temporarily returns a partial page.
        let priorToday = previousState.seenGatewayIDs.filter {
            guard let stamp = $0.split(separator: "|").first else { return false }
            return parseGatewayDay(String(stamp)) == today
        }
        nextState.seenGatewayIDs = priorToday.union(currentIDs)
        guard !freshEvents.isEmpty else { return (nextState, []) }

        var alerts: [DiaryNotificationPayload] = []
        for event in freshEvents.prefix(3).reversed() {
            guard let isExit = exitStatus(event.direction) else { continue }
            let timeLabel = extractClockTime(event.datetime)
            let title = isExit
                ? (timeLabel.map { "Вышел из школы · \($0)" } ?? "Вышел из школы")
                : (timeLabel.map { "Вошёл в школу · \($0)" } ?? "Вошёл в школу")

            let hint: String? = {
                if isExit {
                    guard let tomorrowRemainingCount else { return nil }
                    if tomorrowRemainingCount > 0 {
                        return "На \(tomorrowTitle) осталось \(russianTaskCount(tomorrowRemainingCount))"
                    }
                    return "На \(tomorrowTitle) заданий нет"
                } else {
                    let eventMinutes = parseClockMinutes(timeLabel)
                    if let next = todayLessons.first(where: { slot in
                        guard let em = eventMinutes else { return true }
                        return slot.endMinutes > em
                    }) {
                        return "\(next.number) урок · \(next.subjectName) в \(next.startTimeLabel)"
                    }
                    return nil
                }
            }()

            let cleanSchool = schoolName.trimmingCharacters(in: .whitespacesAndNewlines)
            let body: String = {
                switch (cleanSchool.isEmpty ? nil : cleanSchool, hint) {
                case (let s?, let h?): return "\(s) · \(h)"
                case (let s?, nil): return s
                case (nil, let h?): return h
                case (nil, nil): return "Событие школьной проходной"
                }
            }()

            alerts.append(DiaryNotificationPayload(
                id: "gateway-\(event.id)",
                category: .gateway,
                threadIdentifier: "diary.gateway",
                title: title,
                subtitle: nil,
                body: body,
                deepLink: "paperlessdiary://gateway"
            ))
        }
        return (nextState, alerts)
    }

    // MARK: - 3. Smart Evening Homework Digest (Zero-Delay Local Calendar Trigger)

    public static func buildHomeworkReminder(
        summary: PlannerDaySummary?,
        preparationDay: CalendarDay,
        today: CalendarDay,
        reminderMinutes: Int,
        now: Date
    ) -> DiaryScheduledReminder? {
        guard preparationDay > today, let summary, summary.date == preparationDay, summary.remainingCount > 0 else { return nil }
        let clampedMinutes = min(23 * 60 + 30, max(12 * 60, reminderMinutes))
        let hour = clampedMinutes / 60
        let minute = clampedMinutes % 60

        // Evening before the preparation day (or tonight if preparationDay is tomorrow).
        let targetDay = preparationDay.addingDays(-1)
        let scheduleDay = targetDay < today ? today : targetDay
        let fireDate = scheduleDay.toDate(hour: hour, minute: minute)
        guard fireDate > now else { return nil }

        var uniqueSubjects: [String] = []
        for task in summary.tasks where !task.isCompleted {
            let short = shortSubject(task.subject)
            if !uniqueSubjects.contains(short) {
                uniqueSubjects.append(short)
            }
        }
        let subjectList = uniqueSubjects.prefix(5).joined(separator: ", ")
        let extra = uniqueSubjects.count > 5 ? " и ещё \(uniqueSubjects.count - 5)" : ""

        let dayName = preparationDay == today.addingDays(1)
            ? "завтра"
            : preparationDay.ruShortDateTitle

        let payload = DiaryNotificationPayload(
            id: "homework-digest-\(preparationDay.isoString)",
            category: .homeworkReminder,
            threadIdentifier: "diary.homework",
            title: "ДЗ на \(dayName) · осталось \(summary.remainingCount)",
            subtitle: nil,
            body: subjectList.isEmpty ? "Проверьте домашние задания на \(dayName)." : (subjectList + extra),
            deepLink: "paperlessdiary://diary?date=\(preparationDay.isoString)",
            isTimeSensitive: false
        )
        return DiaryScheduledReminder(payload: payload, fireDate: fireDate)
    }

    // MARK: - 4. Low School Card Balance Alert (Max 1/day)

    public static func evaluateLowBalance(
        previousState: DiaryNotificationState,
        accounts: [FoodAccountDTO],
        thresholdRub: Int,
        today: CalendarDay
    ) -> (state: DiaryNotificationState, notification: DiaryNotificationPayload?) {
        guard !accounts.isEmpty, thresholdRub > 0, accounts.allSatisfy({ $0.numericBalance != nil }) else { return (previousState, nil) }
        let total = accounts.reduce(Decimal.zero) { $0 + ($1.numericBalance ?? .zero) }
        guard total < Decimal(thresholdRub) else { return (previousState, nil) }
        guard previousState.lastLowBalanceAlertDay != today.isoString else { return (previousState, nil) }

        var nextState = previousState
        nextState.lastLowBalanceAlertDay = today.isoString

        let totalStr = formatRubles(total)
        let breakdown = accounts.map { "\($0.displayTitle) \(formatRubles($0.numericBalance ?? .zero)) ₽" }
            .joined(separator: " · ")

        let payload = DiaryNotificationPayload(
            id: "low-balance-\(today.isoString)",
            category: .lowBalance,
            threadIdentifier: "diary.food",
            title: "Низкий баланс школьной карты",
            subtitle: nil,
            body: "Осталось \(totalStr) ₽" + (accounts.count > 1 ? " (\(breakdown))" : ""),
            deepLink: "paperlessdiary://food",
            isTimeSensitive: false
        )
        return (nextState, payload)
    }

    // MARK: - 5. Adaptive BGAppRefresh Cadence (Maximizes iOS Daytime Priority)

    /// Schedules 15-min windows during Moscow school hours, 30-min in evening, and sleeps overnight/weekends
    /// so iOS rewards the app with higher daytime BGTask execution budget.
    public static func nextBackgroundRefreshDate(from now: Date) -> Date {
        let cal = DiaryDates.moscowCalendar
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let day = CalendarDay(date: now)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let isWeekday = (1...5).contains(day.isoWeekday)

        if isWeekday {
            if minutes >= 7 * 60 + 30 && minutes < 18 * 60 + 30 {
                return now.addingTimeInterval(15 * 60)
            }
            if minutes >= 18 * 60 + 30 && minutes < 22 * 60 {
                return now.addingTimeInterval(30 * 60)
            }
            if minutes < 7 * 60 + 30 {
                return day.toDate(hour: 7, minute: 30)
            }
        }

        // Jump cleanly to 07:30 on the next school weekday (Mon–Fri).
        var candidate = day.addingDays(1)
        while candidate.isoWeekday > 5 {
            candidate = candidate.addingDays(1)
        }
        return candidate.toDate(hour: 7, minute: 30)
    }

    // MARK: - Helpers

    /// Unknown direction codes must never be reported as a school entry.
    public static func exitStatus(_ raw: String) -> Bool? {
        switch raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "out", "exit", "выход", "выход из школы": return true
        case "in", "entry", "enter", "вход", "вход в школу": return false
        default: return nil
        }
    }

    public static func gatewayTimeline(_ events: [GatewayItemDTO]) -> [GatewayItemDTO] {
        var seen = Set<String>()
        return events.filter { seen.insert($0.id).inserted }
            .map { ($0, DiaryDates.parseServerDateTime($0.datetime) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
            .map { $0.0 }
    }

    public static func parseGatewayDay(_ raw: String) -> CalendarDay? {
        DiaryDates.parseServerDateTime(raw).map { CalendarDay(date: $0) }
    }

    public static func extractClockTime(_ raw: String) -> String? {
        raw.contains(":") ? DiaryDates.timeString(raw) : nil
    }

    private static func parseClockMinutes(_ hhmm: String?) -> Int? {
        guard let hhmm else { return nil }
        let parts = hhmm.split(separator: ":")
        guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        return h * 60 + m
    }

    private static func shortSubject(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.hasPrefix("русский язык") { return "Русский" }
        if lower.hasPrefix("английский язык") { return "Английский" }
        if lower.hasPrefix("физическая культура") { return "Физкультура" }
        if lower.hasPrefix("обществознание") { return "Общество" }
        return name
    }

    private static func formatRubles(_ value: Decimal) -> String {
        let num = NSDecimalNumber(decimal: value).doubleValue
        if abs(num.rounded() - num) < 0.005 {
            return "\(Int(num.rounded()))"
        }
        return String(format: "%.2f", num).replacingOccurrences(of: ".", with: ",")
    }

    private static func russianTaskCount(_ count: Int) -> String {
        let mod100 = count % 100
        let mod10 = count % 10
        if (11...14).contains(mod100) { return "\(count) заданий" }
        switch mod10 {
        case 1: return "\(count) задание"
        case 2, 3, 4: return "\(count) задания"
        default: return "\(count) заданий"
        }
    }
}
