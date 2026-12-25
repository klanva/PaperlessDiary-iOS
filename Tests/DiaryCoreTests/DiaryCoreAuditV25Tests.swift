import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import DiaryCore

private actor MockDiaryTransport: DiaryHTTPTransport {
    typealias Handler = @Sendable (URLRequest, Int) async throws -> (Data, HTTPURLResponse)

    private var requests: [URLRequest] = []
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let index = requests.count
        requests.append(request)
        return try await handler(request, index)
    }

    func recordedRequests() -> [URLRequest] {
        requests
    }
}

final class DiaryCoreAuditV25Tests: XCTestCase {

    // MARK: - 1. Weights, Period Summary Guard, Custom Thresholds & Latest Marks

    func testWeightedFinalControlWorkIsNotDroppedAsPeriodSummary() {
        let finalControl = MarkItemDTO(
            id: 101,
            subjectName: "Алгебра",
            date: "15.12.2026",
            estimateValueCode: "5",
            estimateTypeCode: "40",
            estimateTypeName: "Итоговая контрольная работа"
        )
        let quarterDictation = MarkItemDTO(
            id: 102,
            subjectName: "Русский язык",
            date: "16.12.2026",
            estimateValueCode: "4",
            estimateTypeName: "Четвертной контрольный диктант"
        )
        let quarterSummary = MarkItemDTO(
            id: 103,
            subjectName: "Алгебра",
            date: "25.12.2026",
            estimateValueCode: "5",
            estimateTypeCode: "3002",
            estimateTypeName: "1 четверть"
        )
        let plainFinalSummary = MarkItemDTO(
            id: 104,
            subjectName: "Алгебра",
            date: "25.12.2026",
            estimateValueCode: "5",
            estimateTypeName: "Итоговая"
        )

        XCTAssertFalse(finalControl.isPeriodSummaryGrade)
        XCTAssertFalse(quarterDictation.isPeriodSummaryGrade)
        XCTAssertTrue(quarterSummary.isPeriodSummaryGrade)
        XCTAssertTrue(plainFinalSummary.isPeriodSummaryGrade)

        XCTAssertEqual(GradeCalculator.weight(for: "Итоговая контрольная работа"), 1.5)
        XCTAssertEqual(GradeCalculator.weight(for: "Четвертной контрольный диктант"), 1.5)
        XCTAssertEqual(GradeCalculator.weight(for: "Домашнее сочинение по литературе"), 1.4)
        XCTAssertEqual(GradeCalculator.weight(for: "Лабораторная работа №3"), 1.3)
        XCTAssertEqual(GradeCalculator.weight(for: "Самостоятельная"), 1.2)
        XCTAssertEqual(GradeCalculator.weight(for: "Зачёт"), 1.5)
        XCTAssertEqual(GradeCalculator.weight(for: "Зачет"), 1.5)
        XCTAssertEqual(GradeCalculator.weight(for: "Проект", customWeights: ["проект": 1.25]), 1.25)
        XCTAssertEqual(GradeCalculator.formatCoefficient(1.25), "1,25")
        XCTAssertEqual(GradeCalculator.formatCoefficient(1.0, alwaysShowDecimal: true), "1,0")

        let grouped = GradeCalculator.groupBySubject([finalControl, quarterSummary, plainFinalSummary])
        XCTAssertEqual(grouped.count, 1)
        XCTAssertEqual(grouped[0].evaluatedMarks.count, 1)
        XCTAssertEqual(grouped[0].evaluatedMarks[0].weight, 1.5, accuracy: 0.001)
    }

