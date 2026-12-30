import SwiftUI

/// Per-habit history. Built from the CSV export endpoint (the only API that
/// returns per-habit history), parsed and cached briefly in memory.
enum HabitHistory {
    private static var cache: (fetched: Date, byTitle: [String: [String: HabitStatus]])?

    static func invalidate() { cache = nil }

    static func load(force: Bool = false) async throws -> [String: [String: HabitStatus]] {
        if !force, let c = cache, Date().timeIntervalSince(c.fetched) < 120 { return c.byTitle }
        let data = try await APIClient.shared.exportCSV()
        let table = CSVImport.parse(String(decoding: data, as: UTF8.self))
        var map: [String: [String: HabitStatus]] = [:]
        // Export columns: Habit Title, Date, Status
        for row in table.dropFirst() where row.count >= 3 {
            guard let status = HabitStatus(rawValue: row[2].trimmingCharacters(in: .whitespaces)) else { continue }
            map[row[0], default: [:]][row[1]] = status
        }
        cache = (Date(), map)
        return map
    }

    /// One habit's days. Uses the per-habit endpoint; falls back to the export on older servers.
    static func days(for habit: Habit) async throws -> [String: HabitStatus] {
        do {
            let entries = try await APIClient.shared.habitHistory(id: habit.id)
            var out: [String: HabitStatus] = [:]
            for e in entries { if let s = e.status.flatMap(HabitStatus.init(rawValue:)) { out[e.date] = s } }
            return out
        } catch let e as APIError where e.status == 404 {
            return try await load()[habit.title] ?? [:]
        }
    }
}

/// Variant counts and weekly-goal record, from one habit's raw history.
struct HabitBreakdown {
    /// (variant, times), most first.
    let variants: [(String, Int)]
    /// Weekly habits: weeks that met the goal / weeks judged so far.
    let goodWeeks: Int
    let judgedWeeks: Int

    init(entries: [APIClient.HistoryEntry], habit: Habit, today: Date = Date()) {
        let want = habit.kind == .avoid ? "slipped" : "completed"
        var counts: [String: Int] = [:]
        for e in entries where e.status == want { if let v = e.variant { counts[v, default: 0] += 1 } }
        variants = counts.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }

        guard habit.isWeekly, let first = entries.map(\.date).min().flatMap(Day.date) else {
            goodWeeks = 0; judgedWeeks = 0; return
        }
        var amount: [String: Int] = [:] // week start → amount
        for e in entries where e.status == want {
            guard let d = Day.date(e.date) else { continue }
            amount[Day.key(Day.week(containing: d)[0]), default: 0] += e.value ?? 1
        }
        let thisWeek = Day.week(containing: today)[0]
        var good = 0, judged = 0
        var w = Day.week(containing: first)[0]
        while w <= thisWeek {
            let a = amount[Day.key(w)] ?? 0
            let done = habit.kind == .avoid ? a <= habit.goal : a >= habit.goal
            // The running week only counts once it's already won (build) — or never for avoid.
            if w < thisWeek || (done && habit.kind == .build) {
                judged += 1
                if done { good += 1 }
            }
            w = Day.add(7, to: w)
        }
        goodWeeks = good; judgedWeeks = judged
    }
}

struct HabitStats {
    let days: [String: HabitStatus]
    let kind: HabitKind
    let currentStreak: Int
    let bestStreak: Int
    /// Build: times done. Avoid: slips.
    let completed: Int
    let skipped: Int
    let firstDay: Date?
    private let span: Int

    /// Build habits: skipped days are rest days (they neither extend nor break a
    /// streak); partial progress breaks it. Avoid habits: streak = clean days in a row.
    init(days: [String: HabitStatus], kind: HabitKind = .build, today: Date = Date()) {
        self.days = days
        self.kind = kind
        skipped = days.values.filter { $0 == .skipped }.count
        firstDay = days.keys.min().flatMap(Day.date)
        let end = Day.startOfDay(today)
        span = firstDay.map { (Day.calendar.dateComponents([.day], from: $0, to: end).day ?? 0) + 1 } ?? 0

        if kind == .avoid {
            completed = days.values.filter { $0 == .slipped }.count
            var best = 0, run = 0
            if let first = firstDay {
                var d = first
                while d <= end {
                    if days[Day.key(d)] == .slipped { run = 0 } else { run += 1; best = max(best, run) }
                    d = Day.add(1, to: d)
                }
            }
            currentStreak = run
            bestStreak = best
            return
        }

        completed = days.values.filter { $0 == .completed }.count
        var cursor = end
        if days[Day.key(cursor)] == nil { cursor = Day.add(-1, to: cursor) } // today not logged yet
        var streak = 0
        while let s = days[Day.key(cursor)], s == .completed || s == .skipped {
            if s == .completed { streak += 1 }
            cursor = Day.add(-1, to: cursor)
        }
        currentStreak = streak

        var best = 0, run = 0
        if let first = firstDay {
            var d = first
            while d <= end {
                switch days[Day.key(d)] {
                case .completed: run += 1; best = max(best, run)
                case .skipped: break
                default: run = 0
                }
                d = Day.add(1, to: d)
            }
        }
        bestStreak = best
    }

