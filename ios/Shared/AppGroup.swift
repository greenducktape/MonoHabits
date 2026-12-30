import Foundation

/// Storage shared between the app and the widget extension.
enum AppGroup {
    static let id = "group.com.daniellizardo.monohabits"

    static let defaults: UserDefaults = UserDefaults(suiteName: id) ?? .standard

    static var containerURL: URL {
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["MONOHABITS_CACHE_DIR"] { return URL(fileURLWithPath: dir) }
        #endif
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }
}

/// A tiny JSON-file cache so the app opens instantly (and works read-only
/// offline) and the widget can render without hitting the network.
enum Cache {
    static func url(_ name: String) -> URL {
        AppGroup.containerURL.appendingPathComponent("cache-\(name).json")
    }

    static func save<T: Encodable>(_ value: T, as name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: AppGroup.containerURL, withIntermediateDirectories: true)
        try? data.write(to: url(name), options: .atomic)
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func clearAll() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: AppGroup.containerURL, includingPropertiesForKeys: nil) else { return }
        for f in files where f.lastPathComponent.hasPrefix("cache-") {
            try? fm.removeItem(at: f)
        }
    }
}

/// What the widget shows: one day's habits.
struct DaySnapshot: Codable {
    var date: String
    var habits: [Habit]
    var savedAt: Date = Date()

    private var dayDate: Date { Day.date(date) ?? Date() }
    /// Skipped and unscheduled habits don't count against you.
    var dueHabits: [Habit] { habits.due(on: dayDate) }
    var dueCount: Int { dueHabits.count }
    var completedCount: Int { dueHabits.filter { $0.isDone(on: dayDate) }.count }
}

enum SnapshotStore {
    static func save(_ snapshot: DaySnapshot) {
        Cache.save(snapshot, as: "day-\(snapshot.date)")
        if snapshot.date == Day.todayKey {
            Cache.save(snapshot, as: "today")
        }
    }

    static func load(date: String) -> DaySnapshot? {
        Cache.load(DaySnapshot.self, from: "day-\(date)")
    }

    static func today() -> DaySnapshot? {
        guard let s = Cache.load(DaySnapshot.self, from: "today"), s.date == Day.todayKey else {
            // Yesterday's snapshot: keep the habit list but clear the statuses.
            if let old = Cache.load(DaySnapshot.self, from: "today") {
                return DaySnapshot(date: Day.todayKey, habits: old.habits.map { Habit(id: $0.id, title: $0.title, frequency: $0.frequency) })
            }
            return nil
        }
        return s
    }
}
