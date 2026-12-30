import Foundation

struct APIError: LocalizedError {
    let status: Int
    let message: String

    var errorDescription: String? { message }

    var isUnauthorized: Bool { status == 401 }
    /// Network-level failure (no response from the server at all).
    var isOffline: Bool { status == -1 }
}

/// Thin client for the MonoHabits backend (the same Express API the web app uses).
final class APIClient {
    static let shared = APIClient()

    static let defaultBaseURL = URL(string: "https://mono-habits.vercel.app")!

    /// Overridable from Settings → Server for local development.
    var baseURL: URL {
        #if DEBUG
        // Launch argument: -api_base_url http://localhost:3000
        if let s = UserDefaults.standard.string(forKey: "api_base_url"), let u = URL(string: s) { return u }
        #endif
        #if DEBUG
        if let s = AppGroup.defaults.string(forKey: "api_base_url"), let u = URL(string: s), !s.isEmpty {
            return u
        }
        #endif
        return Self.defaultBaseURL
    }

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpCookieAcceptPolicy = .never // auth is via Bearer token only
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    // MARK: - Core

    private func send(_ method: String, _ path: String, body: Encodable? = nil, retryAuth: Bool = true) async throws -> Data {
        guard let url = URL(string: path, relativeTo: baseURL)?.absoluteURL else {
            throw APIError(status: 0, message: "Bad URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Day.appLocale.identifier, forHTTPHeaderField: "Accept-Language")
        if let token = SecureStore.get(.token) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try encoder.encode(AnyEncodable(body))
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError(status: -1, message: "You're offline. Check your connection.")
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 401, retryAuth, !path.hasPrefix("api/auth/") {
            // Token expired: renew silently with the stored credentials, then retry once.
            if try await renewSession() {
                return try await send(method, path, body: body, retryAuth: false)
            }
        }

        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
                ?? HTTPURLResponse.localizedString(forStatusCode: status).capitalized
            throw APIError(status: status, message: message)
        }
        return data
    }

    private func call<T: Decodable>(_ method: String, _ path: String, body: Encodable? = nil) async throws -> T {
        let data = try await send(method, path, body: body)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError(status: 0, message: "Unexpected response from server.")
        }
    }

    private func fire(_ method: String, _ path: String, body: Encodable? = nil) async throws {
        _ = try await send(method, path, body: body)
    }

    // MARK: - Auth

    @discardableResult
    func login(email: String, password: String) async throws -> AuthResponse {
        let res: AuthResponse = try await call("POST", "api/auth/login", body: ["email": email, "password": password, "client": "ios"])
        store(res, email: email, password: password)
        return res
    }

    func register(email: String, password: String) async throws -> AuthResponse {
        let res: AuthResponse = try await call("POST", "api/auth/register", body: ["email": email, "password": password, "client": "ios"])
        store(res, email: email, password: password)
        return res
    }

    func resetPassword(email: String, recoveryCode: String, newPassword: String) async throws {
        try await fire("POST", "api/auth/reset-password", body: [
            "email": email, "recoveryCode": recoveryCode, "newPassword": newPassword,
        ])
    }

    func logout() async {
        try? await fire("POST", "api/auth/logout")
        SecureStore.clearAll()
    }

    func deleteAccount(password: String) async throws {
        try await fire("DELETE", "api/auth/account", body: ["password": password])
        SecureStore.clearAll()
    }

    // MARK: - Recovery & profile

    func authConfig() async -> AuthConfig {
        (try? await call("GET", "api/auth/config")) ?? AuthConfig(emailReset: false)
    }

    func sendResetCode(email: String) async throws {
        try await fire("POST", "api/auth/forgot", body: ["email": email])
    }

    func resetPassword(email: String, emailCode: String, newPassword: String) async throws {
        try await fire("POST", "api/auth/reset-password", body: ["email": email, "code": emailCode, "newPassword": newPassword])
    }

    func me() async throws -> Me { try await call("GET", "api/auth/me") }

    func updateName(_ name: String) async throws {
        try await fire("PUT", "api/auth/profile", body: ["name": name])
    }

    // MARK: - Friends

    func friends(on date: String) async throws -> [FriendSummary] {
        try await call("GET", "api/friends?date=\(date)")
    }

    func friend(_ id: Int, on date: String) async throws -> FriendDetail {
        try await call("GET", "api/friends/\(id)?date=\(date)")
    }

