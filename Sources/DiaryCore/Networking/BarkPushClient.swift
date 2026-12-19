import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Priority level understood by Bark (`POST /push` -> `level`).
public enum BarkNotificationLevel: String, CaseIterable, Codable, Identifiable, Sendable {
    case timeSensitive = "timeSensitive"
    case active = "active"
    case passive = "passive"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .timeSensitive: return "Срочно"
        case .active: return "Обычно"
        case .passive: return "Тихо"
        }
    }

    public var subtitle: String {
        switch self {
        case .timeSensitive: return "Поверх фокусирования (timeSensitive)"
        case .active: return "Стандартное уведомление iOS"
        case .passive: return "Без пробуждения экрана"
        }
    }
}

/// Controls how in-app detected events are routed between Bark (APNs) and local iOS notifications.
public enum BarkDeliveryMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case barkWithLocalFallback = "bark_fallback"
    case barkAndLocal = "bark_and_local"
    case localOnly = "local_only"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .barkWithLocalFallback: return "Bark (резерв iOS)"
        case .barkAndLocal: return "Bark + локальные"
        case .localOnly: return "Только локальные"
        }
    }

    public var summary: String {
        switch self {
        case .barkWithLocalFallback: return "Пуш уходит в Bark; при сбое сети сработает локальное уведомление."
        case .barkAndLocal: return "Дублировать события в Bark и в локальный центр уведомлений."
        case .localOnly: return "Не отправлять из приложения в Bark (только серверный релей и локальные)."
        }
    }
}

/// User configuration for Bark push delivery (App Store id1403753865 / Finb/Bark).
public struct BarkConfiguration: Codable, Equatable, Sendable {
    public static let defaultServerURL = "https://api.day.app"
    public static let defaultIconURL = "https://raw.githubusercontent.com/klanva/PaperlessDiary-iOS/diary/ios-2.4-bark/App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
    public static let defaultGroup = "Дневник"
    public static let appStoreURL = URL(string: "https://apps.apple.com/app/id1403753865")!

    public var isEnabled: Bool
    public var serverURL: String
    public var deviceKey: String
    public var iconURL: String
    public var group: String
    public var level: BarkNotificationLevel
    public var sound: String
    public var deliveryMode: BarkDeliveryMode

    public init(
        isEnabled: Bool = false,
        serverURL: String = BarkConfiguration.defaultServerURL,
        deviceKey: String = "",
        iconURL: String = BarkConfiguration.defaultIconURL,
        group: String = BarkConfiguration.defaultGroup,
        level: BarkNotificationLevel = .timeSensitive,
        sound: String = "",
        deliveryMode: BarkDeliveryMode = .barkWithLocalFallback
    ) {
        self.isEnabled = isEnabled
        self.serverURL = serverURL
        self.deviceKey = deviceKey
        self.iconURL = iconURL
        self.group = group
        self.level = level
        self.sound = sound
        self.deliveryMode = deliveryMode
    }

    public var trimmedDeviceKey: String {
        deviceKey.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    public var trimmedGroup: String {
        let cleaned = group.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? Self.defaultGroup : cleaned
    }

    public var trimmedIconURL: String? {
        let cleaned = iconURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              let url = URL(string: cleaned),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host?.isEmpty == false else {
            return nil
        }
        return cleaned
    }

    public var trimmedSound: String? {
        let cleaned = sound.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    public var normalizedServerURL: URL? {
        Self.normalizeServerURL(serverURL)
    }

    public var pushEndpointURL: URL? {
        normalizedServerURL?.appendingPathComponent("push")
    }

    /// True when Bark is enabled with a valid endpoint and device key.
    public var isConfigured: Bool {
        isEnabled && !trimmedDeviceKey.isEmpty && pushEndpointURL != nil
    }

    /// True when the iOS app itself should send detected events to Bark.
    public var shouldSendFromApp: Bool {
        isConfigured && deliveryMode != .localOnly
    }

    /// Normalizes a server address like `api.day.app` or `https://bark.example.com/` into a clean base URL.
    public static func normalizeServerURL(_ raw: String) -> URL? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if !cleaned.contains("://") {
            cleaned = "https://" + cleaned
        }
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        if cleaned.lowercased().hasSuffix("/push") {
            cleaned = String(cleaned.dropLast(5))
            while cleaned.hasSuffix("/") {
                cleaned.removeLast()
            }
        }
        guard let url = URL(string: cleaned),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    /// Parses either a raw Bark device key (`AbCdEf123`) or a full URL copied from the Bark app
    /// (e.g. `https://api.day.app/AbCdEf123/` or `https://bark.myhost.ru:8080/AbCdEf123/Hello`).
    public static func parsePastedDestination(_ raw: String) -> (serverURL: String?, deviceKey: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, "") }

        if trimmed.contains("://"), let components = URLComponents(string: trimmed),
           let scheme = components.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           let host = components.host, !host.isEmpty {
            var base = "\(scheme)://\(host)"
            if let port = components.port {
                base += ":\(port)"
            }
            let segments = components.path
                .split(separator: "/")
                .map(String.init)
                .filter { !$0.isEmpty }

            if let first = segments.first, first.lowercased() != "push" {
                return (base, first)
            }
            return (base, "")
        }

        // Handle bare host/key like `api.day.app/MyKey/`
        if trimmed.contains("/") {
            let parts = trimmed.split(separator: "/").map(String.init).filter { !$0.isEmpty }
            if parts.count >= 2, parts[0].contains(".") {
                let server = "https://\(parts[0])"
                let key = parts[1].lowercased() == "push" ? "" : parts[1]
                return (server, key)
            }
            if let first = parts.first {
                return (nil, first)
            }
        }

        return (nil, trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }
}

/// Official Bark `POST /push` JSON payload.
public struct BarkPushPayload: Codable, Equatable, Sendable {
    public let deviceKey: String
    public let title: String
    public let subtitle: String?
    public let body: String
    public let icon: String?
    public let url: String?
    public let level: String
    public let group: String
    public let sound: String?
    public let isArchive: Int

