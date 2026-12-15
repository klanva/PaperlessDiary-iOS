import XCTest
@testable import DiaryCore

final class SchoolDayTests: XCTestCase {
    let monday = CalendarDay(year: 2026, month: 12, day: 7)

    func lesson(_ day: Int, _ subject: String = "Алгебра", order: Int = 1, tasks: [String] = []) -> HomeworkLessonDTO {
        let date = monday.addingDays(day).ruShortString
        return HomeworkLessonDTO(number: order, datetimeFrom: date + " 09:00:00", datetimeTo: date + " 09:35:00",
                                 subjectName: subject, tasks: tasks.map { HomeworkTaskDTO(taskName: $0) })
    }

    func testAmountShortcutsHaveOneFullBalanceAndPreserveKopecks() throws {
        XCTAssertTrue(FoodTransfer.quickAmounts(available: nil).isEmpty)
        XCTAssertTrue(FoodTransfer.quickAmounts(available: -5).isEmpty)
        XCTAssertTrue(FoodTransfer.quickAmounts(available: 0).isEmpty)
        XCTAssertEqual(FoodTransfer.inputText(Decimal(83050) / 100), "830,50")
        XCTAssertEqual(FoodTransfer.inputText(100), "100")
        XCTAssertEqual(FoodTransfer.quickAmounts(available: 100), [50, 100])
        XCTAssertEqual(FoodTransfer.quickAmounts(available: 200), [50, 100, 200])
        XCTAssertEqual(FoodTransfer.quickAmounts(available: 1_000_001).last, 1_000_000)
        let balance = try XCTUnwrap(Decimal(string: "100.01"))
        XCTAssertEqual(FoodTransfer.quickAmounts(available: balance), [50, 100, balance])
        for amount in [Decimal(1) / 100, Decimal(5), balance, Decimal(83050) / 100, Decimal(1_000_000)] {
            let input = FoodTransfer.inputText(amount)
            XCTAssertEqual(FoodTransfer.parseAmount(input), amount)
            XCTAssertEqual(FoodTransfer.quickAmounts(available: amount).last, amount)
        }
    }

    func testFullSchoolYearHasOneAssignmentPerSubjectOnTheNextTeachingDay() throws {
        let start = CalendarDay(year: 2025, month: 9, day: 1)
        let subjects = ["Алгебра", "Физика", "Геометрия", "История", "Литература", "Русский язык"]
        var lessons: [HomeworkLessonDTO] = []
        for week in 0..<40 {
            for weekday in 0..<5 {
                let day = start.addingDays(week * 7 + weekday)
                for (offset, name) in subjects.enumerated() {
                    let prefix = day.ruShortString + " "
                    let time = (9 + offset) * 60
                    lessons.append(HomeworkLessonDTO(number: offset + 1,
                        datetimeFrom: prefix + DiaryDates.timeLabel(time) + ":00",
                        datetimeTo: prefix + DiaryDates.timeLabel(time + 45) + ":00",
                        subjectId: offset + 1, subjectName: name,
                        tasks: [HomeworkTaskDTO(taskName: "Задача \(week * 5 + weekday)")]))
                }
            }
        }
        XCTAssertEqual(lessons.count, 1_200)
        let calendar = DiaryCalendar(lessons: lessons.reversed(), timetable: [], periods: [],
            range: start...start.addingDays(280), educationId: 7, transfer: true)
        XCTAssertNil(calendar.plan[start])
        XCTAssertEqual(calendar.plan.values.reduce(0) { $0 + $1.totalCount }, 1_200)
        for week in 1...40 {
            let monday = start.addingDays(week * 7)
            let summary = try XCTUnwrap(calendar.plan[monday])
            XCTAssertEqual(summary.tasks.map(\.subject), subjects)
            XCTAssertEqual(Set(summary.tasks.map(\.text)), ["Задача \(week * 5 - 1)"])
            XCTAssertEqual(summary.tasks.map(\.lessonOrder), Array(1...6))
            XCTAssertNil(calendar.plan[monday.addingDays(-1)])
            XCTAssertNil(calendar.plan[monday.addingDays(-2)])
        }
    }

    func testTimestampsCrossMoscowMidnightInLessonsAndSpending() throws {
        let before = "2026-12-07T20:50:00Z"
        let after = "2026-12-07T21:15:00Z"
        let tuesday = monday.addingDays(1)
        XCTAssertEqual(DiaryDates.schoolDay(before), monday)
        XCTAssertEqual(DiaryDates.schoolDay(after), tuesday)
        XCTAssertEqual(DiaryDates.schoolDay("2026-12-08T01:15:00+05:00"), monday)
        XCTAssertEqual(DiaryDates.schoolDay("2026-12-08 01:15:00+05:00"), monday)
        XCTAssertEqual(DiaryDates.schoolDay("08.12.2026 01:15:00"), tuesday)
        XCTAssertEqual(DiaryDates.timeString(after), "00:15")
        let lesson = HomeworkLessonDTO(datetimeFrom: after, subjectName: "История", tasks: [.init(taskName: "§ 1")])
        let diary = DiaryCalendar(lessons: [lesson], timetable: [], periods: [], range: monday...tuesday,
                                  educationId: 7, transfer: false)
        XCTAssertNil(diary.plan[monday])
        XCTAssertEqual(diary.plan[tuesday]?.tasks.first?.text, "§ 1")
        let sale = FoodSaleDTO(id: "1", accountName: "Обеды", accountType: "1", dateCreation: after,
                              productName: "Обед", quantity: "1", sum: "100")
        XCTAssertEqual(FoodSpending(sales: [sale], today: monday).total, 0)
        XCTAssertEqual(FoodSpending(sales: [sale], today: tuesday).days.first?.id, tuesday)
    }

