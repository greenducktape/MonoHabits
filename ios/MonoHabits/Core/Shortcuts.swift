import AppIntents
import WidgetKit

/// Siri / Shortcuts / Action button: "Mark Workout done in MonoHabit".
struct HabitEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Habit"
    static var defaultQuery = HabitQuery()

    let id: Int
    let title: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct HabitQuery: EntityQuery, EntityStringQuery {
    private func all() async -> [HabitEntity] {
        let habits = (try? await APIClient.shared.habits(on: Day.todayKey)) ?? SnapshotStore.today()?.habits ?? []
        return habits.map { HabitEntity(id: $0.id, title: $0.title) }
    }

    func entities(for identifiers: [Int]) async throws -> [HabitEntity] {
        await all().filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [HabitEntity] {
        await all().filter { $0.title.localizedCaseInsensitiveContains(string) }
    }

    func suggestedEntities() async throws -> [HabitEntity] {
        await all()
    }
}

struct CompleteHabitIntent: AppIntent {
    static var title: LocalizedStringResource = "Complete habit"
    static var description = IntentDescription("Marks a MonoHabit habit as done for today.")

    @Parameter(title: "Habit") var habit: HabitEntity

    static var parameterSummary: some ParameterSummary { Summary("Complete \(\.$habit)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let today = Day.todayKey
        var habits = try await APIClient.shared.habits(on: today)
        guard let i = habits.firstIndex(where: { $0.id == habit.id }) else {
            return .result(dialog: "Couldn't find \(habit.title).")
        }
        if !habits[i].isCompleted {
            habits[i].status = try await APIClient.shared.toggle(id: habit.id, date: today)
        }
        SnapshotStore.save(DaySnapshot(date: today, habits: habits))
        WidgetCenter.shared.reloadAllTimelines()

        let left = habits.filter { !$0.isCompleted && !$0.isSkipped }.count
        return .result(dialog: left == 0 ? "\(habit.title) done. That's everything for today!"
                                         : "\(habit.title) done. \(left) left today.")
    }
}

struct MonoHabitShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CompleteHabitIntent(),
            phrases: [
                "Complete \(\.$habit) in \(.applicationName)",
                "Mark \(\.$habit) done in \(.applicationName)",
                "Log \(\.$habit) in \(.applicationName)",
            ],
            shortTitle: "Complete habit",
            systemImageName: "checkmark.square"
        )
    }
}
