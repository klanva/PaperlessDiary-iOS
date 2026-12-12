import Foundation

public enum DiaryAPIError: LocalizedError, Sendable {
    case unauthenticated
    case invalidURL(String)
    case httpStatus(Int, String?)
    case serverMessage(String)
    case decodingFailed(String)
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case .unauthenticated:
            return "Сессия истекла. Войдите в аккаунт заново."
        case .invalidURL(let url):
            return "Некорректный адрес запроса: \(url)"
        case .httpStatus(let code, let detail):
            if let detail, !detail.isEmpty {
                return "Ошибка сервера HTTP \(code): \(detail)"
            }
            return "Ошибка сервера HTTP \(code)"
        case .serverMessage(let msg):
            return msg
        case .decodingFailed(let detail):
            return "Не удалось разобрать ответ сервера: \(detail)"
        case .transport(let detail):
            return "Ошибка сети: \(detail)"
        }
    }
}

/// Complete client for `dnevnik2.petersburgedu.ru` journal, ESIA SSO, attachments, ACS turnstile, and Netrika FPS wallets.
public final class DiaryAPIClient: @unchecked Sendable {
    public static let journalBaseURL = URL(string: "https://dnevnik2.petersburgedu.ru/api/journal/")!
    public static let rootBaseURL = URL(string: "https://dnevnik2.petersburgedu.ru")!
    public static let fpsBaseURL = URL(string: "https://dnevnik2.petersburgedu.ru/fps/api/netrika/mobile/v1/")!

    private let tokenManager: SessionTokenManager
    private let session: URLSession
    private let decoder: JSONDecoder