    func testDateAndWeekBoundaries() {
        XCTAssertNil(CalendarDay.parse("29.02.2026"))
        XCTAssertNil(CalendarDay.parse("2026-02-30T11:00:00"))
        XCTAssertEqual(CalendarDay.parse("29.02.2028 09:00:00")?.isoString, "2028-02-29")
        let week = CalendarDay(year: 2027, month: 1, day: 1).week
        XCTAssertEqual(week.first?.isoString, "2026-12-28")
        XCTAssertEqual(week.last?.isoString, "2027-01-03")
        XCTAssertEqual(DiaryDates.timeString("2026-12-07T06:00:00Z"), "09:00")
    }

    func testScheduledDayBeforeLaterRealLessonAndReplacement() {
        let slot = TimetableItem(number: 3, datetimeFrom: "09.12.2026 10:35:00", datetimeTo: "09.12.2026 11:20:00", subjectId: 4, subjectName: "Алгебра")
        let lessons = [lesson(0, tasks: ["№ 3"]), lesson(7)]
        let initial = HomeworkTransferEngine.buildLessonIndex(lessons: lessons, timetable: [slot])
        let target = HomeworkTransferEngine.resolveTargetLesson(index: initial, subjectId: 4, subjectName: "Алгебра", issuedDate: monday)
        XCTAssertEqual(target, TargetLessonResolution(date: monday.addingDays(2), lessonNumber: 3))
        let revised = HomeworkTransferEngine.buildLessonIndex(lessons: lessons + [lesson(2, "История")], timetable: [slot])
        XCTAssertEqual(HomeworkTransferEngine.resolveTargetLesson(index: revised, subjectId: 4, subjectName: "Алгебра", issuedDate: monday).date, monday.addingDays(7))
        XCTAssertEqual(revised.slots(on: monday.addingDays(9)).first?.subjectName, "Алгебра")
    }

    func testTaskFollowsIssueAcrossTransferSwitchAndLessonReplacement() throws {
        func diary(_ lessons: [HomeworkLessonDTO], transfer: Bool, pupil: Int = 1) -> DiaryCalendar {
            DiaryCalendar(lessons: lessons, timetable: [], periods: [], range: monday...monday.addingDays(8),
                          educationId: pupil, transfer: transfer)
        }
        let issued = lesson(0, tasks: ["№ 45"])
        let source = diary([issued, lesson(1)], transfer: false)
        let first = try XCTUnwrap(source.plan[monday]?.tasks.first)
        let onTuesday = diary([issued, lesson(1)], transfer: true)
        let onWednesday = diary([issued, lesson(1, "История"), lesson(2)], transfer: true)
        XCTAssertEqual(onTuesday.plan[monday.addingDays(1)]?.tasks.first?.id, first.id)
        XCTAssertEqual(onWednesday.plan[monday.addingDays(2)]?.tasks.first?.id, first.id)
        XCTAssertEqual(onWednesday.summary(on: monday.addingDays(2), completed: [first.id])?.remainingCount, 0)
        XCTAssertNotEqual(diary([issued, lesson(1)], transfer: false, pupil: 2).plan[monday]?.tasks.first?.id, first.id)
        let changed = diary([lesson(0, tasks: ["№ 46"]), lesson(1)], transfer: false)
        XCTAssertNotEqual(changed.plan[monday]?.tasks.first?.id, first.id)
    }

    func testLegacyDueKeysMigrateOnceWithoutCompletingTheNextIdenticalExercise() throws {
        let dates = [lesson(0, tasks: ["Читать"]), lesson(1, tasks: ["Читать"]), lesson(2)]
        let diary = DiaryCalendar(lessons: dates, timetable: [], periods: [],
                                  range: monday...monday.addingDays(4), educationId: 7, transfer: true)
        let first = try XCTUnwrap(diary.plan[monday.addingDays(1)]?.tasks.first)
        let second = try XCTUnwrap(diary.plan[monday.addingDays(2)]?.tasks.first)
        XCTAssertNotEqual(first.id, second.id)
        let old = PlannerEngine.taskKey(educationId: 7, date: first.dueDate, subject: "Алгебра", text: "Читать", files: [])
        let migrated = diary.migratingCompletions([old, "outside-range"])
        XCTAssertEqual(migrated, [first.id, "outside-range"])
        XCTAssertEqual(diary.migratingCompletions(migrated), migrated)
        XCTAssertEqual(diary.summary(on: second.dueDate, completed: migrated)?.remainingCount, 1)
        XCTAssertEqual(diary.migratingCompletions(migrated.subtracting([first.id])), ["outside-range"])
    }

    func testReorderedAttachmentsDoNotDuplicateAnAssignment() throws {
        let a = AttachmentFileDTO(fileName: "1.pdf", uuid: "a")
        let b = AttachmentFileDTO(fileName: "2.pdf", uuid: "b")
        func diary(_ files: [AttachmentFileDTO]) -> DiaryCalendar {
            let lesson = HomeworkLessonDTO(number: 1, datetimeFrom: monday.ruShortString + " 09:00:00",
                subjectName: "Физика", tasks: [HomeworkTaskDTO(files: files), HomeworkTaskDTO(files: [b, a])])
            return DiaryCalendar(lessons: [lesson], timetable: [], periods: [],
                                 range: monday...monday, educationId: 1, transfer: false)
        }
        let first = try XCTUnwrap(diary([a, b]).plan[monday])
        XCTAssertEqual(first.totalCount, 1)
        XCTAssertEqual(first.tasks.first?.id, diary([b, a]).plan[monday]?.tasks.first?.id)
    }

