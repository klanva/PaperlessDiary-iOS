import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

// MARK: - Secret String Storage (Keychain / In-Memory)

public protocol SecretStringStorage: Sendable {
    func load() -> String?
    func save(_ value: String)
    func clear()
}

public final class InMemorySecretStorage: SecretStringStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var current: String?

    public init(initial: String? = nil) {
        self.current = initial
    }

    public func load() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    public func save(_ value: String) {
        lock.lock()
        defer { lock.unlock() }
        current = value
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        current = nil
    }
}

#if canImport(Security)
public final class KeychainSecretStorage: SecretStringStorage, @unchecked Sendable {
    private let service: String
    private let account: String

    public init(
        service: String = "com.andrewbpc.paperlessdiary.synchub",
        account: String = "sync_hub_bearer_token_v1"
    ) {
        self.service = service
        self.account = account
    }

    public func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func save(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            clear()
            return
        }
        clear()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    public func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
#endif

// MARK: - Sync Hub Transport Mode, Circuit Breaker, Config & Errors

public enum SyncHubTransportMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case syncHubOnly = "sync_hub_only"
    case directOnly = "direct_only"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: return "Авто"
        case .syncHubOnly: return "Только через сервер"
        case .directOnly: return "Только напрямую"
        }
    }
}

/// Thread-safe circuit breaker (synchronous NSLock methods only, Swift 6 async-safe).
/// When the Sync Hub VPS is unreachable (e.g. mobile "white lists" without VPN), opens for `cooldownSeconds`
/// so `.auto` mode skips the dead VPS in 0ms and falls back straight to `dnevnik2.petersburgedu.ru`.
public final class SyncHubCircuitBreaker: @unchecked Sendable {
    public static let defaultCooldownSeconds: TimeInterval = 120

    private let lock = NSLock()
    private let cooldownSeconds: TimeInterval
    private var openUntil: Date?

    public init(cooldownSeconds: TimeInterval = SyncHubCircuitBreaker.defaultCooldownSeconds) {
        self.cooldownSeconds = max(1, cooldownSeconds)
    }

    public func isOpen(at now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let until = openUntil else { return false }
        if now >= until {
            openUntil = nil
            return false
        }
        return true
    }

    public func recordFailure(at now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        openUntil = now.addingTimeInterval(cooldownSeconds)
    }

    public func recordSuccess() {
        lock.lock()
        defer { lock.unlock() }
        openUntil = nil
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        openUntil = nil
    }
}

public struct SyncHubConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var baseURLString: String
    public var proxyInteractiveRequests: Bool
    public var transportMode: SyncHubTransportMode

    enum CodingKeys: String, CodingKey {
        case isEnabled
        case baseURLString
        case proxyInteractiveRequests
        case transportMode
    }

    public init(
        isEnabled: Bool = false,
        baseURLString: String = "",
        proxyInteractiveRequests: Bool = true,
        transportMode: SyncHubTransportMode = .auto
    ) {
        self.isEnabled = isEnabled
        self.baseURLString = baseURLString
        self.proxyInteractiveRequests = proxyInteractiveRequests
        self.transportMode = transportMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? false
        self.baseURLString = (try? c.decodeIfPresent(String.self, forKey: .baseURLString)) ?? ""
        self.proxyInteractiveRequests = (try? c.decodeIfPresent(Bool.self, forKey: .proxyInteractiveRequests)) ?? true
        self.transportMode = (try? c.decodeIfPresent(SyncHubTransportMode.self, forKey: .transportMode)) ?? .auto
    }

    public var normalizedBaseURL: URL? {
        Self.normalizeBaseURL(baseURLString)
    }

    public func isConfigured(token: String?) -> Bool {
        guard isEnabled, transportMode != .directOnly, normalizedBaseURL != nil else { return false }
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !trimmed.isEmpty
    }

    public static func normalizeBaseURL(_ raw: String) -> URL? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if !cleaned.contains("://") {
            cleaned = "https://" + cleaned
        }
        guard var comps = URLComponents(string: cleaned),
              let scheme = comps.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = comps.host, !host.isEmpty else {
            return nil
        }
        comps.query = nil
        comps.fragment = nil
        let trimmedPath = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmedPath.isEmpty || trimmedPath.lowercased().hasPrefix("v1") {
            comps.path = ""
        } else {
            comps.path = "/" + trimmedPath
        }
        return comps.url
    }

    /// Parses setup links of the form:
    /// - `https://203.0.113.10#token=XYZ`
    /// - `https://203.0.113.10?token=XYZ`
    /// - `https://203.0.113.10`
    /// - `203.0.113.10#token=XYZ`
    public static func parseSetupLink(_ raw: String) -> (baseURL: String, token: String?)? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if !cleaned.contains("://") {
            cleaned = "https://" + cleaned
        }
        guard let comps = URLComponents(string: cleaned),
              let scheme = comps.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = comps.host, !host.isEmpty else {
            return nil
        }

        var token: String?
        if let fragment = comps.fragment, !fragment.isEmpty {
            token = extractToken(fromKeyValueString: fragment)
        }
        if token == nil, let items = comps.queryItems {
            let rawToken = items.first(where: { $0.name.lowercased() == "token" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let rawToken, !rawToken.isEmpty {
                token = rawToken
            }
        }

        var baseComps = comps
        baseComps.query = nil
        baseComps.fragment = nil
        let trimmedPath = baseComps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmedPath.isEmpty || trimmedPath.lowercased().hasPrefix("v1") {
            baseComps.path = ""
        } else {
            baseComps.path = "/" + trimmedPath
        }
        guard let baseURL = baseComps.url?.absoluteString, !baseURL.isEmpty else {
            return nil
        }
        return (baseURL, token)
    }

    private static func extractToken(fromKeyValueString raw: String) -> String? {
        for pair in raw.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard key == "token" else { continue }
            let rawVal = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            let decoded = rawVal.removingPercentEncoding ?? rawVal
            if !decoded.isEmpty {
                return decoded
            }
        }
        return nil
    }
}

