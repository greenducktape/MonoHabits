import Foundation
import UserNotifications

/// Daily check-in reminder.
///
/// Rather than one repeating notification, the next 14 days are scheduled one
/// by one. That way today's reminder can say how many habits are left, and it
/// is dropped once everything is done.
enum Reminders {
    private static let prefix = "monohabit.reminder."
    private static let daysAhead = 14

    static var isEnabled: Bool {
        get { AppGroup.defaults.bool(forKey: "reminders_enabled") }
        set { AppGroup.defaults.set(newValue, forKey: "reminders_enabled") }
    }

    /// Minutes after midnight. Default 20:30.
    static var minuteOfDay: Int {
        get { AppGroup.defaults.object(forKey: "reminder_minute") as? Int ?? 20 * 60 + 30 }
        set { AppGroup.defaults.set(newValue, forKey: "reminder_minute") }
    }

    static func requestPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func cancelAll() {
        let center = UNUserNotificationCenter.current()
        let ids = (0..<daysAhead).map { "\(prefix)\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    /// - Parameters:
    ///   - remaining: habits still open today (nil = unknown)
    ///   - total: habits due today
    ///   - streak: current streak; if nothing is done yet tonight's reminder says it's at risk
    static func reschedule(remaining: Int? = nil, total: Int? = nil, streak: Int = 0) {
        cancelAll()
        guard isEnabled else { return }
        let center = UNUserNotificationCenter.current()
        let now = Date()
        let hour = minuteOfDay / 60, minute = minuteOfDay % 60

        for offset in 0..<daysAhead {
            let day = Day.add(offset, to: Day.startOfDay(now))
            var comps = Day.calendar.dateComponents([.year, .month, .day], from: day)
            comps.hour = hour
            comps.minute = minute
            guard let fireDate = Day.calendar.date(from: comps), fireDate > now else { continue }

            let content = UNMutableNotificationContent()
            content.sound = .default
            if offset == 0, let remaining, let total {
                if remaining <= 0 && total > 0 { continue } // all done today, no nagging
                if remaining == total && streak > 0 {
                    content.title = String(localized: "Streak at risk: \(streak) days")
                    content.body = String(localized: "One habit keeps it going.")
                } else {
                    content.title = String(localized: "\(remaining) left today")
                    content.body = String(localized: "Keep the streak alive.")
                }
            } else {
                content.title = String(localized: "Check-in")
                content.body = String(localized: "How did today go?")
            }

            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            center.add(UNNotificationRequest(identifier: "\(prefix)\(offset)", content: content, trigger: trigger))
        }
    }

    // MARK: - Per-habit reminders (stored on this device)

    private static let habitPrefix = "monohabit.habit."
    private static let habitKey = "habit_reminders"

    /// Minutes after midnight for a habit's own reminder, if set.
    static func habitMinute(_ id: Int) -> Int? {
        (AppGroup.defaults.dictionary(forKey: habitKey) as? [String: Int])?[String(id)]
    }

    static func setHabitMinute(_ id: Int, _ minute: Int?) {
        var all = (AppGroup.defaults.dictionary(forKey: habitKey) as? [String: Int]) ?? [:]
        all[String(id)] = minute
        AppGroup.defaults.set(all, forKey: habitKey)
    }

    /// Schedules the next 7 days of each habit's own reminder: only on days it's
    /// scheduled, and not today if it's already done or skipped.
    static func rescheduleHabits(_ habits: [Habit]) {
        let center = UNUserNotificationCenter.current()
        Task {
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(habitPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            let now = Date()
            for h in habits {
                guard let minute = habitMinute(h.id) else { continue }
                for offset in 0..<7 {
                    let day = Day.add(offset, to: Day.startOfDay(now))
                    guard h.isDue(on: day) else { continue }
                    if offset == 0 && (h.isSkipped || (h.kind == .build && h.isCompleted) || h.isSlipped) { continue }
                    var comps = Day.calendar.dateComponents([.year, .month, .day], from: day)
                    comps.hour = minute / 60
                    comps.minute = minute % 60
                    guard let fire = Day.calendar.date(from: comps), fire > now else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = h.title
                    content.body = h.kind == .avoid ? String(localized: "Stay clean today.")
                        : h.isNumeric ? String(localized: "Goal: \(h.goal) \(h.unit ?? "")") : String(localized: "Time for it.")
                    content.sound = .default
                    content.userInfo = ["habitID": h.id]
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                    try? await center.add(UNNotificationRequest(identifier: "\(habitPrefix)\(h.id).\(offset)", content: content, trigger: trigger))
                }
            }
        }
    }
}