    func testFollowingLessonsSkipTheMainTileAndNeverReplayTheMorning() throws {
        let first = SharedLessonSlot(number: 1, subjectName: "Физика", startMinutes: 540, endMinutes: 585,
                                     startTimeLabel: "09:00", endTimeLabel: "09:45")
        let second = SharedLessonSlot(number: 2, subjectName: "Физика", startMinutes: 595, endMinutes: 640,
                                      startTimeLabel: "09:55", endTimeLabel: "10:40")
        let tomorrow = monday.addingDays(1)
        let next = monday.addingDays(2)
        let snapshot = SharedDiarySnapshot(studentName: "Тест", groupName: "9", todayIsoDate: monday.isoString,
            todayLessons: [first, second], tomorrowTitle: next.ruShortDateTitle, tomorrowIsoDate: next.isoString,
            tomorrowRemainingCount: 0, tomorrowTotalCount: 0, tomorrowTasks: [], overallAverageText: nil,
            overallAverageValue: nil, topSubjectAverages: [:], upcoming: [
                SharedDayPreview(day: tomorrow, lessons: [], due: next, tasks: []),
                SharedDayPreview(day: next, lessons: [first, second], due: next.addingDays(1), tasks: [])
            ])
        XCTAssertEqual(snapshot.followingLessons(after: first, limit: 3)?.lessons, [second])
        XCTAssertEqual(snapshot.followingLessons(after: second, limit: 3)?.day, next)
        XCTAssertEqual(snapshot.followingLessons(after: nil, limit: 1)?.lessons, [first])
        XCTAssertEqual(snapshot.followingLessons(after: nil, limit: 1)?.day, next)
        XCTAssertNil(snapshot.forDay(next)?.followingLessons(after: nil, limit: 3))
        let url = try XCTUnwrap(URL(string: "paperlessdiary://schedule?date=\(next.isoString)"))
        XCTAssertEqual(DiaryDeepLink.parse(url), .scheduleDay(next))
    }

    func testWidgetReminderStaysInSyncWithCheckAndUndoAcrossTheWeekend() throws {
        let suite = "HomeworkReminderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saturday = monday.addingDays(-2)
        let sunday = monday.addingDays(-1)
        let task = SharedHomeworkPreview(id: "issued-1", subject: "История", text: "§ 12", isCompleted: false)
        let snapshot = SharedDiarySnapshot(educationId: 99, studentName: "Тест", groupName: "9",
            todayIsoDate: saturday.isoString, todayLessons: [], tomorrowTitle: monday.ruShortDateTitle,
            tomorrowIsoDate: monday.isoString, tomorrowRemainingCount: 1, tomorrowTotalCount: 1, tomorrowTasks: [task],
            overallAverageText: nil, overallAverageValue: nil, topSubjectAverages: [:], reminderMinutes: 1170,
            upcoming: [SharedDayPreview(day: sunday, lessons: [], due: monday, tasks: [task])])
        SharedDiarySnapshotStore.save(snapshot, defaults: defaults)
        let morning = sunday.toDate(hour: 11)
        let original = try XCTUnwrap(snapshot.forDay(sunday)?.homeworkReminder(now: morning))
        XCTAssertEqual(original.fireDate, sunday.toDate(hour: 19, minute: 30))
        XCTAssertEqual(original.payload.body, "История")
        let done = try XCTUnwrap(SharedDiarySnapshotStore.toggleTaskCompletion(taskId: task.id, day: saturday, defaults: defaults))
        XCTAssertNil(done.forDay(sunday)?.homeworkReminder(now: morning))
        let undone = try XCTUnwrap(SharedDiarySnapshotStore.toggleTaskCompletion(taskId: task.id, day: sunday, defaults: defaults))
        XCTAssertEqual(undone.homeworkReminder(now: morning), original)
        XCTAssertNil(undone.homeworkReminder(now: sunday.toDate(hour: 20)))
        XCTAssertNil(undone.homeworkReminder(now: monday.toDate(hour: 9)))
    }

    func testSnapshotUsesTheSameGradesAndIncludesLastDayAtMinimumHorizon() throws {
        let calendar = DiaryCalendar(lessons: [lesson(0), lesson(1, tasks: ["А"]), lesson(7, "История")],
            timetable: [], periods: [], range: monday...monday.addingDays(7), educationId: 7, transfer: false)
        let student = StudentProfile(educationId: 7, groupId: 1, groupName: "7 А", institutionName: "Школа",
                                     firstName: "Ученик", surname: "Тест")
        let grades = GradeCalculator.groupBySubject([
            MarkItemDTO(id: 1, subjectName: "Химия", date: monday.ruShortString, estimateValueCode: "5"),
            MarkItemDTO(id: 2, subjectName: "Химия", date: monday.ruShortString, estimateValueCode: "4"),
            MarkItemDTO(id: 3, subjectName: "История", date: monday.ruShortString, estimateValueCode: "5"),
            MarkItemDTO(id: 4, subjectName: "Физика", date: monday.ruShortString, estimateValueCode: "н")
        ])
        let done = try XCTUnwrap(calendar.plan[monday.addingDays(1)]?.tasks.first?.id)
        let snapshot = calendar.snapshot(for: monday, student: student, completed: [done], grades: grades,
            useWeights: true, thresholds: GradeThresholds(cutoff: 0.7), reminderMinutes: 1200)
        XCTAssertEqual(snapshot.educationId, 7)
        XCTAssertEqual(snapshot.overallAverageText, "4,75")
        XCTAssertEqual(snapshot.gradeCutoff, 0.7)
        XCTAssertEqual(snapshot.topSubjectAverages, ["История": 5, "Химия": 4.5])
        XCTAssertEqual(snapshot.upcoming.count, 7)
        XCTAssertEqual(snapshot.tomorrowRemainingCount, 0)
        XCTAssertEqual(snapshot.tomorrowTotalCount, 1)
        XCTAssertTrue(snapshot.homeworkAvailable)
        let last = try XCTUnwrap(snapshot.forDay(monday.addingDays(7)))
        XCTAssertEqual(last.todayLessons.first?.subjectName, "История")
        XCTAssertFalse(last.homeworkAvailable)
        XCTAssertNil(last.homeworkReminder(now: monday.addingDays(7).toDate()))
        XCTAssertNil(snapshot.forDay(monday.addingDays(8)))
    }

