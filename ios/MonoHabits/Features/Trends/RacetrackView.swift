import SwiftUI

/// Stadium-shaped track: two straights joined by semicircles. Parameter t ∈ [0,1)
/// starts at the BOTTOM centre and runs COUNTER-CLOCKWISE (bottom → right → top → left),
/// like a race on a real track. January starts at the start line.
struct TrackGeometry {
    let center: CGPoint
    let radius: CGFloat   // reference radius (inner edge of the band)
    let straight: CGFloat // half the straight length

    func point(_ t: Double, offset: CGFloat = 0) -> (p: CGPoint, n: CGVector) {
        let r = radius + offset
        let P = 2 * .pi * r + 4 * straight
        let q = .pi * r / 2
        var s = CGFloat((t.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)) * P
        func arc(_ cy: CGFloat, _ a: CGFloat) -> (CGPoint, CGVector) {
            (CGPoint(x: center.x + r * cos(a), y: cy + r * sin(a)), CGVector(dx: cos(a), dy: sin(a)))
        }
        let bottom = center.y + straight, top = center.y - straight
        if s < q { return arc(bottom, .pi / 2 - s / r) }; s -= q
        if s < 2 * straight { return (CGPoint(x: center.x + r, y: bottom - s), CGVector(dx: 1, dy: 0)) }; s -= 2 * straight
        if s < .pi * r { return arc(top, -s / r) }; s -= .pi * r
        if s < 2 * straight { return (CGPoint(x: center.x - r, y: top + s), CGVector(dx: -1, dy: 0)) }; s -= 2 * straight
        return arc(bottom, .pi - s / r)
    }

    /// A band cell between t0…t1 and offsets o0…o1. Neighbouring cells share edges (no gaps).
    func cell(_ t0: Double, _ t1: Double, _ o0: CGFloat, _ o1: CGFloat) -> Path {
        var path = Path()
        let a = [0.0, 0.5, 1.0].map { point(t0 + (t1 - t0) * $0, offset: o0).p }
        let b = [1.0, 0.5, 0.0].map { point(t0 + (t1 - t0) * $0, offset: o1).p }
        path.addLines(a + b)
        path.closeSubpath()
        return path
    }

    func outline(offset: CGFloat) -> Path {
        var path = Path()
        let r = radius + offset
        path.addRoundedRect(in: CGRect(x: center.x - r, y: center.y - straight - r, width: 2 * r, height: 2 * (straight + r)),
                            cornerSize: CGSize(width: r, height: r))
        return path
    }
}

struct RacetrackView: View {
    let year: Int
    let summary: StatsSummary
    let palette: Palette
    var onSelect: (Date) -> Void

    @State private var scrub: Int?
    @Environment(\.colorScheme) private var scheme

    private var days: [Date] { Day.daysOfYear(year) }
    private var todayIndex: Int? { days.firstIndex(where: { Day.isToday($0) }) }
    private var lastIndex: Int {
        if let t = todayIndex { return t }
        return days.last.map { $0 < Date() } == true ? days.count - 1 : -1
    }

    /// Day-of-year index where each month starts (leap-year aware).
    private var monthStarts: [Int] {
        (1...12).map { m in
            Day.calendar.ordinality(of: .day, in: .year,
                                    for: Day.calendar.date(from: DateComponents(year: year, month: m, day: 1))!)! - 1
        }
    }

    var body: some View {
        GeometryReader { geo in
            let g = geometry(in: geo.size)
            ZStack {
                Canvas { ctx, _ in draw(&ctx, g) }
                centre
                    .frame(width: g.radius * 1.7)
                    .position(g.center)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let i = index(at: v.location, g)
                        if i != scrub { scrub = i }
                    }
                    .onEnded { v in
                        let moved = hypot(v.translation.width, v.translation.height) > 8
                        if !moved, let i = index(at: v.location, g), i <= lastIndex { onSelect(days[i]) }
                        withAnimation(.easeOut(duration: 0.2)) { scrub = nil }
                    }
            )
            .sensoryFeedback(.selection, trigger: scrub)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Year \(year) track, average \(averagePercent) percent")
    }

    // MARK: - Layout

    private let band: CGFloat = 26
    private let labelPad: CGFloat = 17

    private func geometry(in size: CGSize) -> TrackGeometry {
        let outer = min(size.width / 2 - labelPad - 4, size.height / 2 - labelPad - 4)
        let r = max(40, outer - band)
        let straight = max(0, size.height / 2 - labelPad - 4 - band - r)
        return TrackGeometry(center: CGPoint(x: size.width / 2, y: size.height / 2), radius: r, straight: straight)
    }

    private func t(_ i: Int) -> Double { Double(i) / Double(days.count) }

