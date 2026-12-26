import Foundation
import CryptoKit

struct AccountError: LocalizedError {
    let message: String
    let unauthorized: Bool

    init(_ message: String, unauthorized: Bool = false) {
        self.message = message
        self.unauthorized = unauthorized
    }

    var errorDescription: String? { message }
}

enum AccountVerifyOutcome {
    case signedIn(AccountSession)
    case twoFactor(TwoFactorChallenge)
    case passkeyOnly(TwoFactorChallenge)
}

private struct AccountHTTPResponse {
    var status: Int
    var data: Data
    var setCookies: [String]
}

/// Client for the Melon API account dashboard: email OTP sign-in with
/// Melon Shield proof-of-work, session refresh, bonus profile (models and
/// daily token limit) and the account API key.
///
/// The server protocol (see `/Volumes/Z Slim/New API`, branch melon-email-otp):
///   GET  /api/status
///   POST /api/shield/challenge        {action}
///   POST /api/shield/verify           {action,id,response,answer}
///   POST /api/user/email-otp/start    {email,purpose:"login"} + X-Melon-Shield
///   POST /api/user/email-otp/verify   {challenge_id,code}
///   POST /api/user/login/verify       {flow_token,method:"2fa",code}
///   POST /api/user/auth/refresh       Cookie: new_api_refresh
///   GET  /api/user/self               Bearer access_token
///   GET  /api/token/bonus             Bearer access_token
///   POST /api/token/bonus             {group:"bonus"}
///   POST /api/token/:id/key           Bearer access_token
///   GET  /api/token/?p=1&size=20       Bearer access_token
///   POST /api/user/auth/logout        Bearer + Cookie
/// Cookie-guarded routes require a trusted Origin; api.* is not in the
/// server's SessionCookieTrustedURLs, so the public site origin is sent.
final class MelonAccountService {
    static let refreshCookieName = "new_api_refresh"
    static let keychainAccount = "refresh"
    static let userAgent = "MelonHarness/2.0 (macOS; +https://melon.su)"
    static let siteOrigin = "https://melon.su"

    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("account.json") }

    private let lock = NSLock()
    private var session: AccountSession?
    private var cookies: [String: String] = [:]

    private static let urlSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()

    init(directory: URL) {
        self.directory = directory
    }

    // MARK: - Stored session

    func restore() -> AccountSession? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL) else {
            session = nil
            cookies = [:]
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(AccountSession.self, from: data) else {
            session = nil
            cookies = [:]
            return nil
        }
        var stored = decoded
        var jar = stored.cookies
        if let refresh = stored.refreshToken, !refresh.isEmpty {
            jar[Self.refreshCookieName] = refresh
        }
        stored.cookies = jar
        if jar[Self.refreshCookieName] == nil,
           let keychain = KeychainStore.get(account: Self.keychainAccount) {
            jar[Self.refreshCookieName] = keychain
            stored.cookies = jar
            stored.refreshToken = keychain
        }
        stored.savedAt = Date()
        session = stored
        cookies = jar
        return stored
    }

    func currentSession() -> AccountSession? {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    func clearStored() {
        lock.lock()
        session = nil
        cookies = [:]
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
        KeychainStore.remove(account: Self.keychainAccount)
    }

    private func setSession(_ new: AccountSession?) {
        lock.lock()
        if var value = new {
            value.cookies = cookies
            value.refreshToken = cookies[Self.refreshCookieName]
            value.savedAt = Date()
            session = value
        } else {
            session = nil
        }
        let snapshot = session
        lock.unlock()
        if let snapshot {
            persist(snapshot)
        } else {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    @discardableResult
    private func updateSession(_ body: (inout AccountSession) -> Void) -> AccountSession? {
        lock.lock()
        guard var value = session else {
            lock.unlock()
            return nil
        }
        body(&value)
        value.cookies = cookies
        value.refreshToken = cookies[Self.refreshCookieName]
        value.savedAt = Date()
        session = value
        lock.unlock()
        persist(value)
        return value
    }

    private func persist(_ value: AccountSession) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try encoder.encode(value)
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            if let refresh = value.refreshToken, !refresh.isEmpty {
                KeychainStore.set(refresh, account: Self.keychainAccount)
            }
        } catch {
            print("Melon Harness: не удалось сохранить account.json: \(error)")
        }
    }

    // MARK: - Email OTP login

    func startEmailOTP(email rawEmail: String, baseURL: String) async throws -> AccountOTPChallenge {
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty, email.contains("@"), email.count <= 50 else {
            throw AccountError("Введите корректный адрес почты (до 50 символов).")
        }
        let shield = try await shieldProofToken(action: "login", baseURL: baseURL)
        var extra: [String: String] = [:]
        if let shield { extra["X-Melon-Shield"] = shield }
        let response = try await send(
            method: "POST",
            path: "/api/user/email-otp/start",
            baseURL: baseURL,
            body: ["email": email, "purpose": "login"],
            headers: extra,
            timeout: 40
        )
        let json = try successPayload(response, context: "email-otp/start")
        guard let data = json["data"] as? [String: Any],
              let challengeID = data["challenge_id"] as? String, !challengeID.isEmpty else {
            throw AccountError("Сервер не выдал код подтверждения. Попробуйте ещё раз.")
        }
        let resend = TimeInterval(Self.intValue(data["resend_after"]) ?? 60)
        let expires = TimeInterval(Self.intValue(data["expires_in"]) ?? 300)
        return AccountOTPChallenge(email: email, challengeID: challengeID, resendAfter: resend, expiresIn: expires, createdAt: Date())
    }

    func verifyEmailOTP(challengeID: String, code rawCode: String, baseURL: String) async throws -> AccountVerifyOutcome {
        let code = rawCode.filter(\.isNumber)
        guard code.count == 6 else {
            throw AccountError("Введите шестизначный код из письма.")
        }
        let response = try await send(
            method: "POST",
            path: "/api/user/email-otp/verify",
            baseURL: baseURL,
            body: ["challenge_id": challengeID, "code": code]
        )
        let json = try successPayload(response, context: "email-otp/verify")
        guard let data = json["data"] as? [String: Any] else {
            throw AccountError("Сервер вернул пустой ответ входа.")
        }
        if (data["require_verification"] as? Bool) == true {
            guard let flowToken = data["flow_token"] as? String, !flowToken.isEmpty else {
                throw AccountError("Сервер не выдал токен подтверждения входа.")
            }
            let expires = Date(timeIntervalSince1970: TimeInterval(Self.intValue(data["expires_at"]) ?? (Int(Date().timeIntervalSince1970) + 300)))
            let methods = data["methods"] as? [[String: Any]] ?? []
            let has2FA = methods.contains { item in
                let method = (item["method"] as? String) ?? ""
                let available = (item["available"] as? Bool) ?? true
                return method == "2fa" && available
            }
            let challenge = TwoFactorChallenge(flowToken: flowToken, expiresAt: expires)
            return has2FA ? .twoFactor(challenge) : .passkeyOnly(challenge)
        }
        let fresh = try sessionFromAuthData(data)
        setSession(fresh)
        return .signedIn(fresh)
    }

    func verifyTwoFactor(flowToken: String, code rawCode: String, baseURL: String) async throws -> AccountSession {
        let code = rawCode.filter(\.isNumber)
        guard code.count == 6 else {
            throw AccountError("Введите шестизначный код двухфакторной защиты.")
        }
        let response = try await send(
            method: "POST",
            path: "/api/user/login/verify",
            baseURL: baseURL,
            body: ["flow_token": flowToken, "method": "2fa", "code": code]
        )
        let json = try successPayload(response, context: "login/verify")
        guard let data = json["data"] as? [String: Any] else {
            throw AccountError("Сервер вернул пустой ответ входа.")
        }
        let fresh = try sessionFromAuthData(data)
        setSession(fresh)
        return fresh
    }

    // MARK: - Session

    @discardableResult
    func refreshAccessToken(baseURL: String) async throws -> AccountSession {
        guard cookieSnapshot()[Self.refreshCookieName] != nil || currentSession()?.refreshToken != nil else {
            throw AccountError("Сессия входа истекла — войдите по почте заново.", unauthorized: true)
        }
        let response = try await send(method: "POST", path: "/api/user/auth/refresh", baseURL: baseURL)
        let json = try successPayload(response, context: "auth/refresh")
        guard let data = json["data"] as? [String: Any] else {
            throw AccountError("Сервер вернул пустой ответ обновления сессии.")
        }
        var fresh = try sessionFromAuthData(data)
        let old = currentSession()
        if fresh.user.id == 0, let old { fresh.user = old.user }
        fresh.bonus = old?.bonus
        fresh.apiKey = old?.apiKey
        setSession(fresh)
        return fresh
    }

    func fetchAccount(baseURL: String) async throws -> AccountSession {
        let selfJSON = try await authorizedRequest(method: "GET", path: "/api/user/self", baseURL: baseURL)
        let data = selfJSON["data"] as? [String: Any] ?? [:]
        let user = Self.parseUser(data)
        updateSession { $0.user = user }
        _ = try await fetchBonus(baseURL: baseURL)
        guard let current = currentSession() else {
            throw AccountError("Сессия входа не найдена.", unauthorized: true)
        }
        return current
    }

    /// Confirms today's check-in (POST /api/token/bonus/check-in): the server
    /// always requires a Melon Shield proof with action "bonus_checkin", even
    /// when the global shield switch is off. Opens the daily bonus limit.
    func checkInBonus(baseURL: String) async throws -> BonusStatus {
        guard currentSession() != nil else {
            throw AccountError("Войдите в аккаунт Melon API.", unauthorized: true)
        }
        // The bonus_checkin binding includes the dashboard session id, so the
        // challenge and its verify carry the access token as well.
        let token = try await ensureValidToken(baseURL: baseURL)
        guard let shield = try await shieldProofToken(
            action: "bonus_checkin",
            baseURL: baseURL,
            force: true,
            bearer: token.accessToken
        ) else {
            throw AccountError("Не удалось пройти проверку Melon Shield. Попробуйте ещё раз.")
        }
        let json = try await authorizedRequest(
            method: "POST",
            path: "/api/token/bonus/check-in",
            baseURL: baseURL,
            headers: ["X-Melon-Shield": shield],
            timeout: 40
        )
        let data = json["data"] as? [String: Any] ?? [:]
        let bonus = Self.parseBonus(data)
        updateSession { $0.bonus = bonus }
        return bonus
    }

    func fetchBonus(baseURL: String) async throws -> BonusStatus {
        let original = currentSession()
        let json = try await authorizedRequest(method: "GET", path: "/api/token/bonus", baseURL: baseURL)
        try Task.checkCancellation()
        guard let data = json["data"] as? [String: Any], !data.isEmpty else {
            throw AccountError("Сервер не вернул данные о лимите Free-моделей.")
        }
        let bonus = Self.parseBonus(data)
        updateSession {
            guard $0.user.id == original?.user.id, $0.bonus?.updatedAt == original?.bonus?.updatedAt else { return }
            $0.bonus = bonus
        }
        return bonus
    }

    func signOut(baseURL: String) async {
        let current = currentSession()
        if let current {
            _ = try? await send(method: "POST", path: "/api/user/auth/logout", baseURL: baseURL, bearer: current.accessToken)
        }
        clearStored()
    }

    // MARK: - API key

    /// Makes sure the account has an API key and returns it. The bonus key is
    /// preferred; when it does not exist yet it is created, and as a fallback
    /// any enabled token of the account is revealed.
    func ensureAPIKey(baseURL: String) async throws -> String? {
        guard currentSession() != nil else {
            throw AccountError("Войдите в аккаунт Melon API.", unauthorized: true)
        }
        var bonus = currentSession()?.bonus
        if bonus == nil {
            bonus = try? await fetchBonus(baseURL: baseURL)
        }
        if let key = bonus?.key, key.isEnabled, key.id > 0,
           let revealed = try? await revealTokenKey(id: key.id, baseURL: baseURL) {
            return revealed
        }
        if let created = try? await createBonusKey(baseURL: baseURL) {
            if let key = created.key, key.isEnabled, key.id > 0,
               let revealed = try? await revealTokenKey(id: key.id, baseURL: baseURL) {
                return revealed
            }
        }
        if let tokens = try? await listTokens(baseURL: baseURL) {
            let ordered = tokens.sorted { lhs, rhs in
                let leftBonus = lhs.group.lowercased() == "bonus"
                let rightBonus = rhs.group.lowercased() == "bonus"
                if leftBonus != rightBonus { return leftBonus }
                return lhs.id < rhs.id
            }
            for token in ordered where token.status == 1 {
                if let revealed = try? await revealTokenKey(id: token.id, baseURL: baseURL) {
                    return revealed
                }
            }
        }
        return nil
    }

    private func createBonusKey(baseURL: String) async throws -> BonusStatus {
        let json = try await authorizedRequest(method: "POST", path: "/api/token/bonus", baseURL: baseURL, body: ["group": "bonus"])
        let data = json["data"] as? [String: Any] ?? [:]
        let bonus = Self.parseBonus(data)
        updateSession { $0.bonus = bonus }
        return bonus
    }

    private func revealTokenKey(id: Int, baseURL: String) async throws -> String? {
        let json = try await authorizedRequest(method: "POST", path: "/api/token/\(id)/key", baseURL: baseURL)
        guard let key = (json["data"] as? [String: Any])?["key"] as? String, !key.isEmpty else { return nil }
        updateSession { $0.apiKey = key }
        return key
    }

    private func listTokens(baseURL: String) async throws -> [(id: Int, status: Int, group: String, name: String)] {
        let json = try await authorizedRequest(method: "GET", path: "/api/token/?p=1&size=20", baseURL: baseURL)
        let data = json["data"] as? [String: Any] ?? [:]
        let items = data["items"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let id = Self.intValue(item["id"]), id > 0 else { return nil }
            return (
                id,
                Self.intValue(item["status"]) ?? 0,
                item["group"] as? String ?? "",
                item["name"] as? String ?? ""
            )
        }
    }

    // MARK: - Authorized requests

    private func ensureValidToken(baseURL: String, forceRefresh: Bool = false) async throws -> AccountSession {
        guard let current = currentSession() else {
            throw AccountError("Войдите в аккаунт Melon API.", unauthorized: true)
        }
        if forceRefresh {
            return try await refreshAccessToken(baseURL: baseURL)
        }
        if let expires = current.accessExpiresAt, expires.timeIntervalSinceNow < 30 {
            return try await refreshAccessToken(baseURL: baseURL)
        }
        return current
    }

    private func authorizedRequest(method: String, path: String, baseURL: String, body: [String: Any]? = nil, headers extra: [String: String] = [:], timeout: TimeInterval = 25) async throws -> [String: Any] {
        var current = try await ensureValidToken(baseURL: baseURL)
        var response = try await send(method: method, path: path, baseURL: baseURL, body: body, bearer: current.accessToken, headers: extra, timeout: timeout)
        if response.status == 401 {
            current = try await ensureValidToken(baseURL: baseURL, forceRefresh: true)
            response = try await send(method: method, path: path, baseURL: baseURL, body: body, bearer: current.accessToken, headers: extra, timeout: timeout)
        }
        return try successPayload(response, context: path)
    }

    // MARK: - Melon Shield (proof of work)

    private func shieldProofToken(action: String, baseURL: String, force: Bool = false, bearer: String? = nil) async throws -> String? {
        if !force {
            let statusResponse = try await send(method: "GET", path: "/api/status", baseURL: baseURL, timeout: 20)
            guard (200..<300).contains(statusResponse.status) else { return nil }
            let statusJSON = jsonObject(statusResponse.data)
            guard (statusJSON["success"] as? Bool) != false else { return nil }
            let statusData = statusJSON["data"] as? [String: Any] ?? [:]
            guard (statusData["melon_shield"] as? Bool) == true else { return nil }
        }

        let challengeResponse = try await send(method: "POST", path: "/api/shield/challenge", baseURL: baseURL, body: ["action": action], bearer: bearer, timeout: 20)
        let challengeJSON = try successPayload(challengeResponse, context: "shield/challenge")
        guard let data = challengeJSON["data"] as? [String: Any],
              let id = data["id"] as? String, !id.isEmpty else {
            throw AccountError("Не удалось пройти проверку Melon Shield: сервер не выдал задание.")
        }
        var answer = 0
        if let left = Self.intValue(data["left"]), let right = Self.intValue(data["right"]) {
            answer = left + right
        }
        let proof = Self.pbkdf2Hex(id: id, action: action)
        let verifyResponse = try await send(
            method: "POST",
            path: "/api/shield/verify",
            baseURL: baseURL,
            body: ["action": action, "id": id, "response": proof, "answer": answer],
            bearer: bearer,
            timeout: 20
        )
        let verifyJSON = try successPayload(verifyResponse, context: "shield/verify")
        guard let token = (verifyJSON["data"] as? [String: Any])?["token"] as? String, !token.isEmpty else {
            throw AccountError("Не удалось пройти проверку Melon Shield. Попробуйте ещё раз.")
        }
        return token
    }

    /// PBKDF2-HMAC-SHA256, password = challenge id, salt = "melon-shield:<action>",
    /// 50000 iterations, 32 bytes, lowercase hex — matches the server check.
    static func pbkdf2Hex(id: String, action: String) -> String {
        let key = SymmetricKey(data: Data(id.utf8))
        var block = Data("melon-shield:\(action)".utf8)
        block.append(contentsOf: [0, 0, 0, 1])
        var u = Data(HMAC<SHA256>.authenticationCode(for: block, using: key))
        var derived = u
        for _ in 1..<50_000 {
            u = Data(HMAC<SHA256>.authenticationCode(for: u, using: key))
            for index in derived.indices {
                derived[index] ^= u[index]
            }
        }
        return derived.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - HTTP

    private static func origin(from baseURL: String) -> URL? {
        var raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while raw.hasSuffix("/") { raw.removeLast() }
        guard var components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.host != nil else { return nil }
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private func send(
        method: String,
        path: String,
        baseURL: String,
        body: [String: Any]? = nil,
        bearer: String? = nil,
        headers extra: [String: String] = [:],
        timeout: TimeInterval = 25
    ) async throws -> AccountHTTPResponse {
        guard let origin = Self.origin(from: baseURL) else {
            throw AccountError("Некорректный Base URL Melon API. Пример: https://api.melon.su/v1")
        }
        guard let url = URL(string: path, relativeTo: origin) else {
            throw AccountError("Некорректный путь запроса: \(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.siteOrigin, forHTTPHeaderField: "Origin")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if let bearer, !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        for (key, value) in extra {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let cookie = cookieHeader()
        if !cookie.isEmpty {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        do {
            let (data, response) = try await Self.urlSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AccountError("Сервер Melon API не вернул HTTP-ответ.")
            }
            var rawCookies: [String] = []
            for (key, value) in http.allHeaderFields {
                guard let name = key as? String, name.lowercased() == "set-cookie" else { continue }
                if let text = value as? String {
                    rawCookies.append(text)
                } else if let list = value as? [String] {
                    rawCookies.append(contentsOf: list)
                } else {
                    rawCookies.append("\(value)")
                }
            }
            absorbCookies(rawCookies)
            return AccountHTTPResponse(status: http.statusCode, data: data, setCookies: rawCookies)
        } catch let error as AccountError {
            throw error
        } catch let error as URLError {
            throw AccountError("Нет соединения с Melon API: \(error.localizedDescription)")
        } catch {
            throw AccountError("Ошибка сети: \(error.localizedDescription)")
        }
    }

    private func jsonObject(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func successPayload(_ response: AccountHTTPResponse, context: String) throws -> [String: Any] {
        let json = jsonObject(response.data)
        let success = json["success"] as? Bool
        if (200..<300).contains(response.status), success != false {
            return json
        }
        let code = json["code"] as? String
        let serverMessage = (json["message"] as? String) ?? ""
        let message = Self.localizedServerMessage(serverMessage, code: code, status: response.status)
        throw AccountError(message, unauthorized: response.status == 401)
    }

    // MARK: - Cookies

    private func cookieHeader() -> String {
        lock.lock()
        defer { lock.unlock() }
        return cookies.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "; ")
    }

    private func cookieSnapshot() -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return cookies
    }

    private func absorbCookies(_ rawValues: [String]) {
        guard !rawValues.isEmpty else { return }
        var changed = false
        lock.lock()
        for raw in rawValues {
            for cookie in Self.parseSetCookies(raw) {
                if cookie.remove {
                    if cookies[cookie.name] != nil {
                        cookies.removeValue(forKey: cookie.name)
                        changed = true
                    }
                } else if cookies[cookie.name] != cookie.value {
                    cookies[cookie.name] = cookie.value
                    changed = true
                }
            }
        }
        if changed, var value = session {
            value.cookies = cookies
            value.refreshToken = cookies[Self.refreshCookieName]
            value.savedAt = Date()
            session = value
            lock.unlock()
            persist(value)
            return
        }
        lock.unlock()
    }

    static func parseSetCookies(_ raw: String) -> [(name: String, value: String, remove: Bool)] {
        var result: [(name: String, value: String, remove: Bool)] = []
        var normalized = raw
        if let regex = try? NSRegularExpression(pattern: ",(?=\\s*[A-Za-z0-9_.-]+=)") {
            let ns = raw as NSString
            let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                if let range = Range(match.range, in: normalized) {
                    normalized.replaceSubrange(range, with: "\n")
                }
            }
        }
        for line in normalized.split(whereSeparator: \.isNewline) {
            let segment = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !segment.isEmpty else { continue }
            let parts = segment.split(separator: ";", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            guard let first = parts.first, let eq = first.firstIndex(of: "=") else { continue }
            let name = String(first[..<eq]).trimmingCharacters(in: .whitespaces)
            var value = String(first[first.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.hasPrefix("$") else { continue }
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast())
            }
            var remove = value.isEmpty
            for attr in parts.dropFirst() {
                let lower = attr.lowercased()
                if lower.hasPrefix("max-age="), let age = Int(lower.dropFirst("max-age=".count)), age <= 0 {
                    remove = true
                }
            }
            result.append((name, value, remove))
        }
        return result
    }

    // MARK: - Parsing

    private func sessionFromAuthData(_ data: [String: Any]) throws -> AccountSession {
        guard let token = data["access_token"] as? String, !token.isEmpty else {
            throw AccountError("Сервер не выдал токен сессии.")
        }
        let expires = Self.intValue(data["access_expires_at"]).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        let userData = data["user"] as? [String: Any] ?? [:]
        var user = Self.parseUser(userData)
        if user.id == 0, let existing = currentSession()?.user {
            user = existing
        }
        let sessionData = data["session"] as? [String: Any] ?? [:]
        let sid = sessionData["sid"] as? String
        let jar = cookieSnapshot()
        return AccountSession(
            accessToken: token,
            accessExpiresAt: expires,
            refreshToken: jar[Self.refreshCookieName],
            cookies: jar,
            user: user,
            sessionID: sid,
            bonus: nil,
            apiKey: nil,
            savedAt: Date()
        )
    }

    static func parseUser(_ data: [String: Any]) -> AccountUser {
        let id = intValue(data["id"]) ?? 0
        let username = data["username"] as? String ?? ""
        let display = data["display_name"] as? String ?? ""
        let email = data["email"] as? String ?? ""
        return AccountUser(
            id: id,
            username: username,
            displayName: display.isEmpty ? username : display,
            email: email,
            role: intValue(data["role"]) ?? 0,
            group: data["group"] as? String ?? "",
            quota: intValue(data["quota"]) ?? 0,
            usedQuota: intValue(data["used_quota"]) ?? 0
        )
    }

    static func parseBonus(_ data: [String: Any]) -> BonusStatus {
        var bonus = BonusStatus()
        bonus.group = data["group"] as? String ?? "bonus"
        bonus.unlimited = boolValue(data["unlimited"])
        bonus.duplicateKeyRevoked = boolValue(data["duplicate_key_revoked"])
        if let key = data["key"] as? [String: Any] {
            bonus.key = BonusKeyInfo(
                id: intValue(key["id"]) ?? 0,
                status: intValue(key["status"]) ?? 0,
                name: key["name"] as? String ?? "Bonus",
                maskedKey: key["masked_key"] as? String
            )
        }
        bonus.limit = intValue(data["limit"]) ?? 0
        bonus.used = intValue(data["used"]) ?? 0
        bonus.reserved = intValue(data["reserved"]) ?? 0
        bonus.remaining = intValue(data["remaining"]) ?? 0
        bonus.checkedIn = boolValue(data["checked_in"])
        if let resets = intValue(data["resets_at"]), resets > 0 {
            bonus.resetsAt = Date(timeIntervalSince1970: TimeInterval(resets))
        }
        if let names = data["models"] as? [String] {
            bonus.models = names
        } else if let raw = data["models"] as? [Any] {
            bonus.models = raw.compactMap { $0 as? String }
        }
        bonus.rankName = data["rank_name"] as? String ?? ""
        bonus.rankNumber = intValue(data["rank_number"]) ?? 0
        bonus.daysActive = intValue(data["days_active"]) ?? 0
        bonus.affCount = intValue(data["aff_count"]) ?? 0
        if let next = data["next_rank"] as? [String: Any] {
            bonus.nextRank = BonusRankInfo(
                name: next["name"] as? String ?? "",
                minDays: intValue(next["min_days"]) ?? 0,
                minReferrals: intValue(next["min_referrals"]) ?? 0
            )
        }
        bonus.rpmLimit = intValue(data["rpm_limit"]) ?? 0
        bonus.concurrentLimit = intValue(data["concurrent_limit"]) ?? 0
        bonus.blocked = boolValue(data["blocked"])
        bonus.blockedReason = data["blocked_reason"] as? String ?? ""
        bonus.affCode = data["aff_code"] as? String ?? ""
        bonus.referralURL = data["referral_url"] as? String ?? ""
        bonus.telegramReferralURL = data["telegram_referral_url"] as? String ?? ""
        bonus.updatedAt = Date()
        return bonus
    }

    static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let int = value as? Int { return int }
        if let double = value as? Double { return Int(double) }
        if let text = value as? String { return Int(text) }
        return nil
    }

    static func boolValue(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String {
            return ["1", "true", "yes"].contains(text.lowercased())
        }
        return false
    }

    static func localizedServerMessage(_ raw: String, code: String?, status: Int) -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let map: [String: String] = [
            "Verification code is incorrect or has expired": "Код неверный или истёк. Запросите новый код.",
            "No matching account. Check your email or sign up.": "Аккаунт с такой почтой не найден. Зарегистрируйтесь на melon.su.",
            "Please wait before requesting another verification code.": "Подождите минуту перед повторной отправкой кода.",
            "Invalid parameters": "Проверьте адрес почты и попробуйте снова.",
            "Failed to send verification email": "Не удалось отправить письмо с кодом. Попробуйте позже.",
            "Please try again later.": "Сервер временно недоступен. Попробуйте позже.",
            "Melon Shield verification failed. Please try again.": "Не удалось пройти проверку Melon Shield. Попробуйте ещё раз.",
            "User has been banned": "Аккаунт заблокирован.",
            "Link Telegram in your profile and verify your subscriptions in the bot to use Bonus.": "Бонусный доступ не активирован: привяжите Telegram в профиле и подтвердите подписки в боте Melon API.",
            "This email is already registered. Sign in instead.": "Эта почта уже зарегистрирована — войдите по коду из письма.",
            "a dashboard login session is required": "Сессия входа не найдена — войдите по почте заново.",
            "Unauthorized": "Сессия истекла — войдите по почте заново.",
            "request origin is not allowed": "Сервер отклонил Origin запроса — проверьте Base URL.",
            "Invalid token": "Токен сессии недействителен — войдите по почте заново."
        ]
        if !key.isEmpty {
            if let translated = map[key] { return translated }
            if key.hasPrefix("Invalid input") { return "Проверьте введённые данные." }
            if key.hasPrefix("Failed to send verification email") { return "Не удалось отправить письмо с кодом. Попробуйте позже." }
            return key
        }
        if status == 401 || code == "AUTH_UNAUTHORIZED" || code == "AUTH_REFRESH_INVALID" || code == "AUTH_SESSION_REQUIRED" {
            return "Сессия истекла — войдите по почте заново."
        }
        if code == "AUTH_ORIGIN_FORBIDDEN" {
            return "Сервер отклонил Origin запроса — проверьте Base URL."
        }
        if let code, !code.isEmpty {
            return "Ошибка сервера (\(code))."
        }
        return "Ошибка сервера (HTTP \(status))."
    }
}
