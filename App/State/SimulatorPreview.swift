#if targetEnvironment(simulator)
import Foundation
import DiaryCore

extension AppViewModel {
    /// Offline fixture for UI tests. Never linked into a device binary.
    func loadPreview(_ screen: String, educationID: Int = 42) async {
        defer { isLoadingSession = false }
        guard screen != "login", screen != "esia" else { return }
        let demo = StudentProfile(educationId: 42, groupId: 1, groupName: "9 Б", institutionName: "Школа № 1",
                                  firstName: "Саша", surname: "Орлова")
        let second = StudentProfile(educationId: 43, groupId: 2, groupName: "6 А", institutionName: "Школа № 1",
                                    firstName: "Илья", surname: "Орлов")
        students = screen == "family" ? [demo, second] : [demo]
        let current = educationID == second.educationId ? second : demo
        selectedStudent = current
        preferences.selectedEducationId = current.educationId
        if screen == "no-profile" {
            students = []
            selectedStudent = nil
            isAuthenticated = true
            globalBannerError = "Школа не вернула список учеников."
            return
        }
        if screen == "profile-only" {
            globalBannerError = "Нет связи со школой. Показаны сохранённые данные."
            isAuthenticated = true
            return
        }
        if screen == "offline" {
            diaryError = "Не удалось обновить задания. Проверьте подключение."
            isAuthenticated = true
            return
        }
        if screen == "schedule-only" {
            rawTimetable = [TimetableItem(number: 1, datetimeFrom: today.ruShortString + " 09:00:00",
                datetimeTo: today.ruShortString + " 09:45:00", subjectId: 1, subjectName: "Алгебра")]
            await rebuildHomeworkAndSchedule()
            diaryError = "Не удалось обновить задания. Проверьте подключение."
            isAuthenticated = true
            return
        }
        lessonCoverage.record(diaryRangeStart...diaryRangeEnd)
        if screen == "no-lessons" {
            await rebuildHomeworkAndSchedule()
            isAuthenticated = true
            return
        }
        let live = screen == "live"
        let lastSchoolDay = today.addingDays(-max(0, today.isoWeekday - 5))
        let defaultDay = today.weekStart.addingDays(today.isoWeekday > 5 ? 7 : 0)
        let date = live ? today : (screen == "history" ? lastSchoolDay : defaultDay)
        let time = DiaryDates.moscowCalendar.dateComponents([.hour, .minute], from: Date())
        let minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        let currentStart = min(1394, max(1, minute - 15))
        let names = [educationID == 43 ? "Биология" : "Алгебра", "Русский язык", "Физика", "История", "Геометрия", "Литература"]
        let topics = [educationID == 43 ? "Строение клетки" : "Квадратные уравнения", "Сложные предложения", "Сила трения", "Эпоха Просвещения", "Подобие треугольников", "Поэзия XIX века"]
        let tasks = [["Решить № 415, 418 и 420", "Повторить теорему Виета"], ["Упр. 164. Расставить знаки препинания, подчеркнуть грамматические основы."], ["§ 16, вопросы 1–3"], [], ["Задачи 56 и 58"], ["Выучить стихотворение наизусть"]]
        studiedSubjects = names.enumerated().map { StudiedSubject(id: $0.offset + 1, name: $0.element) }
        for offset in -10...9 {
            let day = date.addingDays(offset)
            if day.isoWeekday > 5 && !(live && day == today) { continue }
            for (idx, name) in names.enumerated() {
                let start = (live && day == today ? currentStart : 540) + 55 * idx
                if start + 45 >= 1440 { break }
                // Keep a mix of subjects, whole-day completions and days without assignments in the UI suite.
                let assignments: [[String]]
                if screen == "week-cases" && day.isoWeekday == 2 {
                    assignments = Array(repeating: [], count: names.count)
                } else if day.isoWeekday == 1 {
                    assignments = [["Повторить формулу корней"], [], ["§ 17", "Решить задачу 12"],
                                   ["Подготовить сообщение"], ["№ 45", "№ 47"], []]
                } else if day.isoWeekday == 2 && !live {
                    assignments = [[], ["Выписать союзы", "Упр. 172"], [], ["§ 14", "Составить план"],
                                   [], ["Прочитать рассказ", "Ответить на вопросы"]]
                } else if day.isoWeekday == 3 && !live {
                    assignments = [[], [], ["Построить график"], ["§ 15", "Разобрать карту"],
                                   ["Доказать теорему", "№ 49"], ["Повторить стихотворение"]]
                } else {
                    assignments = tasks
                }
                var work = assignments[idx].map { HomeworkTaskDTO(taskName: $0) }
                var topic = topics[idx]
                if screen == "history", name == "Физика" {
                    let topics = ["Сила трения", "Закон Гука", "Сложение сил", "Движение тела",
                                  "Масса и плотность", "Инерция", "Скорость", "Механическое движение"]
                    topic = topics[abs(offset) % topics.count]
                    work = [HomeworkTaskDTO(taskName: "§ \(24 + offset), задача \(375 + offset)")]
                    if offset == -3 {
                        work.append(HomeworkTaskDTO(taskName: "Опыт дома https://example.org/school"))
                    }
                }
                let stamp = day.ruShortString + " "
                let mark = LessonEstimateDTO(estimateTypeName: "Работа на уроке", estimateValueCode: "5", estimateValueName: "5")
                let lesson = HomeworkLessonDTO(number: idx + 1, datetimeFrom: stamp + DiaryDates.timeLabel(start),
                    datetimeTo: stamp + DiaryDates.timeLabel(start + 45), subjectId: idx + 1, subjectName: name,
                    contentName: topic, estimates: idx == 0 || idx == 3 ? [mark] : [], tasks: work)
                rawLessons.append(lesson)
            }
        }
        let periodNames = ["I четверть", "II четверть", "III четверть", "IV четверть", "Год"]
        schoolPeriods = periodNames.enumerated().map { index, name in
            PeriodItemDTO(identity: IdentityDTO(id: index + 1), name: name, dateFrom: date.addingDays(-35).ruShortString, dateTo: date.addingDays(25).ruShortString)
        }
        selectedGradeMode = .period(schoolPeriods[1])
        let scores = [5, 4, 5, 4, 5, 4, 5, 5, 5, 3, 4, 5]
        for (idx, name) in names.enumerated() {
            for n in 0..<7 {
                let score = String(scores[(idx * 2 + n) % scores.count])
                marks.append(MarkItemDTO(id: 10 * idx + n, subjectId: idx + 1, subjectName: name,
                    date: date.addingDays(-n * 2).ruShortString, estimateValueCode: score, estimateValueName: score,
                    estimateTypeName: n == 2 ? "Контрольная работа" : "Работа на уроке"))
            }
        }
        subjectGrades = GradeCalculator.groupBySubject(marks)
        if current.educationId == 42 {
            let now = Date()
            let demoEvents: [GradeChangeEvent] = [
                GradeChangeEvent(
                    id: "demo_removed_physics",
                    timestamp: now.addingTimeInterval(-25 * 60),
                    periodKey: "p_2",
                    subjectName: "Физика",
                    kind: .removed,
                    markID: "9201",
                    markValue: "4",
                    workType: "Контрольная работа",
                    weightCoefficient: 1.5,
                    lessonDate: date.addingDays(-4).ruShortString,
                    averageBefore: 4.71,
                    averageAfter: 4.50,
                    roundedBefore: 5,
                    roundedAfter: 4
                ),
                GradeChangeEvent(
                    id: "demo_corrected_russian",
                    timestamp: now.addingTimeInterval(-3 * 3600),
                    periodKey: "p_2",
                    subjectName: "Русский язык",
                    kind: .corrected,
                    markID: "11",
                    markValue: "5",
                    previousMarkValue: "4",
                    workType: "Самостоятельная работа",
                    weightCoefficient: 1.2,
                    lessonDate: date.addingDays(-2).ruShortString,
                    averageBefore: 4.46,
                    averageAfter: 4.61,
                    roundedBefore: 4,
                    roundedAfter: 5
                ),
                GradeChangeEvent(
                    id: "demo_added_history",
                    timestamp: now.addingTimeInterval(-26 * 3600),
                    periodKey: "p_2",
                    subjectName: "История",
                    kind: .added,
                    markID: "30",
                    markValue: "5",
                    workType: "Проверочная работа",
                    weightCoefficient: 1.3,
                    lessonDate: date.addingDays(-1).ruShortString,
                    averageBefore: 4.52,
                    averageAfter: 4.64,
                    roundedBefore: 4,
                    roundedAfter: 5
                )
            ]
            setPreviewGradeChangeJournal(GradeChangeJournal(events: demoEvents))
        }
        foodAccounts = [FoodAccountDTO(id: "1", accountTypeId: "1", accountTypeName: "Обеды", customerName: "Саша", balanceText: "830,50"),
                        FoodAccountDTO(id: "2", accountTypeId: "2", accountTypeName: "Буфет", customerName: "Саша", balanceText: "225")]
        gatewayEvents = [
            GatewayItemDTO(datetime: today.ruShortString + " 14:25:00", direction: "out"),
            GatewayItemDTO(datetime: today.ruShortString + " 08:47:00", direction: "in"),
            GatewayItemDTO(datetime: today.addingDays(-1).ruShortString + " 14:30:00", direction: "out")
        ]
        hasCurrentBalance = true
        foodSales = [0, 1, 2, 4, 5, 6, 8, 10].map { n in
            FoodSaleDTO(id: String(n), accountName: "Обеды", accountType: "1",
                dateCreation: today.addingDays(-n).ruShortString + " 12:15:00", productName: "Комплексный обед", quantity: "1", sum: String(125 + n * 5))
        }
        selectedDiaryDate = date
        diaryViewMode = .day
        await rebuildHomeworkAndSchedule()
        if let task = plan(on: date)?.tasks.first {
            preferences.plannerCompletedMap[current.educationId] = [task.id]
            publishSystemSnapshot()
        }
        activeTab = DiaryTabID(rawValue: screen) ?? .diary
        if live { preferences.showLiveLessonAccessory = true }
        showSettingsSheet = screen == "settings" || screen == "history"
        isAuthenticated = true
        if screen == "grade-link", let link = URL(string: DiaryDeepLink.grade(periodKey: "p_2", markID: 22)) {
            selectedGradeMode = .period(schoolPeriods[0])
            handleDeepLink(link)
        }
        if screen == "final-grades" {
            activeTab = .grades
            selectedGradeMode = .finalGrades
            applyPreviewMarks(for: .finalGrades)
        }
    }