    public init(tokenManager: SessionTokenManager, session: URLSession? = nil) {
        self.tokenManager = tokenManager
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.httpShouldSetCookies = false
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 45
            self.session = URLSession(configuration: cfg)
        }
        self.decoder = JSONDecoder()
    }

    // MARK: - Auth

    public func fetchESIALoginURL() async throws -> URL {
        let url = Self.journalBaseURL.appendingPathComponent("esa/sso-key-url")
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "p_redirect_url", value: "https://dnevnik2.petersburgedu.ru")]
        guard let target = comps.url else {
            throw DiaryAPIError.invalidURL("esa/sso-key-url")
        }

        var req = URLRequest(url: target)
        req.httpMethod = "GET"
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")

        let (data, _) = try await performRaw(req)
        if let env = try? decoder.decode(ESIAResponse.self, from: data),
           let raw = env.data?.url?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let esiaURL = URL(string: raw) {
            return esiaURL
        }
        return Self.rootBaseURL.appendingPathComponent("login")
    }

    public func loginWithEmail(email: String, password: String) async throws -> SessionCredentials {
        let url = Self.rootBaseURL.appendingPathComponent("api/user/auth/login")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.httpBody = try JSONEncoder().encode(LoginRequestPayload(login: email, password: password))

        let (data, http) = try await performRaw(req)
        var jar: [String: String] = [:]
        SessionTokenManager.absorbSetCookies(from: http, into: &jar)

        if let token = jar["X-JWT-Token"], !token.isEmpty {
            let creds = SessionCredentials(jwtToken: token, ssoKey: jar["sso-key"], extraCookies: jar)
            await tokenManager.saveCredentials(creds)
            return creds
        }

        if let tokenFromHeader = http.value(forHTTPHeaderField: "X-JWT-Token"), !tokenFromHeader.isEmpty {
            let creds = SessionCredentials(jwtToken: tokenFromHeader, ssoKey: jar["sso-key"], extraCookies: jar)
            await tokenManager.saveCredentials(creds)
            return creds
        }

        if http.statusCode == 400 || http.statusCode == 401 || http.statusCode == 403 {
            throw DiaryAPIError.serverMessage("Неверный логин (email) или пароль")
        }
        let snippet = String(data: data, encoding: .utf8) ?? ""
        if snippet.contains("Неверный") || snippet.contains("пароль") {
            throw DiaryAPIError.serverMessage("Неверный пароль или почта")
        }
        throw DiaryAPIError.httpStatus(http.statusCode, "Сервер не выдал токен авторизации")
    }

    // MARK: - Children & Metadata

    public func fetchStudents() async throws -> [StudentProfile] {
        do {
            let env: MainResponse<ChildItemDTO> = try await getJournalJSON(
                path: "person/related-child-list",
                queryItems: [URLQueryItem(name: "p_page", value: "1")]
            )
            let profiles = mapProfiles(env.data.items)
            if !profiles.isEmpty {
                return profiles
            }
        } catch DiaryAPIError.unauthenticated {
            throw DiaryAPIError.unauthenticated
        } catch {
            // Fall through to the multi-level related-person-list hierarchy used on web/student accounts.
        }
        return try await fetchStudentsViaRelatedHierarchy()
    }

    private func fetchStudentsViaRelatedHierarchy() async throws -> [StudentProfile] {
        struct IdNameItem: Decodable, Sendable { let id: Int; let name: String? }
        let jurisdictions: MainResponse<IdNameItem> = try await getJournalJSON(
            path: "institution/related-jurisdiction-list",
            queryItems: [URLQueryItem(name: "p_page", value: "1")]
        )
        guard let jurId = jurisdictions.data.items.first?.id else { return [] }
        let institutions: MainResponse<IdNameItem> = try await getJournalJSON(
            path: "institution/related-institution-list",
            queryItems: [
                URLQueryItem(name: "p_page", value: "1"),
                URLQueryItem(name: "p_jurisdictions[]", value: String(jurId))
            ]
        )
        guard let instId = institutions.data.items.first?.id else { return [] }
        let groups: MainResponse<IdNameItem> = try await getJournalJSON(
            path: "group/related-group-list",
            queryItems: [
                URLQueryItem(name: "p_page", value: "1"),
                URLQueryItem(name: "p_jurisdictions[]", value: String(jurId)),
                URLQueryItem(name: "p_institutions[]", value: String(instId))
            ]
        )
        guard let groupId = groups.data.items.first?.id else { return [] }
        let persons: MainResponse<ChildItemDTO> = try await getJournalJSON(
            path: "person/related-person-list",
            queryItems: [
                URLQueryItem(name: "p_page", value: "1"),
                URLQueryItem(name: "p_jurisdictions[]", value: String(jurId)),
                URLQueryItem(name: "p_institutions[]", value: String(instId)),
                URLQueryItem(name: "p_groups[]", value: String(groupId))
            ]
        )
        return mapProfiles(persons.data.items)
    }

    private func mapProfiles(_ items: [ChildItemDTO]) -> [StudentProfile] {
        var profiles: [StudentProfile] = []
        for child in items {
            let regId = child.hashUid ?? ""
            for edu in child.educations {
                profiles.append(StudentProfile(
                    educationId: edu.educationId,
                    groupId: edu.groupId ?? 0,
                    groupName: edu.groupName ?? "",
                    institutionName: edu.institutionName ?? "",
                    firstName: child.firstname,
                    surname: child.surname,
                    middleName: child.middlename ?? "",
                    regId: regId
                ))
            }
        }
        return profiles
    }

    public func fetchPeriods(groupId: Int) async throws -> [PeriodItemDTO] {
        let items: [PeriodItemDTO] = try await getRootAllPages(
            path: "/api/group/group/get-list-period",
            queryItems: [
                URLQueryItem(name: "p_group_ids[]", value: String(groupId)),
                URLQueryItem(name: "p_limit", value: "500")
            ],
            maxPages: 5
        )
        return items.filter { !$0.isVacation }
    }

    public func fetchStudiedSubjects(educationId: Int, groupId: Int) async throws -> [StudiedSubject] {
        try await getJournalAllPages(
            path: "subject/list-studied",
            queryItems: [
                URLQueryItem(name: "p_educations[]", value: String(educationId)),
                URLQueryItem(name: "p_groups[]", value: String(groupId)),
                URLQueryItem(name: "p_limit", value: "500")
            ],
            maxPages: 5
        )
    }

    // MARK: - Schedule, Lessons & Homework

    public func fetchWeeklySchedule(
        educationId: Int,
        weekFrom: CalendarDay,
        weekTo: CalendarDay
    ) async throws -> [TimetableItem] {
        try await getJournalAllPages(
            path: "schedule/list-by-education",
            queryItems: [
                URLQueryItem(name: "p_limit", value: "500"),
                URLQueryItem(name: "p_datetime_from", value: "\(weekFrom.ruShortString) 00:00:00"),
                URLQueryItem(name: "p_datetime_to", value: "\(weekTo.ruShortString) 23:59:59"),
                URLQueryItem(name: "p_educations[]", value: String(educationId))
            ],
            maxPages: 5
        )
    }

    public func fetchLessons(
        educationId: Int,
        fromDay: CalendarDay,
        toDay: CalendarDay
    ) async throws -> [HomeworkLessonDTO] {
        try await getJournalAllPages(
            path: "lesson/list-by-education",
            queryItems: [
                URLQueryItem(name: "p_limit", value: "500"),
                URLQueryItem(name: "p_datetime_from", value: "\(fromDay.ruShortString) 00:00:00"),
                URLQueryItem(name: "p_datetime_to", value: "\(toDay.ruShortString) 23:59:59"),
                URLQueryItem(name: "p_educations[]", value: String(educationId))
            ],
            maxPages: 20
        )
    }

    public func fetchLessonsBySubject(
        educationId: Int,
        groupId: Int,
        subjectId: Int,
        fromDay: CalendarDay,
        toDay: CalendarDay
    ) async throws -> [HomeworkLessonDTO] {
        try await getJournalAllPages(
            path: "lesson/list-by-subject",
            queryItems: [
                URLQueryItem(name: "p_limit", value: "500"),
                URLQueryItem(name: "p_datetime_from", value: fromDay.ruShortString),
                URLQueryItem(name: "p_datetime_to", value: toDay.ruShortString),
                URLQueryItem(name: "p_educations[]", value: String(educationId)),
                URLQueryItem(name: "p_groups[]", value: String(groupId)),
                URLQueryItem(name: "p_subjects[]", value: String(subjectId))
            ],
            maxPages: 20
        )
    }

    // MARK: - Marks & Final Grades

    public func fetchPeriodMarks(
        educationId: Int,
        fromDateRu: String,
        toDateRu: String
    ) async throws -> [MarkItemDTO] {
        try await getJournalAllPages(
            path: "estimate/table",
            queryItems: [
                URLQueryItem(name: "p_educations[]", value: String(educationId)),
                URLQueryItem(name: "p_date_from", value: fromDateRu),
                URLQueryItem(name: "p_date_to", value: toDateRu),
                URLQueryItem(name: "p_limit", value: "1000")
            ],
            maxPages: 15
        )
    }

    public func fetchFinalGrades(educationId: Int, today: CalendarDay = .today) async throws -> [MarkItemDTO] {
        let bounds = DiaryDates.academicYearBounds(for: today)
        let estimateTypes = [34, 35, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33]
        var items = estimateTypes.map { URLQueryItem(name: "p_estimate_types[]", value: String($0)) }
        items.append(contentsOf: [
            URLQueryItem(name: "p_limit", value: "999"),
            URLQueryItem(name: "p_educations[]", value: String(educationId)),
            URLQueryItem(name: "p_date_from", value: bounds.from),
            URLQueryItem(name: "p_date_to", value: bounds.to)
        ])
        return try await getJournalAllPages(path: "estimate/table", queryItems: items, maxPages: 10)
    }

    // MARK: - Turnstile / Gateway

    public func fetchGatewayEvents(educationId: Int, limit: Int = 30) async throws -> [GatewayItemDTO] {
        let env: MainResponse<GatewayItemDTO> = try await getJournalJSON(
            path: "acs/list",
            queryItems: [
                URLQueryItem(name: "p_limit", value: String(limit)),
                URLQueryItem(name: "p_page", value: "1"),
                URLQueryItem(name: "p_education", value: String(educationId))
            ]
        )
        return env.data.items
    }

    // MARK: - Attachments

    public func downloadAttachment(uuid: String) async throws -> (data: Data, suggestedFilename: String?) {
        var comps = URLComponents(url: Self.rootBaseURL.appendingPathComponent("api/filekit/file/download"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "p_uuid", value: uuid)]
        guard let url = comps.url else {
            throw DiaryAPIError.invalidURL("download \(uuid)")
        }
        let (data, http) = try await performAuthenticated(url: url, method: "GET")
        var suggested: String?
        if let disp = http.value(forHTTPHeaderField: "Content-Disposition") {
            suggested = Self.parseContentDispositionFilename(disp)
        }
        return (data, suggested)
    }

    // MARK: - Netrika Food Balances, Sales & Wallet Transfer

    public func fetchFoodAccounts(regId: String) async throws -> [FoodAccountDTO] {
        guard !regId.isEmpty else { return [] }
        let url = Self.fpsBaseURL.appendingPathComponent("accounts/")
        let body = formBody([("RegId", regId)])
        let (data, _) = try await performAuthenticated(
            url: url,
            method: "POST",
            contentType: "application/x-www-form-urlencoded; charset=UTF-8",
            body: body
        )
        let env = try decoder.decode(FoodAccountsEnvelope.self, from: data)
        return env.resolvedAccounts
    }

    public func fetchFoodSales(regId: String, fromDay: CalendarDay, toDay: CalendarDay) async throws -> [FoodSaleDTO] {
        guard !regId.isEmpty else { return [] }
        let url = Self.fpsBaseURL.appendingPathComponent("sales/")
        let body = formBody([
            ("RegId", regId),
            ("dateFrom", fromDay.isoString),
            ("dateTo", toDay.isoString)
        ])
        let (data, _) = try await performAuthenticated(
            url: url,
            method: "POST",
            contentType: "application/x-www-form-urlencoded; charset=UTF-8",
            body: body
        )
        let env = try decoder.decode(FoodSalesEnvelope.self, from: data)
        return env.resolvedSales
    }

    public func transferBetweenFoodWallets(
        regId: String,
        fromAccountId: String,
        toAccountId: String,
        amount: Decimal
    ) async throws {
        guard !regId.isEmpty else {
            throw DiaryAPIError.serverMessage("Не удалось определить ребёнка для перевода")
        }
        let paymentKey = try await loadFoodPaymentKey(regId: regId)
        try await ensureFoodAgreement(regId: regId, paymentKey: paymentKey)

        let url = Self.fpsBaseURL.appendingPathComponent("accounts/transfer")
        let formattedSum = Self.formatTransferAmount(amount)
        let body = formBody([
            ("RegId", regId),
            ("transferFrom", fromAccountId),
            ("transferTo", toAccountId),
            ("sum", formattedSum),
            ("paymentKey", paymentKey)
        ])
        let (data, _) = try await performAuthenticated(
            url: url,
            method: "POST",
            contentType: "application/x-www-form-urlencoded; charset=UTF-8",
            body: body
        )
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw DiaryAPIError.serverMessage("Сервер не подтвердил перевод. Проверьте баланс перед повтором.")
        }
        let payload = (root["data"] as? [String: Any]) ?? root
        if let err = Self.extractNetrikaError(payload) {
            throw DiaryAPIError.serverMessage(err)
        }
        let confirmed = Self.isTransferConfirmed(payload) || Self.isTransferConfirmed(root)
        if !confirmed {
            throw DiaryAPIError.serverMessage("Нет подтверждения сервера. Обновите счета и проверьте баланс.")
        }
    }

    private func loadFoodPaymentKey(regId: String) async throws -> String {
        let url = Self.fpsBaseURL.appendingPathComponent("customerbyplaceuid")
        let (data, _) = try await performAuthenticated(
            url: url,
            method: "POST",
            contentType: "application/x-www-form-urlencoded; charset=UTF-8",
            body: formBody([("RegId", regId)])
        )
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw DiaryAPIError.serverMessage("Не удалось получить реквизиты ученика")
        }
        let payload = (root["data"] as? [String: Any]) ?? root
        if let err = Self.extractNetrikaError(payload) {
            throw DiaryAPIError.serverMessage(err)
        }
        let notes = (payload["notes"] as? [String: Any]) ?? (payload["mNotes"] as? [String: Any])
        let accountNumber = Self.scalarString(notes?["account_number"])
            ?? Self.scalarString(notes?["mAccountNumber"])
            ?? Self.scalarString(payload["account_number"])
            ?? ""
        guard !accountNumber.isEmpty else {
            throw DiaryAPIError.serverMessage("Не найден лицевой счёт для перевода")
        }
        return accountNumber
    }

    private func ensureFoodAgreement(regId: String, paymentKey: String) async throws {
        let getURL = Self.fpsBaseURL.appendingPathComponent("getagreement")
        let body = formBody([("RegId", regId), ("paymentKey", paymentKey)])
        if let (data, _) = try? await performAuthenticated(
            url: getURL,
            method: "POST",
            contentType: "application/x-www-form-urlencoded; charset=UTF-8",
            body: body
        ),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let payload = (root["data"] as? [String: Any]) ?? root
            if (payload["agreed"] as? Bool) == true || (payload["result"] as? Bool) == true {
                return
            }
        }
        let setURL = Self.fpsBaseURL.appendingPathComponent("setagreement")
        let (setData, _) = try await performAuthenticated(
            url: setURL,
            method: "POST",
            contentType: "application/x-www-form-urlencoded; charset=UTF-8",
            body: body
        )
        if let root = (try? JSONSerialization.jsonObject(with: setData)) as? [String: Any] {
            let payload = (root["data"] as? [String: Any]) ?? root
            if let err = Self.extractNetrikaError(payload) {
                throw DiaryAPIError.serverMessage(err)
            }
        }
    }

    // MARK: - HTTP Core & Bounded Pagination

    private func getJournalAllPages<T: Decodable & Sendable>(
        path: String,
        queryItems: [URLQueryItem],
        maxPages: Int = 15
    ) async throws -> [T] {
        let firstQuery = queryItems.filter { $0.name != "p_page" } + [URLQueryItem(name: "p_page", value: "1")]
        let firstEnv: MainResponse<T> = try await getJournalJSON(path: path, queryItems: firstQuery)
        var allItems = firstEnv.data.items
        let totalPages = min(maxPages, max(1, firstEnv.data.last ?? firstEnv.data.totalPages ?? 1))
        guard totalPages > 1 else { return allItems }

        for page in 2...totalPages {
            let pageQuery = queryItems.filter { $0.name != "p_page" } + [URLQueryItem(name: "p_page", value: String(page))]
            let env: MainResponse<T> = try await getJournalJSON(path: path, queryItems: pageQuery)
            if env.data.items.isEmpty { break }
            allItems.append(contentsOf: env.data.items)
        }
        return allItems
    }

    private func getRootAllPages<T: Decodable & Sendable>(
        path: String,
        queryItems: [URLQueryItem],
        maxPages: Int = 10
    ) async throws -> [T] {
        let firstQuery = queryItems.filter { $0.name != "p_page" } + [URLQueryItem(name: "p_page", value: "1")]
        let firstEnv: MainResponse<T> = try await getRootJSON(path: path, queryItems: firstQuery)
        var allItems = firstEnv.data.items
        let totalPages = min(maxPages, max(1, firstEnv.data.last ?? firstEnv.data.totalPages ?? 1))
        guard totalPages > 1 else { return allItems }

        for page in 2...totalPages {
            let pageQuery = queryItems.filter { $0.name != "p_page" } + [URLQueryItem(name: "p_page", value: String(page))]
            let env: MainResponse<T> = try await getRootJSON(path: path, queryItems: pageQuery)
            if env.data.items.isEmpty { break }
            allItems.append(contentsOf: env.data.items)
        }
        return allItems
    }

    private func getJournalJSON<T: Decodable & Sendable>(path: String, queryItems: [URLQueryItem]) async throws -> T {
        var comps = URLComponents(url: Self.journalBaseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        comps.queryItems = queryItems
        guard let url = comps.url else { throw DiaryAPIError.invalidURL(path) }
        let (data, _) = try await performAuthenticated(url: url, method: "GET")
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw DiaryAPIError.decodingFailed("\(path): \(error.localizedDescription)")
        }
    }

    private func getRootJSON<T: Decodable & Sendable>(path: String, queryItems: [URLQueryItem]) async throws -> T {
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        var comps = URLComponents(url: Self.rootBaseURL.appendingPathComponent(clean), resolvingAgainstBaseURL: false)!
        comps.queryItems = queryItems
        guard let url = comps.url else { throw DiaryAPIError.invalidURL(path) }
        let (data, _) = try await performAuthenticated(url: url, method: "GET")
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw DiaryAPIError.decodingFailed("\(path): \(error.localizedDescription)")
        }
    }

    private func performAuthenticated(
        url: URL,
        method: String,
        contentType: String = "text/plain",
        body: Data? = nil,
        retriedOnAuth: Bool = false
    ) async throws -> (Data, HTTPURLResponse) {
        guard let token = await tokenManager.validToken(forceRefresh: retriedOnAuth) else {
            throw DiaryAPIError.unauthenticated
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.setValue(token, forHTTPHeaderField: "X-JWT-Token")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.7 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        if let cookieHeader = await tokenManager.cookieHeaderValue() {
            req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let (data, http) = try await performRaw(req)
        if (http.statusCode == 401 || http.statusCode == 403), !retriedOnAuth {
            if let _ = await tokenManager.forceRefreshToken() {
                return try await performAuthenticated(
                    url: url,
                    method: method,
                    contentType: contentType,
                    body: body,
                    retriedOnAuth: true
                )
            }
            throw DiaryAPIError.unauthenticated
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8)
            throw DiaryAPIError.httpStatus(http.statusCode, text?.prefix(200).description)
        }
        return (data, http)
    }

    private func performRaw(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw DiaryAPIError.transport("Неизвестный ответ сервера")
            }
            return (data, http)
        } catch let err as DiaryAPIError {
            throw err
        } catch {
            throw DiaryAPIError.transport(error.localizedDescription)
        }
    }

    private func formBody(_ pairs: [(String, String)]) -> Data? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = pairs.map { key, val in
            let ek = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let ev = val.addingPercentEncoding(withAllowedCharacters: allowed) ?? val
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
        return encoded.data(using: .utf8)
    }

    private static func extractNetrikaError(_ obj: [String: Any]) -> String? {
        if let msg = obj["errorMessage"] as? String, !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let code = obj["errorCode"] {
                let cStr = String(describing: code).lowercased()
                if ["0", "", "null", "ok", "success", "error_success"].contains(cStr) {
                    return nil
                }
            }
            return msg
        }
        return nil
    }

    private static func isTransferConfirmed(_ obj: [String: Any]) -> Bool {
        if let code = obj["errorCode"] {
            let cStr = String(describing: code).lowercased()
            if ["0", "ok", "success", "error_success"].contains(cStr) {
                return true
            }
        }
        if let success = obj["success"] as? Bool, success {
            return true
        }
        return obj["transactionid"] != nil || obj["transactionId"] != nil
    }

    public static func formatTransferAmount(_ amount: Decimal) -> String {
        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "en_US_POSIX")
        nf.numberStyle = .decimal
        nf.usesGroupingSeparator = false
        nf.minimumFractionDigits = 0
        nf.maximumFractionDigits = 2
        return nf.string(from: NSDecimalNumber(decimal: amount)) ?? NSDecimalNumber(decimal: amount).stringValue
    }

    private static func scalarString(_ raw: Any?) -> String? {
        if let s = raw as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let num = raw as? NSNumber {
            return num.stringValue
        }
        return nil
    }

    private static func parseContentDispositionFilename(_ header: String) -> String? {
        if let range = header.range(of: "filename*=UTF-8''", options: .caseInsensitive) {
            let tail = String(header[range.upperBound...]).split(separator: ";").first.map(String.init) ?? ""
            return tail.removingPercentEncoding ?? tail
        }
        if let range = header.range(of: "filename=", options: .caseInsensitive) {
            let tail = String(header[range.upperBound...]).split(separator: ";").first.map(String.init) ?? ""
            return tail.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        }
        return nil
    }
}
