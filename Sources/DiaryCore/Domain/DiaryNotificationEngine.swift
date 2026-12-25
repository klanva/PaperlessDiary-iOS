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

public struct PersistedMarkSnapshot: Codable, Hashable, Sendable {
    public let id: Int
    public let subjectId: Int?
    public let subjectName: String
    public let date: String
    public let value: Int
    public let workType: String?
    public let comment: String?
    public let weight: Double

    public init(
        id: Int,
        subjectId: Int? = nil,
        subjectName: String,
        date: String,
        value: Int,
        workType: String? = nil,
        comment: String? = nil,
        weight: Double = 1.0
    ) {
        self.id = id
        self.subjectId = subjectId
        self.subjectName = subjectName
        self.date = date
        self.value = value
        self.workType = workType
        self.comment = comment
        self.weight = weight
    }

    public init(from mark: MarkItemDTO, value: Int) {
        let cleanedSubject = mark.subjectName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let cleanedWorkType = mark.estimateTypeName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedComment = mark.estimateComment?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = mark.id
        self.subjectId = mark.subjectId
        self.subjectName = cleanedSubject
        self.date = mark.date
        self.value = value
        self.workType = (cleanedWorkType?.isEmpty == false) ? cleanedWorkType : nil
        self.comment = (cleanedComment?.isEmpty == false) ? cleanedComment : nil
        self.weight = GradeCalculator.weight(for: cleanedWorkType)
    }

    func toMarkDTO() -> MarkItemDTO {
        MarkItemDTO(
            id: id,
            subjectId: subjectId,
            subjectName: subjectName,
            date: date,
            estimateValueCode: String(value),
            estimateValueName: String(value),
            estimateTypeName: workType,
            estimateComment: comment
        )
    }
}

public struct GradeEvaluationResult: Equatable, Sendable {
    public let state: DiaryNotificationState
    public let events: [GradeChangeEvent]
    public let notifications: [DiaryNotificationPayload]

    public init(
        state: DiaryNotificationState,
        events: [GradeChangeEvent],
        notifications: [DiaryNotificationPayload]
    ) {
        self.state = state
        self.events = events
        self.notifications = notifications
    }
}

public struct DiaryNotificationState: Codable, Equatable, Sendable {
    public var markBaselines: [String: Set<Int>]
    /// Optional so a pre-upgrade baseline decodes silently, without replaying old grades.
    public var markValues: [String: [Int: Int]]?
    /// Full mark snapshots per period so grade removals and exact average deltas can be computed safely.
    public var markSnapshots: [String: [Int: PersistedMarkSnapshot]]?
    public var hasGatewayBaseline: Bool
    public var seenGatewayIDs: Set<String>
    public var lastLowBalanceAlertDay: String?

    public init(
        markBaselines: [String: Set<Int>] = [:],
        markValues: [String: [Int: Int]]? = nil,
        markSnapshots: [String: [Int: PersistedMarkSnapshot]]? = nil,
        hasGatewayBaseline: Bool = false,
        seenGatewayIDs: Set<String> = [],
        lastLowBalanceAlertDay: String? = nil
    ) {
        self.markBaselines = markBaselines
        self.markValues = markValues
        self.markSnapshots = markSnapshots
        self.hasGatewayBaseline = hasGatewayBaseline
        self.seenGatewayIDs = seenGatewayIDs
        self.lastLowBalanceAlertDay = lastLowBalanceAlertDay
    }
}

/// Pure, deterministic notification diffing, threshold-impact copy, and adaptive BGAppRefresh scheduling.
public enum DiaryNotificationEngine {

    // MARK: - 1. Smart Grade Notifications (1 Event = 1 Notification, with Removal Detection & Average Delta)