    enum CodingKeys: String, CodingKey {
        case deviceKey = "device_key"
        case title
        case subtitle
        case body
        case icon
        case url
        case level
        case group
        case sound
        case isArchive
    }

    public init(
        deviceKey: String,
        title: String,
        subtitle: String? = nil,
        body: String,
        icon: String? = nil,
        url: String? = nil,
        level: String = BarkNotificationLevel.timeSensitive.rawValue,
        group: String = BarkConfiguration.defaultGroup,
        sound: String? = nil,
        isArchive: Int = 1
    ) {
        self.deviceKey = deviceKey
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.icon = icon
        self.url = url
        self.level = level
        self.group = group
        self.sound = sound
        self.isArchive = isArchive
    }

    public static func from(
        _ payload: DiaryNotificationPayload,
        config: BarkConfiguration
    ) -> BarkPushPayload {
        let subtitle = payload.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveLevel: BarkNotificationLevel = payload.isTimeSensitive && config.level == .passive
            ? .active
            : config.level
        return BarkPushPayload(
            deviceKey: config.trimmedDeviceKey,
            title: payload.title,
            subtitle: (subtitle?.isEmpty == false) ? subtitle : nil,
            body: payload.body,
            icon: config.trimmedIconURL,
            url: payload.deepLink,
            level: effectiveLevel.rawValue,
            group: config.trimmedGroup,
            sound: config.trimmedSound,
            isArchive: 1
        )
    }

    public static func sampleTest(config: BarkConfiguration) -> BarkPushPayload {
        BarkPushPayload(
            deviceKey: config.trimmedDeviceKey,
            title: "Новая оценка: Физика",
            subtitle: "Проверка Bark · Контрольная",
            body: "5 за контрольную — средний балл 4,68. Нажмите, чтобы открыть оценки.",
            icon: config.trimmedIconURL,
            url: "paperlessdiary://grades",
            level: config.level.rawValue,
            group: config.trimmedGroup,
            sound: config.trimmedSound,
            isArchive: 1
        )
    }
}

public enum BarkPushError: LocalizedError, Equatable, Sendable {
    case notConfigured
    case invalidServerURL
    case invalidResponse
    case serverRejected(code: Int, message: String)
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Укажите ключ устройства Bark."
        case .invalidServerURL:
            return "Проверьте адрес сервера Bark (например, https://api.day.app)."
        case .invalidResponse:
            return "Сервер Bark вернул неожиданный ответ."
        case .serverRejected(let code, let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Сервер Bark отклонил запрос (код \(code))." : "Bark (\(code)): \(trimmed)"
        case .transport(let detail):
            return "Нет связи с сервером Bark: \(detail)"
        }
    }
}

private struct BarkAPIResponse: Decodable {
    let code: Int?
    let message: String?
}

/// Injectable HTTP transport for deterministic testing across macOS and Linux.
public protocol BarkHTTPTransport: Sendable {
    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

private struct URLSessionBarkTransport: BarkHTTPTransport {
    let session: URLSession

    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BarkPushError.invalidResponse
        }
        return (data, http)
    }
}

/// Async HTTP client for Finb/Bark (`POST <server>/push`).
public struct BarkPushClient: Sendable {
    private let transport: any BarkHTTPTransport

    public init(transport: any BarkHTTPTransport) {
        self.transport = transport
    }

    public init(session: URLSession? = nil) {
        let resolvedSession: URLSession
        if let session {
            resolvedSession = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 12
            cfg.timeoutIntervalForResource = 20
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            resolvedSession = URLSession(configuration: cfg)
        }
        self.transport = URLSessionBarkTransport(session: resolvedSession)
    }

    public func send(_ payload: BarkPushPayload, to endpoint: URL) async throws {
        guard !payload.deviceKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BarkPushError.notConfigured
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(payload)

        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await transport.perform(request)
        } catch let err as BarkPushError {
            throw err
        } catch {
            throw BarkPushError.transport(error.localizedDescription)
        }