public enum SyncHubError: LocalizedError, Equatable, Sendable {
    case notConfigured
    case unauthorized
    case invalidURL(String)
    case httpStatus(Int, String?)
    case decodingFailed(String)
    case transport(String)
    case circuitOpen

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Сервер синхронизации не настроен."
        case .unauthorized:
            return "Неверный токен доступа к серверу синхронизации."
        case .invalidURL(let url):
            return "Некорректный адрес сервера синхронизации: \(url)"
        case .httpStatus(let code, let detail):
            if let detail, !detail.isEmpty {
                return "Ошибка сервера синхронизации HTTP \(code): \(detail)"
            }
            return "Ошибка сервера синхронизации HTTP \(code)"
        case .decodingFailed(let detail):
            return "Не удалось разобрать ответ сервера синхронизации: \(detail)"
        case .transport(let detail):
            return "Нет связи с сервером синхронизации: \(detail)"
        case .circuitOpen:
            return "Сервер синхронизации временно недоступен — используется прямое подключение."
        }
    }
}

// MARK: - Sync Hub Response Models

public struct SyncHubHealth: Codable, Equatable, Sendable {
    public let ok: Bool
    public let version: String
    public let uptimeSec: Int
    public let lastPollAt: String?
    public let lastPollMs: Int?
    public let lastError: String?
    public let transport: String?
    public let marksCount: Int
    public let changesCount: Int
    public let certExpiresAt: String?

    enum CodingKeys: String, CodingKey {
        case ok, version, transport
        case uptimeSec = "uptime_sec"
        case lastPollAt = "last_poll_at"
        case lastPollMs = "last_poll_ms"
        case lastError = "last_error"
        case marksCount = "marks_count"
        case changesCount = "changes_count"
        case certExpiresAt = "cert_expires_at"
    }

    public init(
        ok: Bool,
        version: String,
        uptimeSec: Int,
        lastPollAt: String? = nil,
        lastPollMs: Int? = nil,
        lastError: String? = nil,
        transport: String? = nil,
        marksCount: Int = 0,
        changesCount: Int = 0,
        certExpiresAt: String? = nil
    ) {
        self.ok = ok
        self.version = version
        self.uptimeSec = uptimeSec
        self.lastPollAt = lastPollAt
        self.lastPollMs = lastPollMs
        self.lastError = lastError
        self.transport = transport
        self.marksCount = marksCount
        self.changesCount = changesCount
        self.certExpiresAt = certExpiresAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.ok = (try? c.decode(FlexibleBool.self, forKey: .ok).value) ?? false
        self.version = (try? c.decodeIfPresent(String.self, forKey: .version)) ?? ""
        self.uptimeSec = (try? c.decodeIfPresent(FlexibleInt.self, forKey: .uptimeSec)?.value) ?? 0
        self.lastPollAt = try c.decodeIfPresent(String.self, forKey: .lastPollAt)
        self.lastPollMs = try? c.decodeIfPresent(FlexibleInt.self, forKey: .lastPollMs)?.value
        self.lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        self.transport = try c.decodeIfPresent(String.self, forKey: .transport)
        self.marksCount = (try? c.decodeIfPresent(FlexibleInt.self, forKey: .marksCount)?.value) ?? 0
        self.changesCount = (try? c.decodeIfPresent(FlexibleInt.self, forKey: .changesCount)?.value) ?? 0
        self.certExpiresAt = try c.decodeIfPresent(String.self, forKey: .certExpiresAt)
    }

    public var lastPollDate: Date? {
        SyncHubDateParser.parseISO8601(lastPollAt)
    }

    public var certExpirationDate: Date? {
        SyncHubDateParser.parseISO8601(certExpiresAt)
    }
}

