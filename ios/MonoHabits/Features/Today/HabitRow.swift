import SwiftUI

/// Stadion habit row: lane number, name, and a lane bar that fills with the
/// accent colour (left → right) when the habit is done.
struct HabitRow: View {
    let habit: Habit
    var lane: Int = 0
    var showSchedule = false
    /// Long-press opens the app's own options sheet (not the system context menu).
    var onLongPress: (() -> Void)? = nil
    let onTap: () -> Void

    @State private var pressed = false
    @State private var holdTick = 0

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(lane > 0 ? String(format: "%02d", lane) : "—")
                .font(.mono(11))
                .foregroundStyle(Brand.muted)
                .frame(width: 22, alignment: .leading)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if habit.kind == .avoid {
                        Image(systemName: "nosign").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(habit.isSlipped ? Brand.red : Brand.muted)
                            .accessibilityHidden(true)
                    }
                    Text(habit.title)
                        .font(.sans(18, weight: habit.isCompleted && habit.kind == .build ? .heavy : .regular))
                        .tracking(-0.3)
                        .strikethrough(habit.isSkipped, color: Brand.muted)
                        .foregroundStyle(habit.isSkipped ? Brand.muted : Brand.ink)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Text(statusLabel)
                        .font(.mono(9))
                        .foregroundStyle(habit.isSlipped ? Brand.red : habit.isCompleted && habit.kind == .build ? Palette.current.accentColor : Brand.muted)
                        .contentTransition(.numericText())
                }
                if habit.isWeekly {
                    Text(weekLabel).font(.mono(8))
                        .foregroundStyle(habit.kind == .avoid && !habit.weekDone ? Brand.red : habit.weekDone && habit.kind == .build ? Palette.current.accentColor : Brand.muted)
                        .contentTransition(.numericText())
                }
                if showSchedule, let label = Schedule.label(habit.frequency) {
                    Text(label.uppercased()).font(.mono(8)).foregroundStyle(Brand.muted)
                }
                laneBar
            }
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .rule()
        .opacity(pressed ? 0.55 : 1)
        .onTapGesture(perform: onTap)
        .onLongPressGesture(minimumDuration: 0.4, pressing: { p in
            withAnimation(.easeOut(duration: 0.12)) { pressed = p }
        }, perform: {
            guard let onLongPress else { return }
            holdTick += 1
            onLongPress()
        })
        .sensoryFeedback(.impact(weight: .heavy), trigger: holdTick)
        .sensoryFeedback(trigger: habit.status) { _, new in
            switch new {
            case .completed: .impact(flexibility: .rigid, intensity: 0.9)
            case .slipped: .warning
            default: .impact(weight: .light)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(habit.title)
        .accessibilityValue(accessibilityStatus)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Double-tap to toggle")
        .accessibilityAction(named: "Options") { onLongPress?() }
    }

    /// Fewest words: a number for counted habits, a short word otherwise.
    private var statusLabel: String {
        if habit.isSkipped { return String(localized: "SKIP") }
        if habit.isNumeric {
            let v = habit.value ?? 0
            let unit = habit.unit.map { " \($0.uppercased())" } ?? ""
            return habit.kind == .avoid ? (v > 0 ? "\(v)\(unit)" : "") : "\(v)/\(habit.goal)\(unit)"
        }
        if habit.kind == .avoid { return habit.isSlipped ? "✕" : "" }
        if habit.isCompleted, let v = habit.variant { return v.uppercased() }
        return habit.isCompleted ? String(localized: "DONE") : ""
    }

    /// "2/3 THIS WEEK ✓" · "1/MAX 1 THIS WEEK"
    private var weekLabel: String {
        let unit = habit.unit.map { " \($0.uppercased())" } ?? ""
        let check = habit.weekDone && habit.kind == .build ? " ✓" : ""
        return habit.kind == .avoid
            ? String(localized: "\(habit.weekAmount)/MAX \(habit.goal)\(unit) THIS WEEK")
            : String(localized: "\(habit.weekAmount)/\(habit.goal)\(unit) THIS WEEK") + check
    }

    private var accessibilityStatus: String {
        if habit.isSkipped { return String(localized: "Skipped") }
        if habit.kind == .avoid { return habit.isSlipped ? String(localized: "Slipped") : String(localized: "Clean") }
        if habit.isNumeric { return "\(habit.value ?? 0) / \(habit.goal)" }
        return habit.isCompleted ? String(localized: "Done") : String(localized: "Not done")
    }

    /// 0…1 fill of the lane bar.
    private var fill: Double {
        if habit.kind == .avoid { return habit.isSlipped ? 1 : 0 }
        if habit.isWeekly { return min(1, Double(habit.weekAmount) / Double(max(habit.goal, 1))) }
        if habit.isNumeric && !habit.isCompleted { return min(1, Double(habit.value ?? 0) / Double(max(habit.goal, 1))) }
        return habit.isCompleted ? 1 : 0
    }

    private var laneBar: some View {
        ZStack(alignment: .leading) {
            if habit.isSkipped {
                Line().stroke(Brand.skippedStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(height: 1)
            } else {
                Rectangle().fill(Brand.hairline).frame(height: 1)
            }
            Rectangle()
                .fill(habit.isSlipped ? Brand.red : Palette.current.accentColor)
                .frame(height: 5)
                .opacity((habit.isWeekly ? !habit.weekDone : habit.isNumeric && !habit.isCompleted) && habit.kind == .build ? 0.55 : 1)
                .scaleEffect(x: fill, y: 1, anchor: .leading)
                .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.22), value: fill)
        }
        .frame(height: 5)
    }
}

/// Horizontal line shape (for dashed lane markings).
struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.width, y: rect.midY))
        return p
    }
}