        let decoded = try? JSONDecoder().decode(BarkAPIResponse.self, from: data)
        if !(200...299).contains(http.statusCode) {
            throw BarkPushError.serverRejected(
                code: decoded?.code ?? http.statusCode,
                message: decoded?.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            )
        }

        if let apiCode = decoded?.code, apiCode != 200 {
            throw BarkPushError.serverRejected(
                code: apiCode,
                message: decoded?.message ?? ""
            )
        }
    }

    public func send(_ notification: DiaryNotificationPayload, config: BarkConfiguration) async throws {
        guard !config.trimmedDeviceKey.isEmpty else {
            throw BarkPushError.notConfigured
        }
        guard let endpoint = config.pushEndpointURL else {
            throw BarkPushError.invalidServerURL
        }
        let payload = BarkPushPayload.from(notification, config: config)
        try await send(payload, to: endpoint)
    }

    public func sendTest(config: BarkConfiguration) async throws {
        guard !config.trimmedDeviceKey.isEmpty else {
            throw BarkPushError.notConfigured
        }
        guard let endpoint = config.pushEndpointURL else {
            throw BarkPushError.invalidServerURL
        }
        let payload = BarkPushPayload.sampleTest(config: config)
        try await send(payload, to: endpoint)
    }
}

/// Generates ready-to-paste configuration files and commands for the self-hosted Linux Bark relay.
public enum BarkRelayConfigBuilder {
    public static let quickInstallCommand = """
    git clone -b diary/ios-2.4-bark --depth 1 https://github.com/klanva/PaperlessDiary-iOS.git ~/paperlessdiary-bark && cd ~/paperlessdiary-bark/server/paperlessdiary-bark-relay && bash install.sh
    """

    public static func envFile(
        config: BarkConfiguration,
        educationId: Int? = nil,
        cutoff: Double = GradeThresholds.defaultCutoff,
        useWeights: Bool = true,
        lowBalanceRub: Int = 200,
        notifyGrades: Bool = true,
        notifyGateway: Bool = true,
        notifyLowBalance: Bool = true,
        credentials: SessionCredentials? = nil
    ) -> String {
        let server = config.normalizedServerURL?.absoluteString ?? BarkConfiguration.defaultServerURL
        let key = config.trimmedDeviceKey.isEmpty ? "PASTE_YOUR_BARK_DEVICE_KEY" : config.trimmedDeviceKey
        let icon = config.trimmedIconURL ?? BarkConfiguration.defaultIconURL
        let group = config.trimmedGroup
        let cutoffFormatted = String(format: "%.2f", GradeThresholds(cutoff: cutoff).cutoff)

        var lines: [String] = [
            "# PaperlessDiary-iOS -> Bark 24/7 Relay (.env)",
            "BARK_SERVER_URL=\(server)",
            "BARK_DEVICE_KEY=\(key)",
            "BARK_LEVEL=\(config.level.rawValue)",
            "BARK_GROUP=\(group)",
            "BARK_ICON_URL=\(icon)",
        ]
        if let sound = config.trimmedSound {
            lines.append("BARK_SOUND=\(sound)")
        }
        lines.append("")
        lines.append("# Авторизация dnevnik2.petersburgedu.ru (выберите почту+пароль ИЛИ сессию из приложения)")
        if let creds = credentials, !creds.jwtToken.isEmpty {
            lines.append("DIARY_JWT_TOKEN=\(creds.jwtToken)")
            if let sso = creds.ssoKey, !sso.isEmpty {
                lines.append("DIARY_SSO_KEY=\(sso)")
            } else {
                lines.append("# DIARY_SSO_KEY=")
            }
            lines.append("# DIARY_EMAIL=")
            lines.append("# DIARY_PASSWORD=")
        } else {
            lines.append("DIARY_EMAIL=your_email@example.com")
            lines.append("DIARY_PASSWORD=your_password")
            lines.append("# DIARY_JWT_TOKEN=")
            lines.append("# DIARY_SSO_KEY=")
        }
        lines.append("")
        if let educationId, educationId > 0 {
            lines.append("DIARY_EDUCATION_ID=\(educationId)")
        } else {
            lines.append("# DIARY_EDUCATION_ID=")
        }
        lines.append("GRADE_CUTOFF=\(cutoffFormatted)")
        lines.append("USE_WEIGHTS=\(useWeights ? "1" : "0")")
        lines.append("LOW_BALANCE_RUB=\(lowBalanceRub)")
        lines.append("NOTIFY_GRADES=\(notifyGrades ? "1" : "0")")
        lines.append("NOTIFY_GATEWAY=\(notifyGateway ? "1" : "0")")
        lines.append("NOTIFY_LOW_BALANCE=\(notifyLowBalance ? "1" : "0")")
        lines.append("POLL_SCHOOL_SECONDS=120")
        lines.append("POLL_OFFHOURS_SECONDS=900")
        return lines.joined(separator: "\n") + "\n"
    }
}