public struct SyncHubGradeChangeDTO: Decodable, Equatable, Sendable {
    public let id: String
    public let timestamp: String?
    public let periodKey: String
    public let subjectName: String
    public let kind: String
    public let markId: String
    public let markValue: String
    public let previousMarkValue: String?
    public let workType: String?
    public let weightCoefficient: Double
    public let lessonDate: String?
    public let averageBefore: Double?
    public let averageAfter: Double?
    public let roundedBefore: Int?
    public let roundedAfter: Int?

    enum CodingKeys: String, CodingKey {
        case id, timestamp, kind
        case periodKey = "period_key"
        case subjectName = "subject_name"
        case markId = "mark_id"
        case markValue = "mark_value"
        case previousMarkValue = "previous_mark_value"
        case workType = "work_type"
        case weightCoefficient = "weight_coefficient"
        case lessonDate = "lesson_date"
        case averageBefore = "average_before"
        case averageAfter = "average_after"
        case roundedBefore = "rounded_before"
        case roundedAfter = "rounded_after"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(FlexibleString.self, forKey: .id).value) ?? UUID().uuidString
        self.timestamp = try c.decodeIfPresent(String.self, forKey: .timestamp)
        self.periodKey = (try? c.decodeIfPresent(String.self, forKey: .periodKey)) ?? ""
        self.subjectName = (try? c.decodeIfPresent(String.self, forKey: .subjectName)) ?? ""
        self.kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "added"
        self.markId = (try? c.decodeIfPresent(FlexibleString.self, forKey: .markId)?.value) ?? ""
        self.markValue = (try? c.decodeIfPresent(FlexibleString.self, forKey: .markValue)?.value) ?? ""
        self.previousMarkValue = try? c.decodeIfPresent(FlexibleString.self, forKey: .previousMarkValue)?.value
        self.workType = try c.decodeIfPresent(String.self, forKey: .workType)
        self.weightCoefficient = (try? c.decodeIfPresent(Double.self, forKey: .weightCoefficient)) ?? 1.0
        self.lessonDate = try c.decodeIfPresent(String.self, forKey: .lessonDate)
        self.averageBefore = try? c.decodeIfPresent(Double.self, forKey: .averageBefore)
        self.averageAfter = try? c.decodeIfPresent(Double.self, forKey: .averageAfter)
        self.roundedBefore = try? c.decodeIfPresent(FlexibleInt.self, forKey: .roundedBefore)?.value
        self.roundedAfter = try? c.decodeIfPresent(FlexibleInt.self, forKey: .roundedAfter)?.value
    }

    public func toGradeChangeEvent() -> GradeChangeEvent {
        let resolvedKind = GradeChangeKind(rawValue: kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .added
        let parsedDate = SyncHubDateParser.parseISO8601(timestamp) ?? Date()
        return GradeChangeEvent(
            id: id,
            timestamp: parsedDate,
            periodKey: periodKey,
            subjectName: subjectName,
            kind: resolvedKind,
            markID: markId,
            markValue: markValue,
            previousMarkValue: previousMarkValue,
            workType: workType,
            weightCoefficient: weightCoefficient.isFinite && weightCoefficient > 0 ? weightCoefficient : 1.0,
            lessonDate: lessonDate,
            averageBefore: averageBefore,
            averageAfter: averageAfter,
            roundedBefore: roundedBefore,
            roundedAfter: roundedAfter
        )
    }
}

public struct SyncHubSnapshot: Decodable, Sendable {
    public let schemaVersion: Int
    public let generatedAt: String?
    public let pollLatencyMs: Int?
    public let transport: String?
    public let educationId: Int
    public let groupId: Int
    public let regId: String
    public let periods: [PeriodItemDTO]
    public let activePeriodId: Int?
    public let studiedSubjects: [StudiedSubject]
    public let timetable: [TimetableItem]
    public let lessonsFrom: String?
    public let lessonsTo: String?
    public let lessons: [HomeworkLessonDTO]
    public let marksPeriodId: Int?
    public let marks: [MarkItemDTO]
    public let finalGrades: [MarkItemDTO]
    public let gatewayEvents: [GatewayItemDTO]
    public let foodAccounts: [FoodAccountDTO]
    public let foodSales: [FoodSaleDTO]
    public let gradeChanges: [GradeChangeEvent]

    enum CodingKeys: String, CodingKey {
        case transport, periods, timetable, lessons, marks
        case schemaVersion = "schema_version"
        case generatedAt = "generated_at"
        case pollLatencyMs = "poll_latency_ms"
        case educationId = "education_id"
        case groupId = "group_id"
        case regId = "reg_id"
        case activePeriodId = "active_period_id"
        case studiedSubjects = "studied_subjects"
        case lessonsFrom = "lessons_from"
        case lessonsTo = "lessons_to"
        case marksPeriodId = "marks_period_id"
        case finalGrades = "final_grades"
        case gatewayEvents = "gateway_events"
        case foodAccounts = "food_accounts"
        case foodSales = "food_sales"
        case gradeChanges = "grade_changes"
    }

