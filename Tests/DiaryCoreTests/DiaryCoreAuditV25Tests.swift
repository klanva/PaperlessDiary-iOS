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

    // MARK: - 6. Android-Scout v2.5 Additions (Items #1, #3, #5, #6, #7, #8)

    func testExpandedPeriodSummaryCodesAndWordBoundedTestGuard() {
        let code23 = MarkItemDTO(id: 1, subjectName: "Алгебра", date: "25.12.2026", estimateValueCode: "5", estimateTypeCode: "23", estimateTypeName: "1 четверть")
        let code35 = MarkItemDTO(id: 2, subjectName: "Алгебра", date: "31.05.2026", estimateValueCode: "5", estimateTypeCode: "35", estimateTypeName: nil)
        let shortQuarter = MarkItemDTO(id: 3, subjectName: "Алгебра", date: "25.12.2026", estimateValueCode: "4", estimateTypeName: "2 четв.")
        let shortHalf = MarkItemDTO(id: 4, subjectName: "Алгебра", date: "25.12.2026", estimateValueCode: "4", estimateTypeName: "1 полуг.")
        let exactYear = MarkItemDTO(id: 5, subjectName: "Алгебра", date: "31.05.2026", estimateValueCode: "5", estimateTypeName: "Год")
        let exactSummary = MarkItemDTO(id: 6, subjectName: "Алгебра", date: "31.05.2026", estimateValueCode: "5", estimateTypeName: "Итог")
        let forYear = MarkItemDTO(id: 7, subjectName: "Алгебра", date: "31.05.2026", estimateValueCode: "5", estimateTypeName: "За год")
        // Must NOT be falsely matched by "тест" inside "ат-тест-ация"!
        let attestation = MarkItemDTO(id: 8, subjectName: "Алгебра", date: "31.05.2026", estimateValueCode: "5", estimateTypeName: "Промежуточная аттестация")

        for summary in [code23, code35, shortQuarter, shortHalf, exactYear, exactSummary, forYear, attestation] {
            XCTAssertTrue(summary.isPeriodSummaryGrade, "Expected period summary for \(summary.estimateTypeName ?? summary.estimateTypeCode ?? "")")
        }

        // Regular weighted works must remain non-summary even if they mention "итоговый" / "четвертной" or code 32 with "Работа на уроке".
        let finalTest = MarkItemDTO(id: 9, subjectName: "Алгебра", date: "20.12.2026", estimateValueCode: "5", estimateTypeName: "Итоговый тест")
        let finalCredit = MarkItemDTO(id: 10, subjectName: "Алгебра", date: "20.12.2026", estimateValueCode: "5", estimateTypeName: "Итоговый зачёт")
        let dailyLesson32 = MarkItemDTO(id: 11, subjectName: "Физика", date: "10.12.2026", estimateValueCode: "4", estimateTypeCode: "32", estimateTypeName: "Работа на уроке")
        XCTAssertFalse(finalTest.isPeriodSummaryGrade)
        XCTAssertFalse(finalCredit.isPeriodSummaryGrade)
        XCTAssertFalse(dailyLesson32.isPeriodSummaryGrade)
    }

    func testFoodSaleDayGroupsQuantityFormattingAndRelativeTime() throws {
        let today = CalendarDay(year: 2026, month: 12, day: 15)
        let yesterday = today.addingDays(-1)
        let earlier = today.addingDays(-3)

        let sales = [
            FoodSaleDTO(id: "s1", accountName: "Обеды", accountType: "1", dateCreation: "\(today.ruShortString) 12:10:00", productName: "Булочка", quantity: "2", sum: "90,50"),
            FoodSaleDTO(id: "s2", accountName: "Обеды", accountType: "1", dateCreation: "\(today.ruShortString) 13:20:00", productName: "Суп", quantity: "1", sum: "134,50"),
            FoodSaleDTO(id: "s3", accountName: "Буфет", accountType: "2", dateCreation: "\(yesterday.ruShortString) 11:05:00", productName: "Сок", quantity: "3", sum: "120"),
            FoodSaleDTO(id: "s4", accountName: "Буфет", accountType: "2", dateCreation: "\(yesterday.ruShortString) 11:15:00", productName: "Отменено", quantity: "1", sum: "50", removed: "1"),
            FoodSaleDTO(id: "s5", accountName: "Обеды", accountType: "1", dateCreation: "\(earlier.ruShortString) 10:00:00", productName: "Каша", quantity: "1", sum: "80")
        ]

        let groups = FoodSpending.groupSalesByDay(sales)
        XCTAssertEqual(groups.map(\.day), [today, yesterday, earlier])
        XCTAssertEqual(groups[0].title(relativeTo: today), "Сегодня")
        XCTAssertEqual(groups[0].totalAmount, Decimal(225))
        XCTAssertEqual(groups[0].formattedSignedTotal, "−225 ₽")
        XCTAssertEqual(groups[0].sales.map(\.id), ["s2", "s1"])

        let bun = try XCTUnwrap(groups[0].sales.first(where: { $0.id == "s1" }))
        XCTAssertEqual(bun.numericQuantity, 2)
        XCTAssertEqual(bun.quantityBadgeText, "× 2")
        XCTAssertEqual(bun.formattedProductTitle, "Булочка × 2")
        XCTAssertEqual(bun.clockTimeText, "12:10")

        XCTAssertEqual(groups[1].title(relativeTo: today), "Вчера")
        XCTAssertEqual(groups[1].sales.count, 1)
        XCTAssertEqual(groups[1].totalAmount, Decimal(120))
        XCTAssertEqual(FoodSpending.relativeEventTime(for: "\(yesterday.ruShortString) 08:40:00", today: today), "вчера в 08:40")
        XCTAssertEqual(FoodSpending.relativeEventTime(for: "\(today.ruShortString) 08:42:00", today: today), "сегодня в 08:42")
    }

    func testInferCutoffFromHistoricalPairsAndPeriodMarks() throws {
        // Insufficient / uninformative samples -> nil
        XCTAssertNil(GradeCalculator.inferCutoff(from: [
            PeriodGradeSample(periodAverage: 4.90, finalGrade: 5, markCount: 5),
            PeriodGradeSample(periodAverage: 4.55, finalGrade: 5, markCount: 2) // < 3 marks ignored
        ]))

        // School using 4.50 cutoff: 4.52 -> 5, 3.54 -> 4
        let res450 = try XCTUnwrap(GradeCalculator.inferCutoff(from: [
            PeriodGradeSample(periodAverage: 4.52, finalGrade: 5, markCount: 5),
            PeriodGradeSample(periodAverage: 3.54, finalGrade: 4, markCount: 6),
            PeriodGradeSample(periodAverage: 4.48, finalGrade: 4, markCount: 4)
        ]))
        XCTAssertEqual(res450.cutoff, 0.50, accuracy: 0.001)
        XCTAssertEqual(res450.matchedPairs, 3)

        // School using 4.65 cutoff: 4.62 -> 4, 4.67 -> 5
        let res465 = try XCTUnwrap(GradeCalculator.inferCutoff(from: [
            PeriodGradeSample(periodAverage: 4.62, finalGrade: 4, markCount: 5),
            PeriodGradeSample(periodAverage: 4.67, finalGrade: 5, markCount: 5)
        ]))
        XCTAssertEqual(res465.cutoff, 0.65, accuracy: 0.001)

        // End-to-end inference from period marks + final marks
        let q1Marks = [
            MarkItemDTO(id: 1, subjectName: "Физика", date: "10.09.2026", estimateValueCode: "5"),
            MarkItemDTO(id: 2, subjectName: "Физика", date: "15.09.2026", estimateValueCode: "5"),
            MarkItemDTO(id: 3, subjectName: "Физика", date: "20.09.2026", estimateValueCode: "4"),
            MarkItemDTO(id: 4, subjectName: "Физика", date: "25.09.2026", estimateValueCode: "4")
        ] // avg = 4.50 -> final 4 rules out 4.50, votes for >= 4.55 (tie-breaks to 4.60)
        let finals = [
            MarkItemDTO(id: 50, subjectName: "Физика", date: "28.10.2026", estimateValueCode: "4", estimateTypeCode: "23", estimateTypeName: "1 четверть")
        ]
        let inferred = try XCTUnwrap(GradeCalculator.inferCutoff(
            periodMarksByPeriod: [("1 четверть", q1Marks)],
            finalMarks: finals
        ))
        XCTAssertEqual(inferred.cutoff, 0.60, accuracy: 0.001)
    }

    func testWorkWeightTiersConfigurationSafeThreesAndAlternativeFours() throws {
        var config = WorkWeightConfiguration.standard
        XCTAssertFalse(config.isCustom)
        XCTAssertEqual(config.weight(for: .exam), 1.5, accuracy: 0.001)
        XCTAssertEqual(WorkWeightTier.tier(for: "Контрольная работа"), .exam)
        XCTAssertEqual(WorkWeightTier.tier(for: "Самостоятельная работа"), .independent)

        config.setWeight(2.0, for: .exam)
        XCTAssertTrue(config.isCustom)
        XCTAssertEqual(config.weight(for: "Контрольная работа"), 2.0, accuracy: 0.001)
        let encoded = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(WorkWeightConfiguration.self, from: encoded)
        XCTAssertEqual(decoded, config)

        let marksForCustom = [
            MarkItemDTO(id: 1, subjectName: "Физика", date: "10.12.2026", estimateValueCode: "5", estimateTypeName: "Контрольная работа"),
            MarkItemDTO(id: 2, subjectName: "Физика", date: "12.12.2026", estimateValueCode: "4", estimateTypeName: "Работа на уроке")
        ]
        let grouped = GradeCalculator.groupBySubject(marksForCustom, customWeights: config.customWeightsDictionary)
        // (5 * 2.0 + 4 * 1.0) / 3.0 = 14 / 3 = 4.6667
        XCTAssertEqual(grouped.first?.weightedAverage ?? 0, 14.0 / 3.0, accuracy: 1e-6)

        // Safe threes when at "5": 5 fives (25/5 = 5.0) with cutoff 4.60 -> +1 three = 28/6 = 4.667 (>= 4.60), +2 threes = 31/7 = 4.43 (< 4.60)
        let fiveFives = (1...5).map { EvaluatedMark(id: "f\($0)", numericValue: 5, weight: 1.0, workTypeName: "Работа на уроке") }
        let thresholds = GradeThresholds(cutoff: 0.60)
        let safe = GradeCalculator.safeThreesCount(currentMarks: fiveFives, thresholds: thresholds, useWeights: true)
        XCTAssertEqual(safe, 1)
        XCTAssertEqual(GradeCalculator.safeThreesLabel(count: safe), "Выдержит одну «3»")
        XCTAssertEqual(GradeCalculator.safeThreesLabel(count: 2), "Выдержит 2 тройки")
        XCTAssertEqual(GradeCalculator.safeThreesLabel(count: 5), "Выдержит 5 троек")

        // Target plan with alternative "или четвёрок" when current average < 4 and target is 3.60 (4)
        let lowMarks = [
            EvaluatedMark(id: "a", numericValue: 3, weight: 1.0, workTypeName: "Работа на уроке"),
            EvaluatedMark(id: "b", numericValue: 3, weight: 1.0, workTypeName: "Работа на уроке")
        ] // avg 3.0 -> to reach 3.60: 1 five -> 11/3 = 3.67; or 3 fours -> 18/5 = 3.60
        let plan = GradeCalculator.targetPlan(currentMarks: lowMarks, targetAverage: thresholds.minForFour, thresholds: thresholds, useWeights: true)
        XCTAssertEqual(plan.targetGrade, 4)
        XCTAssertEqual(plan.fivesNeeded, 1)
        XCTAssertEqual(plan.foursNeeded, 3)
        XCTAssertEqual(plan.alternativeFoursLabel, "или 3 четвёрки")
    }

    func testAdaptiveFoodTransferQuickAmountsAboveAndBelow500() {
        XCTAssertEqual(FoodTransfer.quickAmounts(available: 350), [50, 100, 200, 350])
        XCTAssertEqual(FoodTransfer.quickAmounts(available: 500), [100, 200, 500])
        XCTAssertEqual(FoodTransfer.quickAmounts(available: 850), [100, 200, 500, 850])
    }

    func testCancelledLessonsAreDecodedAndSkippedInScheduleHomeworkAndHistory() throws {
        let json = """
        [
          {"number":1,"datetime_from":"07.12.2026 09:00:00","datetime_to":"07.12.2026 09:45:00","subject_id":10,"subject_name":"Алгебра","tasks":[{"task_name":"№ 10"}]},
          {"number":1,"datetime_from":"08.12.2026 09:00:00","datetime_to":"08.12.2026 09:45:00","subject_id":10,"subject_name":"Алгебра","is_cancelled":true,"content_name":"Отменённый"},
          {"number":2,"datetime_from":"09.12.2026 09:55:00","datetime_to":"09.12.2026 10:40:00","subject_id":10,"subject_name":"Алгебра","is_canceled":0}
        ]
        """
        let lessons = try JSONDecoder().decode([HomeworkLessonDTO].self, from: Data(json.utf8))
        XCTAssertFalse(lessons[0].isCancelled)
        XCTAssertTrue(lessons[1].isCancelled)
        XCTAssertFalse(lessons[2].isCancelled)

        let timetableJSON = """
        [
          {"number":1,"datetime_from":"08.12.2026 09:00:00","datetime_to":"08.12.2026 09:45:00","subject_id":10,"subject_name":"Алгебра","cancelled":"1"},
          {"number":2,"datetime_from":"08.12.2026 09:55:00","datetime_to":"08.12.2026 10:40:00","subject_id":20,"subject_name":"История"}
        ]
        """
        let timetable = try JSONDecoder().decode([TimetableItem].self, from: Data(timetableJSON.utf8))
        XCTAssertTrue(timetable[0].isCancelled)
        XCTAssertFalse(timetable[1].isCancelled)

        let mon = CalendarDay(year: 2026, month: 12, day: 7)
        let tue = mon.addingDays(1)
        let wed = mon.addingDays(2)

        // Monday Algebra HW must skip cancelled Tuesday Algebra and transfer to Wednesday Algebra!
        let calendar = DiaryCalendar(lessons: lessons, timetable: timetable, periods: [], range: mon...wed, educationId: 1, transfer: true)
        XCTAssertEqual(calendar.schedule.slots(on: tue).map(\.subjectName), ["История"])
        XCTAssertNil(calendar.plan[tue])
        XCTAssertEqual(calendar.plan[wed]?.tasks.first?.text, "№ 10")

        // LessonHistory must also omit cancelled lessons.
        let history = LessonHistoryEntry.entries(from: lessons, for: StudiedSubject(id: 10, name: "Алгебра"), through: wed)
        XCTAssertFalse(history.contains(where: { $0.topic == "Отменённый" }))
    }

    func testHigAuditorCoreFixesRomanPeriodsDerivativeWeightsClockTimeAndRublesGrouping() throws {
        // 1) Roman period name ("II четверть") matches Arabic / abbreviated final mark ("2 четв." / "Итоговая за 2 четв.")
        let q2Marks = [
            MarkItemDTO(id: 1, subjectName: "Алгебра", date: "10.11.2026", estimateValueCode: "5"),
            MarkItemDTO(id: 2, subjectName: "Алгебра", date: "15.11.2026", estimateValueCode: "5"),
            MarkItemDTO(id: 3, subjectName: "Алгебра", date: "20.11.2026", estimateValueCode: "4"),
            MarkItemDTO(id: 4, subjectName: "Алгебра", date: "25.11.2026", estimateValueCode: "4")
        ] // avg 4.50 -> final 5 votes for 4.50 cutoff!
        let arabicFinal = [
            MarkItemDTO(id: 90, subjectName: "Алгебра", date: "25.12.2026", estimateValueCode: "5", estimateTypeCode: "24", estimateTypeName: "Итог за 2 четв.")
        ]
        let inferredRoman = try XCTUnwrap(GradeCalculator.inferCutoff(
            periodMarksByPeriod: [("II четверть", q2Marks)],
            finalMarks: arabicFinal,
            useWeights: true,
            weightConfig: .standard
        ))
        XCTAssertEqual(inferredRoman.cutoff, 0.50, accuracy: 0.001)

        // 2) Derivative work names ("Итоговая контрольная работа", "Проверочная работа по теме") resolve custom tier weight via weightConfig
        var customConfig = WorkWeightConfiguration.standard
        customConfig.setWeight(2.0, for: .exam)
        customConfig.setWeight(1.6, for: .quiz)
        XCTAssertEqual(GradeCalculator.weight(for: "Итоговая контрольная работа", weightConfig: customConfig), 2.0, accuracy: 0.001)
        XCTAssertEqual(GradeCalculator.weight(for: "Проверочная работа по теме", weightConfig: customConfig), 1.6, accuracy: 0.001)
        let grouped = GradeCalculator.groupBySubject([
            MarkItemDTO(id: 1, subjectName: "Физика", date: "10.12.2026", estimateValueCode: "5", estimateTypeName: "Итоговая контрольная работа"),
            MarkItemDTO(id: 2, subjectName: "Физика", date: "12.12.2026", estimateValueCode: "4", estimateTypeName: "Работа на уроке")
        ], weightConfig: customConfig)
        XCTAssertEqual(grouped.first?.weightedAverage ?? 0, 14.0 / 3.0, accuracy: 1e-6)

        // 3) Date-only sale string must NOT emit fake "00:00" clock time
        let dateOnlySale = FoodSaleDTO(id: "d1", accountName: "Обеды", accountType: "1", dateCreation: "10.12.2026", productName: "Обед", quantity: "1", sum: "1250")
        XCTAssertNil(dateOnlySale.clockTimeText)
        let today = CalendarDay(year: 2026, month: 12, day: 11)
        XCTAssertEqual(FoodSpending.relativeEventTime(for: "10.12.2026", today: today), "вчера")

        // 4) formatRubles uses space thousands grouping separator and handles NaN/non-finite safely
        XCTAssertEqual(FoodSpending.formatRubles(Decimal(1250)), "1 250 ₽")
        XCTAssertEqual(FoodSpending.formatRubles(Decimal(string: "1250.50")!), "1 250,50 ₽")
        XCTAssertEqual(FoodSpending.formatRubles(Decimal.nan), "0 ₽")
    }
}
