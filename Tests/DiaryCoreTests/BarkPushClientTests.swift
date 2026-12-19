import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import DiaryCore

private final class MockBarkTransport: BarkHTTPTransport, @unchecked Sendable {
    var statusCode: Int
    var responseBody: Data
    private(set) var capturedRequests: [URLRequest] = []

    init(statusCode: Int = 200, responseJSON: String = #"{"code":200,"message":"success"}"#) {
        self.statusCode = statusCode
        self.responseBody = Data(responseJSON.utf8)
    }

    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        capturedRequests.append(request)
        let url = request.url ?? URL(string: "https://api.day.app/push")!
        let http = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
        return (responseBody, http)
    }
}

final class BarkPushClientTests: XCTestCase {

    func testParsePastedDestinationHandlesFullURLsAndRawKeys() {
        let full = BarkConfiguration.parsePastedDestination("https://api.day.app/AbCdEf123456/Тест")
        XCTAssertEqual(full.serverURL, "https://api.day.app")
        XCTAssertEqual(full.deviceKey, "AbCdEf123456")

        let customPort = BarkConfiguration.parsePastedDestination("https://bark.example.ru:8080/MyKey99/")
        XCTAssertEqual(customPort.serverURL, "https://bark.example.ru:8080")
        XCTAssertEqual(customPort.deviceKey, "MyKey99")

        let bareHost = BarkConfiguration.parsePastedDestination("api.day.app/ShortKey/")
        XCTAssertEqual(bareHost.serverURL, "https://api.day.app")
        XCTAssertEqual(bareHost.deviceKey, "ShortKey")

        let rawKey = BarkConfiguration.parsePastedDestination("  RawKeyOnly123/ ")
        XCTAssertNil(rawKey.serverURL)
        XCTAssertEqual(rawKey.deviceKey, "RawKeyOnly123")

        let pushEndpointOnly = BarkConfiguration.parsePastedDestination("https://api.day.app/push")
        XCTAssertEqual(pushEndpointOnly.serverURL, "https://api.day.app")
        XCTAssertEqual(pushEndpointOnly.deviceKey, "")
    }

    func testServerNormalizationStripsTrailingSlashAndPushSuffix() {
        XCTAssertEqual(
            BarkConfiguration.normalizeServerURL("api.day.app/")?.absoluteString,
            "https://api.day.app"
        )
        XCTAssertEqual(
            BarkConfiguration.normalizeServerURL("https://bark.myhost.ru:8080/push/")?.absoluteString,
            "https://bark.myhost.ru:8080"
        )
        let cfg = BarkConfiguration(isEnabled: true, serverURL: "https://api.day.app/", deviceKey: "KEY1")
        XCTAssertEqual(cfg.pushEndpointURL?.absoluteString, "https://api.day.app/push")
        XCTAssertTrue(cfg.isConfigured)
        XCTAssertTrue(cfg.shouldSendFromApp)
    }

    func testSendPayloadEncodesOfficialBarkJSONSchema() async throws {
        let transport = MockBarkTransport()
        let client = BarkPushClient(transport: transport)
        let config = BarkConfiguration(
            isEnabled: true,
            serverURL: "https://api.day.app",
            deviceKey: "HIS_BARK_KEY",
            iconURL: "https://example.com/diary-icon.png",
            group: "Дневник",
            level: .timeSensitive,
            sound: "minuet"
        )
        let note = DiaryNotificationPayload(
            id: "grade-1",
            category: .grade,
            threadIdentifier: "diary.grades",
            title: "Новая оценка: Физика",
            subtitle: "Контрольная работа",
            body: "5 за контрольную — средний балл 4,68",
            deepLink: "paperlessdiary://grades?period=2&mark=3",
            isTimeSensitive: true
        )

        try await client.send(note, config: config)
        XCTAssertEqual(transport.capturedRequests.count, 1)
        let req = try XCTUnwrap(transport.capturedRequests.first)
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.url?.absoluteString, "https://api.day.app/push")

        let body = try XCTUnwrap(req.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["device_key"] as? String, "HIS_BARK_KEY")
        XCTAssertEqual(json["title"] as? String, "Новая оценка: Физика")
        XCTAssertEqual(json["subtitle"] as? String, "Контрольная работа")
        XCTAssertEqual(json["body"] as? String, "5 за контрольную — средний балл 4,68")
        XCTAssertEqual(json["icon"] as? String, "https://example.com/diary-icon.png")
        XCTAssertEqual(json["url"] as? String, "paperlessdiary://grades?period=2&mark=3")
        XCTAssertEqual(json["level"] as? String, "timeSensitive")
        XCTAssertEqual(json["group"] as? String, "Дневник")
        XCTAssertEqual(json["sound"] as? String, "minuet")
        XCTAssertEqual(json["isArchive"] as? Int, 1)
    }

    func testBarkServerRejectionSurfacesCodeAndMessage() async {
        let transport = MockBarkTransport(
            statusCode: 400,
            responseJSON: #"{"code":400,"message":"failed to get device token"}"#
        )
        let client = BarkPushClient(transport: transport)
        let config = BarkConfiguration(isEnabled: true, deviceKey: "BAD_KEY")

        do {
            try await client.sendTest(config: config)
            XCTFail("Expected server rejection error")
        } catch let err as BarkPushError {
            XCTAssertEqual(err, .serverRejected(code: 400, message: "failed to get device token"))
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testExtendedDeepLinksForBark() {
        XCTAssertEqual(
            URL(string: "paperlessdiary://grades?subject=%D0%A4%D0%B8%D0%B7%D0%B8%D0%BA%D0%B0").flatMap(DiaryDeepLink.parse),
            .gradeSubject("Физика")
        )
        XCTAssertEqual(
            URL(string: "paperlessdiary://notifications").flatMap(DiaryDeepLink.parse),
            .notifications
        )
        XCTAssertEqual(
            URL(string: "paperlessdiary://bark").flatMap(DiaryDeepLink.parse),
            .notifications
        )
        XCTAssertEqual(
            URL(string: "paperlessdiary://grades?subject=%20%20").flatMap(DiaryDeepLink.parse),
            .grades
        )
    }

    func testRelayEnvBuilderIncludesConfiguredValuesAndOptionalSession() {
        let cfg = BarkConfiguration(
            isEnabled: true,
            serverURL: "https://bark.myvps.ru",
            deviceKey: "MY_KEY_1",
            iconURL: "https://example.com/icon.png",
            level: .timeSensitive
        )
        let creds = SessionCredentials(jwtToken: "eyJ.test.jwt", ssoKey: "sso123")
        let env = BarkRelayConfigBuilder.envFile(
            config: cfg,
            educationId: 4242,
            cutoff: 0.60,
            useWeights: true,
            lowBalanceRub: 250,
            credentials: creds
        )
        XCTAssertTrue(env.contains("BARK_SERVER_URL=https://bark.myvps.ru"))
        XCTAssertTrue(env.contains("BARK_DEVICE_KEY=MY_KEY_1"))
        XCTAssertTrue(env.contains("BARK_LEVEL=timeSensitive"))
        XCTAssertTrue(env.contains("DIARY_JWT_TOKEN=eyJ.test.jwt"))
        XCTAssertTrue(env.contains("DIARY_SSO_KEY=sso123"))
        XCTAssertTrue(env.contains("DIARY_EDUCATION_ID=4242"))
        XCTAssertTrue(env.contains("GRADE_CUTOFF=0.60"))
        XCTAssertTrue(env.contains("LOW_BALANCE_RUB=250"))
    }
}
