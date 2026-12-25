import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

public struct SessionCredentials: Codable, Equatable, Sendable {
    public var jwtToken: String
    public var ssoKey: String?
    public var extraCookies: [String: String]
    /// ESA-scoped cookies (`esa.petersburgedu.ru`) kept isolated from `dnevnik2` cookies for clean silent SSO refresh.
    public var esaCookies: [String: String]?

    public init(
        jwtToken: String,
        ssoKey: String? = nil,
        extraCookies: [String: String] = [:],
        esaCookies: [String: String]? = nil
    ) {
        self.jwtToken = jwtToken
        self.ssoKey = ssoKey
        self.extraCookies = extraCookies
        self.esaCookies = esaCookies
    }
}

/// Injectable async HTTP transport shared by `SessionTokenManager` and `DiaryAPIClient`.
public protocol DiaryHTTPTransport: Sendable {
    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionDiaryTransport: DiaryHTTPTransport {
    let session: URLSession

    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DiaryAPIError.transport("Неизвестный ответ сервера")
        }
        return (data, http)
    }
}

public protocol TokenStorage: Sendable {
    func load() -> SessionCredentials?
    func save(_ credentials: SessionCredentials)
    func clear()
}

public final class InMemoryTokenStorage: TokenStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var current: SessionCredentials?

    public init(initial: SessionCredentials? = nil) {
        self.current = initial
    }

    public func load() -> SessionCredentials? {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    public func save(_ credentials: SessionCredentials) {
        lock.lock()
        defer { lock.unlock() }
        current = credentials
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        current = nil
    }
}

#if canImport(Security)
public final class KeychainTokenStorage: TokenStorage, @unchecked Sendable {
    private let service: String
    private let account: String

    public init(
        service: String = "com.andrewbpc.paperlessdiary.auth",
        account: String = "session_credentials_v1"
    ) {
        self.service = service
        self.account = account
    }

    public func load() -> SessionCredentials? {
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
        return try? JSONDecoder().decode(SessionCredentials.self, from: data)
    }