    func testExactThresholdsAndLatestMarksSorting() {
        let t46 = GradeThresholds(cutoff: 0.60)
        let t45 = GradeThresholds(cutoff: 0.50)
        let t465 = GradeThresholds(exactCutoff: 0.65)

        XCTAssertEqual(t46.roundedGrade(for: 4.5999), 4)
        XCTAssertEqual(t46.roundedGrade(for: 4.60), 5)
        XCTAssertEqual(t45.roundedGrade(for: 4.4999), 4)
        XCTAssertEqual(t45.roundedGrade(for: 4.50), 5)
        XCTAssertEqual(t465.roundedGrade(for: 4.649), 4)
        XCTAssertEqual(t465.roundedGrade(for: 4.65), 5)

        let m1 = MarkItemDTO(id: 10, subjectName: "Алгебра", date: "10.12.2026", estimateValueCode: "4")
        let m2 = MarkItemDTO(id: 20, subjectName: "Физика", date: "14.12.2026", estimateValueCode: "5+")
        let m3 = MarkItemDTO(id: 25, subjectName: "Химия", date: "14.12.2026", estimateValueCode: "4-")
        let latest = GradeCalculator.latestMarks(from: [m1, m2, m3], limit: 2)
        XCTAssertEqual(latest.map(\.id), [25, 20])
        XCTAssertEqual(m2.numericValue, 5)
        XCTAssertEqual(m3.numericValue, 4)
    }

    // MARK: - 2. Grade Removal, Correction, Addition & Empty-Fetch Guard

    func testRemovedWeightedGradeProducesExactDeltaAndThresholdDropNotification() {
        let thresholds = GradeThresholds(cutoff: 0.60)
        let fixedNow = CalendarDay(year: 2026, month: 12, day: 15).toDate(hour: 12, minute: 0)
        let m1 = MarkItemDTO(id: 1, subjectName: "Алгебра", date: "02.12.2026", estimateValueCode: "4", estimateTypeName: "Работа на уроке")
        let m2 = MarkItemDTO(id: 2, subjectName: "Алгебра", date: "05.12.2026", estimateValueCode: "5", estimateTypeName: "Домашнее задание")
        let m3 = MarkItemDTO(id: 3, subjectName: "Алгебра", date: "12.12.2026", estimateValueCode: "5", estimateTypeName: "Контрольная работа")

        // Baseline: (4*1.0 + 5*1.0 + 5*1.5) / 3.5 = 16.5 / 3.5 = 4.714285... -> "5"
        let baseline = DiaryNotificationEngine.evaluateNewMarks(
            previousState: DiaryNotificationState(),
            periodKey: "p_2",
            marks: [m1, m2, m3],
            useWeights: true,
            thresholds: thresholds,
            now: fixedNow
        )
        XCTAssertTrue(baseline.events.isEmpty)
        XCTAssertTrue(baseline.notifications.isEmpty)

        // Remove control work m3 (5, ×1.5) -> remaining [4, 5] => avg 4.50 -> drops below 4.60 ("5" -> "4")!
        let removed = DiaryNotificationEngine.evaluateNewMarks(
            previousState: baseline.state,
            periodKey: "p_2",
            marks: [m1, m2],
            useWeights: true,
            thresholds: thresholds,
            now: fixedNow
        )
        XCTAssertEqual(removed.events.count, 1)
        XCTAssertEqual(removed.notifications.count, 1)

        let event = removed.events[0]
        XCTAssertEqual(event.kind, .removed)
        XCTAssertEqual(event.subjectName, "Алгебра")
        XCTAssertEqual(event.markID, "3")
        XCTAssertEqual(event.markValue, "5")
        XCTAssertEqual(event.workType, "Контрольная работа")
        XCTAssertEqual(event.weightCoefficient, 1.5, accuracy: 0.001)
        XCTAssertEqual(event.coefficientLabel, "×1,5")
        XCTAssertEqual(event.averageBefore ?? 0, 16.5 / 3.5, accuracy: 1e-6)
        XCTAssertEqual(event.averageAfter ?? 0, 4.50, accuracy: 1e-6)
        XCTAssertEqual(event.roundedBefore, 5)
        XCTAssertEqual(event.roundedAfter, 4)
        XCTAssertEqual(event.averageDeltaText, "4,71 → 4,50")
        XCTAssertEqual(event.thresholdImpactText, "Ниже порога «5» (идёт на «4»)")
        XCTAssertEqual(URL(string: event.deepLink).flatMap(DiaryDeepLink.parse), .gradeSubject("Алгебра"))

        let note = removed.notifications[0]
        XCTAssertEqual(note.title, "Алгебра · удалена 5 (×1,5)")
        XCTAssertEqual(note.subtitle, "Контрольная работа · ×1,5 · 12.12.2026")
        XCTAssertTrue(note.body.contains("4,71 → 4,50"))
        XCTAssertTrue(note.body.contains("Ниже порога «5»"))
        XCTAssertEqual(note.deepLink, event.deepLink)

        // Re-running with [m1, m2] must not emit duplicate removal.
        let repeatCheck = DiaryNotificationEngine.evaluateNewMarks(
            previousState: removed.state,
            periodKey: "p_2",
            marks: [m1, m2],
            useWeights: true,
            thresholds: thresholds,
            now: fixedNow
        )
        XCTAssertTrue(repeatCheck.events.isEmpty)
        XCTAssertTrue(repeatCheck.notifications.isEmpty)
    }

