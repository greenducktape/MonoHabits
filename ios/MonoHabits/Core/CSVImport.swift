import Foundation

/// Parses habit-history CSVs (the app's own export, or other trackers'),
/// mirroring the web app's rules: a column containing "date", a column
/// containing "habit"/"title", and an optional "status"/"completed"/"done".
enum CSVImport {
    struct ParseError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func rows(from text: String) throws -> [ImportRow] {
        let table = parse(text)
        guard let header = table.first else { throw ParseError(message: "The file is empty.") }
        let keys = header.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        guard let dateCol = keys.firstIndex(where: { $0.contains("date") || $0.contains("datum") || $0.contains("day") }),
              let titleCol = keys.firstIndex(where: { $0.contains("habit") || $0.contains("title") || $0.contains("gewohnheit") || $0.contains("name") }) else {
            throw ParseError(message: "CSV needs “Date” and “Habit Title” columns.")
        }
        let statusCol = keys.firstIndex(where: { $0.contains("completed") || $0.contains("status") || $0.contains("done") || $0.contains("erledigt") })

        var out: [ImportRow] = []
        for row in table.dropFirst() {
            guard row.count > max(dateCol, titleCol) else { continue }
            let title = row[titleCol].trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty, let date = normalizeDate(row[dateCol]) else { continue }
            let raw = statusCol.flatMap { $0 < row.count ? row[$0] : nil }?.lowercased().trimmingCharacters(in: .whitespaces) ?? "completed"
            let completed = ["completed", "true", "1", "yes", "y", "x", "done", "ja", "erledigt", "✓"].contains(raw)
            out.append(ImportRow(date: date, title: title, status: completed ? "completed" : "skipped", completed: completed))
        }
        guard !out.isEmpty else { throw ParseError(message: "No valid rows found.") }
        return out
    }

    private static let dateFormats = [
        "yyyy-MM-dd", "yyyy/MM/dd", "dd.MM.yyyy", "d.M.yyyy", "MM/dd/yyyy", "M/d/yyyy",
        "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "MMM d, yyyy", "d MMM yyyy",
    ]

    static func normalizeDate(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        for format in dateFormats {
            f.dateFormat = format
            if let d = f.date(from: s) { return Day.key(d) }
        }
        if let d = ISO8601DateFormatter().date(from: s) { return Day.key(d) }
        return nil
    }

    /// Minimal RFC 4180 parser: quoted fields, escaped quotes, CRLF.
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text.replacingOccurrences(of: "\u{FEFF}", with: ""))
        chars.append("\n")
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQuotes = false }
                } else {
                    field.append(c)
                }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",", ";": row.append(field); field = ""
                case "\n", "\r\n", "\r":
                    row.append(field); field = ""
                    if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                    row = []
                default: field.append(c)
                }
            }
            i += 1
        }
        return rows
    }

    static let template = """
    Date,Habit Title,Completed
    2027-01-01,Drink Water,TRUE
    2027-01-01,Read Book,FALSE
    2027-01-02,Drink Water,TRUE
    """
}
