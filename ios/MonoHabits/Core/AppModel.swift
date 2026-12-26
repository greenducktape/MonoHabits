import SwiftUI
import Observation
import WidgetKit

@MainActor
@Observable
final class AppModel {
    enum Phase { case launching, signedOut, signedIn }

    private let api = APIClient.shared

    var phase: Phase = .launching
    var email: String? { SecureStore.get(.email) }

    // Today screen
    var selectedDate: Date = Day.startOfDay(Date())
    var habits: [Habit] = []
    var isLoadingHabits = false
    var activeMilestone: Milestone?

    // Trends
    var stats: Stats?
    private var statsStale = true

    // Wall
    var milestones: [Milestone] = []

    // Settings
    var archived: [Habit] = []
    var paletteID: String = AppGroup.defaults.string(forKey: "palette") ?? "traffic" {
        didSet {
            AppGroup.defaults.set(paletteID, forKey: "palette")
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    var palette: Palette { Palette.named(paletteID) }

    /// "system" | "light" | "dark"
    var appearance: String = AppGroup.defaults.string(forKey: "appearance") ?? "system" {
        didSet { AppGroup.defaults.set(appearance, forKey: "appearance") }
    }
    var colorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    var toast: Toast?

    var selectedKey: String { Day.key(selectedDate) }
    var isViewingToday: Bool { Day.isToday(selectedDate) }
    var completedCount: Int { habits.filter(\.isCompleted).count }
    var dueCount: Int { habits.filter { !$0.isSkipped }.count }

    // MARK: - Lifecycle

    func start() {
        guard phase == .launching else { return }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debug_signed_out") { SecureStore.clearAll(); phase = .signedOut; return }
        // Launch arguments for screenshots/testing: -debug_email x -debug_password y
        if let e = UserDefaults.standard.string(forKey: "debug_email"),
           let p = UserDefaults.standard.string(forKey: "debug_password"), !api.hasSession {
            Task {
                try? await api.login(email: e, password: p)
                phase = .launching
                start()
            }
            return
        }
        #endif
        if api.hasSession {
            phase = .signedIn
            stats = Cache.load(Stats.self, from: "stats")
            milestones = Cache.load([Milestone].self, from: "milestones") ?? []
            activeMilestone = milestones.first { $0.status == .active }
            Task { await refreshAll() }
        } else {
            phase = .signedOut
        }
    }

    func didSignIn() {
        phase = .signedIn
        selectedDate = Day.startOfDay(Date())
        habits = []
        Task { await refreshAll() }
    }

    func signOut() async {
        await api.logout()
        Cache.clearAll()
        Reminders.cancelAll()
        habits = []; stats = nil; milestones = []; archived = []; activeMilestone = nil
        WidgetCenter.shared.reloadAllTimelines()
        phase = .signedOut
    }

    /// Called on launch and whenever the app comes back to the foreground
    /// (the widget may have changed things, or the day may have rolled over).
    func refreshAll() async {
        guard phase == .signedIn else { return }
        // If the app was left open overnight on "today", move to the new today.
        if lastTodayKey != Day.todayKey {
            if selectedKey == lastTodayKey {
                selectedDate = Day.startOfDay(Date())
                habits = []
            }
            lastTodayKey = Day.todayKey
        }
        statsStale = true
        async let h: Void = loadHabits()
        async let m: Void = loadMilestones()
        _ = await (h, m)
    }

    private var lastTodayKey = Day.todayKey

    // MARK: - Habits

    func loadHabits(showSpinner: Bool = true) async {
        let key = selectedKey
        if let cached = SnapshotStore.load(date: key) ?? (key == Day.todayKey ? SnapshotStore.today() : nil) {
            habits = cached.habits
        } else if showSpinner {
            isLoadingHabits = true
        }
        await syncPending()
        do {
            let fresh = try await api.habits(on: key)
            guard key == selectedKey else { return } // user moved on to another day
            habits = PendingChanges.overlay(fresh, date: key)
            persistSnapshot()
            if key == Day.todayKey { MonoHabitShortcuts.updateAppShortcutParameters() }
        } catch {
            handle(error, silent: !habits.isEmpty)
        }
        isLoadingHabits = false
    }

    func goToDay(_ offset: Int) {
        let target = Day.add(offset, to: selectedDate)
        guard target <= Day.startOfDay(Date()) else { return }
        jump(to: target)
    }

    func jump(to date: Date) {
        let d = min(Day.startOfDay(date), Day.startOfDay(Date()))
        guard d != selectedDate else { return }
        selectedDate = d
        habits = []
        Task { await loadHabits() }
    }

    func toggle(_ habit: Habit) {
        let date = selectedKey
        let newStatus: HabitStatus? = habit.isCompleted ? nil : .completed
        mutate(habit.id, status: newStatus)
        Task {
            // Server must match what's on screen before a flip is sent.
            if !PendingChanges.isEmpty { await syncPending() }
            do {
                let status = try await api.toggle(id: habit.id, date: date)
                PendingChanges.clear(habitID: habit.id, date: date)
                if date == selectedKey { mutate(habit.id, status: status) }
            } catch {
                queueOrRevert(error, habit: habit, date: date, intended: newStatus)
            }
        }
    }

    func skip(_ habit: Habit) {
        let date = selectedKey
        let newStatus: HabitStatus? = habit.isSkipped ? nil : .skipped
        mutate(habit.id, status: newStatus)
        Task {
            // Server must match what's on screen before a flip is sent.
            if !PendingChanges.isEmpty { await syncPending() }
            do {
                let status = try await api.skip(id: habit.id, date: date)
                PendingChanges.clear(habitID: habit.id, date: date)
                if date == selectedKey { mutate(habit.id, status: status) }
            } catch {
                queueOrRevert(error, habit: habit, date: date, intended: newStatus)
            }
        }
    }

    /// Offline: keep the tick and sync later. Any other error: undo it.
    private func queueOrRevert(_ error: Error, habit: Habit, date: String, intended: HabitStatus?) {
        if let e = error as? APIError, e.isOffline {
            PendingChanges.record(habitID: habit.id, date: date, status: intended)
            pendingCount = PendingChanges.all.count
            if !shownOfflineNotice {
                shownOfflineNotice = true
                show("Offline. Ticks will sync later.")
            }
        } else {
            if date == selectedKey { mutate(habit.id, status: habit.status) }
            handle(error)
        }
    }

    var pendingCount = PendingChanges.all.count
    private var shownOfflineNotice = false

    func syncPending() async {
        guard !PendingChanges.isEmpty else { return }
        let n = await PendingChanges.flush()
        pendingCount = PendingChanges.all.count
        if n > 0 {
            shownOfflineNotice = false
            statsStale = true
            HabitHistory.invalidate()
            show("Synced \(n) offline change\(n == 1 ? "" : "s")")
        }
    }

    private func mutate(_ id: Int, status: HabitStatus?) {
        guard let i = habits.firstIndex(where: { $0.id == id }) else { return }
        habits[i].status = status
        statsStale = true
        HabitHistory.invalidate()
        persistSnapshot()
    }

    func addHabit(title: String) async {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        do {
            let id = try await api.createHabit(title: String(clean.prefix(100)))
            habits.insert(Habit(id: id, title: clean), at: 0)
            persistSnapshot()
        } catch {
            handle(error)
        }
    }

    func rename(_ habit: Habit, to title: String) async {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != habit.title else { return }
        if let i = habits.firstIndex(where: { $0.id == habit.id }) { habits[i].title = clean }
        do {
            try await api.updateHabit(id: habit.id, title: String(clean.prefix(100)), frequency: habit.frequency)
            persistSnapshot()
        } catch {
            if let i = habits.firstIndex(where: { $0.id == habit.id }) { habits[i].title = habit.title }
            handle(error)
        }
    }

    func archive(_ habit: Habit) {
        let backup = habits
        withAnimation { habits.removeAll { $0.id == habit.id } }
        persistSnapshot()
        Task {
            do {
                try await api.archiveHabit(id: habit.id)
                show("Archived “\(habit.title)”")
            } catch {
                habits = backup
                persistSnapshot()
                handle(error)
            }
        }
    }

    func loadArchived() async {
        do { archived = try await api.archivedHabits() } catch { handle(error, silent: true) }
    }

    func restore(_ habit: Habit) async {
        do {
            try await api.restoreHabit(id: habit.id)
            archived.removeAll { $0.id == habit.id }
            await loadHabits(showSpinner: false)
            show("Restored “\(habit.title)”")
        } catch {
            handle(error)
        }
    }

    private func persistSnapshot() {
        SnapshotStore.save(DaySnapshot(date: selectedKey, habits: habits))
        if isViewingToday {
            WidgetCenter.shared.reloadAllTimelines()
            Reminders.reschedule(remaining: dueCount - completedCount, total: dueCount)
        }
    }

    // MARK: - Stats

    func loadStatsIfNeeded(force: Bool = false) async {
        guard force || statsStale || stats == nil else { return }
        do {
            let s = try await api.stats()
            stats = s
            statsStale = false
            Cache.save(s, as: "stats")
        } catch {
            handle(error, silent: stats != nil)
        }
    }

    // MARK: - Milestones

    func loadMilestones() async {
        do {
            milestones = try await api.milestones()
            activeMilestone = milestones.first { $0.status == .active }
            Cache.save(milestones, as: "milestones")
        } catch {
            handle(error, silent: true)
        }
    }

    func addMilestone(title: String) async {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        do {
            let m = try await api.createMilestone(title: String(clean.prefix(100)))
            withAnimation(.spring) { milestones.append(m) }
            Cache.save(milestones, as: "milestones")
        } catch {
            handle(error)
        }
    }

    func updateMilestone(_ m: Milestone) async {
        guard let i = milestones.firstIndex(where: { $0.id == m.id }) else { return }
        let backup = milestones[i]
        withAnimation(.spring) { milestones[i] = m }
        activeMilestone = milestones.first { $0.status == .active }
        do {
            try await api.updateMilestone(m)
            Cache.save(milestones, as: "milestones")
        } catch {
            if let j = milestones.firstIndex(where: { $0.id == m.id }) { milestones[j] = backup }
            activeMilestone = milestones.first { $0.status == .active }
            handle(error)
        }
    }

    /// Only one brick can be "active" (it's the one shown on Today).
    func setMilestoneStatus(_ m: Milestone, _ status: MilestoneStatus) async {
        if status == .active {
            for other in milestones where other.status == .active && other.id != m.id {
                var o = other
                o.status = .locked
                await updateMilestone(o)
            }
        }
        var copy = m
        copy.status = status
        await updateMilestone(copy)
    }

    func deleteMilestone(_ m: Milestone) async {
        let backup = milestones
        withAnimation(.spring) { milestones.removeAll { $0.id == m.id } }
        activeMilestone = milestones.first { $0.status == .active }
        do {
            try await api.deleteMilestone(id: m.id)
            Cache.save(milestones, as: "milestones")
        } catch {
            milestones = backup
            activeMilestone = milestones.first { $0.status == .active }
            handle(error)
        }
    }

    // MARK: - Data management

    func resetAll() async {
        do {
            try await api.resetAllData()
            Cache.clearAll()
            await refreshAll()
            show("All data deleted")
        } catch { handle(error) }
    }

    func loadSampleData() async {
        do {
            try await api.loadSampleData()
            Cache.clearAll()
            await refreshAll()
            show("Sample data loaded")
        } catch { handle(error) }
    }

    // MARK: - Feedback

    func show(_ message: String, isError: Bool = false) {
        let t = Toast(message: message, isError: isError)
        withAnimation(.spring(duration: 0.3)) { toast = t }
        Task {
            try? await Task.sleep(for: .seconds(isError ? 3.5 : 2.2))
            if toast?.id == t.id { withAnimation { toast = nil } }
        }
    }

    func handle(_ error: Error, silent: Bool = false) {
        if let e = error as? APIError, e.isUnauthorized, !api.hasSession {
            // Credentials no longer valid → back to login.
            phase = .signedOut
            return
        }
        guard !silent else { return }
        show(error.localizedDescription, isError: true)
    }
}
