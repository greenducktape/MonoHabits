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
            message(String(localized: "Open \(AppInfo.name) to log in"))
        } else if habits.isEmpty {
            message(String(localized: "No habits yet."))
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
        let date = Day.date(entry.snapshot?.date ?? Day.todayKey) ?? Date()
        let counted = habits.due(on: date)
        return counted.filter { !$0.isCompleted } + counted.filter { $0.isCompleted }
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline) {
            Text(family == .systemSmall ? Day.format(entry.date, "d") : Day.format(entry.date, "EEE d MMM").uppercased())
                .font(family == .systemSmall ? .display(26) : .mono(10))
                .tracking(family == .systemSmall ? -1.5 : 0)
            Spacer()
            (Text("\(done)").foregroundColor(Brand.ink) + Text("/\(due)").foregroundColor(Brand.skippedStrong))
                .font(.display(family == .systemSmall ? 18 : 20)).tracking(-1)
        }
        .foregroundStyle(Brand.ink)
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) { Rectangle().fill(Brand.ink).frame(height: 1) }
    }

    /// One lane. Plain habits toggle right in the widget; avoid and numeric habits
    /// open the app on that habit (a stray tap must not log a slip or a wrong amount).
    @ViewBuilder
    private func row(_ habit: Habit) -> some View {
        if habit.kind == .avoid || habit.isNumeric || (!habit.options.isEmpty && !habit.isCompleted) {
            Link(destination: URL(string: "monohabits://habit/\(habit.id)")!) { rowContent(habit) }
        } else {
            Button(intent: ToggleHabitIntent(habitID: habit.id, date: entry.snapshot?.date ?? Day.todayKey)) { rowContent(habit) }
                .buttonStyle(.plain)
                .disabled(habit.isSkipped)
        }
    }

    private func rowContent(_ habit: Habit) -> some View {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(habit.title)
                        .font(.sans(family == .systemSmall ? 12 : 13, weight: habit.isCompleted ? .heavy : .regular))
                        .strikethrough(habit.isSkipped)
                        .foregroundStyle(habit.isSkipped ? Brand.muted : Brand.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if habit.isNumeric && habit.kind == .build {
                        Text("\(habit.value ?? 0)/\(habit.goal)").font(.mono(9)).foregroundStyle(Brand.muted)
                    }
                    if habit.isSlipped {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Brand.red)
                    } else if habit.isCompleted {
                        Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Palette.current.accentColor)
                    }
                }
                ZStack(alignment: .leading) {
                    Rectangle().fill(Brand.hairline).frame(height: 1)
                    if habit.isCompleted { Rectangle().fill(Palette.current.accentColor).frame(height: 3) }
                }
                .frame(height: 3)
            }
            .contentShape(Rectangle())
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
            Text(Day.format(entry.date, "EEE d").uppercased()).font(.mono(9)).foregroundStyle(Brand.muted)
            Spacer()
            (Text("\(done)").foregroundColor(Brand.ink) + Text("/\(due)").foregroundColor(Brand.skippedStrong))
                .font(.display(52)).tracking(-3)
                .minimumScaleFactor(0.6)
            Spacer()
            ZStack(alignment: .leading) {
                Rectangle().fill(Brand.ink).frame(height: 1)
                GeometryReader { g in
                    Rectangle().fill(Palette.current.accentColor).frame(width: g.size.width * ratio, height: 5)
                }
                .frame(height: 5)
            }
            .frame(height: 5)
            Text(due > 0 && done >= due ? "ALL DONE" : "\(max(due - done, 0)) TO GO")
                .font(.mono(9)).foregroundStyle(due > 0 && done >= due ? Palette.current.accentColor : Brand.muted)
                .padding(.top, 6)
        }
    }
}
