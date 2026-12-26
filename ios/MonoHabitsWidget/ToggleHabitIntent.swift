import AppIntents
import WidgetKit

/// Tapping a habit in the widget runs this, in the widget's own process, without opening the app.
struct ToggleHabitIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle habit"
    static var description = IntentDescription("Marks a habit done or not done for today.")
    static var isDiscoverable = false

    @Parameter(title: "Habit ID") var habitID: Int
    @Parameter(title: "Date") var date: String

    init() {}

    init(habitID: Int, date: String) {
        self.habitID = habitID
        self.date = date
    }

    func perform() async throws -> some IntentResult {
        guard var snapshot = SnapshotStore.load(date: date) ?? SnapshotStore.today(),
              let i = snapshot.habits.firstIndex(where: { $0.id == habitID }) else {
            return .result()
        }
        let previous = snapshot.habits[i].status
        // Optimistic: the widget re-renders from the snapshot right after this returns.
        snapshot.habits[i].status = previous == .completed ? nil : .completed
        SnapshotStore.save(snapshot)

        do {
            let status = try await APIClient.shared.toggle(id: habitID, date: date)
            snapshot.habits[i].status = status
        } catch {
            snapshot.habits[i].status = previous
        }
        SnapshotStore.save(snapshot)
        return .result()
    }
}