    func testWeekUndoPreservesEarlierCompletionAndOtherDays() throws {
        let calendar = DiaryCalendar(lessons: [lesson(0, tasks: ["А", "Б", "В"]), lesson(1, tasks: ["Г"])],
            timetable: [], periods: [], range: monday...monday.addingDays(2), educationId: 1, transfer: false)
        let day = try XCTUnwrap(calendar.plan[monday])
        let first = try XCTUnwrap(day.tasks.first?.id)
        let unrelated = try XCTUnwrap(calendar.plan[monday.addingDays(1)]?.tasks.first?.id)
        var history = WeekCompletionHistory()
        let before: Set<String> = [first, unrelated]
        let all = history.apply(day.marking(before), to: before)
        XCTAssertEqual(all.count, 4)
        XCTAssertEqual(history.apply(day.marking(all), to: all), before)
        _ = history.apply(day.marking(before), to: before)
        history.invalidate(taskIDs: [first])
        XCTAssertEqual(history.apply(day.marking(all), to: all), [unrelated])
        XCTAssertEqual(history.apply(day.marking(before).displaying(.hide), to: before), before)
    }

    func testCompactTimerAppearsAtTheBellWindowAndHidesAtEnd() {
        let slots = [SharedLessonSlot(number: 1, subjectName: "История", startMinutes: 540,
                                      endMinutes: 585, startTimeLabel: "09:00", endTimeLabel: "09:45")]
        func visible(_ h: Int, _ m: Int) -> Bool {
            SharedDiarySnapshotStore.computeLiveLesson(from: slots, now: monday.toDate(hour: h, minute: m)).showsAccessory
        }
        let early = monday.toDate(hour: 1, minute: 0)
        let dates = SharedDiarySnapshotStore.bellBoundaryDates(from: slots, now: early, includeAccessory: true)
        XCTAssertTrue(dates.contains(monday.toDate(hour: 8, minute: 45)))
        XCTAssertFalse(visible(1, 0))
        XCTAssertFalse(visible(8, 44))
        XCTAssertTrue(visible(8, 45))
        XCTAssertTrue(visible(9, 0))
        XCTAssertTrue(visible(9, 44))
        XCTAssertFalse(visible(9, 45))
    }

    func testHolidayAndShortLesson() throws {
        let holiday = PeriodItemDTO(identity: IdentityDTO(id: 12), name: "Каникулы", dateFrom: "08.12.2026", dateTo: "13.12.2026")
        let slot = TimetableItem(number: 3, datetimeFrom: "09.12.2026 10:35:00", datetimeTo: "09.12.2026 11:20:00", subjectId: 4, subjectName: "Алгебра")
        let projection = DiaryCalendar(lessons: [lesson(0, tasks: ["№ 3"])], timetable: [slot], periods: [holiday], range: monday...monday.addingDays(10), educationId: 1, transfer: true)
        XCTAssertTrue(projection.schedule.slots(on: monday.addingDays(2)).isEmpty)
        let first = try XCTUnwrap(projection.schedule.slots(on: monday).first)
        XCTAssertEqual(first.effectiveEnd - first.startMinutes, 35)
        XCTAssertEqual(projection.preview(for: monday, completed: []).due, monday.addingDays(7))
        XCTAssertEqual(projection.plan[monday.addingDays(7)]?.totalCount, 1)
    }

    func testEmptyNextSchoolDayDoesNotBorrowHomework() throws {
        let lessons = [lesson(4, tasks: ["Сегодня"]), lesson(7, "История"), lesson(8, tasks: ["Позже"])]
        let projection = DiaryCalendar(lessons: lessons, timetable: [], periods: [], range: monday...monday.addingDays(9), educationId: 1, transfer: false)
        let next = projection.preview(for: monday.addingDays(4), completed: [])
        XCTAssertEqual(next.due, monday.addingDays(7))
        XCTAssertTrue(next.tasks.isEmpty)
        let snapshot = SharedDiarySnapshot(educationId: 1, studentName: "Тест", groupName: "9", todayIsoDate: next.day.isoString,
            todayLessons: next.lessons, tomorrowTitle: next.due.ruShortDateTitle, tomorrowIsoDate: next.due.isoString,
            tomorrowRemainingCount: 0, tomorrowTotalCount: 0, tomorrowTasks: [], overallAverageText: nil,
            overallAverageValue: nil, topSubjectAverages: [:], upcoming: [projection.preview(for: next.due, completed: [])])
        let rollover = try XCTUnwrap(snapshot.forDay(next.due))
        XCTAssertEqual(rollover.todayLessons.first?.subjectName, "История")
        XCTAssertEqual(rollover.tomorrowTasks.first?.text, "Позже")
        XCTAssertNil(snapshot.forDay(monday.addingDays(10)))
    }