    public func save(_ credentials: SessionCredentials) {
        guard let data = try? JSONEncoder().encode(credentials) else { return }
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

public struct JWTClaims: Equatable, Sendable {
    public let subject: String?
    public let issuer: String?
    public let expiresAt: Date?

    public func isExpired(at now: Date = Date(), leewaySeconds: TimeInterval = 300) -> Bool {
        guard let exp = expiresAt else {
            return false
        }
        return now.addingTimeInterval(leewaySeconds) >= exp
    }
}

/// Parses JWT payload claims without forcing external dependencies.
public enum JWTInspector {
    public static func decodeClaims(from token: String) -> JWTClaims? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 {
            b64.append(String(repeating: "=", count: 4 - rem))
        }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let sub = json["sub"].map { String(describing: $0) }
        let iss = json["iss"] as? String
        var expDate: Date?
        if let expNum = json["exp"] as? TimeInterval {
            expDate = Date(timeIntervalSince1970: expNum)
        } else if let expInt = json["exp"] as? Int {
            expDate = Date(timeIntervalSince1970: TimeInterval(expInt))
        }
        return JWTClaims(subject: sub, issuer: iss, expiresAt: expDate)
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Single-flight session & JWT manager matching `SessionTokens` + `TokenFixer`
/// with strict per-host cookie isolation during silent ESA SSO refresh.
public actor SessionTokenManager {
    private let storage: TokenStorage
    private let transport: any DiaryHTTPTransport
    private var credentials: SessionCredentials?
    private var inflightRefresh: Task<String?, Never>?
    private var lastRefreshFailureAt: Date?
    private let failureCooldown: TimeInterval = 30

    private static let ssoKeyURL = URL(
        string: "https://dnevnik2.petersburgedu.ru/api/journal/esa/sso-key-url?p_redirect_url=https://dnevnik2.petersburgedu.ru"
    )!

    public init(storage: TokenStorage, session: URLSession? = nil) {
        self.storage = storage
        self.credentials = storage.load()
        let resolvedSession: URLSession
        if let session {
            resolvedSession = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldSetCookies = false
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.urlCache = nil
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 30
            resolvedSession = URLSession(configuration: cfg, delegate: NoRedirectDelegate(), delegateQueue: nil)
        }
        self.transport = URLSessionDiaryTransport(session: resolvedSession)
    }

    public init(storage: TokenStorage, transport: any DiaryHTTPTransport) {
        self.storage = storage
        self.credentials = storage.load()
        self.transport = transport
    }

    public func hasSession() -> Bool {
        guard let token = credentials?.jwtToken.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !token.isEmpty
    }

    public func currentToken() -> String? {
        credentials?.jwtToken
    }

    public func currentCredentials() -> SessionCredentials? {
        credentials
    }

    public func saveCredentials(_ newCreds: SessionCredentials) {
        var cleaned = newCreds
        let trimmed = cleaned.jwtToken.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.jwtToken = trimmed.removingPercentEncoding ?? trimmed
        self.credentials = cleaned
        self.lastRefreshFailureAt = nil
        storage.save(cleaned)
    }

    public func isCurrentTokenExpired(leewaySeconds: TimeInterval = 0) -> Bool {
        guard let token = credentials?.jwtToken, !token.isEmpty else { return true }
        guard let claims = JWTInspector.decodeClaims(from: token) else { return false }
        return claims.isExpired(at: Date(), leewaySeconds: leewaySeconds)
    }

    public func updateToken(
        _ jwtToken: String,
        ssoKey: String? = nil,
        extraCookies: [String: String] = [:],
        esaCookies: [String: String]? = nil
    ) {
        var existing = credentials ?? SessionCredentials(jwtToken: jwtToken)
        let trimmed = jwtToken.trimmingCharacters(in: .whitespacesAndNewlines)
        existing.jwtToken = trimmed.removingPercentEncoding ?? trimmed
        if let ssoKey, !ssoKey.isEmpty {
            existing.ssoKey = ssoKey
        }
        for (k, v) in extraCookies where !v.isEmpty {
            existing.extraCookies[k] = v
        }
        if let esaCookies {
            existing.esaCookies = esaCookies
        }
        saveCredentials(existing)
    }

    /// Captures any silently rotated `Set-Cookie` / `X-JWT-Token` headers returned by authenticated `dnevnik2` API calls.
    public func absorbResponseCookies(from http: HTTPURLResponse) {
        guard var current = credentials else { return }
        var rotated: [String: String] = [:]
        Self.absorbSetCookies(from: http, into: &rotated)
        if let hdrToken = http.value(forHTTPHeaderField: "X-JWT-Token")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !hdrToken.isEmpty {
            rotated["X-JWT-Token"] = hdrToken
        }
        guard !rotated.isEmpty else { return }

        var changed = false
        if let candidate = rotated["X-JWT-Token"], Self.isFreshJWT(candidate, current: current.jwtToken) {
            let clean = candidate.removingPercentEncoding ?? candidate
            current.jwtToken = clean
            current.extraCookies["X-JWT-Token"] = clean
            changed = true
        }
        if let newSSO = rotated["sso-key"], !newSSO.isEmpty, newSSO != current.ssoKey {
            current.ssoKey = newSSO
            var esa = current.esaCookies ?? [:]
            esa["sso-key"] = newSSO
            current.esaCookies = esa
            changed = true
        }
        for (key, value) in rotated where !value.isEmpty {
            if key.caseInsensitiveCompare("X-JWT-Token") == .orderedSame { continue }
            if current.extraCookies[key] != value {
                current.extraCookies[key] = value
                changed = true
            }
        }
        if changed {
            saveCredentials(current)
        }
    }

    public func logout() {
        inflightRefresh?.cancel()
        inflightRefresh = nil
        credentials = nil
        lastRefreshFailureAt = nil
        storage.clear()
    }

    public func cookieHeaderValue() -> String? {
        guard let creds = credentials, !creds.jwtToken.isEmpty else {
            return nil
        }
        var pairs: [String] = []
        let encodedJWT = Self.safeCookieValue(creds.jwtToken)
        pairs.append("X-JWT-Token=\(encodedJWT)")
        if let sso = creds.ssoKey, !sso.isEmpty {
            pairs.append("sso-key=\(Self.safeCookieValue(sso))")
        }
        for (key, val) in creds.extraCookies.sorted(by: { $0.key < $1.key }) {
            if key.caseInsensitiveCompare("X-JWT-Token") == .orderedSame ||
                key.caseInsensitiveCompare("sso-key") == .orderedSame {
                continue
            }
            pairs.append("\(key)=\(Self.safeCookieValue(val))")
        }
        return pairs.joined(separator: "; ")
    }

    /// Forces a single-flight SSO refresh and returns a genuinely fresh token, or `nil` if refresh failed.
    public func forceRefreshToken() async -> String? {
        if let existingTask = inflightRefresh {
            return await existingTask.value
        }
        let task = Task<String?, Never> {
            await self.performSilentSSORefresh()
        }
        inflightRefresh = task
        let refreshed = await task.value
        inflightRefresh = nil
        return refreshed
    }

    /// Returns a valid JWT token, triggering single-flight SSO refresh if expired or forced.
    public func validToken(forceRefresh: Bool = false) async -> String? {
        if !forceRefresh, let token = credentials?.jwtToken, !token.isEmpty {
            if let claims = JWTInspector.decodeClaims(from: token) {
                if !claims.isExpired(at: Date(), leewaySeconds: 300) {
                    return token
                }
            } else {
                return token
            }
        }

        if let existingTask = inflightRefresh {
            return await existingTask.value
        }

        if !forceRefresh, let lastFail = lastRefreshFailureAt, Date().timeIntervalSince(lastFail) < failureCooldown {
            return credentials?.jwtToken
        }

        let task = Task<String?, Never> {
            await self.performSilentSSORefresh()
        }
        inflightRefresh = task
        let refreshed = await task.value
        inflightRefresh = nil
        return refreshed ?? credentials?.jwtToken
    }

    private func performSilentSSORefresh() async -> String? {
        // Build ESA-only cookie jar (never leak expired X-JWT-Token to esa.petersburgedu.ru).
        var esaJar: [String: String] = [:]
        if let storedESA = credentials?.esaCookies, !storedESA.isEmpty {
            for (k, v) in storedESA where !v.isEmpty && k.caseInsensitiveCompare("X-JWT-Token") != .orderedSame {
                esaJar[k] = v
            }
        } else if let legacyExtra = credentials?.extraCookies {
            for (k, v) in legacyExtra where !v.isEmpty && k.caseInsensitiveCompare("X-JWT-Token") != .orderedSame {
                esaJar[k] = v
            }
        }
        if let sso = credentials?.ssoKey, !sso.isEmpty {
            esaJar["sso-key"] = sso
        }

        guard !esaJar.isEmpty else {
            lastRefreshFailureAt = Date()
            return nil
        }

        do {
            // Step 1: Request sso-key-url with EMPTY cookies and NO expired X-JWT-Token header.
            var ssoReq = URLRequest(url: Self.ssoKeyURL)
            ssoReq.httpMethod = "GET"
            ssoReq.cachePolicy = .reloadIgnoringLocalCacheData
            ssoReq.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            ssoReq.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            ssoReq.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.7 Mobile/15E148 Safari/604.1",
                forHTTPHeaderField: "User-Agent"
            )

            let (data, ssoHTTP) = try await transport.perform(ssoReq)
            var dnevnikJar: [String: String] = [:]
            Self.absorbSetCookies(from: ssoHTTP, into: &dnevnikJar)

            var currentURL: URL?
            if let env = try? JSONDecoder().decode(ESIAResponse.self, from: data),
               let rawUrl = env.data?.url?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawUrl.isEmpty,
               let parsed = URL(string: rawUrl) {
                currentURL = parsed
            } else if let str = String(data: data, encoding: .utf8),
                      let extracted = Self.extractURLFallback(from: str) {
                currentURL = extracted
            }

            guard var nextURL = currentURL else {
                lastRefreshFailureAt = Date()
                return nil
            }

            // Step 2: Follow redirects with strict host-scoped cookie routing:
            // - ESA cookies ONLY -> esa.petersburgedu.ru
            // - Fresh dnevnik2 cookies ONLY -> dnevnik2.petersburgedu.ru
            for _ in 0..<10 {
                let host = nextURL.host?.lowercased() ?? ""
                if host.contains("gosuslugi.ru") {
                    break
                }

                var hopReq = URLRequest(url: nextURL)
                hopReq.httpMethod = "GET"
                hopReq.cachePolicy = .reloadIgnoringLocalCacheData
                hopReq.setValue(
                    "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.7 Mobile/15E148 Safari/604.1",
                    forHTTPHeaderField: "User-Agent"
                )
                if Self.isESAHost(host) {
                    if !esaJar.isEmpty {
                        hopReq.setValue(Self.serializeJar(esaJar), forHTTPHeaderField: "Cookie")
                    }
                } else if Self.isDnevnikHost(host) {
                    if !dnevnikJar.isEmpty {
                        hopReq.setValue(Self.serializeJar(dnevnikJar), forHTTPHeaderField: "Cookie")
                    }
                }

                let (_, http) = try await transport.perform(hopReq)

                if Self.isESAHost(host) {
                    var esaUpdates: [String: String] = [:]
                    Self.absorbSetCookies(from: http, into: &esaUpdates)
                    for (k, v) in esaUpdates where k.caseInsensitiveCompare("X-JWT-Token") != .orderedSame {
                        esaJar[k] = v
                    }
                    if let unexpectedJWT = esaUpdates["X-JWT-Token"] {
                        dnevnikJar["X-JWT-Token"] = unexpectedJWT
                    }
                } else if Self.isDnevnikHost(host) {
                    Self.absorbSetCookies(from: http, into: &dnevnikJar)
                    if let hdrJWT = http.value(forHTTPHeaderField: "X-JWT-Token")?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !hdrJWT.isEmpty {
                        dnevnikJar["X-JWT-Token"] = hdrJWT
                    }
                    if let freshSSO = dnevnikJar["sso-key"], !freshSSO.isEmpty {
                        esaJar["sso-key"] = freshSSO
                    }
                }

                if let newToken = dnevnikJar["X-JWT-Token"], Self.isFreshJWT(newToken, current: credentials?.jwtToken) {
                    let cleanToken = (newToken.removingPercentEncoding ?? newToken).trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalSSO = esaJar["sso-key"] ?? dnevnikJar["sso-key"] ?? credentials?.ssoKey
                    let freshCreds = SessionCredentials(
                        jwtToken: cleanToken,
                        ssoKey: finalSSO,
                        extraCookies: dnevnikJar,
                        esaCookies: esaJar
                    )
                    saveCredentials(freshCreds)
                    lastRefreshFailureAt = nil
                    return cleanToken
                }

                guard (300...399).contains(http.statusCode),
                      let loc = http.value(forHTTPHeaderField: "Location"),
                      let resolved = URL(string: loc, relativeTo: nextURL)?.absoluteURL else {
                    break
                }
                nextURL = resolved
            }

            if let candidate = dnevnikJar["X-JWT-Token"], Self.isFreshJWT(candidate, current: credentials?.jwtToken) {
                let cleanToken = (candidate.removingPercentEncoding ?? candidate).trimmingCharacters(in: .whitespacesAndNewlines)
                let finalSSO = esaJar["sso-key"] ?? dnevnikJar["sso-key"] ?? credentials?.ssoKey
                let freshCreds = SessionCredentials(
                    jwtToken: cleanToken,
                    ssoKey: finalSSO,
                    extraCookies: dnevnikJar,
                    esaCookies: esaJar
                )
                saveCredentials(freshCreds)
                lastRefreshFailureAt = nil
                return cleanToken
            }
        } catch {
            lastRefreshFailureAt = Date()
            return nil
        }

        lastRefreshFailureAt = Date()
        return nil
    }

    static func isESAHost(_ host: String) -> Bool {
        let low = host.lowercased()
        return low == "esa.petersburgedu.ru" || low.hasSuffix(".esa.petersburgedu.ru")
    }

    static func isDnevnikHost(_ host: String) -> Bool {
        let low = host.lowercased()
        return low == "dnevnik2.petersburgedu.ru" || low.hasSuffix(".dnevnik2.petersburgedu.ru")
    }

    public static func absorbSetCookies(from http: HTTPURLResponse, into jar: inout [String: String]) {
        guard let url = http.url,
              let headerFields = http.allHeaderFields as? [String: String] else {
            return
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        for cookie in cookies {
            if !cookie.value.isEmpty {
                jar[cookie.name] = cookie.value
            }
        }
    }

    private static func isFreshJWT(_ candidate: String, current: String?) -> Bool {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("eyJ"), trimmed != current else {
            return false
        }
        if let claims = JWTInspector.decodeClaims(from: trimmed) {
            return !claims.isExpired(at: Date(), leewaySeconds: 60)
        }
        return true
    }

    private static func serializeJar(_ jar: [String: String]) -> String {
        jar.sorted(by: { $0.key < $1.key })
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "; ")
    }

    private static func extractURLFallback(from jsonText: String) -> URL? {
        for needle in ["\"url\":\"", "\"url\": \""] {
            if let range = jsonText.range(of: needle) {
                let tail = jsonText[range.upperBound...]
                if let end = tail.firstIndex(of: "\"") {
                    let raw = String(tail[..<end])
                        .replacingOccurrences(of: "\\/", with: "/")
                        .replacingOccurrences(of: "\\u0026", with: "&")
                    return URL(string: raw)
                }
            }
        }
        return nil
    }

    /// Preserves already percent-encoded cookie tokens (e.g. `sso-key` containing `%2B`/`%3D`) without double-encoding `%`.
    public static func safeCookieValue(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("%"),
           let decoded = trimmed.removingPercentEncoding,
           decoded != trimmed {
            return trimmed
        }
        return percentEncodeCookieValue(trimmed)
    }

    public static func percentEncodeCookieValue(_ raw: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: ";,=\" ")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }
}
