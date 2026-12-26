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
            FamilyReader { TodayHabitsView(entry: entry, family: $0) }
                .containerBackground(Brand.paper, for: .widget)
                .widgetURL(URL(string: "monohabits://today"))
        }
        .configurationDisplayName("Today's Habits")
        .description("Tick off habits right from your home screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Progress widget (lock screen + small home screen)

struct ProgressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Progress", provider: HabitsProvider()) { entry in
            FamilyReader { ProgressView_(entry: entry, family: $0) }
                .containerBackground(Brand.paper, for: .widget)
                .widgetURL(URL(string: "monohabits://today"))
        }
        .configurationDisplayName("Daily Progress")
        .description("How much of today is done.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .systemSmall])
    }
}


/// Reads the widget family from the environment and hands it to shared views.
struct FamilyReader<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder let content: (WidgetFamily) -> Content
    var body: some View { content(family) }
}
