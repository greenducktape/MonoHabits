import SwiftUI

struct TrendsView: View {
    @Environment(AppModel.self) private var model

    enum Range: String, CaseIterable { case week, month, year }

    @State private var range: Range = .week
    @State private var anchor = Date()
    @State private var selectedDay: DayRef?
    @State private var reviewYear: YearRef?

    struct YearRef: Identifiable { let id: Int }

    struct DayRef: Identifiable { let id: String }

    var body: some View {
        let summary = StatsSummary(model.stats)

        VStack(spacing: 0) {
            ScreenHeader(title: "Trends")
            ScrollView {
                VStack(spacing: 22) {
                    rangePicker

                    VStack(alignment: .leading, spacing: 16) {
                        periodNav(summary)
                        if model.stats == nil {
                            PulsingLabel(text: "Loading stats…")
                                .frame(maxWidth: .infinity, minHeight: 220)
                        } else {
                            switch range {
                            case .week: WeekChart(anchor: anchor, summary: summary, palette: model.palette, onTap: open)
                            case .month: MonthGrid(anchor: anchor, summary: summary, palette: model.palette, onTap: open)
                            case .year: YearGrid(year: Day.calendar.component(.year, from: anchor), summary: summary, palette: model.palette, onTap: open)
                            }
                        }
                        legend
                    }
                    .padding(18)
                    .brutalCard()

                    if range == .year, model.stats != nil {
                        Button {
                            reviewYear = YearRef(id: Day.calendar.component(.year, from: anchor))
                        } label: {
                            Label("\(String(Day.calendar.component(.year, from: anchor))) in review", systemImage: "sparkles")
                        }
                        .buttonStyle(.brutal(Brand.yellow, Brand.pureBlack))
                        .padding(.trailing, 4)
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                        StatTile(label: "Current streak", value: "\(summary.currentStreak)", unit: summary.currentStreak == 1 ? "day" : "days")
                        StatTile(label: "Best streak", value: "\(summary.longestStreak)", unit: summary.longestStreak == 1 ? "day" : "days")
                        StatTile(label: "Completion", value: "\(model.stats?.completionRate ?? 0)%", unit: "all time")
                        StatTile(label: "Perfect days", value: "\(summary.perfectDays)", unit: "100 % done")
                    }
                    .padding(.trailing, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 40)
            }
            .refreshable { await model.loadStatsIfNeeded(force: true) }
        }
        .background(Brand.paper)
        .onAppear { Task { await model.loadStatsIfNeeded() } }
        .sheet(item: $selectedDay) { DayDetailSheet(date: $0.id) }
        .sheet(item: $reviewYear) { YearReviewSheet(year: $0.id) }
        .onChange(of: range) { _, _ in anchor = Date() }
    }

    private func open(_ date: Date) {
        selectedDay = DayRef(id: Day.key(date))
    }

    private var rangePicker: some View {
        HStack(spacing: 0) {
            ForEach(Range.allCases, id: \.self) { r in
                Button {
                    withAnimation(.snappy) { range = r }
                } label: {
                    Text(r.rawValue)
                        .font(.display(12))
                        .textCase(.uppercase)
                        .tracking(2)
                        .foregroundStyle(range == r ? Brand.paper : Brand.ink.opacity(0.5))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(range == r ? Brand.ink : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .brutalCard()
        .sensoryFeedback(.selection, trigger: range)
    }

    private func periodNav(_ summary: StatsSummary) -> some View {
        let cal = Day.calendar
        let (title, canGoForward, days): (String, Bool, [Date]) = {
            switch range {
            case .week:
                let w = Day.week(containing: anchor)
                let t = Day.calendar.isDate(anchor, equalTo: Date(), toGranularity: .weekOfYear)
                    ? "This week"
                    : "\(Day.format(w.first!, "MMM d")) – \(Day.format(w.last!, "MMM d"))"
                return (t, w.last! < Day.startOfDay(Date()), w)
            case .month:
                let days = Day.monthGrid(for: anchor).filter { cal.isDate($0, equalTo: anchor, toGranularity: .month) }
                return (Day.format(anchor, "MMMM yyyy"), !cal.isDate(anchor, equalTo: Date(), toGranularity: .month), days)
            case .year:
                let y = cal.component(.year, from: anchor)
                return (String(y), y < cal.component(.year, from: Date()), Day.daysOfYear(y))
            }
        }()
        let avg = summary.averageRatio(days)

        return HStack(spacing: 10) {
            SquareIconButton(systemName: "chevron.left", size: 34) { shift(-1) }
            VStack(spacing: 2) {
                Text(title)
                    .font(.display(14))
                    .textCase(.uppercase)
                    .tracking(1.5)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(avg.map { "\(Int(($0 * 100).rounded())) % avg" } ?? "No data")
                    .font(.serif(16))
                    .foregroundStyle(Brand.ink.opacity(0.6))
            }
            .frame(maxWidth: .infinity)
            SquareIconButton(systemName: "chevron.right", size: 34, disabled: !canGoForward) { shift(1) }
        }
    }

    private func shift(_ delta: Int) {
        let comp: Calendar.Component = range == .week ? .weekOfYear : range == .month ? .month : .year
        if let d = Day.calendar.date(byAdding: comp, value: delta, to: anchor) {
            withAnimation(.snappy) { anchor = min(d, Date()) }
        }
    }

    private var legend: some View {
        HStack(spacing: 6) {
            Text("Less").font(.display(8)).textCase(.uppercase).foregroundStyle(Brand.ink.opacity(0.5))
            ForEach(0..<5) { i in
                Rectangle().fill(model.palette.colors[i]).frame(width: 12, height: 12)
                    .overlay(Rectangle().strokeBorder(Brand.ink.opacity(0.15), lineWidth: 1))
            }
            Text("More").font(.display(8)).textCase(.uppercase).foregroundStyle(Brand.ink.opacity(0.5))
            Spacer()
            Text("Tap a day").font(.display(8)).textCase(.uppercase).tracking(1).foregroundStyle(Brand.ink.opacity(0.4))
        }
    }
}

// MARK: - Stat tile

struct StatTile: View {
    let label: String
    let value: String
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow(text: label)
            Text(value)
                .font(.serif(44))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Text(unit)
                .font(.display(9))
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(Brand.ink.opacity(0.4))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .brutalCard()
    }
}

// MARK: - Week

struct WeekChart: View {
    let anchor: Date
    let summary: StatsSummary
    let palette: Palette
    let onTap: (Date) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(Day.week(containing: anchor), id: \.self) { day in
                let d = summary.day(day)
                let ratio = d?.ratio ?? 0
                let tracked = (d?.total ?? 0) > 0
                let future = day > Date()
                VStack(spacing: 8) {
                    Text(tracked ? "\(d!.count)/\(d!.total)" : "–")
                        .font(.display(9))
                        .monospacedDigit()
                        .foregroundStyle(Brand.ink.opacity(tracked ? 0.8 : 0.3))
                    GeometryReader { geo in
                        ZStack(alignment: .bottom) {
                            Rectangle().fill(Brand.paper)
                            Rectangle()
                                .fill(palette.color(for: ratio, tracked: tracked))
                                .frame(height: tracked ? max(geo.size.height * ratio, 6) : 3)
                                .overlay(alignment: .top) {
                                    Rectangle().fill(Brand.ink).frame(height: tracked ? Brand.border : 0)
                                }
                        }
                        .overlay(Rectangle().strokeBorder(Day.isToday(day) ? Brand.blue : Brand.ink, lineWidth: Brand.border))
                    }
                    .frame(height: 160)
                    Text(Day.format(day, "EEE"))
                        .font(.display(10))
                        .textCase(.uppercase)
                        .tracking(1)
                }
                .opacity(future ? 0.35 : 1)
                .contentShape(Rectangle())
                .onTapGesture { if tracked { onTap(day) } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Day.format(day, "EEEE")): \(tracked ? "\(d!.count) of \(d!.total)" : "no data")")
            }
        }
        .animation(.spring(duration: 0.45), value: anchor)
    }
}

// MARK: - Month

struct MonthGrid: View {
    let anchor: Date
    let summary: StatsSummary
    let palette: Palette
    let onTap: (Date) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    var body: some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(["M", "T", "W", "T", "F", "S", "S"].enumerated()), id: \.offset) { _, l in
                    Text(l).font(.display(10)).foregroundStyle(Brand.ink.opacity(0.5))
                }
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Day.monthGrid(for: anchor), id: \.self) { day in
                    let inMonth = Day.calendar.isDate(day, equalTo: anchor, toGranularity: .month)
                    let d = summary.day(day)
                    let ratio = d?.ratio ?? 0
                    let tracked = (d?.total ?? 0) > 0
                    Text(Day.format(day, "d"))
                        .font(tracked && ratio > 0 ? .system(size: 12, weight: .bold) : .serif(15))
                        .foregroundStyle(palette.textColor(for: tracked ? ratio : 0))
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1, contentMode: .fit)
                        .background(palette.color(for: ratio, tracked: tracked))
                        .overlay(Rectangle().strokeBorder(Day.isToday(day) ? Brand.ink : .clear, lineWidth: 2))
                        .opacity(inMonth ? 1 : 0.15)
                        .onTapGesture { if inMonth && tracked { onTap(day) } }
                }
            }
        }
    }
}

