import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import DiaryCore

private actor SyncHubMockTransport: DiaryHTTPTransport {
    typealias Handler = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private var requests: [URLRequest] = []
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        return try await handler(request)
    }

    func capturedRequests() -> [URLRequest] {
        requests
    }
}

final class SyncHubClientTests: XCTestCase {

    // MARK: - 1. Setup Link Parser & Config Normalization

    func testParseSetupLinkSupportsFragmentQueryPlainAndRejectsInvalid() throws {
        let frag = try XCTUnwrap(SyncHubConfig.parseSetupLink("https://203.0.113.10#token=SecretToken_123"))
        XCTAssertEqual(frag.baseURL, "https://203.0.113.10")
        XCTAssertEqual(frag.token, "SecretToken_123")

        let query = try XCTUnwrap(SyncHubConfig.parseSetupLink("https://203.0.113.10/v1/health?token=QueryTok-99"))
        XCTAssertEqual(query.baseURL, "https://203.0.113.10")
        XCTAssertEqual(query.token, "QueryTok-99")

        let plain = try XCTUnwrap(SyncHubConfig.parseSetupLink("  https://203.0.113.10/  "))
        XCTAssertEqual(plain.baseURL, "https://203.0.113.10")
        XCTAssertNil(plain.token)

        let bareHost = try XCTUnwrap(SyncHubConfig.parseSetupLink("203.0.113.10:443#foo=1&token=BareTok"))
        XCTAssertEqual(bareHost.baseURL, "https://203.0.113.10:443")
        XCTAssertEqual(bareHost.token, "BareTok")

        XCTAssertNil(SyncHubConfig.parseSetupLink(""))
        XCTAssertNil(SyncHubConfig.parseSetupLink("   "))
        XCTAssertNil(SyncHubConfig.parseSetupLink("ftp://203.0.113.10#token=x"))

        let cfg = SyncHubConfig(isEnabled: true, baseURLString: "203.0.113.10/v1/snapshot")
        XCTAssertEqual(cfg.normalizedBaseURL?.absoluteString, "https://203.0.113.10")
        XCTAssertTrue(cfg.isConfigured(token: "tok"))
        XCTAssertFalse(cfg.isConfigured(token: "   "))
    }

    // MARK: - 2. Health, Snapshot (200 + 304 ETag), Refresh & Grade Changes Decoding

