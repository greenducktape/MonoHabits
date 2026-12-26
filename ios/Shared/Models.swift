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

    var isCompleted: Bool { status == .completed }
    var isSkipped: Bool { status == .skipped }

    init(id: Int, title: String, frequency: String = "daily", status: HabitStatus? = nil) {
        self.id = id
        self.title = title
        self.frequency = frequency
        self.status = status
    }

    enum CodingKeys: String, CodingKey { case id, title, frequency, status }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexInt(.id)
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

    enum CodingKeys: String, CodingKey { case completions, monthTotal }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        completions = (try? c.decode([DayCompletion].self, forKey: .completions)) ?? []
        monthTotal = c.flexIntIfPresent(.monthTotal) ?? 0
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