    public init(
        schemaVersion: Int = 1,
        generatedAt: String? = nil,
        pollLatencyMs: Int? = nil,
        transport: String? = nil,
        educationId: Int,
        groupId: Int,
        regId: String = "",
        periods: [PeriodItemDTO] = [],
        activePeriodId: Int? = nil,
        studiedSubjects: [StudiedSubject] = [],
        timetable: [TimetableItem] = [],
        lessonsFrom: String? = nil,
        lessonsTo: String? = nil,
        lessons: [HomeworkLessonDTO] = [],
        marksPeriodId: Int? = nil,
        marks: [MarkItemDTO] = [],
        finalGrades: [MarkItemDTO] = [],
        gatewayEvents: [GatewayItemDTO] = [],
        foodAccounts: [FoodAccountDTO] = [],
        foodSales: [FoodSaleDTO] = [],
        gradeChanges: [GradeChangeEvent] = []
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.pollLatencyMs = pollLatencyMs
        self.transport = transport
        self.educationId = educationId
        self.groupId = groupId
        self.regId = regId
        self.periods = periods
        self.activePeriodId = activePeriodId
        self.studiedSubjects = studiedSubjects
        self.timetable = timetable
        self.lessonsFrom = lessonsFrom
        self.lessonsTo = lessonsTo
        self.lessons = lessons
        self.marksPeriodId = marksPeriodId
        self.marks = marks
        self.finalGrades = finalGrades
        self.gatewayEvents = gatewayEvents
        self.foodAccounts = foodAccounts
        self.foodSales = foodSales
        self.gradeChanges = gradeChanges
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = (try? c.decodeIfPresent(FlexibleInt.self, forKey: .schemaVersion)?.value) ?? 1
        self.generatedAt = try c.decodeIfPresent(String.self, forKey: .generatedAt)
        self.pollLatencyMs = try? c.decodeIfPresent(FlexibleInt.self, forKey: .pollLatencyMs)?.value
        self.transport = try c.decodeIfPresent(String.self, forKey: .transport)
        self.educationId = (try? c.decodeIfPresent(FlexibleInt.self, forKey: .educationId)?.value) ?? 0
        self.groupId = (try? c.decodeIfPresent(FlexibleInt.self, forKey: .groupId)?.value) ?? 0
        self.regId = (try? c.decodeIfPresent(FlexibleString.self, forKey: .regId)?.value) ?? ""
        self.periods = (try? c.decodeIfPresent([PeriodItemDTO].self, forKey: .periods)) ?? []
        self.activePeriodId = try? c.decodeIfPresent(FlexibleInt.self, forKey: .activePeriodId)?.value
        self.studiedSubjects = (try? c.decodeIfPresent([StudiedSubject].self, forKey: .studiedSubjects)) ?? []
        self.timetable = (try? c.decodeIfPresent([TimetableItem].self, forKey: .timetable)) ?? []
        self.lessonsFrom = try c.decodeIfPresent(String.self, forKey: .lessonsFrom)
        self.lessonsTo = try c.decodeIfPresent(String.self, forKey: .lessonsTo)
        self.lessons = (try? c.decodeIfPresent([HomeworkLessonDTO].self, forKey: .lessons)) ?? []
        self.marksPeriodId = try? c.decodeIfPresent(FlexibleInt.self, forKey: .marksPeriodId)?.value
        self.marks = (try? c.decodeIfPresent([MarkItemDTO].self, forKey: .marks)) ?? []
        self.finalGrades = (try? c.decodeIfPresent([MarkItemDTO].self, forKey: .finalGrades)) ?? []
        self.gatewayEvents = (try? c.decodeIfPresent([GatewayItemDTO].self, forKey: .gatewayEvents)) ?? []
        self.foodAccounts = (try? c.decodeIfPresent([FoodAccountDTO].self, forKey: .foodAccounts)) ?? []
        self.foodSales = (try? c.decodeIfPresent([FoodSaleDTO].self, forKey: .foodSales)) ?? []
        let rawChanges = (try? c.decodeIfPresent([SyncHubGradeChangeDTO].self, forKey: .gradeChanges)) ?? []
        self.gradeChanges = rawChanges.map { $0.toGradeChangeEvent() }
    }

    public var generatedDate: Date? {
        SyncHubDateParser.parseISO8601(generatedAt)
    }

    public var lessonsFromDay: CalendarDay? {
        CalendarDay.parse(lessonsFrom)
    }

    public var lessonsToDay: CalendarDay? {
        CalendarDay.parse(lessonsTo)
    }

    public var marksPeriod: PeriodItemDTO? {
        if let targetId = marksPeriodId ?? activePeriodId,
           let match = periods.first(where: { $0.id == targetId }) {
            return match
        }
        return DiaryAPIClient.activePeriod(from: periods)
    }
}