    func testHealthSnapshot304RefreshAndChangesDecoding() async throws {
        let baseURL = try XCTUnwrap(URL(string: "https://203.0.113.10"))
        let token = "test-bearer-token-256"

        let snapshotJSON = """
        {
          "schema_version": 1,
          "generated_at": "2026-12-25T18:10:00.250Z",
          "poll_latency_ms": 312,
          "transport": "relay",
          "education_id": 10001,
          "group_id": 20002,
          "reg_id": "reg-abc",
          "periods": [
            {"identity":{"id":30003},"name":"2 четверть","date_from":"01.11.2026","date_to":"31.12.2026"}
          ],
          "active_period_id": 30003,
          "studied_subjects": [
            {"id":10,"name":"Алгебра"}
          ],
          "timetable": [
            {"number":1,"datetime_from":"25.12.2026 09:00:00","datetime_to":"25.12.2026 09:45:00","subject_id":10,"subject_name":"Алгебра"}
          ],
          "lessons_from": "2026-12-14",
          "lessons_to": "2027-01-15",
          "lessons": [
            {"number":1,"datetime_from":"25.12.2026 09:00:00","subject_id":10,"subject_name":"Алгебра","tasks":[{"task_name":"№ 410"}]}
          ],
          "marks_period_id": 30003,
          "marks": [
            {"id":1,"subject_name":"Алгебра","date":"25.12.2026","estimate_value_code":"5","estimate_type_name":"Контрольная работа"}
          ],
          "final_grades": [
            {"id":2,"subject_name":"Алгебра","date":"28.10.2026","estimate_value_code":"5","estimate_type_code":"23","estimate_type_name":"1 четверть"}
          ],
          "gateway_events": [
            {"datetime":"25.12.2026 08:25:00","direction":"in"}
          ],
          "food_accounts": [
            {"id":"acc1","accounttypeid":"1","accounttypename":"Обеды","sum":"450.50"}
          ],
          "food_sales": [
            {"id":"sale1","account_name":"Обеды","account_type":"1","date_creation":"25.12.2026 12:15:00","productname":"Обед","quantity":"1","sum":"180"}
          ],
          "grade_changes": [
            {
              "id": "srv-del-1",
              "timestamp": "2026-12-25T17:55:10Z",
              "period_key": "p_30003",
              "subject_name": "Физика",
              "kind": "removed",
              "mark_id": "555",
              "mark_value": "5",
              "previous_mark_value": "5",
              "work_type": "Контрольная работа",
              "weight_coefficient": 1.5,
              "lesson_date": "18.12.2026",
              "average_before": 4.71,
              "average_after": 4.50,
              "rounded_before": 5,
              "rounded_after": 4
            }
          ]
        }
        """

        let transport = SyncHubMockTransport { request in
            guard let url = request.url else {
                throw SyncHubError.invalidURL("nil")
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)" else {
                return (Data(), HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            }
            if url.path.hasSuffix("/v1/health") {
                let body = """
                {"ok":true,"version":"3.0.0","uptime_sec":420,"last_poll_at":"2026-12-25T18:10:00Z","last_poll_ms":312,"last_error":null,"transport":"relay","marks_count":101,"changes_count":5,"cert_expires_at":"2026-12-31T14:55:00Z"}
                """
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if url.path.hasSuffix("/v1/snapshot") {
                if request.value(forHTTPHeaderField: "If-None-Match") == "\"etag-v1\"" {
                    return (Data(), HTTPURLResponse(url: url, statusCode: 304, httpVersion: nil, headerFields: ["ETag": "\"etag-v1\""])!)
                }
                return (Data(snapshotJSON.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"etag-v1\""])!)
            }
            if url.path.hasSuffix("/v1/refresh") {
                return (Data(snapshotJSON.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"etag-v2\""])!)
            }
            if url.path.hasSuffix("/v1/changes") {
                let body = """
                {"grade_changes":[{"id":"srv-add-9","timestamp":"2026-12-25T18:00:00Z","period_key":"p_30003","subject_name":"Алгебра","kind":"added","mark_id":"900","mark_value":"5","work_type":"Тест","weight_coefficient":1.0,"lesson_date":"25.12.2026","average_before":4.5,"average_after":4.6,"rounded_before":4,"rounded_after":5}]}
                """
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }

        let client = SyncHubClient(transport: transport)

        // 1) Health
        let (health, _) = try await client.checkHealth(baseURL: baseURL, token: token)
        XCTAssertTrue(health.ok)
        XCTAssertEqual(health.version, "3.0.0")
        XCTAssertEqual(health.uptimeSec, 420)
        XCTAssertEqual(health.marksCount, 101)
        XCTAssertEqual(health.changesCount, 5)
        XCTAssertNotNil(health.lastPollDate)
        XCTAssertNotNil(health.certExpirationDate)

        // 2) Snapshot 200
        let firstFetch = try await client.fetchSnapshot(baseURL: baseURL, token: token, etag: nil)
        guard case .snapshot(let snap, let etag1, _) = firstFetch else {
            return XCTFail("Expected .snapshot on initial fetch")
        }
        XCTAssertEqual(etag1, "\"etag-v1\"")
        XCTAssertEqual(snap.educationId, 10001)
        XCTAssertEqual(snap.groupId, 20002)
        XCTAssertEqual(snap.regId, "reg-abc")
        XCTAssertEqual(snap.periods.count, 1)
        XCTAssertEqual(snap.studiedSubjects.first?.name, "Алгебра")
        XCTAssertEqual(snap.lessonsFromDay, CalendarDay(year: 2026, month: 12, day: 14))
        XCTAssertEqual(snap.lessonsToDay, CalendarDay(year: 2027, month: 1, day: 15))
        XCTAssertEqual(snap.marksPeriod?.id, 30003)
        XCTAssertEqual(snap.finalGrades.count, 1)
        XCTAssertEqual(snap.gatewayEvents.count, 1)
        XCTAssertEqual(snap.foodAccounts.count, 1)
        XCTAssertEqual(snap.foodSales.count, 1)
        XCTAssertEqual(snap.gradeChanges.count, 1)
        XCTAssertEqual(snap.gradeChanges[0].kind, .removed)
        XCTAssertEqual(snap.gradeChanges[0].subjectName, "Физика")
        XCTAssertEqual(snap.gradeChanges[0].weightCoefficient, 1.5, accuracy: 0.001)
        XCTAssertEqual(snap.gradeChanges[0].averageDeltaText, "4,71 → 4,50")
        XCTAssertNotNil(snap.generatedDate)

        // 3) Snapshot 304 Not Modified
        let secondFetch = try await client.fetchSnapshot(baseURL: baseURL, token: token, etag: etag1)
        guard case .notModified(let etag304) = secondFetch else {
            return XCTFail("Expected .notModified on matching ETag")
        }
        XCTAssertEqual(etag304, "\"etag-v1\"")

        // 4) POST /v1/refresh
        let refreshed = try await client.triggerRefresh(baseURL: baseURL, token: token)
        XCTAssertEqual(refreshed.etag, "\"etag-v2\"")
        XCTAssertEqual(refreshed.snapshot.marks.count, 1)

        // 5) GET /v1/changes
        let changes = try await client.fetchChanges(baseURL: baseURL, token: token, limit: 50)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes[0].kind, .added)
        XCTAssertEqual(changes[0].markID, "900")
    }

    // MARK: - 3. GradeChangeJournal.mergeRemote Deduplication & Offline Preservation

    func testGradeChangeJournalMergeRemoteDeduplicatesLogicalMatchesAndKeepsOfflineRemovals() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = t1.addingTimeInterval(600)
        let t3 = t1.addingTimeInterval(1200)

        let localAdd = GradeChangeEvent(
            id: "grade-add-p_2-501",
            timestamp: t1,
            periodKey: "p_2",
            subjectName: "Алгебра",
            kind: .added,
            markID: "501",
            markValue: "5",
            workType: "Контрольная работа",
            weightCoefficient: 1.5,
            lessonDate: "18.12.2026",
            averageBefore: 4.50,
            averageAfter: 4.71,
            roundedBefore: 4,
            roundedAfter: 5
        )
        // Same mark reported by server with a different ID and slightly newer timestamp
        let remoteSameAdd = GradeChangeEvent(
            id: "hub-add-501",
            timestamp: t2,
            periodKey: "p_2",
            subjectName: "  алгебра ",
            kind: .added,
            markID: "501",
            markValue: "5",
            workType: "Контрольная работа",
            weightCoefficient: 1.5,
            lessonDate: "18.12.2026",
            averageBefore: 4.50,
            averageAfter: 4.71,
            roundedBefore: 4,
            roundedAfter: 5
        )
        // Removal that happened while iPhone was asleep (only server saw it!)
        let remoteOfflineRemoval = GradeChangeEvent(
            id: "hub-del-777",
            timestamp: t3,
            periodKey: "p_2",
            subjectName: "Физика",
            kind: .removed,
            markID: "777",
            markValue: "4",
            previousMarkValue: "4",
            workType: "Лабораторная работа",
            weightCoefficient: 1.3,
            lessonDate: "19.12.2026",
            averageBefore: 4.65,
            averageAfter: 4.72,
            roundedBefore: 5,
            roundedAfter: 5
        )

        var journal = GradeChangeJournal(events: [localAdd])
        journal.mergeRemote([remoteSameAdd, remoteOfflineRemoval])

        XCTAssertEqual(journal.count, 2)
        XCTAssertEqual(journal.events[0].id, "hub-del-777")
        XCTAssertEqual(journal.events[0].kind, .removed)
        XCTAssertEqual(journal.events[1].markID, "501")
    }

    // MARK: - 4. SyncHubProxyTransport Forwarding, Base64 Decode, Fallback & Runtime Routing

    func testProxyTransportForwardsDecodesBase64AndFallsBackOnHubFailure() async throws {
        let hubURL = try XCTUnwrap(URL(string: "https://203.0.113.10"))
        let payloadJSON = """
        {"data":{"items":[{"id":77,"subject_name":"История","date":"20.12.2026","estimate_value_code":"5"}],"current":1,"total_pages":1,"total_items":1}}
        """
        let payloadB64 = Data(payloadJSON.utf8).base64EncodedString()

        let hubMock = SyncHubMockTransport { req in
            guard let url = req.url else { throw SyncHubError.invalidURL("nil") }
            XCTAssertEqual(url.absoluteString, "https://203.0.113.10/v1/proxy")
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer secret-tok")
            let rawBody = try XCTUnwrap(req.httpBody)
            let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: rawBody) as? [String: Any])
            XCTAssertEqual(obj["use_server_session"] as? Bool, true)
            XCTAssertEqual(obj["method"] as? String, "GET")
            XCTAssertTrue((obj["url"] as? String)?.contains("estimate/table") == true)
            let fwdHeaders = obj["headers"] as? [String: String] ?? [:]
            XCTAssertNil(fwdHeaders["Cookie"])
            XCTAssertNil(fwdHeaders["X-JWT-Token"])

            let respBody = "{\"status\":200,\"headers\":{\"Content-Type\":\"application/json\"},\"body_base64\":\"\(payloadB64)\"}"
            return (Data(respBody.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        let directFallbackMock = SyncHubMockTransport { req in
            guard let url = req.url else { throw DiaryAPIError.invalidURL("nil") }
            return (Data(payloadJSON.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        // Dynamic runtime routing on DiaryAPIClient WITHOUT local JWT (works under VPN via server session!)
        let emptyTokenManager = SessionTokenManager(storage: InMemoryTokenStorage(initial: nil), transport: directFallbackMock)
        let router = RoutedDiaryHTTPTransport(directTransport: directFallbackMock, hubTransport: hubMock)
        let api = DiaryAPIClient(tokenManager: emptyTokenManager, transport: router)

        let config = SyncHubConfig(isEnabled: true, baseURLString: hubURL.absoluteString, proxyInteractiveRequests: true)
        api.configureSyncHubProxy(config: config, token: "secret-tok", useServerSession: true)
        XCTAssertTrue(api.isUsingSyncHubProxy)

        let marks = try await api.fetchPeriodMarks(educationId: 10001, fromDateRu: "01.11.2026", toDateRu: "31.12.2026")
        XCTAssertEqual(marks.count, 1)
        XCTAssertEqual(marks[0].id, 77)
        let hubCalls = await hubMock.capturedRequests()
        let directCalls = await directFallbackMock.capturedRequests()
        XCTAssertEqual(hubCalls.count, 1)
        XCTAssertEqual(directCalls.count, 0)

        // Now test fallback when Sync Hub returns 503 during restart
        let failingHub = SyncHubMockTransport { req in
            guard let url = req.url else { throw SyncHubError.invalidURL("nil") }
            return (Data("restarting".utf8), HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)!)
        }
        let proxyWithFallback = SyncHubProxyTransport(
            baseURL: hubURL,
            token: "secret-tok",
            useServerSession: true,
            hubTransport: failingHub,
            directTransport: directFallbackMock
        )
        let sampleReq = URLRequest(url: URL(string: "https://dnevnik2.petersburgedu.ru/api/journal/estimate/table")!)
        let (fallbackData, fallbackHTTP) = try await proxyWithFallback.perform(sampleReq)
        XCTAssertEqual(fallbackHTTP.statusCode, 200)
        XCTAssertEqual(String(data: fallbackData, encoding: .utf8), payloadJSON)
        let directCallsAfter = await directFallbackMock.capturedRequests()
        XCTAssertEqual(directCallsAfter.count, 1)

        // Verify 401 from Sync Hub is NOT swallowed into silent fallback
        let unauthorizedHub = SyncHubMockTransport { req in
            guard let url = req.url else { throw SyncHubError.invalidURL("nil") }
            return (Data(), HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!)
        }
        let proxyUnauth = SyncHubProxyTransport(
            baseURL: hubURL,
            token: "bad-tok",
            useServerSession: true,
            hubTransport: unauthorizedHub,
            directTransport: directFallbackMock
        )
        do {
            _ = try await proxyUnauth.perform(sampleReq)
            XCTFail("Expected SyncHubError.unauthorized")
        } catch let err as SyncHubError {
            XCTAssertEqual(err, .unauthorized)
        }
    }

    func testInMemorySecretStorageRoundTrip() {
        let store = InMemorySecretStorage()
        XCTAssertNil(store.load())
        store.save("abc-token")
        XCTAssertEqual(store.load(), "abc-token")
        store.clear()
        XCTAssertNil(store.load())
    }

    // MARK: - 5. Transport Modes & Adaptive Circuit Breaker (v2.7 VPN / No-VPN Hardening)

    func testSyncHubConfigBackwardCompatibleTransportModeDecoding() throws {
        // Legacy v2.6 JSON without `transportMode` must decode safely with `.auto`.
        let legacyJSON = """
        {"isEnabled":true,"baseURLString":"https://203.0.113.10","proxyInteractiveRequests":true}
        """
        let decoded = try JSONDecoder().decode(SyncHubConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.transportMode, .auto)
        XCTAssertTrue(decoded.isConfigured(token: "tok"))

        var directCfg = decoded
        directCfg.transportMode = .directOnly
        XCTAssertFalse(directCfg.isConfigured(token: "tok"))
        XCTAssertEqual(SyncHubTransportMode.auto.title, "Авто")
        XCTAssertEqual(SyncHubTransportMode.syncHubOnly.title, "Только через сервер")
        XCTAssertEqual(SyncHubTransportMode.directOnly.title, "Только напрямую")
    }

    func testAutoModeCircuitBreakerOpensSkipsUnreachableHubAndResetsCleanly() async throws {
        let hubURL = try XCTUnwrap(URL(string: "https://203.0.113.10"))
        let breaker = SyncHubCircuitBreaker(cooldownSeconds: 120)

        let unreachableHub = SyncHubMockTransport { _ in
            throw URLError(.timedOut)
        }
        let client = SyncHubClient(transport: unreachableHub, circuitBreaker: breaker)

        // 1) First fetch fails with transport timeout and opens circuit breaker.
        do {
            _ = try await client.fetchSnapshot(baseURL: hubURL, token: "tok", etag: nil, transportMode: .auto)
            XCTFail("Expected transport error")
        } catch let err as SyncHubError {
            if case .transport = err { } else { XCTFail("Expected .transport, got \(err)") }
        }
        XCTAssertTrue(client.isCircuitOpen)
        let attemptsAfterFirst = await unreachableHub.capturedRequests()
        XCTAssertEqual(attemptsAfterFirst.count, 1)
        XCTAssertEqual(attemptsAfterFirst[0].timeoutInterval, SyncHubClient.fastTimeoutSeconds, accuracy: 0.01)

        // 2) Second fetch in .auto mode short-circuits immediately in 0ms without hitting network!
        do {
            _ = try await client.fetchSnapshot(baseURL: hubURL, token: "tok", etag: nil, transportMode: .auto)
            XCTFail("Expected .circuitOpen")
        } catch let err as SyncHubError {
            XCTAssertEqual(err, .circuitOpen)
        }
        let attemptsAfterSecond = await unreachableHub.capturedRequests()
        XCTAssertEqual(attemptsAfterSecond.count, 1)

        // 3) Resetting breaker (e.g. on VPN/network path change) immediately re-enables attempts.
        client.resetCircuitBreaker()
        XCTAssertFalse(client.isCircuitOpen)
        do {
            _ = try await client.fetchSnapshot(baseURL: hubURL, token: "tok", etag: nil, transportMode: .auto)
            XCTFail("Expected transport error after reset")
        } catch { }
        let attemptsAfterReset = await unreachableHub.capturedRequests()
        XCTAssertEqual(attemptsAfterReset.count, 2)
    }

    func testSyncHubOnlyNeverFallsBackToDirectAndDirectOnlyBypassesProxy() async throws {
        let hubURL = try XCTUnwrap(URL(string: "https://203.0.113.10"))
        let sampleReq = URLRequest(url: URL(string: "https://dnevnik2.petersburgedu.ru/api/journal/estimate/table")!)

        let deadHub = SyncHubMockTransport { _ in
            throw URLError(.cannotConnectToHost)
        }
        let directSpy = SyncHubMockTransport { req in
            guard let url = req.url else { throw DiaryAPIError.invalidURL("nil") }
            return (Data("{}".utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        // .syncHubOnly must surface hub error immediately without calling directTransport.
        let strictProxy = SyncHubProxyTransport(
            baseURL: hubURL,
            token: "tok",
            useServerSession: true,
            transportMode: .syncHubOnly,
            hubTransport: deadHub,
            directTransport: directSpy
        )
        do {
            _ = try await strictProxy.perform(sampleReq)
            XCTFail("Expected SyncHubError.transport")
        } catch let err as SyncHubError {
            if case .transport = err { } else { XCTFail("Expected .transport, got \(err)") }
        }
        let directCallsStrict = await directSpy.capturedRequests()
        XCTAssertEqual(directCallsStrict.count, 0)

        // .auto mode with circuit breaker skips dead hub on 2nd request and goes straight to directTransport.
        let sharedBreaker = SyncHubCircuitBreaker(cooldownSeconds: 120)
        let router = RoutedDiaryHTTPTransport(directTransport: directSpy, hubTransport: deadHub, circuitBreaker: sharedBreaker)
        router.configureSyncHub(
            config: SyncHubConfig(isEnabled: true, baseURLString: hubURL.absoluteString, proxyInteractiveRequests: true, transportMode: .auto),
            token: "tok"
        )
        _ = try await router.perform(sampleReq)
        XCTAssertTrue(router.isCircuitOpen)
        XCTAssertFalse(router.isProxyingWithServerSession)
        _ = try await router.perform(sampleReq)
        let hubCallsAuto = await deadHub.capturedRequests()
        let directCallsAuto = await directSpy.capturedRequests()
        XCTAssertEqual(hubCallsAuto.count, 2) // 1 from strictProxy + 1 from first router call (2nd router call skipped hub!)
        XCTAssertEqual(directCallsAuto.count, 2)

        // .directOnly disables proxy completely on router.
        router.resetCircuitBreaker()
        router.configureSyncHub(
            config: SyncHubConfig(isEnabled: true, baseURLString: hubURL.absoluteString, proxyInteractiveRequests: true, transportMode: .directOnly),
            token: "tok"
        )
        XCTAssertFalse(router.isProxyEnabled)
        _ = try await router.perform(sampleReq)
        let hubCallsAfterDirect = await deadHub.capturedRequests()
        XCTAssertEqual(hubCallsAfterDirect.count, 2)
    }
}
