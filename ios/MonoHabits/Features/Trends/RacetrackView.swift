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

/// Everything the track needs about a year, computed once (not per frame).
struct TrackYear {
    let year: Int
    let days: [Date]
    let ratios: [Double?]      // nil = not tracked
    let counts: [(Int, Int)?]  // done/total per day
    let monthStarts: [Int]
    let monthOfDay: [Int]
    let lastIndex: Int         // last day that isn't in the future
    let todayIndex: Int?
    let averagePercent: Int
    let perfectDays: Int

    init(year: Int, summary: StatsSummary) {
        self.year = year
        let cal = Day.calendar
        days = Day.daysOfYear(year)
        let entries = days.map { summary.day($0) }
        ratios = entries.map { e in e.flatMap { $0.total > 0 ? $0.ratio : nil } }
        counts = entries.map { e in e.map { ($0.count, $0.total) } }
        let starts = (1...12).map { m in
            cal.ordinality(of: .day, in: .year, for: cal.date(from: DateComponents(year: year, month: m, day: 1))!)! - 1
        }
        monthStarts = starts
        var mod = [Int](repeating: 0, count: days.count)
        for m in 0..<12 {
            let end = m == 11 ? days.count : starts[m + 1]
            for d in starts[m]..<end { mod[d] = m }
        }
        monthOfDay = mod
        let today = Day.startOfDay(Date())
        todayIndex = days.firstIndex(of: today)
        if let t = todayIndex { lastIndex = t } else { lastIndex = (days.last ?? today) < today ? days.count - 1 : -1 }
        let tracked = entries.prefix(max(0, lastIndex + 1)).compactMap { $0 }.filter { $0.total > 0 }
        averagePercent = tracked.isEmpty ? 0 : Int((tracked.map(\.ratio).reduce(0, +) / Double(tracked.count) * 100).rounded())
        perfectDays = tracked.filter { $0.count >= $0.total }.count
    }
}

struct RacetrackView: View {
    let year: Int
    let summary: StatsSummary
    let palette: Palette
    var onSelect: (Date) -> Void

    private let data: TrackYear
    @State private var scrub: Int?
    @State private var opened = 0
    @State private var centers: [CGPoint] = []
    @State private var centersSize: CGSize = .zero
    @Environment(\.colorScheme) private var scheme

    init(year: Int, summary: StatsSummary, palette: Palette, onSelect: @escaping (Date) -> Void) {
        self.year = year
        self.summary = summary
        self.palette = palette
        self.onSelect = onSelect
        data = TrackYear(year: year, summary: summary)
    }

    var body: some View {
        GeometryReader { geo in
            let g = geometry(in: geo.size)
            ZStack {
                // Static layer: redrawn only when data/size/colours change, not while scrubbing.
                TrackLayer(data: data, palette: palette, geometry: g, band: band, labelPad: labelPad, dark: scheme == .dark)
                    .equatable()
                // Scrub highlight: tiny, redrawn per drag step.
                Canvas { ctx, _ in
                    guard let i = scrub, i < data.days.count else { return }
                    ctx.stroke(g.cell(t(i) - 0.002, t(i + 1) + 0.002, -3, band + 3), with: .color(Brand.ink), lineWidth: 1.5)
                }
                .allowsHitTesting(false)
                centre
                    .frame(width: g.radius * 1.7)
                    .position(g.center)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let i = index(at: v.location, size: geo.size, g)
                        if i != scrub { scrub = i }
                    }
                    .onEnded { v in
                        let moved = hypot(v.translation.width, v.translation.height) > 8
                        if !moved, let i = index(at: v.location, size: geo.size, g), i <= data.lastIndex {
                            opened += 1
                            onSelect(data.days[i])
                        }
                        withAnimation(.easeOut(duration: 0.15)) { scrub = nil }
                    }
            )
            .sensoryFeedback(.selection, trigger: scrub)
            .sensoryFeedback(.impact(weight: .medium), trigger: opened)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Year \(year), average \(data.averagePercent) percent")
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

    private func t(_ i: Int) -> Double { Double(i) / Double(data.days.count) }

    /// Nearest day to a touch, using day centres cached per view size.
    private func index(at p: CGPoint, size: CGSize, _ g: TrackGeometry) -> Int? {
        if centersSize != size || centers.count != data.days.count {
            let n = Double(data.days.count)
            let c = (0..<data.days.count).map { g.point(Double($0) / n + 0.5 / n, offset: band / 2).p }
            DispatchQueue.main.async { centers = c; centersSize = size }
            return nearest(p, in: c)
        }
        return nearest(p, in: centers)
    }

    private func nearest(_ p: CGPoint, in c: [CGPoint]) -> Int? {
        var best = -1
        var bestD = CGFloat.greatestFiniteMagnitude
        for (i, q) in c.enumerated() {
            let d = (q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y)
            if d < bestD { bestD = d; best = i }
        }
        let limit = band * 1.6
        return best >= 0 && bestD < limit * limit ? best : nil
    }

    // MARK: - Centre text

    @ViewBuilder private var centre: some View {
        if let i = scrub, i < data.days.count {
            VStack(spacing: 4) {
                Text(Day.format(data.days[i], "MMM d").uppercased())
                    .font(.display(30)).tracking(-1)
                Group {
                    if i > data.lastIndex { Text("—") }
                    else if let c = data.counts[i] { Text("\(c.0)/\(c.1)") }
                    else { Text("—") }
                }
                .font(.mono(12, weight: .bold))
                .foregroundStyle(Brand.muted)
            }
            .foregroundStyle(Brand.ink)
        } else {
            VStack(spacing: 2) {
                Text("\(data.averagePercent)%")
                    .font(.display(48)).tracking(-2.5)
                    .contentTransition(.numericText())
                Text(String(year)).font(.mono(9)).foregroundStyle(Brand.muted)
                HStack(spacing: 10) {
                    Label("\(data.perfectDays)", systemImage: "star.fill")
                    Label("\(summary.longestStreak)", systemImage: "flame.fill")
                }
                .font(.mono(10, weight: .bold))
                .foregroundStyle(palette.accentColor)
                .padding(.top, 6)
            }
            .foregroundStyle(Brand.ink)
        }
    }
}

/// The track itself (cells, month cuts, labels, start line, today dot).
private struct TrackLayer: View, Equatable {
    let data: TrackYear
    let palette: Palette
    let geometry: TrackGeometry
    let band: CGFloat
    let labelPad: CGFloat
    let dark: Bool