public enum SyncHubSnapshotFetchResult: Sendable {
    case notModified(etag: String?)
    case snapshot(SyncHubSnapshot, etag: String?, latencyMs: Int)
}

private struct SyncHubChangesEnvelope: Decodable, Sendable {
    let gradeChanges: [SyncHubGradeChangeDTO]

    enum CodingKeys: String, CodingKey {
        case gradeChanges = "grade_changes"
    }
}

enum SyncHubDateParser {
    static func parseISO8601(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: trimmed) {
            return d
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let d = standard.date(from: trimmed) {
            return d
        }
        return DiaryDates.parseServerDateTime(trimmed)
    }
}

// MARK: - Sync Hub Client

public final class SyncHubClient: @unchecked Sendable {
    public static let fastTimeoutSeconds: TimeInterval = 5
    public static let refreshTimeoutSeconds: TimeInterval = 12

    private let transport: any DiaryHTTPTransport
    private let circuitBreaker: SyncHubCircuitBreaker
    private let decoder: JSONDecoder

    public init(
        session: URLSession? = nil,
        circuitBreaker: SyncHubCircuitBreaker = SyncHubCircuitBreaker()
    ) {
        let resolvedSession: URLSession
        if let session {
            resolvedSession = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.httpShouldSetCookies = false
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.urlCache = nil
            cfg.httpMaximumConnectionsPerHost = 6
            cfg.timeoutIntervalForRequest = Self.fastTimeoutSeconds
            cfg.timeoutIntervalForResource = Self.refreshTimeoutSeconds
            resolvedSession = URLSession(configuration: cfg)
        }
        self.transport = URLSessionDiaryTransport(session: resolvedSession)
        self.circuitBreaker = circuitBreaker
        self.decoder = JSONDecoder()
    }

    public init(
        transport: any DiaryHTTPTransport,
        circuitBreaker: SyncHubCircuitBreaker = SyncHubCircuitBreaker()
    ) {
        self.transport = transport
        self.circuitBreaker = circuitBreaker
        self.decoder = JSONDecoder()
    }

    public var isCircuitOpen: Bool {
        circuitBreaker.isOpen()
    }

    public func resetCircuitBreaker() {
        circuitBreaker.reset()
    }

    public func checkHealth(
        baseURL: URL,
        token: String,
        transportMode: SyncHubTransportMode = .auto
    ) async throws -> (health: SyncHubHealth, latencyMs: Int) {
        let req = try buildRequest(
            baseURL: baseURL,
            path: "v1/health",
            method: "GET",
            token: token,
            timeout: Self.fastTimeoutSeconds
        )
        let started = Date()
        let (data, http) = try await perform(req, transportMode: transportMode, bypassCircuit: true)
        let latencyMs = max(0, Int((Date().timeIntervalSince(started) * 1000.0).rounded()))
        try validateHTTP(http, data: data)
        circuitBreaker.recordSuccess()
        do {
            let health = try decoder.decode(SyncHubHealth.self, from: data)
            return (health, latencyMs)
        } catch {
            throw SyncHubError.decodingFailed("v1/health: \(error.localizedDescription)")
        }
    }

    public func fetchSnapshot(
        baseURL: URL,
        token: String,
        etag: String?,
        transportMode: SyncHubTransportMode = .auto
    ) async throws -> SyncHubSnapshotFetchResult {
        var req = try buildRequest(
            baseURL: baseURL,
            path: "v1/snapshot",
            method: "GET",
            token: token,
            timeout: Self.fastTimeoutSeconds
        )
        if let etag, !etag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let started = Date()
        let (data, http) = try await perform(req, transportMode: transportMode, bypassCircuit: false)
        let latencyMs = max(0, Int((Date().timeIntervalSince(started) * 1000.0).rounded()))
        let responseETag = http.value(forHTTPHeaderField: "ETag") ?? etag
        if http.statusCode == 304 {
            circuitBreaker.recordSuccess()
            return .notModified(etag: responseETag)
        }
        try validateHTTP(http, data: data)
        circuitBreaker.recordSuccess()
        do {
            let snapshot = try decoder.decode(SyncHubSnapshot.self, from: data)
            return .snapshot(snapshot, etag: responseETag, latencyMs: latencyMs)
        } catch {
            throw SyncHubError.decodingFailed("v1/snapshot: \(error.localizedDescription)")
        }
    }