    func applyPreviewMarks(for mode: GradesSelectionMode) {
        let currentID = selectedStudent?.educationId ?? 42
        let names = [currentID == 43 ? "Биология" : "Алгебра", "Русский язык", "Физика", "История", "Геометрия", "Литература"]
        let defaultDay = today.weekStart.addingDays(today.isoWeekday > 5 ? 7 : 0)
        switch mode {
        case .finalGrades:
            let q1Grades = [4, 4, 4, 5, 4, 5]
            let q2Grades = [5, 4, 5, 5, 5, 5]
            var finalItems: [MarkItemDTO] = []
            for (idx, name) in names.enumerated() {
                finalItems.append(MarkItemDTO(
                    id: 9000 + idx * 10 + 1,
                    subjectId: idx + 1,
                    subjectName: name,
                    date: defaultDay.addingDays(-65).ruShortString,
                    estimateValueCode: String(q1Grades[idx]),
                    estimateValueName: String(q1Grades[idx]),
                    estimateTypeCode: "3002",
                    estimateTypeName: "1 четверть"
                ))
                finalItems.append(MarkItemDTO(
                    id: 9000 + idx * 10 + 2,
                    subjectId: idx + 1,
                    subjectName: name,
                    date: defaultDay.addingDays(-5).ruShortString,
                    estimateValueCode: String(q2Grades[idx]),
                    estimateValueName: String(q2Grades[idx]),
                    estimateTypeCode: "3003",
                    estimateTypeName: "2 четверть"
                ))
            }
            marks = finalItems
            subjectGrades = GradeCalculator.groupBySubject(finalItems, excludePeriodSummaries: false)
        case .period:
            let scores = [5, 4, 5, 4, 5, 4, 5, 5, 5, 3, 4, 5]
            var periodItems: [MarkItemDTO] = []
            for (idx, name) in names.enumerated() {
                for n in 0..<7 {
                    let score = String(scores[(idx * 2 + n) % scores.count])
                    periodItems.append(MarkItemDTO(
                        id: 10 * idx + n,
                        subjectId: idx + 1,
                        subjectName: name,
                        date: defaultDay.addingDays(-n * 2).ruShortString,
                        estimateValueCode: score,
                        estimateValueName: score,
                        estimateTypeName: n == 2 ? "Контрольная работа" : "Работа на уроке"
                    ))
                }
            }
            marks = periodItems
            subjectGrades = GradeCalculator.groupBySubject(periodItems, excludePeriodSummaries: true)
        }
    }
}
#endif