    static func == (a: TrackLayer, b: TrackLayer) -> Bool {
        a.data.year == b.data.year && a.data.ratios == b.data.ratios && a.palette.id == b.palette.id && a.dark == b.dark
            && a.geometry.center == b.geometry.center && a.geometry.radius == b.geometry.radius && a.geometry.straight == b.geometry.straight
    }

    var body: some View {
        Canvas { ctx, _ in draw(&ctx) }
            .allowsHitTesting(false)
    }

    private func t(_ i: Int) -> Double { Double(i) / Double(data.days.count) }

    private func draw(_ ctx: inout GraphicsContext) {
        let g = geometry
        let paper = Color(uiColor: UIColor(Brand.paper).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)))
        for i in 0..<data.days.count {
            let cellPath = g.cell(t(i), t(i + 1), 0, band)
            if i > data.lastIndex {
                ctx.fill(cellPath, with: .color(Brand.empty.opacity(0.55)))
                continue
            }
            ctx.fill(cellPath, with: .color(palette.color(for: data.ratios[i] ?? 0)))
            if palette.stripedMonths, data.monthOfDay[i] % 2 == 1 {
                ctx.fill(cellPath, with: .color(paper.opacity(0.18)))
            }
        }
        // Month breaks: a paper cut through the band.
        for m in 1..<12 {
            let a = g.point(t(data.monthStarts[m]), offset: -1).p, b = g.point(t(data.monthStarts[m]), offset: band + 1).p
            var p = Path(); p.move(to: a); p.addLine(to: b)
            ctx.stroke(p, with: .color(paper), lineWidth: 2)
        }
        // Month labels outside the band (localized short names).
        let names = Day.shortMonthNames
        for m in 0..<12 {
            let end = m == 11 ? data.days.count : data.monthStarts[m + 1]
            let mid = (Double(data.monthStarts[m]) + Double(end)) / 2 / Double(data.days.count)
            let p = g.point(mid, offset: band + labelPad - 4).p
            ctx.draw(Text(names[m].uppercased()).font(.mono(8)).foregroundColor(Brand.ink.opacity(0.75)), at: p)
        }
        // Start line (1 January) in signal red.
        let s0 = g.point(0, offset: -7).p, s1 = g.point(0, offset: band + 7).p
        var start = Path(); start.move(to: s0); start.addLine(to: s1)
        ctx.stroke(start, with: .color(Brand.red), lineWidth: 2.4)
        // Today.
        if let ti = data.todayIndex {
            let p = g.point(t(ti) + 0.5 / Double(data.days.count), offset: band + 5).p
            let dot = Path(ellipseIn: CGRect(x: p.x - 3.6, y: p.y - 3.6, width: 7.2, height: 7.2))
            ctx.fill(dot, with: .color(Brand.red))
            ctx.stroke(dot, with: .color(paper), lineWidth: 1.5)
        }
    }
}