    public static func evaluateNewMarks(
        previousState: DiaryNotificationState,
        periodKey: String,
        marks: [MarkItemDTO],
        useWeights: Bool,
        thresholds: GradeThresholds,
        allowRemovalDetection: Bool = true,
        isTrustedEmptySnapshot: Bool = false,
        now: Date = Date()
    ) -> GradeEvaluationResult {
        var nextState = previousState
        var seenCurrentIDs = Set<Int>()
        let validMarks = marks.filter {
            $0.id > 0 && $0.numericValue != nil && !$0.isPeriodSummaryGrade && seenCurrentIDs.insert($0.id).inserted
        }

        var currentValues: [Int: Int] = [:]
        var currentSnapshots: [Int: PersistedMarkSnapshot] = [:]
        for mark in validMarks {
            guard let val = mark.numericValue else { continue }
            currentValues[mark.id] = val
            currentSnapshots[mark.id] = PersistedMarkSnapshot(from: mark, value: val)
        }

        // First load for this period establishes a silent baseline (zero historical spam).
        guard let seenIDs = previousState.markBaselines[periodKey] else {
            nextState.markBaselines[periodKey] = seenCurrentIDs
            var valuesMap = previousState.markValues ?? [:]
            valuesMap[periodKey] = currentValues
            nextState.markValues = valuesMap
            var snapshotsMap = previousState.markSnapshots ?? [:]
            snapshotsMap[periodKey] = currentSnapshots
            nextState.markSnapshots = snapshotsMap
            return GradeEvaluationResult(state: nextState, events: [], notifications: [])
        }

        let previousValues = previousState.markValues?[periodKey] ?? [:]
        let previousSnapshots = previousState.markSnapshots?[periodKey]

        // Safety guard: an empty fetch when marks previously existed must never wipe the baseline
        // or report false removals unless the caller explicitly vouches for a trusted empty snapshot.
        if validMarks.isEmpty && !seenIDs.isEmpty && !isTrustedEmptySnapshot {
            return GradeEvaluationResult(state: previousState, events: [], notifications: [])
        }

        let canDetectRemovals = allowRemovalDetection
            && previousSnapshots != nil
            && (!validMarks.isEmpty || isTrustedEmptySnapshot)

        let removedSnapshots: [PersistedMarkSnapshot]
        if canDetectRemovals, let prevSnaps = previousSnapshots {
            removedSnapshots = prevSnaps.values
                .filter { !seenCurrentIDs.contains($0.id) }
                .sorted { lhs, rhs in
                    let dl = DiaryDates.schoolDay(lhs.date) ?? CalendarDay(year: 1970, month: 1, day: 1)
                    let dr = DiaryDates.schoolDay(rhs.date) ?? CalendarDay(year: 1970, month: 1, day: 1)
                    if dl != dr { return dl < dr }
                    return lhs.id < rhs.id
                }
        } else {
            removedSnapshots = []
        }

        func previousValue(for id: Int) -> Int? {
            previousSnapshots?[id]?.value ?? previousValues[id]
        }

        let correctedMarks: [(mark: MarkItemDTO, previousValue: Int)] = validMarks
            .compactMap { mark in
                guard seenIDs.contains(mark.id),
                      let currentVal = mark.numericValue,
                      let oldVal = previousValue(for: mark.id),
                      oldVal != currentVal else {
                    return nil
                }
                return (mark, oldVal)
            }
            .sorted { ($0.mark.day ?? .today, $0.mark.id) < ($1.mark.day ?? .today, $1.mark.id) }

        let addedMarks: [MarkItemDTO] = validMarks
            .filter { !seenIDs.contains($0.id) }
            .sorted { ($0.day ?? .today, $0.id) < ($1.day ?? .today, $1.id) }

        // Update persisted state cleanly.
        if canDetectRemovals {
            nextState.markBaselines[periodKey] = seenCurrentIDs
            var valuesMap = previousState.markValues ?? [:]
            valuesMap[periodKey] = currentValues
            nextState.markValues = valuesMap
            var snapshotsMap = previousState.markSnapshots ?? [:]
            snapshotsMap[periodKey] = currentSnapshots
            nextState.markSnapshots = snapshotsMap
        } else {
            nextState.markBaselines[periodKey] = seenIDs.union(seenCurrentIDs)
            var mergedValues = previousValues
            for (k, v) in currentValues { mergedValues[k] = v }
            var valuesMap = previousState.markValues ?? [:]
            valuesMap[periodKey] = mergedValues
            nextState.markValues = valuesMap

            var mergedSnapshots = previousSnapshots ?? [:]
            for (k, v) in currentSnapshots { mergedSnapshots[k] = v }
            var snapshotsMap = previousState.markSnapshots ?? [:]
            snapshotsMap[periodKey] = mergedSnapshots
            nextState.markSnapshots = snapshotsMap
        }

        guard !removedSnapshots.isEmpty || !correctedMarks.isEmpty || !addedMarks.isEmpty else {
            return GradeEvaluationResult(state: nextState, events: [], notifications: [])
        }

        // Build exact BEFORE state per subject so each event computes accurate sequential before -> after averages.
        var runningBySubject: [String: [MarkItemDTO]] = [:]
        if let prevSnaps = previousSnapshots {
            for snap in prevSnaps.values {
                let key = HomeworkTransferEngine.normalizeName(snap.subjectName)
                guard !key.isEmpty else { continue }
                runningBySubject[key, default: []].append(snap.toMarkDTO())
            }
        } else {
            let correctionsByID = Dictionary(uniqueKeysWithValues: correctedMarks.map { ($0.mark.id, $0.previousValue) })
            for mark in validMarks where seenIDs.contains(mark.id) {
                let key = HomeworkTransferEngine.normalizeName(mark.subjectName)
                guard !key.isEmpty else { continue }
                if let oldVal = correctionsByID[mark.id] {
                    let restored = MarkItemDTO(
                        id: mark.id,
                        subjectId: mark.subjectId,
                        subjectName: mark.subjectName,
                        date: mark.date,
                        estimateValueCode: String(oldVal),
                        estimateValueName: String(oldVal),
                        estimateTypeName: mark.estimateTypeName,
                        estimateComment: mark.estimateComment
                    )
                    runningBySubject[key, default: []].append(restored)
                } else {
                    runningBySubject[key, default: []].append(mark)
                }
            }
        }

        var events: [GradeChangeEvent] = []
        var notifications: [DiaryNotificationPayload] = []

        func cleanSubject(_ raw: String) -> String {
            raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        }

        func recordEvent(
            id: String,
            kind: GradeChangeKind,
            subjectName: String,
            markID: Int,
            markValue: String,
            previousMarkValue: String?,
            workType: String?,
            weight: Double,
            lessonDate: String?,
            comment: String?,
            mutate: (inout [MarkItemDTO]) -> Void
        ) {
            let subject = cleanSubject(subjectName)
            let subjectKey = HomeworkTransferEngine.normalizeName(subject)
            var subjectList = runningBySubject[subjectKey] ?? []
            let beforeSummary = GradeCalculator.groupBySubject(subjectList).first
            mutate(&subjectList)
            runningBySubject[subjectKey] = subjectList
            let afterSummary = GradeCalculator.groupBySubject(subjectList).first

            let avgBefore = beforeSummary?.displayedAverage(useWeights: useWeights)
            let avgAfter = afterSummary?.displayedAverage(useWeights: useWeights)
            let roundedBefore = avgBefore.map { thresholds.roundedGrade(for: $0) }
            let roundedAfter = avgAfter.map { thresholds.roundedGrade(for: $0) }

            let cleanedDate = lessonDate?.trimmingCharacters(in: .whitespacesAndNewlines)
            let event = GradeChangeEvent(
                id: id,
                timestamp: now,
                periodKey: periodKey,
                subjectName: subject,
                kind: kind,
                markID: String(markID),
                markValue: markValue,
                previousMarkValue: previousMarkValue,
                workType: workType,
                weightCoefficient: weight,
                lessonDate: (cleanedDate?.isEmpty == false) ? cleanedDate : nil,
                averageBefore: avgBefore,
                averageAfter: avgAfter,
                roundedBefore: roundedBefore,
                roundedAfter: roundedAfter
            )
            events.append(event)
            notifications.append(
                buildGradeNotification(
                    for: event,
                    comment: comment,
                    afterSummary: afterSummary,
                    useWeights: useWeights,
                    thresholds: thresholds
                )
            )
        }

        // 1. Removed marks (1 event = 1 separate notification)
        for snap in removedSnapshots {
            recordEvent(
                id: "grade-del-\(periodKey)-\(snap.id)",
                kind: .removed,
                subjectName: snap.subjectName,
                markID: snap.id,
                markValue: String(snap.value),
                previousMarkValue: String(snap.value),
                workType: snap.workType,
                weight: snap.weight,
                lessonDate: snap.date,
                comment: snap.comment
            ) { list in
                list.removeAll { $0.id == snap.id }
            }
        }

        // 2. Corrected marks (1 event = 1 separate notification)
        for item in correctedMarks {
            let mark = item.mark
            guard let newVal = mark.numericValue else { continue }
            let workType = mark.estimateTypeName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let comment = mark.estimateComment?.trimmingCharacters(in: .whitespacesAndNewlines)
            let weight = GradeCalculator.weight(for: workType)
            recordEvent(
                id: "grade-edit-\(periodKey)-\(mark.id)-\(item.previousValue)-\(newVal)",
                kind: .corrected,
                subjectName: mark.subjectName,
                markID: mark.id,
                markValue: String(newVal),
                previousMarkValue: String(item.previousValue),
                workType: (workType?.isEmpty == false) ? workType : nil,
                weight: weight,
                lessonDate: mark.date,
                comment: (comment?.isEmpty == false) ? comment : nil
            ) { list in
                if let idx = list.firstIndex(where: { $0.id == mark.id }) {
                    list[idx] = mark
                } else {
                    list.append(mark)
                }
            }
        }

        // 3. Added marks (1 event = 1 separate notification)
        for mark in addedMarks {
            guard let val = mark.numericValue else { continue }
            let workType = mark.estimateTypeName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let comment = mark.estimateComment?.trimmingCharacters(in: .whitespacesAndNewlines)
            let weight = GradeCalculator.weight(for: workType)
            recordEvent(
                id: "grade-add-\(periodKey)-\(mark.id)",
                kind: .added,
                subjectName: mark.subjectName,
                markID: mark.id,
                markValue: String(val),
                previousMarkValue: nil,
                workType: (workType?.isEmpty == false) ? workType : nil,
                weight: weight,
                lessonDate: mark.date,
                comment: (comment?.isEmpty == false) ? comment : nil
            ) { list in
                list.removeAll { $0.id == mark.id }
                list.append(mark)
            }
        }

        return GradeEvaluationResult(state: nextState, events: events, notifications: notifications)
    }