    func testEmptyFetchNeverTriggersFalseRemovalsUnlessExplicitlyTrusted() {
        let m1 = MarkItemDTO(id: 1, subjectName: "Физика", date: "10.12.2026", estimateValueCode: "5", estimateTypeName: "Контрольная работа")
        let m2 = MarkItemDTO(id: 2, subjectName: "Алгебра", date: "11.12.2026", estimateValueCode: "4", estimateTypeName: "Работа на уроке")
        let base = DiaryNotificationEngine.evaluateNewMarks(
            previousState: DiaryNotificationState(),
            periodKey: "p_3",
            marks: [m1, m2],
            useWeights: true,
            thresholds: GradeThresholds(cutoff: 0.60)
        )

        // Untrusted empty fetch (e.g. server hiccup) must NOT report removals and must keep baseline intact.
        let glitch = DiaryNotificationEngine.evaluateNewMarks(
            previousState: base.state,
            periodKey: "p_3",
            marks: [],
            useWeights: true,
            thresholds: GradeThresholds(cutoff: 0.60)
        )
        XCTAssertTrue(glitch.events.isEmpty)
        XCTAssertTrue(glitch.notifications.isEmpty)
        XCTAssertEqual(glitch.state, base.state)

        // Next valid fetch with same marks must not replay them as new.
        let recovered = DiaryNotificationEngine.evaluateNewMarks(
            previousState: glitch.state,
            periodKey: "p_3",
            marks: [m1, m2],
            useWeights: true,
            thresholds: GradeThresholds(cutoff: 0.60)
        )
        XCTAssertTrue(recovered.events.isEmpty)

        // Disabling removal detection suppresses removals on partial snapshots.
        let partialNoRemoval = DiaryNotificationEngine.evaluateNewMarks(
            previousState: base.state,
            periodKey: "p_3",
            marks: [m1],
            useWeights: true,
            thresholds: GradeThresholds(cutoff: 0.60),
            allowRemovalDetection: false
        )
        XCTAssertTrue(partialNoRemoval.events.isEmpty)

        // Explicit trusted empty snapshot reports all removed marks cleanly.
        let trustedEmpty = DiaryNotificationEngine.evaluateNewMarks(
            previousState: base.state,
            periodKey: "p_3",
            marks: [],
            useWeights: true,
            thresholds: GradeThresholds(cutoff: 0.60),
            isTrustedEmptySnapshot: true
        )
        XCTAssertEqual(trustedEmpty.events.count, 2)
        XCTAssertEqual(trustedEmpty.notifications.count, 2)
        XCTAssertTrue(trustedEmpty.events.allSatisfy { $0.kind == .removed && $0.averageAfter == nil })
    }

