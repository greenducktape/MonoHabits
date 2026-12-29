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
        let before = snapshot.habits[i]
        let previous = before.status
        // Optimistic: the widget re-renders from the snapshot right after this returns.
        snapshot.habits[i] = before.toggled()
        SnapshotStore.save(snapshot)

        let intended = snapshot.habits[i].status
        if !PendingChanges.isEmpty { await PendingChanges.flush() }
        do {
            let status = try await APIClient.shared.toggle(id: habitID, date: date)
            PendingChanges.clear(habitID: habitID, date: date)
            snapshot.habits[i].status = status
        } catch let e as APIError where e.isOffline {
            // Keep the tick; the app syncs it next time it opens.
            PendingChanges.record(habitID: habitID, date: date, status: intended)
        } catch {
            snapshot.habits[i] = before
        }
        _ = previous
        SnapshotStore.save(snapshot)
        return .result()
    }
}
