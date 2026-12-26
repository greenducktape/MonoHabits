import Foundation

/// Calendar-day helpers. Everything is keyed by the *local* calendar day as
/// "yyyy-MM-dd", which is also the format the backend stores. The backend's own
/// notion of "today" is UTC, so the app always sends an explicit date.
enum Day {
    static var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2 // Monday, like the web app
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }()

    private static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(_ date: Date) -> String {
        keyFormatter.timeZone = .current
        return keyFormatter.string(from: date)
    }

    static func date(_ key: String) -> Date? {
        keyFormatter.timeZone = .current
        return keyFormatter.date(from: String(key.prefix(10)))
    }

    static var todayKey: String { key(Date()) }

    static func add(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    static func startOfDay(_ date: Date) -> Date { calendar.startOfDay(for: date) }

    static func isToday(_ date: Date) -> Bool { calendar.isDateInToday(date) }

    static func format(_ date: Date, _ template: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = template
        return f.string(from: date)
    }

    /// Days of the week (Mon–Sun) that contain `date`.
    static func week(containing date: Date) -> [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? startOfDay(date)
        return (0..<7).map { add($0, to: start) }
    }

    /// A Monday-first grid of days covering the month that contains `date`.
    static func monthGrid(for date: Date) -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: date) else { return [] }
        let first = calendar.dateInterval(of: .weekOfYear, for: month.start)?.start ?? month.start
        let lastDay = add(-1, to: month.end)
        let last = calendar.dateInterval(of: .weekOfYear, for: lastDay)?.end ?? month.end
        var days: [Date] = []
        var d = first
        while d < last {
            days.append(d)
            d = add(1, to: d)
        }
        return days
    }

    static func daysOfYear(_ year: Int) -> [Date] {
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) else { return [] }
        var days: [Date] = []
        var d = start
        while d < end {
            days.append(d)
            d = add(1, to: d)
        }
        return days
    }

    /// 0 = Monday … 6 = Sunday
    static func weekdayIndex(_ date: Date) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7
    }
}
