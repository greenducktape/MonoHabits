import SwiftUI

struct HabitRow: View {
    let habit: Habit
    var showSchedule = false
    /// Long-press opens the app's own options sheet (not the system context menu).
    var onLongPress: (() -> Void)? = nil
    let onTap: () -> Void

    @State private var pressed = false
    @State private var holdTick = 0

    private var fill: Color {
        if habit.isCompleted { return Brand.habitColor(habit.id) }
        if habit.isSkipped { return Brand.skipped }
        return Brand.card
    }

    private var textColor: Color {
        if habit.isCompleted { return Brand.onHabitColor(habit.id) }
        if habit.isSkipped { return Brand.muted }
        return Brand.ink
    }

    var body: some View {
        HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(habit.title)
                        .font(.serif(22))
                        .strikethrough(habit.isSkipped, color: Brand.muted)
                        .multilineTextAlignment(.leading)
                    if showSchedule, let label = Schedule.label(habit.frequency) {
                        Text(label)
                            .font(.display(8))
                            .textCase(.uppercase)
                            .tracking(1.2)
                            .opacity(0.6)
                    }
                }
                .foregroundStyle(textColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                checkbox
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(minHeight: 68)
            .contentShape(Rectangle())
            .modifier(HabitPressLook(fill: fill, pressed: pressed))
            .onTapGesture(perform: onTap)
            .onLongPressGesture(minimumDuration: 0.4, pressing: { p in
                withAnimation(.spring(duration: 0.15)) { pressed = p }
            }, perform: {
                guard let onLongPress else { return }
                holdTick += 1
                onLongPress()
            })
            .sensoryFeedback(.impact(weight: .heavy), trigger: holdTick)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Options") { onLongPress?() }
            .sensoryFeedback(trigger: habit.status) { _, new in
            new == .completed ? .impact(weight: .medium) : .impact(weight: .light)
        }
        .accessibilityLabel(habit.title)
        .accessibilityValue(habit.isCompleted ? "Done" : habit.isSkipped ? "Skipped" : "Not done")
        .accessibilityHint("Double-tap to toggle")
    }

    private var checkbox: some View {
        ZStack {
            Rectangle().fill(habit.isCompleted ? Brand.pureBlack : (habit.isSkipped ? Brand.skipped : Brand.card))
            Rectangle().strokeBorder(habit.isSkipped ? Color.gray : Brand.ink, lineWidth: Brand.border)
            if habit.isSkipped {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .black))
                    .foregroundStyle(Brand.muted)
            } else if habit.isCompleted {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .black))
                    .foregroundStyle(habit.id % 4 == 1 ? Brand.yellow : .white)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 30, height: 30)
        .animation(.spring(duration: 0.25, bounce: 0.5), value: habit.status)
    }
}

/// Hard-shadow card that sinks while pressed.
struct HabitPressLook: ViewModifier {
    let fill: Color
    let pressed: Bool
    func body(content: Content) -> some View {
        let p = pressed
        content
            .background(fill.animation(.easeOut(duration: 0.2)))
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: Brand.border))
            .offset(x: p ? 2 : 0, y: p ? 2 : 0)
            .background(Brand.ink.offset(x: p ? 2 : 4, y: p ? 2 : 4))
            .animation(.spring(duration: 0.15), value: p)
    }
}
