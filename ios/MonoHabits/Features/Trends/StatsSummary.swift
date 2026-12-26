import Foundation

/// Derived numbers for the Trends screen, computed on-device from the heatmap
/// using the *local* calendar (the server computes its streak in UTC).
struct StatsSummary {
    let byDate: [String: HeatmapDay]
    let currentStreak: Int
    let longestStreak: Int
    let perfectDays: Int
    let trackedDays: Int

    init(_ stats: Stats?, today: Date = Date()) {
        let heatmap = stats?.heatmap ?? []
        var map: [String: HeatmapDay] = [:]
        for d in heatmap { map[d.date] = d }
        byDate = map

        let active = Set(heatmap.filter { $0.count > 0 }.map(\.date))
        trackedDays = active.count
        perfectDays = heatmap.filter { $0.total > 0 && $0.count >= $0.total }.count

        // Current streak: consecutive days with ≥1 completion ending today,
        // or ending yesterday if today hasn't been started yet.
        var cursor = Day.startOfDay(today)
        if !active.contains(Day.key(cursor)) { cursor = Day.add(-1, to: cursor) }
        var streak = 0
        while active.contains(Day.key(cursor)) {
            streak += 1
            cursor = Day.add(-1, to: cursor)
        }
        currentStreak = streak

        // Longest streak across all history.
        let sorted = active.compactMap(Day.date).sorted()
        var best = 0, run = 0
        var prev: Date?
        for d in sorted {
            if let p = prev, Day.calendar.dateComponents([.day], from: p, to: d).day == 1 {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            prev = d
        }
        longestStreak = best
    }

    func day(_ date: Date) -> HeatmapDay? { byDate[Day.key(date)] }

    /// Average completion over the given days (only days that were tracked).
    func averageRatio(_ days: [Date]) -> Double? {
        let tracked = days.compactMap(day).filter { $0.total > 0 }
        guard !tracked.isEmpty else { return nil }
        return tracked.map(\.ratio).reduce(0, +) / Double(tracked.count)
    }
}
