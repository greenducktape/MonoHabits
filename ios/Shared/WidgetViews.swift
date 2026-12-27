import SwiftUI
import WidgetKit
import AppIntents

// Widget views live in Shared so the app can render them in a debug preview.

struct HabitsEntry: TimelineEntry {
    let date: Date
    let snapshot: DaySnapshot?
    var signedIn = true
}

struct TodayHabitsView: View {
    let entry: HabitsEntry
    let family: WidgetFamily

    private var habits: [Habit] { entry.snapshot?.habits ?? [] }
    private var done: Int { entry.snapshot?.completedCount ?? 0 }
    private var due: Int { entry.snapshot?.dueCount ?? 0 }

    private var capacity: Int {
        switch family {
        case .systemSmall: 3
        case .systemMedium: 6
        default: 9
        }
    }

    var body: some View {
        if !entry.signedIn {
            message("Open \(AppInfo.name) to log in")
        } else if habits.isEmpty {
            message("No habits yet")
        } else {
            VStack(alignment: .leading, spacing: family == .systemSmall ? 5 : 6) {
                header
                let visible = sorted.prefix(capacity)
                if family == .systemMedium {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(Array(visible)) { row($0) }
                    }
                } else {
                    ForEach(Array(visible)) { row($0) }
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// Open habits first so the ones you still need are always visible.
    private var sorted: [Habit] {
        let key = entry.snapshot?.date ?? Day.todayKey
        let scheduled = habits.filter { $0.isDue(onKey: key) && !$0.isInactive }
        return scheduled.filter { !$0.isCompleted && !$0.isSkipped } + scheduled.filter(\.isCompleted) + scheduled.filter(\.isSkipped)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(family == .systemSmall ? "Today" : Day.format(entry.date, "EEE, MMM d"))
                .font(.display(family == .systemSmall ? 11 : 12))
                .textCase(.uppercase)
                .tracking(1.2)
            Spacer()
            Text("\(done)/\(due)")
                .font(.display(family == .systemSmall ? 13 : 14))
                .monospacedDigit()
                .foregroundStyle(due > 0 && done >= due ? Brand.green : Brand.ink)
        }
        .padding(.bottom, 2)
    }

    private func row(_ habit: Habit) -> some View {
        let fill: Color = habit.isCompleted ? Brand.habitColor(habit.id) : habit.isSkipped ? Brand.skipped : Brand.card
        let text: Color = habit.isCompleted ? Brand.onHabitColor(habit.id) : habit.isSkipped ? Brand.muted : Brand.ink
        return Button(intent: ToggleHabitIntent(habitID: habit.id, date: entry.snapshot?.date ?? Day.todayKey)) {
            HStack(spacing: 6) {
                Text(habit.title)
                    .font(.serif(family == .systemSmall ? 14 : 15))
                    .strikethrough(habit.isSkipped)
                    .lineLimit(1)
                    .foregroundStyle(text)
                Spacer(minLength: 0)
                ZStack {
                    Rectangle().fill(habit.isCompleted ? Brand.pureBlack : Brand.card)
                    Rectangle().strokeBorder(Brand.ink, lineWidth: 2)
                    if habit.isCompleted {
                        Image(systemName: "checkmark").font(.system(size: 8, weight: .black))
                            .foregroundStyle(habit.id % 4 == 1 ? Brand.yellow : .white)
                    }
                }
                .frame(width: 15, height: 15)
            }
            .padding(.horizontal, 8)
            .frame(height: family == .systemSmall ? 28 : 30)
            .background(fill)
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 2))
            .background(Brand.ink.offset(x: 2, y: 2))
        }
        .buttonStyle(.plain)
        .disabled(habit.isSkipped)
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 6) {
            Text(AppInfo.name).font(.display(13)).textCase(.uppercase)
            Text(text).font(.serif(15)).multilineTextAlignment(.center).foregroundStyle(Brand.ink.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ProgressView_: View {
    let entry: HabitsEntry
    let family: WidgetFamily

    private var done: Int { entry.snapshot?.completedCount ?? 0 }
    private var due: Int { entry.snapshot?.dueCount ?? 0 }
    private var ratio: Double { due > 0 ? Double(done) / Double(due) : 0 }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: ratio) {
                Image(systemName: "checkmark")
            } currentValueLabel: {
                Text("\(done)/\(due)").font(.system(size: 13, weight: .heavy)).monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 3) {
                Text("Habits").font(.system(size: 12, weight: .heavy)).textCase(.uppercase)
                Text(due > 0 && done >= due ? "All done" : "\(due - done) left")
                    .font(.system(size: 15, weight: .semibold))
                Gauge(value: ratio) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity)
            }
        case .accessoryInline:
            Text("✓ \(done)/\(due) habits")
        default:
            smallSquare
        }
    }

    private var smallSquare: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Today").font(.display(11)).textCase(.uppercase).tracking(1.2)
            Spacer()
            Text("\(done)")
                .font(.serif(64))
                .monospacedDigit()
                + Text("/\(due)").font(.serif(28)).foregroundColor(Brand.ink.opacity(0.5))
            Spacer()
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Brand.card)
                    Rectangle().fill(ratio >= 1 ? Brand.green : Brand.ink).frame(width: g.size.width * ratio)
                }
                .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 2))
            }
            .frame(height: 12)
        }
    }
}
