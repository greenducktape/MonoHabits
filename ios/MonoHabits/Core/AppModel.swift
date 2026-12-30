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
    var paletteID: String = Palette.named(AppGroup.defaults.string(forKey: "palette") ?? "cesped").id {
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

    // Friends
    struct InviteRef: Identifiable { let id: String }  // id = invite token
    var friends: [FriendSummary] = Cache.load([FriendSummary].self, from: "friends") ?? []
    var friendsLoaded = false
    var pendingInvite: InviteRef?
    var displayName: String = AppGroup.defaults.string(forKey: "display_name") ?? ""

    var selectedKey: String { Day.key(selectedDate) }
    var isViewingToday: Bool { Day.isToday(selectedDate) }
    /// Habits that count today: scheduled for the selected day and not skipped.
    var dueHabits: [Habit] { habits.due(on: selectedDate) }
    var completedCount: Int { dueHabits.filter { $0.isDone(on: selectedDate) }.count }
    var dueCount: Int { dueHabits.count }

    // MARK: - Lifecycle

    #if DEBUG
    private var debugLoginTried = false
    #endif

    func start() {
        guard phase == .launching else { return }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debug_signed_out") { SecureStore.clearAll(); phase = .signedOut; return }
        // Launch arguments for screenshots/testing: -debug_email x -debug_password y
        if let e = UserDefaults.standard.string(forKey: "debug_email"),
           let p = UserDefaults.standard.string(forKey: "debug_password"), !api.hasSession, !debugLoginTried {
            debugLoginTried = true // once: never loop if login or session storage fails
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
        if let token = UserDefaults.standard.string(forKey: PushDelegate.tokenKey) {
            try? await api.unregisterDevice(token: token)
        }
        await api.logout()
        Cache.clearAll()
        Reminders.cancelAll()
        habits = []; stats = nil; milestones = []; archived = []; activeMilestone = nil
        WidgetCenter.shared.reloadAllTimelines()
        phase = .signedOut
    }

    func deleteAccount(password: String) async {
        guard !password.isEmpty else { show(String(localized: "Enter your password"), isError: true); return }
        do {
            try await api.deleteAccount(password: password)
            Cache.clearAll()
            Reminders.cancelAll()
            habits = []; stats = nil; milestones = []; archived = []; activeMilestone = nil
            WidgetCenter.shared.reloadAllTimelines()
            phase = .signedOut
            show(String(localized: "Account deleted"))
        } catch let e as APIError where e.status == 404 {
            show(String(localized: "Account deletion needs the latest server version"), isError: true)
        } catch {
            handle(error)
        }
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
        async let p: Void = checkPunches()
        _ = await (h, m, p)
        await Push.register()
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
            habits = applyLocalOrder(PendingChanges.overlay(fresh, date: key))
            if key == Day.todayKey { Task { await syncHealth() } }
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

    func toggle(_ habit: Habit, variant: String? = nil) {
        let date = selectedKey
        let next = habit.toggled(variant: variant)
        replace(next)
        Task {
            // Server must match what's on screen before a flip is sent.
            if !PendingChanges.isEmpty { await syncPending() }
            do {
                let status = try await api.toggle(id: habit.id, date: date, variant: variant)
                PendingChanges.clear(habitID: habit.id, date: date)
                if date == selectedKey { mutate(habit.id, status: status, value: next.value) }
            } catch {
                queueOrRevert(error, habit: habit, date: date, intended: next.status)
            }
        }
    }

    /// Numeric habits: log an amount (0 clears the day).
    func setValue(_ habit: Habit, _ value: Int) {
        let date = selectedKey
        let v = max(0, value)
        var next = habit
        next.value = v == 0 ? nil : v
        next.status = habit.status(forValue: v)
        if habit.isWeekly { next.weekAmount = max(0, habit.weekAmount - (habit.status == nil ? 0 : habit.value ?? 1) + v) }
        replace(next)
        Task {
            do {
                let res = try await api.setValue(id: habit.id, date: date, value: v)
                PendingChanges.clear(habitID: habit.id, date: date)
                if date == selectedKey { mutate(habit.id, status: res.status, value: res.value) }
            } catch let e as APIError where e.isOffline {
                // Keep it on screen; sync when back online (setting an amount is idempotent).
                PendingChanges.record(habitID: habit.id, date: date, status: next.status, value: v)
                pendingCount = PendingChanges.all.count
                if !shownOfflineNotice {
                    shownOfflineNotice = true
                    show(String(localized: "Offline. Ticks will sync later."))
                }
            } catch {
                if date == selectedKey { replace(habit) }
                handle(error)
            }
        }
    }

    func skip(_ habit: Habit) {
        let date = selectedKey
        let newStatus: HabitStatus? = habit.isSkipped ? nil : .skipped
        mutate(habit.id, status: newStatus, value: nil)
        Task {
            // Server must match what's on screen before a flip is sent.
            if !PendingChanges.isEmpty { await syncPending() }
            do {
                let status = try await api.skip(id: habit.id, date: date)
                PendingChanges.clear(habitID: habit.id, date: date)
                if date == selectedKey { mutate(habit.id, status: status, value: nil) }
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
                show(String(localized: "Offline. Ticks will sync later."))
            }
        } else {
            if date == selectedKey { replace(habit) }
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
            show(String(localized: "Synced \(n)"))
        }
    }

    private func mutate(_ id: Int, status: HabitStatus?, value: Int?) {
        guard let i = habits.firstIndex(where: { $0.id == id }) else { return }
        var h = habits[i]
        h.status = status
        h.value = status == nil ? nil : value
        if status != nil { h.started = true } // logging a day makes the habit count from then on
        replace(h)
    }

    /// Linked habits take today's value from Apple Health (only ever raising it,
    /// so a manual entry isn't overwritten by a partial Health total).
    func syncHealth() async {
        guard isViewingToday else { return }
        for h in habits where h.isNumeric && h.kind == .build {
            guard let metric = HealthSync.metric(for: h.id),
                  let v = await HealthSync.todayValue(metric), v > (h.value ?? 0) else { continue }
            if let current = habits.first(where: { $0.id == h.id }), isViewingToday { setValue(current, v) }
        }
    }

    /// Swap in a changed habit and refresh everything that depends on it.
    private func replace(_ habit: Habit) {
        guard let i = habits.firstIndex(where: { $0.id == habit.id }) else { return }
        habits[i] = habit
        statsStale = true
        HabitHistory.invalidate()
        persistSnapshot()
    }

    @discardableResult
    func addHabit(_ fields: APIClient.HabitFields) async -> Int? {
        var f = fields
        f.title = String(f.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        guard !f.title.isEmpty else { return nil }
        do {
            let id = try await api.createHabit(f)
            var h = Habit(id: id, title: f.title, frequency: f.frequency,
                          kind: HabitKind(rawValue: f.kind) ?? .build, goal: f.goal, unit: f.unit)
            h.period = HabitPeriod(rawValue: f.period) ?? .day
            h.options = f.options
            habits.insert(h, at: 0)
            persistSnapshot()
            return id
        } catch {
            handle(error)
            return nil
        }
    }

    func update(_ habit: Habit, fields: APIClient.HabitFields) async {
        var f = fields
        f.title = String(f.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        guard !f.title.isEmpty else { return }
        do {
            try await api.updateHabit(id: habit.id, fields: f)
            // Goal/type changes re-evaluate history on the server: reload the day.
            await loadHabits(showSpinner: false)
            statsStale = true
            HabitHistory.invalidate()
        } catch {
            handle(error)
        }
    }

    // MARK: - Ordering

    private static let localOrderKey = "habit_order"

    /// Drag-to-reorder. Saved on the server when it supports ordering,
    /// otherwise kept on this device until the backend is updated.
    func move(from source: IndexSet, to destination: Int) {
        habits.move(fromOffsets: source, toOffset: destination)
        persistSnapshot()
        let ids = habits.map(\.id)
        Task {
            do {
                let saved = try await api.reorderHabits(ids)
                AppGroup.defaults.set(saved ? nil : ids, forKey: Self.localOrderKey)
            } catch {
                AppGroup.defaults.set(ids, forKey: Self.localOrderKey)
                handle(error, silent: true)
            }
        }
    }

    /// Only used while the server returns no sort_order (older backend).
    private func applyLocalOrder(_ list: [Habit]) -> [Habit] {
        guard list.allSatisfy({ $0.sortOrder == nil }),
              let order = AppGroup.defaults.array(forKey: Self.localOrderKey) as? [Int] else { return list }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        // Habits not in the saved order (new ones) stay on top, in server order.
        let unknown = list.filter { rank[$0.id] == nil }
        let known = list.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        return unknown + known
    }

    func archive(_ habit: Habit) {
        let backup = habits
        withAnimation { habits.removeAll { $0.id == habit.id } }
        persistSnapshot()
        Task {
            do {
                try await api.archiveHabit(id: habit.id)
                show(String(localized: "Archived “\(habit.title)”"), action: (String(localized: "Undo"), { [weak self] in
                    guard let self else { return }
                    Task { await self.restore(habit) }
                }))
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
            show(String(localized: "Restored “\(habit.title)”"))
        } catch {
            handle(error)
        }
    }

    private func persistSnapshot() {
        SnapshotStore.save(DaySnapshot(date: selectedKey, habits: habits))
        if isViewingToday {
            WidgetCenter.shared.reloadAllTimelines()
            Reminders.reschedule(remaining: dueCount - completedCount, total: dueCount,
                                 streak: StatsSummary(stats).currentStreak)
            Reminders.rescheduleHabits(habits)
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

    // MARK: - Friends

    func loadFriends() async {
        do {
            friends = try await api.friends(on: Day.todayKey)
            friendsLoaded = true
            // Having friends is when punches matter: ask once for notifications.
            if !friends.isEmpty { await Push.register(ask: true) }
        } catch {
            friendsLoaded = true
            handle(error, silent: !friends.isEmpty)
        }
    }

    func acceptInvite(_ token: String) async {
        do {
            let res = try await api.acceptInvite(token)
            await loadFriends()
            show(res.friend.map { "You and \($0.name) are now friends" } ?? "Invite accepted")
            NotificationCenter.default.post(name: .showFriendsTab, object: nil)
        } catch {
            handle(error)
        }
    }

    /// Today's own progress (even while looking at a past day), for unlocking punches.
    var todayProgress: (done: Int, total: Int) {
        if isViewingToday { return (completedCount, dueCount) }
        guard let snap = SnapshotStore.today() else { return (0, 0) }
        return (snap.completedCount, snap.dueCount)
    }

    /// Returns true when sent.
    func sendPunch(to friend: FriendSummary, _ punch: Punch) async -> Bool {
        do {
            try await api.punch(friend.id, punch, date: Day.todayKey)
            show(String(localized: "Punch sent to \(friend.name) 👊"))
            return true
        } catch let e as APIError where e.status == 403 {
            show(String(localized: "Do half of your own habits first."))
        } catch let e as APIError where e.status == 429 {
            show(String(localized: "You already punched \(friend.name). Try again later."))
        } catch {
            handle(error)
        }
        return false
    }

    /// Punches friends sent you (shown as a toast; push may be off or missed).
    func checkPunches() async {
        guard let list = try? await api.newPunches(), let latest = list.first else { return }
        show(list.count > 1 ? "\(latest.text) (+\(list.count - 1))" : latest.text)
    }

    /// Block (and with a reason, report) a friend. They disappear from the list.
    func blockFriend(_ f: FriendSummary, reason: String?) async {
        let backup = friends
        withAnimation { friends.removeAll { $0.id == f.id } }
        do {
            try await api.blockFriend(f.id, reason: reason)
            show(reason == nil ? String(localized: "\(f.name) blocked") : String(localized: "Reported and blocked. We review reports within 24 hours."))
        } catch { friends = backup; handle(error) }
    }

    func removeFriend(_ f: FriendSummary) async {
        let backup = friends
        withAnimation { friends.removeAll { $0.id == f.id } }
        do { try await api.removeFriend(f.id) } catch { friends = backup; handle(error) }
    }

    func saveDisplayName(_ name: String) async {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        displayName = clean
        AppGroup.defaults.set(clean, forKey: "display_name")
        do { try await api.updateName(clean) } catch { handle(error) }
    }

    /// monohabits://today, monohabits://invite/<token>, https://…/f/<token>
    /// Set by a widget deep link; Today opens the right sheet for this habit.
    var openHabitID: Int?

    func handle(url: URL) {
        if url.host == "today" { jump(to: Date()); return }
        // monohabits://habit/<id> from the widget: open that habit on Today.
        if url.host == "habit", let id = url.pathComponents.last.flatMap(Int.init) {
            jump(to: Date())
            openHabitID = id
            NotificationCenter.default.post(name: .showTodayTab, object: nil)
            return
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        var token: String?
        if url.scheme == "monohabits", url.host == "invite" { token = parts.first }
        if let i = parts.firstIndex(of: "f"), i + 1 < parts.count { token = parts[i + 1] }
        if let token, !token.isEmpty { pendingInvite = InviteRef(id: token) }
    }

    // MARK: - Data management

    func resetAll() async {
        do {
            try await api.resetAllData()
            Cache.clearAll()
            await refreshAll()
            show(String(localized: "All data deleted"))
        } catch { handle(error) }
    }

    func loadSampleData() async {
        do {
            try await api.loadSampleData()
            Cache.clearAll()
            await refreshAll()
            show(String(localized: "Sample data loaded"))
        } catch { handle(error) }
    }

    // MARK: - Feedback

    func show(_ message: String, isError: Bool = false, action: (String, () -> Void)? = nil) {
        var t = Toast(message: message, isError: isError)
        if let action { t.actionLabel = action.0; t.action = action.1 }
        withAnimation(.spring(duration: 0.3)) { toast = t }
        Task {
            try? await Task.sleep(for: .seconds(action != nil ? 4.5 : isError ? 3.5 : 2.2))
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
