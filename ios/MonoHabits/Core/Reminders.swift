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
    static func reschedule(remaining: Int? = nil, total: Int? = nil) {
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
                content.title = "\(remaining) habit\(remaining == 1 ? "" : "s") left today"
                content.body = "A minute now keeps the streak alive."
            } else {
                content.title = "Daily check-in"
                content.body = "How did today go? Tick off your habits."
            }

            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            center.add(UNNotificationRequest(identifier: "\(prefix)\(offset)", content: content, trigger: trigger))
        }
    }
}