    public static func buildGradeNotification(
        for event: GradeChangeEvent,
        comment: String? = nil,
        afterSummary: SubjectGradesSummary? = nil,
        useWeights: Bool,
        thresholds: GradeThresholds
    ) -> DiaryNotificationPayload {
        let weightBadge = (useWeights && event.weightCoefficient > 1.001) ? " (\(event.coefficientLabel))" : ""
        let scorePart = event.markChangeLabel + weightBadge
        let title = event.subjectName.isEmpty ? "Оценка · \(scorePart)" : "\(event.subjectName) · \(scorePart)"

        let workAndCoef = "\(event.workTypeLabel) · \(event.coefficientLabel)"
        let cleanComment = comment?.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle: String
        if let cleanComment, !cleanComment.isEmpty {
            subtitle = "\(workAndCoef) — \(cleanComment)"
        } else if event.kind == .removed, let date = event.lessonDate, !date.isEmpty {
            subtitle = "\(workAndCoef) · \(date)"
        } else {
            subtitle = workAndCoef
        }

        let body = gradeImpactText(
            event: event,
            afterSummary: afterSummary,
            useWeights: useWeights,
            thresholds: thresholds
        )

        return DiaryNotificationPayload(
            id: event.id,
            category: .grade,
            threadIdentifier: "diary.grades",
            title: title,
            subtitle: subtitle,
            body: body,
            deepLink: event.deepLink,
            isTimeSensitive: false
        )
    }