    func testFinishedLessonsMoveToBottomOnlyWhenComplete() throws {
        let lessons = [lesson(0, order: 1, tasks: ["А", "Б"]), lesson(0, "История", order: 2), lesson(0, "Физика", order: 3, tasks: ["В"])]
        let diary = DiaryCalendar(lessons: lessons, timetable: [], periods: [], range: monday...monday, educationId: 1, transfer: false)
        let day = try XCTUnwrap(diary.plan[monday])
        let cards = try XCTUnwrap(diary.days[monday]?.items)
        let partial = day.marking([day.tasks[0].id])
        XCTAssertEqual(partial.orderedCards(cards, behavior: .bottom).map(\.order), [1, 2, 3])
        let complete = day.marking(Set(day.tasks.prefix(2).map(\.id)))
        XCTAssertEqual(complete.orderedCards(cards, behavior: .bottom).map(\.order), [2, 3, 1])
        XCTAssertEqual(complete.orderedCards(cards, behavior: .strike).map(\.order), [1, 2, 3])
    }

    func testTaskTotalsAndHiddenTasks() throws {
        let lessons = [lesson(0, order: 3, tasks: (1...8).map { "№ \($0)" }), lesson(0, "Физика")]
        let projection = DiaryCalendar(lessons: lessons, timetable: [], periods: [], range: monday...monday, educationId: 1, transfer: false)
        XCTAssertEqual(projection.days[monday]?.items.map(\.order), [1, 3])
        let all = try XCTUnwrap(projection.plan[monday])
        XCTAssertEqual(all.totalCount, 8)
        let completed = Set(all.tasks.prefix(7).map(\.id))
        let filtered = all.marking(completed).displaying(.hide)
        XCTAssertEqual(filtered.completedCount, 7)
        XCTAssertEqual(filtered.tasks.count, 1)
        let preview = projection.preview(for: monday.addingDays(-1), completed: completed)
        XCTAssertEqual(preview.remaining, 1)
        XCTAssertEqual(preview.tasks.first { !$0.isCompleted }?.id, filtered.tasks.first?.id)
        XCTAssertEqual(projection.summary(on: monday, completed: [])?.remainingCount, 8)
    }