    public func triggerRefresh(
        baseURL: URL,
        token: String,
        transportMode: SyncHubTransportMode = .auto
    ) async throws -> (snapshot: SyncHubSnapshot, etag: String?, latencyMs: Int) {
        let req = try buildRequest(
            baseURL: baseURL,
            path: "v1/refresh",
            method: "POST",
            token: token,
            timeout: Self.refreshTimeoutSeconds
        )
        let started = Date()
        let (data, http) = try await perform(req, transportMode: transportMode, bypassCircuit: true)
        let latencyMs = max(0, Int((Date().timeIntervalSince(started) * 1000.0).rounded()))
        try validateHTTP(http, data: data)
        circuitBreaker.recordSuccess()
        let responseETag = http.value(forHTTPHeaderField: "ETag")
        do {
            let snapshot = try decoder.decode(SyncHubSnapshot.self, from: data)
            return (snapshot, responseETag, latencyMs)
        } catch {
            throw SyncHubError.decodingFailed("v1/refresh: \(error.localizedDescription)")
        }
    }

    public func fetchChanges(
        baseURL: URL,
        token: String,
        limit: Int = 200,
        transportMode: SyncHubTransportMode = .auto
    ) async throws -> [GradeChangeEvent] {
        let clampedLimit = max(1, min(500, limit))
        let req = try buildRequest(
            baseURL: baseURL,
            path: "v1/changes",
            queryItems: [URLQueryItem(name: "limit", value: String(clampedLimit))],
            method: "GET",
            token: token,
            timeout: Self.fastTimeoutSeconds
        )
        let (data, http) = try await perform(req, transportMode: transportMode, bypassCircuit: false)
        try validateHTTP(http, data: data)
        circuitBreaker.recordSuccess()
        do {
            let env = try decoder.decode(SyncHubChangesEnvelope.self, from: data)
            return env.gradeChanges.map { $0.toGradeChangeEvent() }
        } catch {
            throw SyncHubError.decodingFailed("v1/changes: \(error.localizedDescription)")
        }
    }

    private func buildRequest(
        baseURL: URL,
        path: String,
        queryItems: [URLQueryItem]? = nil,
        method: String,
        token: String,
        timeout: TimeInterval
    ) throws -> URLRequest {
        let cleanedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedToken.isEmpty else {
            throw SyncHubError.notConfigured
        }
        let endpoint = baseURL.appendingPathComponent(path)
        var finalURL = endpoint
        if let queryItems, !queryItems.isEmpty {
            guard var comps = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
                throw SyncHubError.invalidURL(endpoint.absoluteString)
            }
            comps.queryItems = queryItems
            guard let built = comps.url else {
                throw SyncHubError.invalidURL(endpoint.absoluteString)
            }
            finalURL = built
        }
        var req = URLRequest(url: finalURL)
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = timeout
        req.setValue("Bearer \(cleanedToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        return req
    }

    private func perform(
        _ request: URLRequest,
        transportMode: SyncHubTransportMode,
        bypassCircuit: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        if transportMode == .directOnly {
            throw SyncHubError.notConfigured
        }
        if transportMode == .auto, !bypassCircuit, circuitBreaker.isOpen() {
            throw SyncHubError.circuitOpen
        }
        do {
            let (data, http) = try await transport.perform(request)
            if http.statusCode >= 500, transportMode == .auto {
                circuitBreaker.recordFailure()
            }
            return (data, http)
        } catch let err as SyncHubError {
            if case .transport = err, transportMode == .auto {
                circuitBreaker.recordFailure()
            }
            throw err
        } catch {
            if transportMode == .auto {
                circuitBreaker.recordFailure()
            }
            throw SyncHubError.transport(error.localizedDescription)
        }
    }

    private func validateHTTP(_ http: HTTPURLResponse, data: Data) throws {
        if http.statusCode == 401 || http.statusCode == 403 {
            throw SyncHubError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8)
            throw SyncHubError.httpStatus(http.statusCode, text?.prefix(200).description)
        }
    }
}

// MARK: - Sync Hub Proxy Transport & Runtime Router

private struct SyncHubProxyRequestPayload: Encodable, Sendable {
    let method: String
    let url: String
    let headers: [String: String]
    let bodyBase64: String?
    let useServerSession: Bool

    enum CodingKeys: String, CodingKey {
        case method, url, headers
        case bodyBase64 = "body_base64"
        case useServerSession = "use_server_session"
    }
}

private struct SyncHubProxyResponsePayload: Decodable, Sendable {
    let status: Int
    let headers: [String: String]?
    let bodyBase64: String?

    enum CodingKeys: String, CodingKey {
        case status, headers
        case bodyBase64 = "body_base64"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.status = (try? c.decode(FlexibleInt.self, forKey: .status).value) ?? 502
        self.headers = try? c.decodeIfPresent([String: String].self, forKey: .headers)
        self.bodyBase64 = try c.decodeIfPresent(String.self, forKey: .bodyBase64)
    }
}

/// Forwards portal requests (`dnevnik2.petersburgedu.ru` / `esa.petersburgedu.ru`) through `POST <hub>/v1/proxy`.
/// - In `.auto` mode: uses `SyncHubCircuitBreaker` (skips unreachable VPS in 0ms for 120s and falls back to `directTransport`).
/// - In `.syncHubOnly` mode: NEVER falls back to direct `dnevnik2` (avoids 20s dead timeout under VPN); surfaces Sync Hub error immediately.
public final class SyncHubProxyTransport: DiaryHTTPTransport, @unchecked Sendable {
    public static let proxyTimeoutSeconds: TimeInterval = 12