    func testSimultaneousAddCorrectRemoveProducesExactOneNotificationPerEvent() {
        let thresholds = GradeThresholds(cutoff: 0.50) // 4.50 threshold
        let m1 = MarkItemDTO(id: 1, subjectName: "Химия", date: "01.12.2026", estimateValueCode: "4", estimateTypeName: "Работа на уроке")
        let m2 = MarkItemDTO(id: 2, subjectName: "Химия", date: "03.12.2026", estimateValueCode: "3", estimateTypeName: "Самостоятельная работа")
        let m3 = MarkItemDTO(id: 3, subjectName: "История", date: "04.12.2026", estimateValueCode: "5", estimateTypeName: "Тест")

        let base = DiaryNotificationEngine.evaluateNewMarks(
            previousState: DiaryNotificationState(),
            periodKey: "p_1",
            marks: [m1, m2, m3],
            useWeights: true,
            thresholds: thresholds
        )

        // Remove m3 (История 5), correct m2 (Химия 3 -> 5), add m4 (Химия 5 ×1.5), add m5 (Физика 4 ×1.3)
        let m2Fixed = MarkItemDTO(id: 2, subjectName: "Химия", date: "03.12.2026", estimateValueCode: "5", estimateTypeName: "Самостоятельная работа")
        let m4 = MarkItemDTO(id: 4, subjectName: "Химия", date: "10.12.2026", estimateValueCode: "5", estimateTypeName: "Контрольная работа")
        let m5 = MarkItemDTO(id: 5, subjectName: "Физика", date: "11.12.2026", estimateValueCode: "4", estimateTypeName: "Лабораторная работа")

        let res = DiaryNotificationEngine.evaluateNewMarks(
            previousState: base.state,
            periodKey: "p_1",
            marks: [m1, m2Fixed, m4, m5],
            useWeights: true,
            thresholds: thresholds
        )

        // 4 events => 4 separate notifications (never batched into digest)
        XCTAssertEqual(res.events.count, 4)
        XCTAssertEqual(res.notifications.count, 4)
        XCTAssertEqual(res.events.map(\.kind), [.removed, .corrected, .added, .added])
        XCTAssertEqual(res.notifications[0].title, "История · удалена 5")
        XCTAssertEqual(res.notifications[1].title, "Химия · 3 → 5 (×1,2)")
        XCTAssertTrue(res.notifications[1].body.contains("Вышел на «5»!"))
        XCTAssertEqual(res.notifications[2].title, "Химия · 5 (×1,5)")
        XCTAssertEqual(res.notifications[3].title, "Физика · 4 (×1,3)")
    }

    // MARK: - 3. GradeChangeJournal Persistence, Deduplication, Ordering & Capping