    func testRefreshDropsRemovedLessonsAndKeepsOutsideRange() {
        let interval = monday...monday.addingDays(2)
        let result = DiaryCalendar.replacing(interval, in: [lesson(-1), lesson(0), lesson(1), lesson(4)], with: [lesson(1, "Физика")])
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.filter { CalendarDay.parse($0.datetimeFrom) == monday.addingDays(1) }.first?.subjectName, "Физика")
        XCTAssertFalse(result.contains { CalendarDay.parse($0.datetimeFrom) == monday })
    }

    func testDoubleLessonKeepsTopicsGradesAndTasksSeparate() throws {
        let pair = [1, 2].map { number in
            HomeworkLessonDTO(number: number, datetimeFrom: "07.12.2026 \(8 + number):00:00", subjectName: "Алгебра",
                contentName: "Тема \(number)", estimates: [LessonEstimateDTO(estimateValueCode: String(3 + number))],
                tasks: [HomeworkTaskDTO(taskName: "№ \(number)"), HomeworkTaskDTO(taskName: "Повторить")])
        }
        let day = DiaryCalendar(lessons: pair.reversed(), timetable: [], periods: [], range: monday...monday, educationId: 1, transfer: false)
        let cards = try XCTUnwrap(day.days[monday]?.items)
        XCTAssertEqual(cards.map(\.lessonTopic), ["Тема 1", "Тема 2"])
        XCTAssertEqual(cards.map { $0.estimates.first?.displayText }, ["4", "5"])
        let plan = try XCTUnwrap(day.plan[monday])
        XCTAssertEqual(plan.totalCount, 3)
        XCTAssertEqual(plan.tasks(for: cards[0]).map(\.text), ["№ 1", "Повторить"])
        XCTAssertEqual(plan.tasks(for: cards[1]).map(\.text), ["№ 2"])
        let next = DiaryCalendar(lessons: pair + [lesson(1, order: 4), lesson(1, order: 2)], timetable: [],
                                 periods: [], range: monday...monday.addingDays(1), educationId: 1, transfer: true)
        XCTAssertEqual(next.plan[monday.addingDays(1)]?.tasks.map(\.lessonOrder), [2, 2, 2])
    }

    func testVacationContinuesPastWidgetHorizon() {
        let holiday = PeriodItemDTO(identity: IdentityDTO(id: 2), name: "Каникулы", dateFrom: "08.12.2026", dateTo: "01.01.2027")
        let calendar = DiaryCalendar(lessons: [lesson(0)], timetable: [], periods: [holiday], range: monday...monday.addingDays(7), educationId: 1, transfer: true)
        XCTAssertEqual(calendar.preview(for: monday, completed: []).due.isoString, "2027-01-04")
    }

    func testAssignedWorkSurvivesAHolidayLongerThanTheLookupWindow() throws {
        let start = monday.addingDays(1), end = monday.addingDays(55)
        let vacation = PeriodItemDTO(identity: IdentityDTO(id: 1), name: "Каникулы",
            dateFrom: start.ruShortString, dateTo: end.ruShortString)
        let lessonSet = [lesson(0, order: 2, tasks: ["Повторить главу"])]
        let diary = DiaryCalendar(lessons: lessonSet, timetable: [], periods: [vacation],
            range: monday...monday.addingDays(7), educationId: 1, transfer: true)
        let preview = diary.preview(for: monday, completed: [])
        XCTAssertEqual(preview.due, monday.addingDays(56))
        XCTAssertEqual(preview.tasks.map(\.text), ["Повторить главу"])
        XCTAssertEqual(preview.homeworkAvailable, true)
        XCTAssertNil(diary.days[preview.due], "Opening an out-of-range day still needs a fresh download")
        let full = DiaryCalendar(lessons: lessonSet, timetable: [], periods: [vacation],
            range: monday...preview.due, educationId: 1, transfer: true)
        let task = try XCTUnwrap(full.plan[preview.due]?.tasks.first)
        XCTAssertEqual(task.id, preview.tasks.first?.id)
        XCTAssertEqual(task.lessonOrder, 2)
        XCTAssertEqual(diary.preview(for: monday.addingDays(6), completed: [task.id]).remaining, 0)
    }

    func testExplicitSchoolDayWithinABreakTakesPriorityAndUnknownIsNotEmpty() {
        let vacation = PeriodItemDTO(identity: IdentityDTO(id: 1), name: "Каникулы",
            dateFrom: monday.addingDays(1).ruShortString, dateTo: monday.addingDays(55).ruShortString)
        let short = monday...monday.addingDays(7)
        let empty = DiaryCalendar(lessons: [lesson(0)], timetable: [], periods: [vacation],
            range: short, educationId: 1, transfer: true)
        XCTAssertEqual(empty.preview(for: monday, completed: []).homeworkAvailable, false)
        let special = DiaryCalendar(lessons: [lesson(0, tasks: ["Задача"]), lesson(12, order: 3)],
            timetable: [], periods: [vacation], range: short, educationId: 1, transfer: true)
        let preview = special.preview(for: monday, completed: [])
        XCTAssertEqual(preview.due, monday.addingDays(12))
        XCTAssertEqual(preview.tasks.first?.text, "Задача")
        XCTAssertEqual(PlannerEngine.preparationDay(today: monday.addingDays(4), sections: []), monday.addingDays(7))
    }

    func testLessonRequestsExtendOnlyTheMissingSideAndCrossBreaks() {
        let vacation = PeriodItemDTO(identity: IdentityDTO(id: 2), name: "Каникулы",
            dateFrom: monday.addingDays(1).ruShortString, dateTo: monday.addingDays(70).ruShortString)
        let range = monday...monday.addingDays(90)
        let same = DiaryCalendar.lessonQuery(for: range, extending: range, periods: [])
        XCTAssertEqual(same, monday.addingDays(-42)...monday.addingDays(97))
        let forward = DiaryCalendar.lessonQuery(for: monday...monday.addingDays(104), extending: range, periods: [])
        XCTAssertEqual(forward, monday.addingDays(48)...monday.addingDays(111))
        let backward = DiaryCalendar.lessonQuery(for: monday.addingDays(-7)...range.upperBound, extending: range, periods: [])
        XCTAssertEqual(backward, monday.addingDays(-49)...monday.addingDays(7))
        let before = DiaryCalendar.lessonQuery(for: monday...monday.addingDays(7), periods: [vacation])
        XCTAssertGreaterThanOrEqual(before.upperBound, monday.addingDays(77))
        let after = DiaryCalendar.lessonQuery(for: monday.addingDays(70)...monday.addingDays(80), periods: [vacation])
        XCTAssertLessThanOrEqual(after.lowerBound, monday)
    }

    func testSpendingUsesOneWindowAndIgnoresCancelledSales() {
        func sale(_ n: Int, _ amount: String, removed: String = "0") -> FoodSaleDTO {
            FoodSaleDTO(id: "\(n)", accountName: "", accountType: "", dateCreation: monday.addingDays(n).ruShortString,
                        productName: "Обед", quantity: "1", sum: amount, removed: removed)
        }
        let spending = FoodSpending(sales: [sale(-30, "50"), sale(-29, "100,25"), sale(-5, "120", removed: "1"),
            sale(0, "20,10"), sale(0, "29.65"), sale(1, "345")], today: monday)
        XCTAssertEqual(spending.days.map(\.id), [monday.addingDays(-29), monday])
        XCTAssertEqual(spending.total, 150)
        XCTAssertEqual(spending.average, 50)
        XCTAssertEqual(spending.days.last?.amount, Decimal(string: "49.75"))
    }

    func testChartCoversEveryPurchaseInTheSummaryAndKeepsCalendarGaps() throws {
        let sales = (0..<14).map { index in
            FoodSaleDTO(id: "\(index)", accountName: "Обеды", accountType: "1",
                dateCreation: monday.addingDays(-2 * index).ruShortString,
                productName: "Обед", quantity: "1", sum: "105,50")
        }
        let spending = FoodSpending(sales: sales, today: monday)
        XCTAssertEqual(spending.days.count, 14)
        XCTAssertEqual(spending.total, spending.days.reduce(0) { $0 + $1.amount })
        XCTAssertEqual(spending.day(on: monday.addingDays(-1))?.purchases, 0)
        XCTAssertEqual(spending.day(on: monday.addingDays(-2))?.average, Decimal(string: "105.50"))
        XCTAssertNil(spending.day(on: monday.addingDays(-30)))
        XCTAssertNil(spending.day(on: monday.addingDays(1)))
    }

    func testPaginationRejectsPartialRefresh() async throws {
        func response(_ page: Int, count: Int) throws -> MainResponse<Int> {
            let items = count == 0 ? "[]" : "[\(page)]"
            let body = #"{"data":{"current":\#(page),"total_pages":2,"total_items":2,"items":\#(items)}}"#
            return try JSONDecoder().decode(MainResponse<Int>.self, from: Data(body.utf8))
        }
        let all = try await DiaryAPIClient.allPages(maxPages: 2) { try response($0, count: 1) }
        XCTAssertEqual(all, [1, 2])
        for limit in [1, 2] {
            do {
                _ = try await DiaryAPIClient.allPages(maxPages: limit) { try response($0, count: $0 == 1 ? 1 : 0) }
                XCTFail("Missing page must preserve the previously cached interval")
            } catch DiaryAPIError.serverMessage { }
        }
    }

    func testRoundedLabelsNeverClaimTheThresholdHasBeenReachedTooEarly() {
        let rule = GradeThresholds(cutoff: 0.60)
        XCTAssertEqual(rule.averageLabel(4.594), "4,59")
        XCTAssertEqual(rule.averageLabel(4.596), "4,596")
        XCTAssertEqual(rule.averageLabel(4.5999), "<4,60")
        XCTAssertEqual(rule.averageLabel(4.59999999999), "4,60")
        XCTAssertEqual(rule.averageLabel(4.60), "4,60")
        XCTAssertEqual(rule.averageLabel(nil), "—")
        XCTAssertEqual(rule.remainingLabel(from: 4.599, to: rule.minForFive), "<0,01")
        for cutoff in GradeThresholds.choices {
            let rule = GradeThresholds(cutoff: cutoff)
            for threshold in [rule.minForThree, rule.minForFour, rule.minForFive] {
                XCTAssertNotEqual(rule.averageLabel(threshold - 0.002), rule.averageLabel(threshold))
                XCTAssertEqual(rule.averageLabel(threshold + 0.002), rule.averageLabel(threshold))
            }
        }
    }

    func testThresholdsAndForecast() {
        XCTAssertEqual(GradeThresholds().minForFive, 4.60)
        let high = GradeThresholds(cutoff: 0.80)
        XCTAssertEqual(high.roundedGrade(for: 4.799), 4)
        XCTAssertEqual(high.roundedGrade(for: 4.80), 5)
        let marks = [EvaluatedMark(id: "a", numericValue: 4, weight: 1.0, workTypeName: "Тест")]
        XCTAssertNil(GradeCalculator.countNeeded(currentMarks: marks, addingGrade: 4, workWeight: 1, targetAverage: 4.6, useWeights: false))
        XCTAssertEqual(GradeCalculator.countNeeded(currentMarks: marks, addingGrade: 5, workWeight: 1.5, targetAverage: 4.6, useWeights: true), 1)
    }

    func testForecastUsesReplacementsExclusionsAndNewWorksInTheSamePlan() throws {
        let control = EvaluatedMark(id: "c", numericValue: 3, weight: 1.5, workTypeName: "Контрольная")
        let homework = EvaluatedMark(id: "h", numericValue: 2, weight: 1, workTypeName: "ДЗ")
        let added = EvaluatedMark(id: "a", numericValue: 4, weight: 1, workTypeName: "Тест", isHypothetical: true)
        let original = [control, homework]
        var state = GradeSimulationState()
        state.setGrade(5, for: control)
        state.setGrade(nil, for: homework)
        state.addedWorks.append(added)
        let current = GradeCalculator.projectedMarks(baseMarks: original, state: state)
        XCTAssertEqual(current.map(\.numericValue), [5, 4])
        XCTAssertEqual(current.map(\.weight), [1.5, 1])
        XCTAssertTrue(current.allSatisfy(\.isHypothetical))
        XCTAssertEqual(try XCTUnwrap(GradeCalculator.simulate(baseMarks: original, state: state, useWeights: true)), 4.60, accuracy: 1e-6)
        XCTAssertEqual(GradeCalculator.countNeeded(currentMarks: current, addingGrade: 5, workWeight: 1, targetAverage: 4.60, useWeights: true), 0)
        XCTAssertEqual(GradeCalculator.countNeeded(currentMarks: current, addingGrade: 5, workWeight: 1, targetAverage: 4.60, useWeights: false), 1)
        XCTAssertEqual(original.map(\.numericValue), [3, 2])
        state.reset()
        XCTAssertTrue(state.isEmpty)
        XCTAssertEqual(GradeCalculator.projectedMarks(baseMarks: original, state: state), original)
    }

    func testExcludingAllMarksDoesNotShowOldGradeAndRestoreRemovesEdits() {
        let mark = EvaluatedMark(id: "one", numericValue: 4, weight: 1, workTypeName: "Тест")
        var state = GradeSimulationState()
        state.setGrade(5, for: mark)
        state.setGrade(nil, for: mark)
        XCTAssertTrue(state.editedMarks.isEmpty)
        XCTAssertNil(GradeCalculator.simulate(baseMarks: [mark], state: state, useWeights: true))
        state.setGrade(4, for: mark)
        state.setGrade(6, for: mark)
        XCTAssertTrue(state.isEmpty)
        XCTAssertEqual(GradeCalculator.simulate(baseMarks: [mark], state: state, useWeights: false), 4.0)
    }

    func testUnreportedBalanceIsNotZeroAndCannotTriggerAnAlert() throws {
        for raw in [#"{"id":"a"}"#, #"{"id":"b","sum":"20oops"}"#] {
            let account = try JSONDecoder().decode(FoodAccountDTO.self, from: Data(raw.utf8))
            XCTAssertNil(account.numericBalance)
            XCTAssertNil(DiaryNotificationEngine.evaluateLowBalance(previousState: DiaryNotificationState(),
                accounts: [account], thresholdRub: 200, today: monday).notification)
        }
    }

    func testAgreementIsReadOnlyAndRequiresExplicitApproval() throws {
        for json in [#"{"data":{"agreed":true}}"#, #"{"result":true,"errorCode":0}"#] {
            try FoodTransfer.requireAgreement(Data(json.utf8))
        }
        for json in ["{}", "not JSON", #"{"errorCode":0}"#, #"{"data":{"result":false}}"#,
                     #"{"agreed":false,"result":true}"#, #"{"agreed":true,"data":{"agreed":false}}"#,
                     #"{"errorCode":17,"data":{"agreed":true}}"#, #"{"result":true,"success":false}"#] {
            XCTAssertThrowsError(try FoodTransfer.requireAgreement(Data(json.utf8)), json)
        }
    }

    func testReviewKeepsExactBalancesAndRejectsChangedAccounts() throws {
        func account(_ id: String, _ amount: String) -> FoodAccountDTO {
            FoodAccountDTO(id: id, accountTypeId: id, accountTypeName: id, customerName: "Саша", balanceText: amount)
        }
        let accounts = [account("A", "830,50"), account("B", "225,00")]
        let review = try FoodTransferReview(educationId: 11, from: "A", to: "B", amount: Decimal(10001)/100, accounts: accounts)
        XCTAssertEqual(review.sourceAfter, Decimal(73049)/100)
        XCTAssertEqual(review.destinationAfter, Decimal(32501)/100)
        XCTAssertNoThrow(try review.validateCurrent(educationId: 11, accounts: accounts.reversed()))
        XCTAssertThrowsError(try review.validateCurrent(educationId: 12, accounts: accounts))
        XCTAssertThrowsError(try review.validateCurrent(educationId: 11, accounts: [accounts[0], account("B","225,01")]))
        XCTAssertThrowsError(try review.validateCurrent(educationId: 11, accounts: accounts + [accounts[0]]))
        XCTAssertThrowsError(try review.validateCurrent(educationId: 11, accounts: [accounts[0], account("B","")]))
    }

    func testMoneyAndConflictingServerResponses() throws {
        let accounts = ["A", "B"].map { FoodAccountDTO(id: $0, accountTypeId: "1", accountTypeName: $0, customerName: "", balanceText: "25,50") }
        let amount = try XCTUnwrap(FoodTransfer.parseAmount("25,50"))
        try FoodTransfer.validate(from: "A", to: "B", amount: amount, accounts: accounts)
        for invalid in ["0", "-2", "5,456", "3.1.2", "12 ₽", "1e5", "1000000.01"] { XCTAssertNil(FoodTransfer.parseAmount(invalid)) }
        XCTAssertThrowsError(try FoodTransfer.validate(from: "A", to: "B", amount: 26, accounts: accounts))
        XCTAssertThrowsError(try FoodTransfer.validate(from: "A", to: "A", amount: amount, accounts: accounts))
        XCTAssertThrowsError(try FoodTransfer.validate(from: "A", to: "C", amount: amount, accounts: accounts))
        for response in [#"{"errorCode":2,"data":{"success":true}}"#, #"{"success":true,"data":{"success":false}}"#, #"{"transactionId":null}"#, "{}"] {
            XCTAssertThrowsError(try FoodTransfer.checkResponse(Data(response.utf8)))
        }
        try FoodTransfer.checkResponse(Data(#"{"data":{"errorCode":0,"transactionId":"421"}}"#.utf8))
    }

    func testConsensusWeeklyTemplateAndGapWeekResolution() {
        // Two normal Wednesdays have Algebra at lesson 2; one outlier Wednesday has History instead.
        let w1 = TimetableItem(number: 2, datetimeFrom: "02.12.2026 09:55:00", datetimeTo: "02.12.2026 10:40:00", subjectId: 4, subjectName: "Алгебра")
        let w2 = TimetableItem(number: 2, datetimeFrom: "09.12.2026 09:55:00", datetimeTo: "09.12.2026 10:40:00", subjectId: 4, subjectName: "Алгебра")
        let outlier = TimetableItem(number: 2, datetimeFrom: "16.12.2026 09:55:00", datetimeTo: "16.12.2026 10:40:00", subjectId: 9, subjectName: "История")
        let lessons = [lesson(0, tasks: ["№ 7"]), lesson(21)] // Mon Dec 7 and Mon Dec 28 (gap week in between)
        let index = HomeworkTransferEngine.buildLessonIndex(lessons: lessons, timetable: [w1, w2, outlier])
        // Consensus Wednesday should still keep Algebra (2 vs 1), not the latest outlier.
        XCTAssertEqual(index.effectiveWeekly[2].first?.subjectName, "Алгебра")
        // Homework issued Mon Dec 7 should resolve to Wed Dec 9 (before Mon Dec 28).
        let target = HomeworkTransferEngine.resolveTargetLesson(index: index, subjectId: 4, subjectName: "Алгебра", issuedDate: monday)
        XCTAssertEqual(target, TargetLessonResolution(date: monday.addingDays(2), lessonNumber: 2))
    }
}