    func inviteLink() async throws -> InviteLink { try await call("POST", "api/friends/invite") }

    func inviteInfo(_ token: String) async throws -> InviteInfo { try await call("GET", "api/friends/invite/\(token)") }

    func acceptInvite(_ token: String) async throws -> AcceptedInvite {
        try await call("POST", "api/friends/accept", body: ["token": token])
    }

    func removeFriend(_ id: Int) async throws { try await fire("DELETE", "api/friends/\(id)") }

    /// Ends the friendship, stops punches and re-friending; `reason` also files a report.
    func blockFriend(_ id: Int, reason: String?) async throws {
        struct Body: Encodable { let report: Bool; let reason: String? }
        try await fire("POST", "api/friends/\(id)/block", body: Body(report: reason != nil, reason: reason))
    }

    /// Sends a prewritten punch. Server refuses (403) until you've done half your own day.
    func punch(_ friendID: Int, _ punch: Punch, date: String) async throws {
        try await fire("POST", "api/friends/\(friendID)/punch", body: ["message": punch.rawValue, "date": date])
    }

    /// Punches you haven't seen yet (marked seen by the server).
    func newPunches() async throws -> [ReceivedPunch] { try await call("GET", "api/punches") }

    func unregisterDevice(token: String) async throws {
        try await fire("DELETE", "api/devices", body: ["token": token])
    }

    /// Registers this device for push notifications.
    func registerDevice(token: String) async throws {
        #if DEBUG
        let env = "development"
        #else
        let env = "production"
        #endif
        try await fire("POST", "api/devices", body: ["token": token, "env": env, "lang": Day.appLocale.language.languageCode?.identifier ?? "en"])
    }

    var hasSession: Bool { SecureStore.get(.token) != nil }

    private func store(_ res: AuthResponse, email: String, password: String) {
        guard let token = res.token else { return }
        SecureStore.set(token, for: .token)
        SecureStore.set(email.lowercased().trimmingCharacters(in: .whitespaces), for: .email)
        // Servers that issue long-lived app tokens (365 d) don't need the password
        // for silent renewal, so it isn't kept. Older servers issue 7-day tokens.
        let lifetime = Self.tokenLifetime(token) ?? 0
        SecureStore.set(lifetime > 30 * 86_400 ? nil : password, for: .password)
    }

