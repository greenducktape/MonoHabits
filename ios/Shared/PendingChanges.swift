import Foundation

/// Habit ticks made while offline. Stores the *intended* status per habit/day,
/// then replays them against the server's current state with the existing
/// toggle/skip endpoints (which flip state, so we can't just resend them).
enum PendingChanges {
    struct Change: Codable, Hashable {
        let habitID: Int
        let date: String
        let status: HabitStatus? // nil = cleared
        /// Numeric habits: the amount to set (idempotent, sent as-is).
        var value: Int? = nil
    }

    private static let key = "pending_changes"

    static var all: [Change] {
        get { Cache.load([Change].self, from: key) ?? [] }
        set { Cache.save(newValue, as: key) }
    }

    static var isEmpty: Bool { all.isEmpty }

    static func record(habitID: Int, date: String, status: HabitStatus?, value: Int? = nil) {
        var list = all.filter { !($0.habitID == habitID && $0.date == date) }
        list.append(Change(habitID: habitID, date: date, status: status, value: value))
        all = list
    }

    static func clear(habitID: Int, date: String) {
        let list = all
        let kept = list.filter { !($0.habitID == habitID && $0.date == date) }
        if kept.count != list.count { all = kept }
    }

    /// Applies pending statuses on top of freshly fetched habits (so a refresh
    /// while still offline-ish doesn't visually undo the user's ticks).
    static func overlay(_ habits: [Habit], date: String) -> [Habit] {
        let pending = all.filter { $0.date == date }
        guard !pending.isEmpty else { return habits }
        return habits.map { h in
            guard let p = pending.first(where: { $0.habitID == h.id }) else { return h }
            var c = h
            c.status = p.status
            if let v = p.value { c.value = v == 0 ? nil : v }
            return c
        }
    }

    /// Sends everything queued. Returns how many changes were synced.
    @discardableResult
    static func flush(api: APIClient = .shared) async -> Int {
        let list = all
        guard !list.isEmpty else { return 0 }
        var remaining: [Change] = []
        var synced = 0
        for (date, changes) in Dictionary(grouping: list, by: \.date) {
            guard let server = try? await api.habits(on: date) else {
                remaining += changes
                continue
            }
            for change in changes {
                guard let current = server.first(where: { $0.id == change.habitID }) else { continue } // habit gone
                do {
                    try await apply(change, from: current.status, api: api)
                    synced += 1
                } catch let e as APIError where e.isOffline {
                    remaining.append(change)
                } catch {
                    // Server rejected it (e.g. habit deleted): drop it.
                }
            }
        }
        all = remaining
        return synced
    }

    private static func apply(_ c: Change, from current: HabitStatus?, api: APIClient) async throws {
        if let v = c.value {
            _ = try await api.setValue(id: c.habitID, date: c.date, value: v)
            return
        }
        switch (current, c.status) {
        case (let a, let b) where a == b: return
        // toggle: nil→completed, skipped→completed, completed→nil
        case (_, .completed), (.completed, nil): _ = try await api.toggle(id: c.habitID, date: c.date)
        // avoid habits: toggle flips clean ⇄ slipped
        case (_, .slipped), (.slipped, nil): _ = try await api.toggle(id: c.habitID, date: c.date)
        // skip: nil→skipped, completed→skipped, skipped→nil
        case (_, .skipped), (.skipped, nil): _ = try await api.skip(id: c.habitID, date: c.date)
        default: return
        }
    }
}