    private static func gradeImpactText(
        event: GradeChangeEvent,
        afterSummary: SubjectGradesSummary?,
        useWeights: Bool,
        thresholds: GradeThresholds
    ) -> String {
        switch (event.averageBefore, event.averageAfter) {
        case (let oldAvg?, let newAvg?):
            let oldText = thresholds.averageLabel(oldAvg)
            let newText = thresholds.averageLabel(newAvg)
            let oldRounded = event.roundedBefore ?? thresholds.roundedGrade(for: oldAvg)
            let newRounded = event.roundedAfter ?? thresholds.roundedGrade(for: newAvg)

            if oldText == newText {
                if oldRounded != newRounded {
                    return "Прогноз за период — «\(newRounded)» (\(oldText) → \(newText))"
                }
                return "Средний балл остался \(newText) (идёт на «\(newRounded)»)"
            }
            if newRounded > oldRounded {
                return "Вышел на «\(newRounded)»! Средний: \(oldText) → \(newText)"
            }
            if newRounded < oldRounded {
                return "Средний: \(oldText) → \(newText) · Ниже порога «\(oldRounded)»"
            }
            if let afterSummary, newAvg + 1e-9 < thresholds.minForFive {
                let target = thresholds.suggestedTarget(from: newAvg)
                let targetGrade = thresholds.roundedGrade(for: target)
                if let needed = GradeCalculator.countNeeded(
                    currentMarks: afterSummary.evaluatedMarks,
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

        case (nil, let newAvg?):
            let newText = thresholds.averageLabel(newAvg)
            let newRounded = event.roundedAfter ?? thresholds.roundedGrade(for: newAvg)
            return "Первая оценка за период · средний \(newText) («\(newRounded)»)"

        case (let oldAvg?, nil):
            let oldText = thresholds.averageLabel(oldAvg)
            let oldRounded = event.roundedBefore ?? thresholds.roundedGrade(for: oldAvg)
            return "Оценка удалена из журнала · Было: \(oldText) («\(oldRounded)»)"

        case (nil, nil):
            return event.kind == .removed ? "Оценка удалена из журнала." : "Новая оценка выставлена в журнале."
        }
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

        let known = Set(previousState.seenGatewayIDs.map(gatewayKey))
        let freshEvents = events.filter { !known.contains(gatewayKey($0.id)) && exitStatus($0.direction) != nil }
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
                    return "На \(tomorrowTitle) всё готово"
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

    /// This is a lower bound for iOS. Use a known weekend class in addition to the weekday fallback.
    public static func nextBackgroundRefreshDate(from now: Date, extraSchoolDays: Set<CalendarDay> = []) -> Date {
        let cal = DiaryDates.moscowCalendar
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let day = CalendarDay(date: now)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if day.isoWeekday <= 5 || extraSchoolDays.contains(day) {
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

        var candidate = day.addingDays(1)
        while candidate.isoWeekday > 5 && !extraSchoolDays.contains(candidate) {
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

    /// The portal can return a Moscow timestamp and an ISO timestamp for the same passage.
    /// Keep the persisted raw ID format readable by older versions, comparing instants and directions.
    private static func gatewayKey(_ id: String) -> String {
        let fields = id.split(separator: "|", maxSplits: 1)
        guard fields.count == 2, let moment = DiaryDates.parseServerDateTime(String(fields[0])),
              let exit = exitStatus(String(fields[1])) else { return id }
        return "\(Int(moment.timeIntervalSince1970))|\(exit)"
    }

    public static func gatewayTimeline(_ events: [GatewayItemDTO]) -> [GatewayItemDTO] {
        var seen = Set<String>()
        return events.filter { seen.insert(gatewayKey($0.id)).inserted }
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