    /// Seconds between a JWT's `iat` and `exp`, if readable.
    static func tokenLifetime(_ jwt: String) -> TimeInterval? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        guard let data = Data(base64Encoded: b64),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let iat = claims["iat"] as? Double, let exp = claims["exp"] as? Double else { return nil }
        return exp - iat
    }

    private func renewSession() async throws -> Bool {
        guard let email = SecureStore.get(.email), let password = SecureStore.get(.password) else { return false }
        do {
            try await login(email: email, password: password)
            return true
        } catch let e as APIError where e.status == 401 {
            // Password changed elsewhere: the stored credentials are useless now.
            SecureStore.clearAll()
            return false
        }
    }

    // MARK: - Habits

    func habits(on date: String) async throws -> [Habit] {
        try await call("GET", "api/habits?date=\(date)")
    }

    func archivedHabits() async throws -> [Habit] {
        try await call("GET", "api/habits/archived")
    }

    /// Fields of a habit the user edits. `goal` nil = default (1 for build, 0 for avoid).
    struct HabitFields: Encodable {
        var title: String
        var frequency: String = "daily"
        var kind: String = HabitKind.build.rawValue
        var goal: Int?
        var unit: String?
        var period: String = HabitPeriod.day.rawValue
        var options: [String] = []

        enum CodingKeys: String, CodingKey { case title, frequency, kind, goal, unit, period, options }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(title, forKey: .title)
            try c.encode(frequency, forKey: .frequency)
            try c.encode(kind, forKey: .kind)
            try c.encode(period, forKey: .period)
            try c.encode(options, forKey: .options)
            // Explicit nulls so the server resets goal/unit when they're cleared.
            if let goal { try c.encode(goal, forKey: .goal) } else { try c.encodeNil(forKey: .goal) }
            if let unit { try c.encode(unit, forKey: .unit) } else { try c.encodeNil(forKey: .unit) }
        }
    }

    func createHabit(_ fields: HabitFields) async throws -> Int {
        let res: CreatedResponse = try await call("POST", "api/habits", body: fields)
        return res.id
    }

    func createHabit(title: String, frequency: String = "daily") async throws -> Int {
        try await createHabit(HabitFields(title: title, frequency: frequency))
    }

    func updateHabit(id: Int, fields: HabitFields) async throws {
        try await fire("PUT", "api/habits/\(id)", body: fields)
    }

    struct HistoryEntry: Decodable {
        let date: String
        let status: String?
        let value: Int?
        let variant: String?
        enum CodingKeys: String, CodingKey { case date, status, value, variant }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            date = String(((try? c.decode(String.self, forKey: .date)) ?? "").prefix(10))
            status = try? c.decodeIfPresent(String.self, forKey: .status)
            value = c.flexIntIfPresent(.value)
            variant = (try? c.decodeIfPresent(String.self, forKey: .variant)) ?? nil
        }
    }

    /// One habit's full history (by id, so habits sharing a name never mix).
    func habitHistory(id: Int) async throws -> [HistoryEntry] {
        try await call("GET", "api/habits/\(id)/history")
    }

    /// Numeric habits: set the amount logged for a day.
    func setValue(id: Int, date: String, value: Int) async throws -> StatusResponse {
        struct Body: Encodable { let date: String; let value: Int }
        return try await call("POST", "api/habits/\(id)/value", body: Body(date: date, value: value))
    }

    /// Returns false when the server doesn't support ordering yet (older deploy).
    func reorderHabits(_ ids: [Int]) async throws -> Bool {
        do {
            try await fire("PUT", "api/habits/order", body: ["ids": ids])
            return true
        } catch let e as APIError where e.status == 404 || e.status == 400 {
            return false
        }
    }

    func updateHabit(id: Int, title: String, frequency: String) async throws {
        try await fire("PUT", "api/habits/\(id)", body: ["title": title, "frequency": frequency])
    }

    func archiveHabit(id: Int) async throws {
        try await fire("DELETE", "api/habits/\(id)")
    }

    func restoreHabit(id: Int) async throws {
        try await fire("POST", "api/habits/\(id)/restore")
    }

    func toggle(id: Int, date: String, variant: String? = nil) async throws -> HabitStatus? {
        var body = ["date": date]
        if let variant { body["variant"] = variant }
        let res: StatusResponse = try await call("POST", "api/habits/\(id)/toggle", body: body)
        return res.status
    }

    func skip(id: Int, date: String) async throws -> HabitStatus? {
        let res: StatusResponse = try await call("POST", "api/habits/\(id)/skip", body: ["date": date])
        return res.status
    }

    // MARK: - Stats

    func stats() async throws -> Stats {
        try await call("GET", "api/stats")
    }

    func dayDetail(_ date: String) async throws -> DayDetail {
        try await call("GET", "api/completions/\(date)")
    }

    // MARK: - Milestones

    func milestones() async throws -> [Milestone] {
        let res: MilestonesResponse = try await call("GET", "api/milestones")
        return res.nodes.sorted { $0.id < $1.id }
    }

    func createMilestone(title: String) async throws -> Milestone {
        struct Body: Encodable { let title: String; let x = 0.0; let y = 0.0; let status = "locked" }
        return try await call("POST", "api/milestones", body: Body(title: title))
    }

    func updateMilestone(_ m: Milestone) async throws {
        struct Body: Encodable { let title: String; let x: Double; let y: Double; let status: String }
        try await fire("PUT", "api/milestones/\(m.id)", body: Body(title: m.title, x: m.x, y: m.y, status: m.status.rawValue))
    }

    func deleteMilestone(id: Int) async throws {
        try await fire("DELETE", "api/milestones/\(id)")
    }

    // MARK: - Data

    func exportCSV() async throws -> Data {
        try await send("GET", "api/export")
    }

    func importRows(_ rows: [ImportRow]) async throws -> Int {
        let res: ImportResponse = try await call("POST", "api/import", body: ["data": rows])
        if res.success != true { throw APIError(status: 0, message: res.error ?? "Import failed") }
        return res.count ?? 0
    }

    func resetAllData() async throws {
        try await fire("POST", "api/reset")
    }

    func loadSampleData() async throws {
        try await fire("POST", "api/seed")
    }
}

/// Type-erased Encodable so `send` can take any body.
private struct AnyEncodable: Encodable {
    let value: Encodable
    init(_ value: Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