    private static let allowedHosts: Set<String> = [
        "dnevnik2.petersburgedu.ru",
        "esa.petersburgedu.ru"
    ]

    private let baseURL: URL
    private let token: String
    private let useServerSession: Bool
    private let transportMode: SyncHubTransportMode
    private let circuitBreaker: SyncHubCircuitBreaker
    private let hubTransport: any DiaryHTTPTransport
    private let directTransport: any DiaryHTTPTransport

    public init(
        baseURL: URL,
        token: String,
        useServerSession: Bool = true,
        transportMode: SyncHubTransportMode = .auto,
        circuitBreaker: SyncHubCircuitBreaker = SyncHubCircuitBreaker(),
        hubTransport: any DiaryHTTPTransport,
        directTransport: any DiaryHTTPTransport
    ) {
        self.baseURL = baseURL
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.useServerSession = useServerSession
        self.transportMode = transportMode
        self.circuitBreaker = circuitBreaker
        self.hubTransport = hubTransport
        self.directTransport = directTransport
    }

    public convenience init(
        baseURL: URL,
        token: String,
        useServerSession: Bool = true,
        transportMode: SyncHubTransportMode = .auto,
        circuitBreaker: SyncHubCircuitBreaker = SyncHubCircuitBreaker(),
        hubSession: URLSession? = nil,
        directSession: URLSession? = nil
    ) {
        let resolvedHubSession: URLSession
        if let hubSession {
            resolvedHubSession = hubSession
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.httpShouldSetCookies = false
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.urlCache = nil
            cfg.httpMaximumConnectionsPerHost = 6
            cfg.timeoutIntervalForRequest = Self.proxyTimeoutSeconds
            cfg.timeoutIntervalForResource = 25
            resolvedHubSession = URLSession(configuration: cfg)
        }
        let resolvedDirectSession: URLSession
        if let directSession {
            resolvedDirectSession = directSession
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.httpShouldSetCookies = false
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.urlCache = nil
            cfg.httpMaximumConnectionsPerHost = 6
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 45
            resolvedDirectSession = URLSession(configuration: cfg)
        }
        self.init(
            baseURL: baseURL,
            token: token,
            useServerSession: useServerSession,
            transportMode: transportMode,
            circuitBreaker: circuitBreaker,
            hubTransport: URLSessionDiaryTransport(session: resolvedHubSession),
            directTransport: URLSessionDiaryTransport(session: resolvedDirectSession)
        )
    }

    public var isCircuitOpen: Bool {
        circuitBreaker.isOpen()
    }

    public func resetCircuitBreaker() {
        circuitBreaker.reset()
    }

    public func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let targetURL = request.url,
              let host = targetURL.host?.lowercased(),
              Self.allowedHosts.contains(host),
              !token.isEmpty else {
            return try await directTransport.perform(request)
        }

        if transportMode == .directOnly {
            return try await directTransport.perform(request)
        }

        if transportMode == .auto, circuitBreaker.isOpen() {
            return try await directTransport.perform(request)
        }

        let proxyEndpoint = baseURL.appendingPathComponent("v1/proxy")
        var forwardedHeaders: [String: String] = [:]
        for (key, value) in request.allHTTPHeaderFields ?? [:] {
            let low = key.lowercased()
            if low == "host" || low == "content-length" || low == "authorization" {
                continue
            }
            if useServerSession && (low == "cookie" || low == "x-jwt-token") {
                continue
            }
            forwardedHeaders[key] = value
        }

        let payload = SyncHubProxyRequestPayload(
            method: (request.httpMethod ?? "GET").uppercased(),
            url: targetURL.absoluteString,
            headers: forwardedHeaders,
            bodyBase64: request.httpBody?.base64EncodedString(),
            useServerSession: useServerSession
        )

        var proxyReq = URLRequest(url: proxyEndpoint)
        proxyReq.httpMethod = "POST"
        proxyReq.cachePolicy = .reloadIgnoringLocalCacheData
        proxyReq.timeoutInterval = Self.proxyTimeoutSeconds
        proxyReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        proxyReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        proxyReq.setValue("application/json", forHTTPHeaderField: "Accept")
        proxyReq.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        proxyReq.httpBody = try JSONEncoder().encode(payload)

        let hubData: Data
        let hubHTTP: HTTPURLResponse
        do {
            (hubData, hubHTTP) = try await hubTransport.perform(proxyReq)
        } catch {
            if transportMode == .syncHubOnly {
                throw SyncHubError.transport(error.localizedDescription)
            }
            circuitBreaker.recordFailure()
            return try await directTransport.perform(request)
        }