    private func index(at p: CGPoint, _ g: TrackGeometry) -> Int? {
        // Nearest day centre on the middle of the band, within a generous distance.
        var best: (Int, CGFloat)?
        for i in stride(from: 0, to: days.count, by: 1) {
            let c = g.point(t(i) + 0.5 / Double(days.count), offset: band / 2).p
            let d = hypot(c.x - p.x, c.y - p.y)
            if best == nil || d < best!.1 { best = (i, d) }
        }
        guard let b = best, b.1 < band * 1.6 else { return nil }
        return b.0
    }

    // MARK: - Drawing

    private func draw(_ ctx: inout GraphicsContext, _ g: TrackGeometry) {
        let paper = Color(uiColor: UIColor(Brand.paper).resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)))
        for (i, day) in days.enumerated() {
            let cellPath = g.cell(t(i), t(i + 1), 0, band)
            if i > lastIndex {
                ctx.fill(cellPath, with: .color(Brand.empty.opacity(0.55)))
                continue
            }
            let ratio = summary.day(day).map { $0.total > 0 ? $0.ratio : 0 } ?? 0
            ctx.fill(cellPath, with: .color(palette.color(for: ratio)))
            if palette.stripedMonths, monthOf(i) % 2 == 1 {
                ctx.fill(cellPath, with: .color(paper.opacity(0.18)))
            }
            if scrub == i {
                ctx.stroke(g.cell(t(i) - 0.002, t(i + 1) + 0.002, -3, band + 3), with: .color(Brand.ink), lineWidth: 1.5)
            }
        }
        // Month breaks: a paper cut through the band.
        for m in 1..<12 {
            let a = g.point(t(monthStarts[m]), offset: -1).p, b = g.point(t(monthStarts[m]), offset: band + 1).p
            var p = Path(); p.move(to: a); p.addLine(to: b)
            ctx.stroke(p, with: .color(paper), lineWidth: 2)
        }
        // Month labels outside the band.
        let names = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        for m in 0..<12 {
            let end = m == 11 ? days.count : monthStarts[m + 1]
            let mid = (Double(monthStarts[m]) + Double(end)) / 2 / Double(days.count)
            let p = g.point(mid, offset: band + labelPad - 4).p
            ctx.draw(Text(names[m]).font(.mono(8)).foregroundColor(Brand.ink.opacity(0.75)), at: p)
        }
        // Start line (1 January) in signal red.
        let s0 = g.point(0, offset: -7).p, s1 = g.point(0, offset: band + 7).p
        var start = Path(); start.move(to: s0); start.addLine(to: s1)
        ctx.stroke(start, with: .color(Brand.red), lineWidth: 2.4)
        // Today.
        if let ti = todayIndex {
            let p = g.point(t(ti) + 0.5 / Double(days.count), offset: band + 5).p
            let dot = Path(ellipseIn: CGRect(x: p.x - 3.6, y: p.y - 3.6, width: 7.2, height: 7.2))
            ctx.fill(dot, with: .color(Brand.red))
            ctx.stroke(dot, with: .color(paper), lineWidth: 1.5)
        }
    }

    private func monthOf(_ i: Int) -> Int { (monthStarts.lastIndex(where: { $0 <= i }) ?? 0) }

    // MARK: - Centre text

    private var yearDays: [HeatmapDay] {
        days.prefix(max(0, lastIndex + 1)).compactMap { summary.day($0) }.filter { $0.total > 0 }
    }

    private var averagePercent: Int {
        let d = yearDays
        guard !d.isEmpty else { return 0 }
        return Int((d.map(\.ratio).reduce(0, +) / Double(d.count) * 100).rounded())
    }

    @ViewBuilder private var centre: some View {
        if let i = scrub, i < days.count {
            let d = summary.day(days[i])
            VStack(spacing: 4) {
                Text(Day.format(days[i], "MMM d").uppercased())
                    .font(.display(30)).tracking(-1)
                Text(i > lastIndex ? "AHEAD" : d.map { "\($0.count)/\($0.total) DONE" } ?? "NOT TRACKED")
                    .font(.mono(10))
                    .foregroundStyle(Brand.muted)
                Text("Release on a day to open it").font(.mono(8)).foregroundStyle(Brand.muted.opacity(0.7))
            }
            .foregroundStyle(Brand.ink)
        } else {
            let perfect = yearDays.filter { $0.count >= $0.total }.count
            VStack(spacing: 2) {
                Text("\(averagePercent)%")
                    .font(.display(48)).tracking(-2.5)
                    .contentTransition(.numericText())
                Text("AVERAGE · \(String(year))").font(.mono(9)).foregroundStyle(Brand.muted)
                Text("\(perfect) PERFECT · BEST RUN \(summary.longestStreak)")
                    .font(.mono(9, weight: .bold))
                    .foregroundStyle(palette.accentColor)
                    .padding(.top, 6)
            }
            .foregroundStyle(Brand.ink)
        }
    }
}
