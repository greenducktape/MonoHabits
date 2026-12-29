import SwiftUI

/// Numbers for the "Year in review" card. Pure computation (testable):
/// heatmap from /api/stats plus per-habit history from the CSV export.
struct YearReview {
    let year: Int
    let totalCompleted: Int
    let activeDays: Int
    let perfectDays: Int
    let longestStreak: Int
    let bestMonth: (name: String, percent: Int)?
    let topHabit: (title: String, count: Int)?
    let mostConsistent: (title: String, percent: Int)?
    let days: [String: HeatmapDay]

    var isEmpty: Bool { totalCompleted == 0 }

    init(year: Int, heatmap: [HeatmapDay], history: [String: [String: HabitStatus]]) {
        self.year = year
        let prefix = "\(year)-"
        let inYear = heatmap.filter { $0.date.hasPrefix(prefix) }
        days = Dictionary(inYear.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })

        totalCompleted = inYear.reduce(0) { $0 + $1.count }
        activeDays = inYear.filter { $0.count > 0 }.count
        perfectDays = inYear.filter { $0.total > 0 && $0.count >= $0.total }.count

        // Longest run of consecutive days with ≥1 completion, inside the year.
        var best = 0, run = 0
        for d in Day.daysOfYear(year) {
            if (days[Day.key(d)]?.count ?? 0) > 0 { run += 1; best = max(best, run) } else { run = 0 }
        }
        longestStreak = best

        // Best month by average completion over tracked days (min. 5 tracked days).
        var monthBest: (Int, Double)?
        for m in 1...12 {
            let key = String(format: "%04d-%02d", year, m)
            let tracked = inYear.filter { $0.date.hasPrefix(key) && $0.total > 0 }
            guard tracked.count >= 5 else { continue }
            let avg = tracked.map(\.ratio).reduce(0, +) / Double(tracked.count)
            if monthBest == nil || avg > monthBest!.1 { monthBest = (m, avg) }
        }
        bestMonth = monthBest.map { (Day.calendar.monthSymbols[$0.0 - 1], Int(($0.1 * 100).rounded())) }

        // Per-habit: most completions, and best completion rate (min. 20 logged days).
        var top: (String, Int)?
        var consistent: (String, Double)?
        for (title, log) in history {
            let entries = log.filter { $0.key.hasPrefix(prefix) }
            let done = entries.values.filter { $0 == .completed }.count
            if done > 0, top == nil || done > top!.1 { top = (title, done) }
            if entries.count >= 20 {
                let rate = Double(done) / Double(entries.count)
                if consistent == nil || rate > consistent!.1 { consistent = (title, rate) }
            }
        }
        topHabit = top
        mostConsistent = consistent.map { ($0.0, Int(($0.1 * 100).rounded())) }
    }
}

struct YearReviewSheet: View {
    let year: Int
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    @State private var review: YearReview?
    @State private var shareImage: Image?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Eyebrow(text: "Year in review")
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 20, weight: .heavy)).foregroundStyle(Brand.ink)
                }
                .accessibilityLabel("Close")
            }
            .padding(20)

            ScrollView {
                VStack(spacing: 22) {
                    if let review {
                        if review.isEmpty {
                            Text("Nothing tracked in \(String(year)) yet.")
                                .font(.serif(22)).padding(.vertical, 60)
                        } else {
                            YearReviewCard(review: review, palette: model.palette)
                                .padding(.trailing, 6)
                            if let shareImage {
                                ShareLink(item: shareImage, preview: SharePreview("My \(String(year)) in habits", image: shareImage)) {
                                    Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.brutal)
                            }
                        }
                    } else if let error {
                        Text(error).font(.serif(18)).padding(.vertical, 60)
                    } else {
                        PulsingLabel(text: "Counting…").padding(.vertical, 80)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
        }
        .background(Brand.paper)
        .presentationDetents([.large])
        .presentationCornerRadius(0)
        .task { await load() }
    }

    private func load() async {
        do {
            await model.loadStatsIfNeeded()
            let history = try await HabitHistory.load()
            let r = YearReview(year: year, heatmap: model.stats?.heatmap ?? [], history: history)
            review = r
            // Render a light-mode copy of the card for sharing.
            let renderer = ImageRenderer(content:
                YearReviewCard(review: r, palette: model.palette)
                    .frame(width: 390)
                    .padding(24)
                    .background(Color(hex: 0xF5F5F0))
                    .environment(\.colorScheme, .light))
            renderer.scale = max(displayScale, 3)
            if let ui = renderer.uiImage { shareImage = Image(uiImage: ui) }
        } catch let e {
            error = e.localizedDescription
        }
    }
}

struct YearReviewCard: View {
    let review: YearReview
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                Text(String(review.year))
                    .font(.display(64))
                    .tracking(-2)
                Text("My year in habits")
                    .font(.serif(22))
                    .foregroundStyle(Brand.ink.opacity(0.65))
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(review.totalCompleted)").font(.serif(58))
                Text("habits done").font(.display(11)).textCase(.uppercase).tracking(1.4)
            }
            .padding(.vertical, -8)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                cell("Days showed up", "\(review.activeDays)")
                cell("Longest streak", "\(review.longestStreak) d")
                cell("Perfect days", "\(review.perfectDays)")
                cell("Best month", review.bestMonth.map { "\($0.name.prefix(3)) \($0.percent)%" } ?? "–")
            }

            if let top = review.topHabit {
                line("Top habit", top.title, "\(top.count)×")
            }
            if let c = review.mostConsistent {
                line("Most consistent", c.title, "\(c.percent)%")
            }

            // The whole year at a glance
            yearStrip

            Text(AppInfo.name)
                .font(.display(10))
                .textCase(.uppercase)
                .tracking(2)
                .foregroundStyle(Brand.ink.opacity(0.4))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .foregroundStyle(Brand.ink)
        .padding(20)
        .brutalCard(shadow: 6)
    }

    /// 53 columns × 7 rows, GitHub-style.
    private var yearStrip: some View {
        let days = Day.daysOfYear(review.year)
        let lead = days.first.map(Day.weekdayIndex) ?? 0
        let cells: [Date?] = Array(repeating: nil, count: lead) + days.map { Optional($0) }
        let columns = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
        return HStack(alignment: .top, spacing: 1.5) {
            ForEach(columns.indices, id: \.self) { c in
                VStack(spacing: 1.5) {
                    ForEach(0..<7, id: \.self) { r in
                        let date = r < columns[c].count ? columns[c][r] : nil
                        let d = date.flatMap { review.days[Day.key($0)] }
                        Rectangle()
                            .fill(date == nil ? .clear : palette.color(for: d?.ratio ?? 0, tracked: (d?.total ?? 0) > 0))
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }
        }
    }

    private func cell(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Eyebrow(text: label)
            Text(value).font(.serif(26)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 2))
    }

    private func line(_ label: LocalizedStringKey, _ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Eyebrow(text: label)
                Text(title).font(.serif(21)).lineLimit(1)
            }
            Spacer()
            Text(value).font(.display(16)).monospacedDigit()
        }
        .padding(.top, 2)
        .overlay(alignment: .top) { Rectangle().fill(Brand.ink.opacity(0.15)).frame(height: 1).offset(y: -6) }
    }
}
