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
                    Text(habit.title)
                        .font(.sans(18, weight: habit.isCompleted ? .heavy : .regular))
                        .tracking(-0.3)
                        .strikethrough(habit.isSkipped, color: Brand.muted)
                        .foregroundStyle(habit.isSkipped ? Brand.muted : Brand.ink)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Text(statusLabel)
                        .font(.mono(9))
                        .foregroundStyle(habit.isCompleted ? Palette.current.accentColor : Brand.muted)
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
            new == .completed ? .impact(flexibility: .rigid, intensity: 0.9) : .impact(weight: .light)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(habit.title)
        .accessibilityValue(habit.isCompleted ? "Done" : habit.isSkipped ? "Skipped" : "Not done")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Double-tap to toggle")
        .accessibilityAction(named: "Options") { onLongPress?() }
    }

    private var statusLabel: String {
        if habit.isCompleted { return "DONE" }
        if habit.isSkipped { return "SKIP" }
        return ""
    }

    private var laneBar: some View {
        ZStack(alignment: .leading) {
            if habit.isSkipped {
                Line().stroke(Brand.skippedStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(height: 1)
            } else {
                Rectangle().fill(Brand.hairline).frame(height: 1)
            }
            Rectangle()
                .fill(Palette.current.accentColor)
                .frame(height: 5)
                .scaleEffect(x: habit.isCompleted ? 1 : 0, y: 1, anchor: .leading)
                .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.22), value: habit.isCompleted)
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
