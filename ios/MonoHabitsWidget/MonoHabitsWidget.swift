import WidgetKit
import SwiftUI

@main
struct MonoHabitsWidgetBundle: WidgetBundle {
    init() { Fonts.register() }

    var body: some Widget {
        TodayHabitsWidget()
        ProgressWidget()
    }
}

// MARK: - Timeline

struct HabitsEntry: TimelineEntry {
    let date: Date
    let snapshot: DaySnapshot?
    var signedIn = true
}

struct HabitsProvider: TimelineProvider {
    func placeholder(in context: Context) -> HabitsEntry {
        HabitsEntry(date: Date(), snapshot: DaySnapshot(date: Day.todayKey, habits: [
            Habit(id: 1, title: "Read 20 pages", status: .completed),
            Habit(id: 2, title: "Workout"),
            Habit(id: 3, title: "Pray", status: .completed),
            Habit(id: 4, title: "No phone in bed"),
        ]))
    }

    func getSnapshot(in context: Context, completion: @escaping (HabitsEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(HabitsEntry(date: Date(), snapshot: SnapshotStore.today(), signedIn: APIClient.shared.hasSession))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HabitsEntry>) -> Void) {
        Task {
            var snapshot = SnapshotStore.today()
            let signedIn = APIClient.shared.hasSession
            // Refresh from the server when the cache is stale (changes made on the web, etc.).
            if signedIn, snapshot == nil || Date().timeIntervalSince(snapshot!.savedAt) > 15 * 60 {
                if let fresh = try? await APIClient.shared.habits(on: Day.todayKey) {
                    let s = DaySnapshot(date: Day.todayKey, habits: fresh)
                    SnapshotStore.save(s)
                    snapshot = s
                }
            }
            let now = Date()
            let midnight = Day.add(1, to: Day.startOfDay(now))
            let next = min(now.addingTimeInterval(30 * 60), midnight.addingTimeInterval(5))
            completion(Timeline(entries: [HabitsEntry(date: now, snapshot: snapshot, signedIn: signedIn)], policy: .after(next)))
        }
    }
}

// MARK: - Interactive list widget (home screen)

struct TodayHabitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayHabits", provider: HabitsProvider()) { entry in
            TodayHabitsView(entry: entry)
                .containerBackground(Brand.paper, for: .widget)
                .widgetURL(URL(string: "monohabits://today"))
        }
        .configurationDisplayName("Today's Habits")
        .description("Tick off habits right from your home screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TodayHabitsView: View {
    let entry: HabitsEntry
    @Environment(\.widgetFamily) private var family

    private var habits: [Habit] { entry.snapshot?.habits ?? [] }
    private var done: Int { habits.filter(\.isCompleted).count }
    private var due: Int { habits.filter { !$0.isSkipped }.count }

    private var capacity: Int {
        switch family {
        case .systemSmall: 3
        case .systemMedium: 4
        default: 9
        }
    }

    var body: some View {
        if !entry.signedIn {
            message("Open MonoHabit to log in")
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
        habits.filter { !$0.isCompleted && !$0.isSkipped } + habits.filter(\.isCompleted) + habits.filter(\.isSkipped)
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
                .foregroundStyle(due > 0 && done >= due ? Brand.green : .black)
        }
        .padding(.bottom, 2)
    }

    private func row(_ habit: Habit) -> some View {
        let fill: Color = habit.isCompleted ? Brand.habitColor(habit.id) : habit.isSkipped ? Brand.skipped : .white
        let text: Color = habit.isCompleted ? Brand.onHabitColor(habit.id) : habit.isSkipped ? Brand.muted : .black
        return Button(intent: ToggleHabitIntent(habitID: habit.id, date: entry.snapshot?.date ?? Day.todayKey)) {
            HStack(spacing: 6) {
                Text(habit.title)
                    .font(.serif(family == .systemSmall ? 14 : 15))
                    .strikethrough(habit.isSkipped)
                    .lineLimit(1)
                    .foregroundStyle(text)
                Spacer(minLength: 0)
                ZStack {
                    Rectangle().fill(habit.isCompleted ? Color.black : .white)
                    Rectangle().strokeBorder(.black, lineWidth: 2)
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
            .overlay(Rectangle().strokeBorder(.black, lineWidth: 2))
            .background(Color.black.offset(x: 2, y: 2))
        }
        .buttonStyle(.plain)
        .disabled(habit.isSkipped)
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 6) {
            Text("MonoHabit").font(.display(13)).textCase(.uppercase)
            Text(text).font(.serif(15)).multilineTextAlignment(.center).foregroundStyle(.black.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Progress widget (lock screen + small home screen)

struct ProgressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Progress", provider: HabitsProvider()) { entry in
            ProgressView_(entry: entry)
                .containerBackground(Brand.paper, for: .widget)
                .widgetURL(URL(string: "monohabits://today"))
        }
        .configurationDisplayName("Daily Progress")
        .description("How much of today is done.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .systemSmall])
    }
}

struct ProgressView_: View {
    let entry: HabitsEntry
    @Environment(\.widgetFamily) private var family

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
                + Text("/\(due)").font(.serif(28)).foregroundColor(.black.opacity(0.5))
            Spacer()
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white)
                    Rectangle().fill(ratio >= 1 ? Brand.green : .black).frame(width: g.size.width * ratio)
                }
                .overlay(Rectangle().strokeBorder(.black, lineWidth: 2))
            }
            .frame(height: 12)
        }
    }
}