    func testGradeChangeJournalDeduplicatesSortsNewestFirstCapsAndPersists() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("JournalTest-\(UUID().uuidString)")
        let store = LocalCacheStore(baseDirectory: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var events: [GradeChangeEvent] = []
        for i in 1...6 {
            events.append(GradeChangeEvent(
                id: "ev-\(i)",
                timestamp: t0.addingTimeInterval(Double(i) * 60),
                periodKey: i <= 3 ? "p_1" : "p_2",
                subjectName: i % 2 == 0 ? "Алгебра" : "Физика",
                kind: i == 5 ? .removed : .added,
                markID: "\(i)",
                markValue: "5",
                workType: "Контрольная работа",
                weightCoefficient: 1.5,
                lessonDate: "10.12.2026",
                averageBefore: 4.5,
                averageAfter: 4.7,
                roundedBefore: 4,
                roundedAfter: 5
            ))
        }

        // Duplicate id with newer timestamp should replace older entry, and cap=5 drops ev-1.
        let duplicate = GradeChangeEvent(
            id: "ev-2",
            timestamp: t0.addingTimeInterval(999),
            periodKey: "p_1",
            subjectName: "Алгебра",
            kind: .corrected,
            markID: "2",
            markValue: "5",
            previousMarkValue: "4",
            workType: "Работа на уроке",
            weightCoefficient: 1.0,
            averageBefore: 4.2,
            averageAfter: 4.6,
            roundedBefore: 4,
            roundedAfter: 5
        )

        var journal = GradeChangeJournal(events: events, maxEvents: 5)
        XCTAssertEqual(journal.count, 5)
        XCTAssertEqual(journal.events.map(\.id), ["ev-6", "ev-5", "ev-4", "ev-3", "ev-2"])

        journal.append([duplicate], maxEvents: 5)
        XCTAssertEqual(journal.count, 5)
        XCTAssertEqual(journal.events.first?.id, "ev-2")
        XCTAssertEqual(journal.events.first?.kind, .corrected)
        XCTAssertEqual(journal.events(forPeriod: "p_2").count, 3)
        XCTAssertEqual(journal.events(forSubject: "  АЛГЕБРА ").count, 3)

        await store.saveGradeJournal(journal, educationId: 777)
        let loaded = await store.loadGradeJournal(educationId: 777)
        XCTAssertEqual(loaded, journal)
        let emptyOther = await store.loadGradeJournal(educationId: 888)
        XCTAssertTrue(emptyOther.isEmpty)
    }

    // MARK: - 4. Homework Transfer Edge Cases & Change Detection

    func testHomeworkTransferDedupesWhitespaceAndDetectsAddedUpdatedRemovedTasks() {
        let mon = CalendarDay(year: 2026, month: 12, day: 7)
        let tue = mon.addingDays(1)
        let wed = mon.addingDays(2)

        // Double lesson on Monday with near-duplicate whitespace / glued URL + placeholder topic "Нет данных"
        let l1 = HomeworkLessonDTO(
            number: 1,
            datetimeFrom: "\(mon.ruShortString) 09:00:00",
            subjectId: 10,
            subjectName: "Алгебра",
            contentName: "Нет данных",
            tasks: [HomeworkTaskDTO(taskName: "Решить №12  по ссылкеhttps://example.org/a")]
        )
        let l2 = HomeworkLessonDTO(
            number: 2,
            datetimeFrom: "\(mon.ruShortString) 09:55:00",
            subjectId: 10,
            subjectName: "Алгебра",
            contentName: "Квадратные уравнения",
            tasks: [HomeworkTaskDTO(taskName: "Решить №12 по ссылке https://example.org/a")]
        )
        let nextAlg = HomeworkLessonDTO(
            number: 1,
            datetimeFrom: "\(wed.ruShortString) 09:00:00",
            subjectId: 10,
            subjectName: "Алгебра"
        )
        let hist = HomeworkLessonDTO(
            number: 2,
            datetimeFrom: "\(mon.ruShortString) 10:50:00",
            subjectId: 20,
            subjectName: "История",
            tasks: [HomeworkTaskDTO(taskName: "§ 5")]
        )
        let nextHist = HomeworkLessonDTO(
            number: 1,
            datetimeFrom: "\(tue.ruShortString) 09:00:00",
            subjectId: 20,
            subjectName: "История"
        )

        let beforeSections = HomeworkTransferEngine.buildDiaryDays(
            lessons: [l2, l1, nextAlg, hist, nextHist],
            timetable: [],
            startDate: mon,
            endDate: wed,
            transferToNextLesson: true
        )

        // Verify double-lesson near-duplicate collapsed to 1 task on Wednesday and "Нет данных" topic ignored
        let monAlg1 = beforeSections.first(where: { $0.date == mon })?.items.first(where: { $0.order == 1 })
        XCTAssertNil(monAlg1?.lessonTopic)
        let wedAlg = beforeSections.first(where: { $0.date == wed })?.items.first(where: { $0.subject == "Алгебра" })
        XCTAssertEqual(wedAlg?.tasks.count, 1)

        // Update Algebra task, remove History task, add Physics task for Tuesday
        let l1Updated = HomeworkLessonDTO(
            number: 1,
            datetimeFrom: "\(mon.ruShortString) 09:00:00",
            subjectId: 10,
            subjectName: "Алгебра",
            tasks: [HomeworkTaskDTO(taskName: "Решить №12 и №15")]
        )
        let physMon = HomeworkLessonDTO(
            number: 3,
            datetimeFrom: "\(mon.ruShortString) 11:45:00",
            subjectId: 30,
            subjectName: "Физика",
            tasks: [HomeworkTaskDTO(taskName: "Лабораторная №2")]
        )
        let physTue = HomeworkLessonDTO(
            number: 2,
            datetimeFrom: "\(tue.ruShortString) 09:55:00",
            subjectId: 30,
            subjectName: "Физика"
        )

        let afterSections = HomeworkTransferEngine.buildDiaryDays(
            lessons: [l1Updated, nextAlg, nextHist, physMon, physTue],
            timetable: [],
            startDate: mon,
            endDate: wed,
            transferToNextLesson: true
        )

        let changes = HomeworkTransferEngine.detectChanges(previous: beforeSections, current: afterSections)
        XCTAssertEqual(changes.count, 3)

        let removedHist = changes.first(where: { $0.subject == "История" })
        XCTAssertEqual(removedHist?.kind, .removed)
        XCTAssertEqual(removedHist?.dueDate, tue)

        let addedPhys = changes.first(where: { $0.subject == "Физика" })
        XCTAssertEqual(addedPhys?.kind, .added)
        XCTAssertEqual(addedPhys?.dueDate, tue)
        XCTAssertEqual(addedPhys?.taskText, "Лабораторная №2")

        let updatedAlg = changes.first(where: { $0.subject == "Алгебра" })
        XCTAssertEqual(updatedAlg?.kind, .updated)
        XCTAssertEqual(updatedAlg?.dueDate, wed)
        XCTAssertEqual(updatedAlg?.taskText, "Решить №12 и №15")
    }