    /// Build: done share of logged days. Avoid: clean share of days since tracking began.
    var rate: Int {
        if kind == .avoid {
            return span > 0 ? Int((Double(span - completed) / Double(span) * 100).rounded()) : 100
        }
        let logged = days.values.filter { $0 != .skipped }.count + skipped
        return logged > 0 ? Int((Double(completed) / Double(logged) * 100).rounded()) : 0
    }
}

struct HabitDetailSheet: View {
    let habit: Habit
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var stats: HabitStats?
    @State private var breakdown: HabitBreakdown?
    @State private var error: String?

    private let weeks = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                if habit.kind == .avoid {
                    Image(systemName: "nosign").font(.system(size: 18, weight: .semibold)).foregroundStyle(Brand.muted)
                }
                Text(habit.title).font(.display(30)).tracking(-1.2).lineLimit(2)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundStyle(Brand.ink)
                }
                .accessibilityLabel("Close")
            }
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 22).padding(.top, 24).padding(.bottom, 14)
            .rule(Brand.ink)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let stats {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 0) {
                            StatTile(label: habit.kind == .avoid ? "Clean" : "Streak", value: "\(stats.currentStreak)", unit: "days")
                            StatTile(label: "Best", value: "\(stats.bestStreak)", unit: "days")
                            StatTile(label: habit.kind == .avoid ? "Slips" : "Done", value: "\(stats.completed)", unit: "total")
                            StatTile(label: habit.kind == .avoid ? "Clean days" : "Rate", value: "\(stats.rate)%", unit: "")
                        }

                        if let b = breakdown { breakdownView(b) }

                        VStack(alignment: .leading, spacing: 10) {
                            Eyebrow(text: "Last \(weeks) weeks")
                            grid(stats)
                        }

                        if let first = stats.firstDay {
                            Text("Since \(Day.format(first, "d MMM yyyy"))")
                                .font(.mono(10))
                                .foregroundStyle(Brand.muted)
                        }
                    } else if let error {
                        Text(error).font(.sans(16)).foregroundStyle(Brand.muted).padding(.vertical, 40)
                    } else {
                        PulsingLabel().frame(maxWidth: .infinity).padding(.vertical, 60)
                    }
                }
                .padding(22)
            }
        }
        .background(Brand.paper)
        .presentationDetents([.large])
        .presentationCornerRadius(0)
        .presentationBackground(Brand.paper)
        .task {
            do {
                if habit.isWeekly || !habit.options.isEmpty,
                   let entries = try? await APIClient.shared.habitHistory(id: habit.id) {
                    breakdown = HabitBreakdown(entries: entries, habit: habit)
                }
                stats = HabitStats(days: try await HabitHistory.days(for: habit), kind: habit.kind)
            } catch let e {
                error = e.localizedDescription
            }
        }
    }

    @ViewBuilder
    private func breakdownView(_ b: HabitBreakdown) -> some View {
        if habit.isWeekly {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow(text: habit.kind == .avoid ? "Weeks under max \(habit.goal)" : "Weeks with \(habit.goal)×")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(b.goodWeeks)").font(.display(44)).tracking(-2)
                    Text("/ \(b.judgedWeeks)").font(.mono(12)).foregroundStyle(Brand.muted)
                }
                .foregroundStyle(Brand.ink)
            }
        }
        if !b.variants.isEmpty {
            let top = max(b.variants.first?.1 ?? 1, 1)
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "Variants")
                ForEach(b.variants, id: \.0) { name, n in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(verbatim: name).font(.sans(16)).foregroundStyle(Brand.ink)
                            Spacer()
                            Text("\(n)×").font(.mono(12, weight: .bold)).foregroundStyle(Brand.ink)
                        }
                        Rectangle().fill(model.palette.accentColor)
                            .frame(height: 4)
                            .scaleEffect(x: Double(n) / Double(top), y: 1, anchor: .leading)
                    }
                }
            }
        }
    }

    /// Colour of one day: build → done/partial/skipped; avoid → slip in red, clean days lightly tinted.
    private func color(_ status: HabitStatus?, day: Date, first: Date?) -> Color {
        if day > Date() { return .clear }
        let accent = model.palette.accentColor
        switch status {
        case .completed: return habit.kind == .avoid ? accent.opacity(0.35) : accent
        case .partial: return accent.opacity(0.4)
        case .skipped: return Brand.skippedStrong
        case .slipped: return Brand.red
        case nil:
            if habit.kind == .avoid, let first, day >= first { return accent.opacity(0.35) }
            return Brand.empty
        }
    }

    private func grid(_ stats: HabitStats) -> some View {
        let thisWeek = Day.week(containing: Date())[0]
        let start = Day.add(-7 * (weeks - 1), to: thisWeek)
        return HStack(alignment: .top, spacing: 3) {
            ForEach(0..<weeks, id: \.self) { w in
                VStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { d in
                        let day = Day.add(w * 7 + d, to: start)
                        Rectangle()
                            .fill(color(stats.days[Day.key(day)], day: day, first: stats.firstDay))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(Rectangle().strokeBorder(Day.isToday(day) ? Brand.ink : .clear, lineWidth: 1.5))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