// MARK: - Year (12 mini months)

struct YearGrid: View {
    let year: Int
    let summary: StatsSummary
    let palette: Palette
    let onTap: (Date) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
            ForEach(1...12, id: \.self) { month in
                if let first = Day.calendar.date(from: DateComponents(year: year, month: month, day: 1)) {
                    MiniMonth(first: first, summary: summary, palette: palette, onTap: onTap)
                }
            }
        }
    }
}

struct MiniMonth: View {
    let first: Date
    let summary: StatsSummary
    let palette: Palette
    let onTap: (Date) -> Void

    var body: some View {
        let days = Day.monthGrid(for: first)
        VStack(alignment: .leading, spacing: 4) {
            Text(Day.format(first, "MMM"))
                .font(.display(9))
                .textCase(.uppercase)
                .tracking(1)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1.5), count: 7), spacing: 1.5) {
                ForEach(days, id: \.self) { day in
                    let inMonth = Day.calendar.isDate(day, equalTo: first, toGranularity: .month)
                    let d = summary.day(day)
                    let tracked = (d?.total ?? 0) > 0
                    Rectangle()
                        .fill(inMonth ? palette.color(for: d?.ratio ?? 0, tracked: tracked) : .clear)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(Rectangle().strokeBorder(inMonth && Day.isToday(day) ? Brand.ink : .clear, lineWidth: 1.5))
                        .onTapGesture { if inMonth && tracked { onTap(day) } }
                }
            }
        }
    }
}
