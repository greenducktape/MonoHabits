import Foundation

// MARK: - Lenient decoding helpers
// The backend runs on Postgres (via node-pg) in production and SQLite locally.
// pg returns COUNT()/BIGINT as strings and SQLite returns booleans as 0/1, so
// every numeric field is decoded leniently.

extension KeyedDecodingContainer {
    func flexInt(_ key: Key) throws -> Int {
        if let v = try? decode(Int.self, forKey: key) { return v }
        if let v = try? decode(Double.self, forKey: key) { return Int(v) }
        if let s = try? decode(String.self, forKey: key), let v = Int(s) { return v }
        throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Expected an integer")
    }

    func flexIntIfPresent(_ key: Key) -> Int? {
        try? flexInt(key)
    }

    func flexDouble(_ key: Key) -> Double {
        if let v = try? decode(Double.self, forKey: key) { return v }
        if let s = try? decode(String.self, forKey: key), let v = Double(s) { return v }
        return 0
    }
}

// MARK: - Habits

enum HabitStatus: String, Codable, Hashable {
    case completed
    case skipped
}

struct Habit: Codable, Identifiable, Hashable {
    let id: Int
    var title: String
    var frequency: String
    var status: HabitStatus?
    /// Server-side position (nil on backends without sort_order).
    var sortOrder: Int?
    /// Not touched for 30+ days; the server hides these unless asked.
    var isInactive = false

    var isCompleted: Bool { status == .completed }
    var isSkipped: Bool { status == .skipped }

    init(id: Int, title: String, frequency: String = "daily", status: HabitStatus? = nil) {
        self.id = id
        self.title = title
        self.frequency = frequency
        self.status = status
    }

    enum CodingKeys: String, CodingKey { case id, title, frequency, status, sortOrder = "sort_order", isInactive = "inactive" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexInt(.id)
        sortOrder = c.flexIntIfPresent(.sortOrder)
        isInactive = (try? c.decode(Bool.self, forKey: .isInactive)) ?? false
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        frequency = (try? c.decode(String.self, forKey: .frequency)) ?? "daily"
        if let raw = try? c.decodeIfPresent(String.self, forKey: .status) {
            status = HabitStatus(rawValue: raw)
        } else {
            status = nil
        }
    }
}

struct StatusResponse: Decodable {
    let status: HabitStatus?

    enum CodingKeys: String, CodingKey { case status }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let raw = try? c.decodeIfPresent(String.self, forKey: .status) {
            status = HabitStatus(rawValue: raw)
        } else {
            status = nil
        }
    }
}

struct CreatedResponse: Decodable {
    let id: Int
    enum CodingKeys: String, CodingKey { case id }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexInt(.id)
    }
}

// MARK: - Schedules

/// ISO weekdays: 1 = Monday … 7 = Sunday. Stored as "daily" or "weekly:1,3,5".
enum Schedule {
    static let shortNames = ["M", "T", "W", "T", "F", "S", "S"]
    static let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    static func days(from frequency: String) -> Set<Int>? {
        guard frequency.hasPrefix("weekly:") else { return nil }
        let days = Set(frequency.dropFirst(7).split(separator: ",").compactMap { Int($0) }.filter { (1...7).contains($0) })
        return days.isEmpty || days.count == 7 ? nil : days
    }

    static func frequency(for days: Set<Int>?) -> String {
        guard let days, !days.isEmpty, days.count < 7 else { return "daily" }
        return "weekly:" + days.sorted().map(String.init).joined(separator: ",")
    }

    static func label(_ frequency: String) -> String? {
        guard let days = days(from: frequency) else { return nil }
        if days == [1, 2, 3, 4, 5] { return "Weekdays" }
        if days == [6, 7] { return "Weekends" }
        return days.sorted().map { names[$0 - 1] }.joined(separator: " · ")
    }
}

extension Habit {
    var scheduledDays: Set<Int>? { Schedule.days(from: frequency) }

    func isDue(on date: Date) -> Bool {
        guard let days = scheduledDays else { return true }
        return days.contains(Day.weekdayIndex(date) + 1)
    }

    func isDue(onKey key: String) -> Bool {
        Day.date(key).map(isDue(on:)) ?? true
    }
}

extension Array where Element == Habit {
    /// Habits that count for `date`: scheduled that day and not skipped.
    func due(on date: Date) -> [Habit] { filter { $0.isDue(on: date) && !$0.isSkipped && !$0.isInactive } }
}

// MARK: - Stats

struct HeatmapDay: Codable, Hashable {
    let date: String
    let count: Int
    let total: Int

