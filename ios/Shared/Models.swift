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
    /// Numeric habit with some progress, below its goal.
    case partial
    /// Avoid habit: it happened (smoked, fast food…).
    case slipped
}

/// Build = do it (read, workout). Avoid = don't do it (smoking, fast food).
enum HabitKind: String, Codable, Hashable {
    case build, avoid
}

/// Day = goal per day. Week = goal (build) or max (avoid) per ISO week, e.g. "3× sport", "fast food max 1×".
enum HabitPeriod: String, Codable, Hashable {
    case day, week
}

struct Habit: Codable, Identifiable, Hashable {
    let id: Int
    var title: String
    var frequency: String
    var status: HabitStatus?
    var kind: HabitKind = .build
    /// Build: amount needed to count as done (default 1 — one page counts).
    /// Avoid: amount allowed per day (default 0).
    var goal: Int = 1
    /// Set for habits tracked as a number ("pages", "glasses", "times").
    var unit: String?
    /// Amount logged on the shown day (numeric habits).
    var value: Int?
    /// False on days before the habit existed: shown, but not counted.
    var started = true
    /// Server-side position (nil on backends without sort_order).
    var sortOrder: Int?
    var period: HabitPeriod = .day
    /// Variants to pick from when ticking ("Running", "Gym", "Other").
    var options: [String] = []
    /// Variant logged on the shown day.
    var variant: String?
    /// Weekly habits: amount so far this ISO week (ticks count 1).
    var weekAmount = 0

    var isWeekly: Bool { period == .week }
    /// Weekly goal met so far (avoid: still at or under the max).
    var weekDone: Bool { kind == .avoid ? weekAmount <= goal : weekAmount >= goal }

    var isSkipped: Bool { status == .skipped }
    /// Done for the day under the shared rules (see backend habitLogic.ts):
    /// build → completed; avoid → no slip.
    var isCompleted: Bool {
        switch kind {
        case .build: status == .completed
        case .avoid: status != .slipped && status != .skipped
        }
    }
    var isSlipped: Bool { status == .slipped }
    /// Tracked as an amount (stepper) rather than a single tap.
    /// Weekly habits are ticks unless they have a unit (the goal is per week, not per tap).
    var isNumeric: Bool { unit != nil || (!isWeekly && (kind == .build ? goal > 1 : goal > 0)) }

    /// Done for `date` under the shared rules: weekly habits are judged by the week on Sundays.
    func isDone(on date: Date) -> Bool {
        if isWeekly && Day.weekdayIndex(date) == 6 && !isSkipped { return weekDone }
        return isCompleted
    }

    init(id: Int, title: String, frequency: String = "daily", status: HabitStatus? = nil,
         kind: HabitKind = .build, goal: Int? = nil, unit: String? = nil, value: Int? = nil) {
        self.id = id
        self.title = title
        self.frequency = frequency
        self.status = status
        self.kind = kind
        self.goal = goal ?? (kind == .avoid ? 0 : 1)
        self.unit = unit
        self.value = value
    }

