import SwiftUI

struct TrendsView: View {
    @Environment(AppModel.self) private var model

    enum Range: String, CaseIterable { case week, month, year }

    @State private var range: Range = .year
    @State private var anchor = Date()
    @State private var selectedDay: DayRef?
    @State private var reviewYear: YearRef?

    struct YearRef: Identifiable { let id: Int }
    struct DayRef: Identifiable { let id: String }

    private var year: Int { Day.calendar.component(.year, from: anchor) }

    var body: some View {
        let summary = StatsSummary(model.stats)

        VStack(spacing: 0) {
            ScreenHeader(title: "Trends")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    rangePicker
                        .padding(.top, 14)
                    periodNav(summary)
                        .padding(.vertical, 14)

                    Group {
                        if model.stats == nil {
                            PulsingLabel(text: "Loading stats…")
                                .frame(maxWidth: .infinity, minHeight: 300)
                        } else {
                            switch range {
                            case .week:
                                WeekChart(anchor: anchor, summary: summary, palette: model.palette, onTap: open)
                                    .padding(.vertical, 10)
                            case .month:
                                MonthGrid(anchor: anchor, summary: summary, palette: model.palette, onTap: open)
                            case .year:
                                RacetrackView(year: year, summary: summary, palette: model.palette, onSelect: open)
                                    .frame(height: 470)
                            }
                        }
                    }

                    legend.padding(.top, 14)

                    SectionTitle(text: "Numbers").padding(.top, 28)
                    statRow("Current streak", "\(summary.currentStreak)", summary.currentStreak == 1 ? "day" : "days", accent: true)
                    statRow("Best streak", "\(summary.longestStreak)", "days")
                    statRow("Completion", "\(model.stats?.completionRate ?? 0)%", "all time")
                    statRow("Perfect days", "\(summary.perfectDays)", "100 % done")

                    if range == .year, model.stats != nil {
                        Button { reviewYear = YearRef(id: year) } label: {
                            Text("\(String(year)) in review →")
                        }
                        .buttonStyle(.brutal)
                        .padding(.top, 24)
                    }
                }
                .padding(.horizontal, 20)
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

    private func statRow(_ label: String, _ value: String, _ unit: String, accent: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.sans(16, weight: .medium))
            Spacer()
            Text(value)
                .font(.display(26)).tracking(-1)
                .foregroundStyle(accent ? model.palette.accentColor : Brand.ink)
                .contentTransition(.numericText())
            Text(unit).font(.mono(9)).foregroundStyle(Brand.muted).frame(width: 58, alignment: .leading)
        }
        .foregroundStyle(Brand.ink)
        .padding(.vertical, 12)
        .rule()
    }

    private var rangePicker: some View {
        HStack(spacing: 0) {
            ForEach(Range.allCases, id: \.self) { r in
                Button {
                    withAnimation(.snappy) { range = r }
                } label: {
                    Text(r.rawValue)
                        .font(.mono(10))
                        .textCase(.uppercase)
                        .foregroundStyle(range == r ? Brand.paper : Brand.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(range == r ? Brand.ink : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
        .sensoryFeedback(.selection, trigger: range)
    }

    private func periodNav(_ summary: StatsSummary) -> some View {
        let cal = Day.calendar
        let (title, canGoForward, days): (String, Bool, [Date]) = {
            switch range {
            case .week:
                let w = Day.week(containing: anchor)
                let t = cal.isDate(anchor, equalTo: Date(), toGranularity: .weekOfYear)
                    ? "This week"
                    : "\(Day.format(w.first!, "MMM d")) – \(Day.format(w.last!, "MMM d"))"
                return (t, w.last! < Day.startOfDay(Date()), w)
            case .month:
                let days = Day.monthGrid(for: anchor).filter { cal.isDate($0, equalTo: anchor, toGranularity: .month) }
                return (Day.format(anchor, "MMMM yyyy"), !cal.isDate(anchor, equalTo: Date(), toGranularity: .month), days)
            case .year:
                return (String(year), year < cal.component(.year, from: Date()), Day.daysOfYear(year))
            }
        }()
        let avg = summary.averageRatio(days)

        return HStack(spacing: 12) {
            SquareIconButton(systemName: "chevron.left") { shift(-1) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.display(22)).tracking(-0.6)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(avg.map { "\(Int(($0 * 100).rounded()))% AVERAGE" } ?? "NO DATA")
                    .font(.mono(9))
                    .foregroundStyle(Brand.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SquareIconButton(systemName: "chevron.right", disabled: !canGoForward) { shift(1) }
        }
        .foregroundStyle(Brand.ink)
    }

    private func shift(_ delta: Int) {
        let comp: Calendar.Component = range == .week ? .weekOfYear : range == .month ? .month : .year
        if let d = Day.calendar.date(byAdding: comp, value: delta, to: anchor) {
            withAnimation(.snappy) { anchor = min(d, Date()) }
        }
    }

    private var legend: some View {
        HStack(spacing: 0) {
            Text("0%").font(.mono(8)).foregroundStyle(Brand.muted).padding(.trailing, 6)
            ForEach(0..<7) { i in
                Rectangle().fill(model.palette.color(for: Double(i) / 6)).frame(width: 18, height: 8)
            }
            Text("100%").font(.mono(8)).foregroundStyle(Brand.muted).padding(.leading, 6)
            Spacer()
            Text(range == .year ? "TAP OR DRAG THE TRACK" : "TAP A DAY").font(.mono(8)).foregroundStyle(Brand.muted)
        }
    }
}

// MARK: - Stat tile

struct StatTile: View {
    let label: String
    let value: String
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Eyebrow(text: label)
            Text(value)
                .font(.display(36)).tracking(-1.5)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Text(unit).font(.mono(9)).foregroundStyle(Brand.muted)
        }
        .foregroundStyle(Brand.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .rule(Brand.ink)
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
                        .font(.mono(9))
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
                        .overlay(Rectangle().strokeBorder(Day.isToday(day) ? Brand.red : Brand.ink, lineWidth: Brand.border))
                    }
                    .frame(height: 160)
                    Text(Day.format(day, "EEE"))
                        .font(.mono(10))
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
                    Text(l).font(.mono(10)).foregroundStyle(Brand.ink.opacity(0.5))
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
                .font(.mono(9))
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