    var ratio: Double { total > 0 ? Double(count) / Double(total) : 0 }

    init(date: String, count: Int, total: Int) {
        self.date = date
        self.count = count
        self.total = total
    }

    enum CodingKeys: String, CodingKey { case date, count, total }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = String((try? c.decode(String.self, forKey: .date))?.prefix(10) ?? "")
        count = c.flexIntIfPresent(.count) ?? 0
        total = c.flexIntIfPresent(.total) ?? 0
    }
}

struct Stats: Codable, Hashable {
    var heatmap: [HeatmapDay]
    var totalHabits: Int
    var completionRate: Int
    var currentStreak: Int

    enum CodingKeys: String, CodingKey { case heatmap, totalHabits, completionRate, currentStreak }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        heatmap = (try? c.decode([HeatmapDay].self, forKey: .heatmap)) ?? []
        totalHabits = c.flexIntIfPresent(.totalHabits) ?? 0
        completionRate = c.flexIntIfPresent(.completionRate) ?? 0
        currentStreak = c.flexIntIfPresent(.currentStreak) ?? 0
    }
}

struct DayCompletion: Decodable, Hashable {
    let title: String
    let status: HabitStatus?

    enum CodingKeys: String, CodingKey { case title, status }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        status = (try? c.decodeIfPresent(String.self, forKey: .status)).flatMap { $0.flatMap(HabitStatus.init(rawValue:)) }
    }
}

struct DayDetail: Decodable {
    let completions: [DayCompletion]
    let monthTotal: Int
    /// Newer backends: denominator for this day (excludes unscheduled habits).
    let dayTotal: Int?

    enum CodingKeys: String, CodingKey { case completions, monthTotal, dayTotal }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        completions = (try? c.decode([DayCompletion].self, forKey: .completions)) ?? []
        monthTotal = c.flexIntIfPresent(.monthTotal) ?? 0
        dayTotal = c.flexIntIfPresent(.dayTotal)
    }
}

// MARK: - Milestones ("The Wall")

enum MilestoneStatus: String, Codable, CaseIterable, Hashable {
    case locked, active, completed
}

struct Milestone: Codable, Identifiable, Hashable {
    let id: Int
    var title: String
    var status: MilestoneStatus
    var x: Double
    var y: Double

    init(id: Int, title: String, status: MilestoneStatus, x: Double = 0, y: Double = 0) {
        self.id = id
        self.title = title
        self.status = status
        self.x = x
        self.y = y
    }

    enum CodingKeys: String, CodingKey { case id, title, status, x, y }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexInt(.id)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        status = (try? c.decode(String.self, forKey: .status)).flatMap(MilestoneStatus.init(rawValue:)) ?? .locked
        x = c.flexDouble(.x)
        y = c.flexDouble(.y)
    }
}

struct MilestonesResponse: Decodable {
    let nodes: [Milestone]
}

// MARK: - Auth

struct AuthUser: Decodable {
    let email: String?
    let recoveryCode: String?
}

struct AuthResponse: Decodable {
    let token: String?
    let user: AuthUser?
}

struct ImportRow: Encodable {
    let date: String
    let title: String
    let status: String
    let completed: Bool
}

struct ImportResponse: Decodable {
    let success: Bool?
    let count: Int?
    let error: String?
}

// MARK: - Friends

struct FriendSummary: Decodable, Identifiable, Hashable {
    struct Today: Decodable, Hashable { let done: Int; let total: Int }
    let id: Int
    let name: String
    let today: Today
    let currentStreak: Int
    let completionRate: Int
    let last7: [Double]

    enum CodingKeys: String, CodingKey { case id, name, today, currentStreak, completionRate, last7 }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexInt(.id)
        name = (try? c.decode(String.self, forKey: .name)) ?? "Friend"
        today = (try? c.decode(Today.self, forKey: .today)) ?? Today(done: 0, total: 0)
        currentStreak = c.flexIntIfPresent(.currentStreak) ?? 0
        completionRate = c.flexIntIfPresent(.completionRate) ?? 0
        last7 = (try? c.decode([Double].self, forKey: .last7)) ?? []
    }
}

struct FriendDetail: Decodable {
    let id: Int
    let name: String
    let stats: Stats
    let habits: [Habit]
}

struct InviteLink: Decodable { let token: String; let url: String }
struct InviteInfo: Decodable { let name: String }
struct AcceptedInvite: Decodable {
    struct Friend: Decodable { let id: Int; let name: String }
    let friend: Friend?
}
struct AuthConfig: Decodable { let emailReset: Bool }
struct Me: Decodable { let email: String?; let name: String? }
