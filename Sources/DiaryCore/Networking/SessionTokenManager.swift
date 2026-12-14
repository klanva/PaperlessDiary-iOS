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

    public init(jwtToken: String, ssoKey: String? = nil, extraCookies: [String: String] = [:]) {
        self.jwtToken = jwtToken
        self.ssoKey = ssoKey
        self.extraCookies = extraCookies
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

/// Single-flight session & JWT manager matching `SessionTokens` + `TokenFixer`.
public actor SessionTokenManager {
    private let storage: TokenStorage
    private let session: URLSession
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
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldSetCookies = false
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: cfg, delegate: NoRedirectDelegate(), delegateQueue: nil)
        }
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

    public func updateToken(_ jwtToken: String, ssoKey: String? = nil, extraCookies: [String: String] = [:]) {
        var existing = credentials ?? SessionCredentials(jwtToken: jwtToken)
        let trimmed = jwtToken.trimmingCharacters(in: .whitespacesAndNewlines)
        existing.jwtToken = trimmed.removingPercentEncoding ?? trimmed
        if let ssoKey, !ssoKey.isEmpty {
            existing.ssoKey = ssoKey
        }
        for (k, v) in extraCookies where !v.isEmpty {
            existing.extraCookies[k] = v
        }
        saveCredentials(existing)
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
        var jar = credentials?.extraCookies ?? [:]
        if let jwt = credentials?.jwtToken, !jwt.isEmpty {
            jar["X-JWT-Token"] = jwt
        }
        if let sso = credentials?.ssoKey, !sso.isEmpty {
            jar["sso-key"] = sso
        }

        guard !jar.isEmpty else {
            lastRefreshFailureAt = Date()
            return nil
        }

        do {
            var ssoReq = URLRequest(url: Self.ssoKeyURL)
            ssoReq.httpMethod = "GET"
            ssoReq.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            ssoReq.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            ssoReq.setValue(Self.serializeJar(jar), forHTTPHeaderField: "Cookie")
            if let jwt = jar["X-JWT-Token"] {
                ssoReq.setValue(jwt, forHTTPHeaderField: "X-JWT-Token")
            }

            let (data, resp) = try await session.data(for: ssoReq)
            if let http = resp as? HTTPURLResponse {
                Self.absorbSetCookies(from: http, into: &jar)
            }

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

            for _ in 0..<10 {
                if let host = nextURL.host?.lowercased(), host.contains("gosuslugi.ru") {
                    break
                }
                var hopReq = URLRequest(url: nextURL)
                hopReq.httpMethod = "GET"
                hopReq.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.7 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
                hopReq.setValue(Self.serializeJar(jar), forHTTPHeaderField: "Cookie")

                let (_, hopResp) = try await session.data(for: hopReq)
                guard let http = hopResp as? HTTPURLResponse else { break }
                Self.absorbSetCookies(from: http, into: &jar)

                if let newToken = jar["X-JWT-Token"], Self.isFreshJWT(newToken, current: credentials?.jwtToken) {
                    updateToken(newToken, ssoKey: jar["sso-key"], extraCookies: jar)
                    lastRefreshFailureAt = nil
                    return newToken
                }

                guard (300...399).contains(http.statusCode),
                      let loc = http.value(forHTTPHeaderField: "Location"),
                      let resolved = URL(string: loc, relativeTo: nextURL)?.absoluteURL else {
                    break
                }
                nextURL = resolved
            }

            if let candidate = jar["X-JWT-Token"], Self.isFreshJWT(candidate, current: credentials?.jwtToken) {
                updateToken(candidate, ssoKey: jar["sso-key"], extraCookies: jar)
                lastRefreshFailureAt = nil
                return candidate
            }
        } catch {
            lastRefreshFailureAt = Date()
            return nil
        }

        lastRefreshFailureAt = Date()
        return nil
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