    enum CodingKeys: String, CodingKey {
        case id, title, frequency, status, kind, goal, unit, value, started, sortOrder = "sort_order"
        case period, options, variant, weekAmount = "week_amount"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexInt(.id)
        sortOrder = c.flexIntIfPresent(.sortOrder)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        frequency = (try? c.decode(String.self, forKey: .frequency)) ?? "daily"
        status = (try? c.decodeIfPresent(String.self, forKey: .status)).flatMap { $0.flatMap(HabitStatus.init(rawValue:)) }
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)).flatMap { $0.flatMap(HabitKind.init(rawValue:)) } ?? .build
        goal = c.flexIntIfPresent(.goal) ?? (kind == .avoid ? 0 : 1)
        unit = (try? c.decodeIfPresent(String.self, forKey: .unit)) ?? nil
        if unit?.isEmpty == true { unit = nil }
        value = c.flexIntIfPresent(.value)
        started = (try? c.decode(Bool.self, forKey: .started)) ?? true
        period = (try? c.decodeIfPresent(String.self, forKey: .period)).flatMap { $0.flatMap(HabitPeriod.init(rawValue:)) } ?? .day
        options = (try? c.decodeIfPresent([String].self, forKey: .options)) ?? []
        variant = (try? c.decodeIfPresent(String.self, forKey: .variant)) ?? nil
        weekAmount = c.flexIntIfPresent(.weekAmount) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(frequency, forKey: .frequency)
        try c.encodeIfPresent(status?.rawValue, forKey: .status)
        try c.encode(kind.rawValue, forKey: .kind)
        try c.encode(goal, forKey: .goal)
        try c.encodeIfPresent(unit, forKey: .unit)
        try c.encodeIfPresent(value, forKey: .value)
        try c.encode(started, forKey: .started)
        try c.encodeIfPresent(sortOrder, forKey: .sortOrder)
        try c.encode(period.rawValue, forKey: .period)
        try c.encode(options, forKey: .options)
        try c.encodeIfPresent(variant, forKey: .variant)
        try c.encode(weekAmount, forKey: .weekAmount)
    }

    /// What a tap does (mirrors backend /toggle): build → done ⇄ not done
    /// (numeric jumps to the goal); avoid → slipped ⇄ clean.
    func toggled(variant: String? = nil) -> Habit {
        var h = self
        switch kind {
        case .build:
            let done = status == .completed
            // Picking a different variant on a done day switches it (mirrors the server).
            if done, let variant, variant != self.variant { h.variant = variant; return h }
            h.status = done ? nil : .completed
            h.value = done ? nil : (isNumeric && !isWeekly ? goal : nil)
            h.variant = done ? nil : variant
            if isWeekly { h.weekAmount = max(0, weekAmount + (done ? -(value ?? 1) : 1)) }
        case .avoid:
            let slipped = status == .slipped
            h.status = slipped ? nil : .slipped
            h.value = slipped ? nil : (isWeekly ? nil : goal + 1)
            if isWeekly { h.weekAmount = max(0, weekAmount + (slipped ? -(value ?? 1) : 1)) }
        }
        return h
    }

    /// Status implied by a logged amount (mirrors backend statusForValue).
    func status(forValue v: Int) -> HabitStatus? {
        if isWeekly { return v > 0 ? (kind == .avoid ? .slipped : .completed) : nil }
        switch kind {
        case .avoid: return v > goal ? .slipped : (v == 0 ? nil : .completed)
        case .build: return v <= 0 ? nil : (v >= goal ? .completed : .partial)
        }
    }
}

struct StatusResponse: Decodable {
    let status: HabitStatus?
    let value: Int?

    enum CodingKeys: String, CodingKey { case status, value }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = (try? c.decodeIfPresent(String.self, forKey: .status)).flatMap { $0.flatMap(HabitStatus.init(rawValue:)) }
        value = c.flexIntIfPresent(.value)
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
    /// Monday-first weekday names in the app's language.
    static var shortNames: [String] { mondayFirst(\.veryShortStandaloneWeekdaySymbols) }
    static var names: [String] { mondayFirst(\.shortStandaloneWeekdaySymbols) }

    private static func mondayFirst(_ kp: KeyPath<DateFormatter, [String]>) -> [String] {
        let f = DateFormatter(); f.locale = Day.appLocale
        let s = f[keyPath: kp] // Sunday-first
        return Array(s[1...]) + [s[0]]
    }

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
        if days == [1, 2, 3, 4, 5] { return String(localized: "Weekdays") }
        if days == [6, 7] { return String(localized: "Weekends") }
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

extension Habit {
    /// Counts toward the day: existed, not skipped, and scheduled (or logged anyway).
    /// Same rule as the backend, so Today and the heatmap agree.
    func counts(on date: Date) -> Bool {
        guard started, !isSkipped else { return false }
        // Weekly: judged on Sundays; other days only a tick counts (a bonus, never a miss).
        if isWeekly { return Day.weekdayIndex(date) == 6 || (kind == .build && status == .completed) }
        if isDue(on: date) { return true }
        return kind == .build ? status != nil : status == .slipped
    }
}

extension Array where Element == Habit {
    /// Habits that count for `date`.
    func due(on date: Date) -> [Habit] { filter { $0.counts(on: date) } }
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
    enum Outcome: String { case done, missed, skipped }