    // MARK: - 5. HTTP 500 {"data":null} Expired-JWT Silent SSO Refresh & Strict Cookie Isolation

    private func makeJWT(expOffsetSeconds: TimeInterval) -> String {
        let headerJSON = """
        {"alg":"HS256","typ":"JWT"}
        """
        let header = Data(headerJSON.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let exp = Int(Date().timeIntervalSince1970 + expOffsetSeconds)
        let payloadJSON = "{\"sub\":\"123\",\"exp\":\(exp)}"
        let payload = Data(payloadJSON.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(header).\(payload).sig"
    }

    func testHTTP500DataNullTriggersSilentSSORefreshWithIsolatedHostCookies() async throws {
        let oldJWT = makeJWT(expOffsetSeconds: 3600) // Still appears valid locally, but portal rejects with 500 {"data":null}
        let freshJWT = makeJWT(expOffsetSeconds: 7200)

        let storage = InMemoryTokenStorage(initial: SessionCredentials(
            jwtToken: oldJWT,
            ssoKey: "esa_sso_secret",
            extraCookies: ["dnevnik_old": "stale_val", "X-JWT-Token": oldJWT],
            esaCookies: ["sso-key": "esa_sso_secret", "esa_session": "esa_only_cookie"]
        ))

        let transport = MockDiaryTransport { request, _ in
            guard let url = request.url else {
                throw DiaryAPIError.invalidURL("missing")
            }
            let host = url.host?.lowercased() ?? ""
            let path = url.path

            // 1) Initial marks request with old JWT -> HTTP 500 {"data":null,...}
            if host == "dnevnik2.petersburgedu.ru", path.contains("estimate/table") {
                if request.value(forHTTPHeaderField: "X-JWT-Token") == oldJWT {
                    let body = Data("""
                    {"data":null,"messages":[{"message":"Session expired"}]}
                    """.utf8)
                    let http = HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!
                    return (body, http)
                }
                // 5) Retried marks request with fresh JWT -> 200 OK
                let body = Data("""
                {"data":{"items":[{"id":99,"subject_name":"Алгебра","date":"14.12.2026","estimate_value_code":"5","estimate_type_name":"Контрольная работа"}],"current":1,"total_pages":1,"total_items":1}}
                """.utf8)
                let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (body, http)
            }

            // 2) sso-key-url -> must receive EMPTY cookies and NO X-JWT-Token
            if host == "dnevnik2.petersburgedu.ru", path.contains("esa/sso-key-url") {
                let body = Data("""
                {"data":{"url":"https://esa.petersburgedu.ru/oauth/authorize?state=abc"}}
                """.utf8)
                let http = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Set-Cookie": "dnevnik_fresh=fresh_sid; Path=/"]
                )!
                return (body, http)
            }

            // 3) esa.petersburgedu.ru -> must receive ONLY ESA cookies (no X-JWT-Token, no dnevnik_fresh)
            if host == "esa.petersburgedu.ru" {
                let http = HTTPURLResponse(
                    url: url,
                    statusCode: 302,
                    httpVersion: nil,
                    headerFields: [
                        "Location": "https://dnevnik2.petersburgedu.ru/auth/esa/callback?code=ok",
                        "Set-Cookie": "esa_session=esa_rotated; Path=/"
                    ]
                )!
                return (Data(), http)
            }

            // 4) dnevnik2 callback -> must receive ONLY fresh dnevnik2 cookies and return fresh X-JWT-Token
            if host == "dnevnik2.petersburgedu.ru", path.contains("auth/esa/callback") {
                let http = HTTPURLResponse(
                    url: url,
                    statusCode: 302,
                    httpVersion: nil,
                    headerFields: [
                        "Location": "https://dnevnik2.petersburgedu.ru/",
                        "Set-Cookie": "X-JWT-Token=\(freshJWT); Path=/"
                    ]
                )!
                return (Data(), http)
            }

            throw DiaryAPIError.invalidURL(url.absoluteString)
        }

        let tokenManager = SessionTokenManager(storage: storage, transport: transport)
        let api = DiaryAPIClient(tokenManager: tokenManager, transport: transport)

        let marks = try await api.fetchPeriodMarks(educationId: 100, fromDateRu: "01.11.2026", toDateRu: "31.12.2026")
        XCTAssertEqual(marks.count, 1)
        XCTAssertEqual(marks[0].id, 99)

        let recorded = await transport.recordedRequests()
        // Exactly 5 requests: 1 failed marks (500) + 3 SSO hops + 1 retried marks (no double SSO refresh!)
        XCTAssertEqual(recorded.count, 5)
        XCTAssertTrue(recorded.allSatisfy { $0.cachePolicy == .reloadIgnoringLocalCacheData })

        // Verify step 2 (sso-key-url): empty cookies & no X-JWT-Token
        let ssoReq = recorded[1]
        XCTAssertNil(ssoReq.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(ssoReq.value(forHTTPHeaderField: "X-JWT-Token"))

        // Verify step 3 (esa.petersburgedu.ru): ESA cookies only
        let esaReq = recorded[2]
        let esaCookie = try XCTUnwrap(esaReq.value(forHTTPHeaderField: "Cookie"))
        XCTAssertTrue(esaCookie.contains("sso-key=esa_sso_secret"))
        XCTAssertTrue(esaCookie.contains("esa_session=esa_only_cookie"))
        XCTAssertFalse(esaCookie.contains("X-JWT-Token"))
        XCTAssertFalse(esaCookie.contains("dnevnik_fresh"))
        XCTAssertFalse(esaCookie.contains("dnevnik_old"))

        // Verify step 4 (dnevnik2 callback): fresh dnevnik2 cookies only
        let callbackReq = recorded[3]
        let callbackCookie = try XCTUnwrap(callbackReq.value(forHTTPHeaderField: "Cookie"))
        XCTAssertTrue(callbackCookie.contains("dnevnik_fresh=fresh_sid"))
        XCTAssertFalse(callbackCookie.contains("esa_session"))
        XCTAssertFalse(callbackCookie.contains("X-JWT-Token"))
        XCTAssertFalse(callbackCookie.contains("dnevnik_old"))

        // Verify step 5 (retried marks): fresh JWT used
        let retryReq = recorded[4]
        XCTAssertEqual(retryReq.value(forHTTPHeaderField: "X-JWT-Token"), freshJWT)
        let savedCreds = await tokenManager.currentCredentials()
        XCTAssertEqual(savedCreds?.jwtToken, freshJWT)
        XCTAssertEqual(savedCreds?.esaCookies?["esa_session"], "esa_rotated")
    }

    func testParallelDashboardFetchLoadsCoreAndIsolatesAuxiliaryErrors() async throws {
        let jwt = makeJWT(expOffsetSeconds: 3600)
        let storage = InMemoryTokenStorage(initial: SessionCredentials(jwtToken: jwt))
        let transport = MockDiaryTransport { request, _ in
            guard let url = request.url else {
                throw DiaryAPIError.invalidURL("missing")
            }
            let path = url.path
            func ok(_ json: String) -> (Data, HTTPURLResponse) {
                (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if path.contains("get-list-period") {
                return ok("""
                {"data":{"items":[{"identity":{"id":2},"name":"2 четверть","date_from":"01.11.2026","date_to":"31.12.2026"}],"current":1,"total_pages":1,"total_items":1}}
                """)
            }
            if path.contains("schedule/list-by-education") {
                return ok("""
                {"data":{"items":[{"number":1,"datetime_from":"14.12.2026 09:00:00","datetime_to":"14.12.2026 09:45:00","subject_id":10,"subject_name":"Алгебра"}],"current":1,"total_pages":1,"total_items":1}}
                """)
            }
            if path.contains("lesson/list-by-education") {
                return ok("""
                {"data":{"items":[{"number":1,"datetime_from":"14.12.2026 09:00:00","subject_id":10,"subject_name":"Алгебра"}],"current":1,"total_pages":1,"total_items":1}}
                """)
            }
            if path.contains("estimate/table") {
                return ok("""
                {"data":{"items":[{"id":7,"subject_name":"Алгебра","date":"14.12.2026","estimate_value_code":"5"}],"current":1,"total_pages":1,"total_items":1}}
                """)
            }
            if path.contains("acs/list") {
                return ok("""
                {"data":{"items":[{"datetime":"14.12.2026 08:30:00","direction":"in"}],"current":1,"total_pages":1,"total_items":1}}
                """)
            }
            if path.contains("accounts/") {
                // Simulate Netrika FPS outage: core dashboard load must still succeed!
                return (Data("service down".utf8), HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)!)
            }
            return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }

        let tokenManager = SessionTokenManager(storage: storage, transport: transport)
        let api = DiaryAPIClient(tokenManager: tokenManager, transport: transport)
        let day = CalendarDay(year: 2026, month: 12, day: 14)

        let batch = try await api.fetchDashboardData(
            educationId: 100,
            groupId: 50,
            regId: "reg-1",
            weekFrom: day,
            weekTo: day.addingDays(6),
            lessonsFrom: day.addingDays(-7),
            lessonsTo: day.addingDays(7),
            today: day
        )

        XCTAssertEqual(batch.periods.count, 1)
        XCTAssertEqual(batch.timetable.count, 1)
        XCTAssertEqual(batch.lessons.count, 1)
        XCTAssertEqual(batch.marks?.count, 1)
        XCTAssertEqual(batch.marksPeriod?.id, 2)
        XCTAssertEqual(batch.gatewayEvents?.count, 1)
        XCTAssertNil(batch.foodAccounts)
    }
}