        if hubHTTP.statusCode == 401 {
            throw SyncHubError.unauthorized
        }
        if hubHTTP.statusCode >= 500 || !(200...299).contains(hubHTTP.statusCode) {
            if transportMode == .syncHubOnly {
                let text = String(data: hubData, encoding: .utf8)
                throw SyncHubError.httpStatus(hubHTTP.statusCode, text?.prefix(200).description)
            }
            circuitBreaker.recordFailure()
            return try await directTransport.perform(request)
        }

        guard let decoded = try? JSONDecoder().decode(SyncHubProxyResponsePayload.self, from: hubData) else {
            if transportMode == .syncHubOnly {
                throw SyncHubError.decodingFailed("v1/proxy")
            }
            circuitBreaker.recordFailure()
            return try await directTransport.perform(request)
        }

        let bodyData: Data
        if let b64 = decoded.bodyBase64, !b64.isEmpty {
            guard let raw = Data(base64Encoded: b64) else {
                if transportMode == .syncHubOnly {
                    throw SyncHubError.decodingFailed("v1/proxy body_base64")
                }
                return try await directTransport.perform(request)
            }
            bodyData = raw
        } else {
            bodyData = Data()
        }

        let responseHeaders = decoded.headers ?? [:]
        guard let reconstructed = HTTPURLResponse(
            url: targetURL,
            statusCode: decoded.status,
            httpVersion: "HTTP/1.1",
            headerFields: responseHeaders
        ) else {
            if transportMode == .syncHubOnly {
                throw SyncHubError.decodingFailed("v1/proxy HTTPURLResponse")
            }
            return try await directTransport.perform(request)
        }
        circuitBreaker.recordSuccess()
        return (bodyData, reconstructed)
    }
}

/// Thread-safe dynamic transport router allowing `DiaryAPIClient` to toggle Sync Hub proxying at runtime.
public final class RoutedDiaryHTTPTransport: DiaryHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let directTransport: any DiaryHTTPTransport
    private let hubTransport: any DiaryHTTPTransport
    private let circuitBreaker: SyncHubCircuitBreaker
    private var proxyTransport: SyncHubProxyTransport?
    private var serverSessionActive: Bool = false
    private var activeTransportMode: SyncHubTransportMode = .auto

    public init(
        directTransport: any DiaryHTTPTransport,
        hubTransport: (any DiaryHTTPTransport)? = nil,
        circuitBreaker: SyncHubCircuitBreaker = SyncHubCircuitBreaker()
    ) {
        self.directTransport = directTransport
        self.hubTransport = hubTransport ?? directTransport
        self.circuitBreaker = circuitBreaker
    }

    public convenience init(
        session: URLSession? = nil,
        circuitBreaker: SyncHubCircuitBreaker = SyncHubCircuitBreaker()
    ) {
        let resolvedSession: URLSession
        if let session {
            resolvedSession = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.httpShouldSetCookies = false
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.urlCache = nil
            cfg.httpMaximumConnectionsPerHost = 6
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 45
            resolvedSession = URLSession(configuration: cfg)
        }
        let base = URLSessionDiaryTransport(session: resolvedSession)
        self.init(directTransport: base, hubTransport: base, circuitBreaker: circuitBreaker)
    }

    public var isCircuitOpen: Bool {
        circuitBreaker.isOpen()
    }

    public func resetCircuitBreaker() {
        circuitBreaker.reset()
    }

    public var isProxyingWithServerSession: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard proxyTransport != nil && serverSessionActive else { return false }
        if activeTransportMode == .auto && circuitBreaker.isOpen() {
            return false
        }
        return true
    }

    public var isProxyEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return proxyTransport != nil
    }

    public func configureSyncHub(
        config: SyncHubConfig,
        token: String?,
        useServerSession: Bool = true
    ) {
        lock.lock()
        defer { lock.unlock() }
        let cleanedToken = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.activeTransportMode = config.transportMode
        if config.isEnabled,
           config.transportMode != .directOnly,
           config.proxyInteractiveRequests,
           let baseURL = config.normalizedBaseURL,
           !cleanedToken.isEmpty {
            self.proxyTransport = SyncHubProxyTransport(
                baseURL: baseURL,
                token: cleanedToken,
                useServerSession: useServerSession,
                transportMode: config.transportMode,
                circuitBreaker: circuitBreaker,
                hubTransport: hubTransport,
                directTransport: directTransport
            )
            self.serverSessionActive = useServerSession
        } else {
            self.proxyTransport = nil
            self.serverSessionActive = false
        }
    }

    public func disableProxy() {
        lock.lock()
        defer { lock.unlock() }
        self.proxyTransport = nil
        self.serverSessionActive = false
        self.activeTransportMode = .directOnly
    }

    private func activeTransport() -> any DiaryHTTPTransport {
        lock.lock()
        defer { lock.unlock() }
        return proxyTransport ?? directTransport
    }

    public func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let active = activeTransport()
        return try await active.perform(request)
    }
}