    let title: String
    let status: HabitStatus?
    let outcome: Outcome
    let value: Int?
    let goal: Int?
    let unit: String?

    enum CodingKeys: String, CodingKey { case title, status, outcome, value, goal, unit }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        status = (try? c.decodeIfPresent(String.self, forKey: .status)).flatMap { $0.flatMap(HabitStatus.init(rawValue:)) }
        let raw = (try? c.decodeIfPresent(String.self, forKey: .outcome)) ?? nil
        outcome = raw.flatMap(Outcome.init(rawValue:)) ?? (status == .completed ? .done : status == .skipped ? .skipped : .missed)
        value = c.flexIntIfPresent(.value)
        goal = c.flexIntIfPresent(.goal)
        unit = (try? c.decodeIfPresent(String.self, forKey: .unit)) ?? nil
    }
}

struct DayDetail: Decodable {
    let completions: [DayCompletion]
    let done: Int
    let total: Int

    enum CodingKeys: String, CodingKey { case completions, monthTotal, dayTotal, done }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        completions = (try? c.decode([DayCompletion].self, forKey: .completions)) ?? []
        done = c.flexIntIfPresent(.done) ?? completions.filter { $0.outcome == .done }.count
        total = c.flexIntIfPresent(.dayTotal) ?? c.flexIntIfPresent(.monthTotal) ?? completions.count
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
    let week: FriendWeek?
}

/// A friend's last 7 days, one row per habit.
struct FriendWeek: Decodable, Hashable {
    enum Outcome: String, Decodable { case done, missed, skipped, off }
    struct Row: Decodable, Hashable, Identifiable {
        let id: Int
        let title: String
        let kind: HabitKind
        let period: HabitPeriod
        let days: [Outcome]
        enum CodingKeys: String, CodingKey { case id, title, kind, period, days }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.flexInt(.id)
            title = (try? c.decode(String.self, forKey: .title)) ?? ""
            kind = (try? c.decode(String.self, forKey: .kind)).flatMap(HabitKind.init(rawValue:)) ?? .build
            period = (try? c.decode(String.self, forKey: .period)).flatMap(HabitPeriod.init(rawValue:)) ?? .day
            days = ((try? c.decode([String].self, forKey: .days)) ?? []).map { Outcome(rawValue: $0) ?? .off }
        }
    }
    let days: [String]
    let habits: [Row]
}

/// Prewritten cheeky pushes for friends. Keys match the server (src/push.ts).
enum Punch: String, CaseIterable, Identifiable {
    case couch, watching, excuses, tick, legend
    var id: String { rawValue }
    /// What the friend will read (with your name in front).
    var preview: String {
        switch self {
        case .couch: String(localized: "Get off the couch. Your habits are waiting.")
        case .watching: String(localized: "I'm watching. Today's list isn't going to tick itself.")
        case .excuses: String(localized: "Excuses don't count as reps.")
        case .tick: String(localized: "I already ticked half my day. Your move.")
        case .legend: String(localized: "Legends don't skip days. Prove it.")
        }
    }
}

struct ReceivedPunch: Decodable, Identifiable {
    let id: Int
    let from: String
    let text: String
}

struct InviteLink: Decodable { let token: String; let url: String }
struct InviteInfo: Decodable { let name: String }
struct AcceptedInvite: Decodable {
    struct Friend: Decodable { let id: Int; let name: String }
    let friend: Friend?
}
struct AuthConfig: Decodable { let emailReset: Bool }
struct Me: Decodable { let email: String?; let name: String? }
