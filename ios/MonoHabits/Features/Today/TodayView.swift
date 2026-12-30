import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model

    enum Sheet: Identifiable {
        case new
        case edit(Habit)
        case stats(Habit)
        case actions(Habit)
        case value(Habit)
        var id: String {
            switch self {
            case .new: "new"
            case .edit(let h): "edit-\(h.id)"
            case .stats(let h): "stats-\(h.id)"
            case .actions(let h): "actions-\(h.id)"
            case .value(let h): "value-\(h.id)"
            }
        }
    }

    @State private var sheet: Sheet?
    @State private var showCalendar = false
    @State private var celebrate = 0
    @State private var reordering = false
    /// Habit whose variant ("Running", "Gym"…) is being picked before ticking.
    @State private var pickingVariant: Habit?

    private let rowInsets = EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)

    var body: some View {
        List {
            Group {
                hero
                    .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 0, trailing: 20))
                dateNav
                    .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 0, trailing: 20))
                if let m = model.activeMilestone {
                    milestoneRow(m).listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                }

                if model.isLoadingHabits && model.habits.isEmpty {
                    PulsingLabel().frame(maxWidth: .infinity).padding(.vertical, 80)
                } else if model.habits.isEmpty {
                    emptyState.listRowInsets(rowInsets)
                } else if reordering {
                    ForEach(Array(model.habits.enumerated()), id: \.element.id) { i, habit in
                        HabitRow(habit: habit, lane: i + 1, showSchedule: true) {}
                            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 8))
                    }
                    .onMove { model.move(from: $0, to: $1) }
                } else {
                    ForEach(Array(dueToday.enumerated()), id: \.element.id) { i, h in habitRow(h, lane: i + 1) }
                    // Not scheduled / not started yet this day: quiet, no heading.
                    if !notToday.isEmpty {
                        Color.clear.frame(height: 18).listRowInsets(rowInsets)
                        ForEach(notToday) { habitRow($0, lane: 0).opacity(0.4) }
                    }
                }

                Color.clear.frame(height: 90).listRowInsets(rowInsets)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .environment(\.editMode, .constant(reordering ? .active : .inactive))
        .refreshable { await model.loadHabits(showSpinner: false) }
        .animation(.snappy, value: model.habits.map(\.id))
        .background(Brand.paper)
        .overlay(alignment: .bottomTrailing) { addButton }
        .sensoryFeedback(.success, trigger: celebrate)
        .task { await model.loadStatsIfNeeded() }
        .sheet(item: $sheet) { s in
            switch s {
            case .new:
                HabitEditorSheet(habit: nil, dateLabel: dateLabel)
            case .edit(let h):
                HabitEditorSheet(habit: model.habits.first { $0.id == h.id } ?? h, dateLabel: dateLabel)
            case .stats(let h):
                HabitDetailSheet(habit: h)
            case .actions(let h):
                let current = model.habits.first { $0.id == h.id } ?? h
                HabitActionsSheet(habit: current, dateLabel: dateLabel,
                                  onStats: { sheet = .stats(current) },
                                  onToggle: { tap(current) },
                                  onSkip: { model.skip(current) },
                                  onEdit: { sheet = .edit(current) },
                                  onArchive: { model.archive(current) })
            case .value(let h):
                let current = model.habits.first { $0.id == h.id } ?? h
                HabitValueSheet(habit: current) { v in
                    let wasDone = model.completedCount == model.dueCount
                    model.setValue(current, v)
                    celebrateIfDone(wasDone: wasDone)
                }
            }
        }
        .sheet(isPresented: $showCalendar) { calendarSheet }
        .confirmationDialog(pickingVariant?.title ?? "", isPresented: Binding(
            get: { pickingVariant != nil }, set: { if !$0 { pickingVariant = nil } }
        ), titleVisibility: .visible) {
            if let h = pickingVariant {
                ForEach(h.options, id: \.self) { option in
                    Button(option) { toggle(h, variant: option) }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .task(id: "\(model.openHabitID ?? 0)-\(model.habits.count)") {
            guard let id = model.openHabitID, let h = model.habits.first(where: { $0.id == id }) else { return }
            model.openHabitID = nil
            if !h.isNumeric && h.kind == .build && !h.options.isEmpty && !h.isCompleted { pickingVariant = h }
            else { sheet = h.isNumeric ? .value(h) : .actions(h) }
        }
        #if DEBUG
        .task {
            let id = UserDefaults.standard.integer(forKey: "debug_stats_habit")
            if id > 0 {
                try? await Task.sleep(for: .seconds(1.5))
                if let h = model.habits.first(where: { $0.id == id }) { sheet = .stats(h) }
            }
            let editID = UserDefaults.standard.integer(forKey: "debug_edit_habit")
            if editID > 0 {
                try? await Task.sleep(for: .seconds(1.5))
                if let h = model.habits.first(where: { $0.id == editID }) { sheet = .edit(h) }
            }
            let actionsID = UserDefaults.standard.integer(forKey: "debug_actions_habit")
            if actionsID > 0 {
                try? await Task.sleep(for: .seconds(1.5))
                if let h = model.habits.first(where: { $0.id == actionsID }) { sheet = .actions(h) }
            }
        }
        #endif
    }

    /// Habits that belong to this day (scheduled, or logged anyway). Skipped ones stay here.
    private func belongs(_ h: Habit) -> Bool {
        h.started && (h.isDue(on: model.selectedDate) || h.status != nil)
    }
    private var dueToday: [Habit] { model.habits.filter(belongs) }
    private var notToday: [Habit] { model.habits.filter { !belongs($0) } }

    private func habitRow(_ habit: Habit, lane: Int) -> some View {
        HabitRow(habit: habit, lane: lane, showSchedule: true, onLongPress: { sheet = .actions(habit) }) {
            tap(habit)
        }
        .listRowInsets(rowInsets)
    }

    /// Numeric → amount sheet; with variants and not done yet → pick one; else tick.
    private func tap(_ habit: Habit) {
        if habit.isNumeric { sheet = .value(habit) }
        else if habit.kind == .build && !habit.options.isEmpty && !habit.isCompleted { pickingVariant = habit }
        else { toggle(habit) }
    }

    private var dateLabel: String {
        model.isViewingToday ? String(localized: "today") : Day.format(model.selectedDate, "MMM d")
    }

    private func toggle(_ habit: Habit, variant: String? = nil) {
        let wasDone = model.completedCount == model.dueCount
        model.toggle(habit, variant: variant)
        celebrateIfDone(wasDone: wasDone)
    }

    /// Celebrate only the moment the day becomes complete.
    private func celebrateIfDone(wasDone: Bool) {
        if !wasDone, model.dueCount > 0, model.completedCount == model.dueCount {
            celebrate += 1
            model.show(model.isViewingToday ? String(localized: "All done today.") : String(localized: "Day complete."))
        }
    }

    // MARK: - Hero: the day as a giant numeral

    private var hero: some View {
        let d = model.selectedDate
        let week = Day.calendar.component(.weekOfYear, from: d)
        let streak = StatsSummary(model.stats).currentStreak
        return VStack(spacing: 0) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Day.format(d, "d"))
                        .font(.display(104))
                        .tracking(-7)
                        .lineLimit(1)
                        .padding(.bottom, -14)
                        .contentTransition(.numericText())
                    Text("\(Day.format(d, "EEE")) · \(Day.format(d, "MMM")) · W\(week)".uppercased())
                        .font(.mono(11))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    (Text("\(model.completedCount)").foregroundColor(Brand.ink)
                     + Text("/\(model.dueCount)").foregroundColor(Brand.skippedStrong))
                        .font(.display(42)).tracking(-2.5)
                        .contentTransition(.numericText())
                        .animation(.snappy, value: model.completedCount)
                    Text(model.isViewingToday ? "STREAK \(streak)" : "PAST DAY")
                        .font(.mono(11))
                        .foregroundStyle(model.isViewingToday ? model.palette.accentColor : Brand.muted)
                }
            }
            .foregroundStyle(Brand.ink)
            .padding(.bottom, 12)
            progressBar
        }
    }

    private var progressBar: some View {
        let ratio = model.dueCount > 0 ? Double(model.completedCount) / Double(model.dueCount) : 0
        return ZStack(alignment: .leading) {
            Rectangle().fill(Brand.ink).frame(height: 1)
            Rectangle().fill(model.palette.accentColor).frame(height: 4)
                .scaleEffect(x: ratio, y: 1, anchor: .leading)
                .animation(.spring(duration: 0.4), value: ratio)
        }
        .frame(height: 4, alignment: .bottom)
        .accessibilityElement()
        .accessibilityLabel("\(model.completedCount) of \(model.dueCount) habits done")
    }

    // MARK: - Date navigation

    private var dateNav: some View {
        HStack(spacing: 8) {
            SquareIconButton(systemName: "chevron.left", size: 30) { model.goToDay(-1) }
            SquareIconButton(systemName: "chevron.right", size: 30, disabled: model.isViewingToday) { model.goToDay(1) }
            Button { showCalendar = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar").font(.system(size: 11, weight: .semibold))
                    Text(model.isViewingToday ? "TODAY" : Day.format(model.selectedDate, "EEE d MMM").uppercased())
                        .font(.mono(10))
                }
                .foregroundStyle(Brand.ink)
                .padding(.horizontal, 6)
                .frame(height: 30)
            }
            .buttonStyle(DimPressStyle())

            Spacer()

            if !model.isViewingToday {
                Button("TODAY") { model.jump(to: Date()) }
                    .font(.mono(9, weight: .bold))
                    .foregroundStyle(Brand.paper)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(Brand.ink)
                    .buttonStyle(DimPressStyle())
            } else if model.habits.count > 1 {
                Button {
                    withAnimation(.snappy) { reordering.toggle() }
                } label: {
                    Group {
                        if reordering { Text("DONE").font(.mono(9, weight: .bold)) }
                        else { Image(systemName: "arrow.up.arrow.down").font(.system(size: 12, weight: .semibold)) }
                    }
                    .foregroundStyle(reordering ? model.palette.accentColor : Brand.ink)
                    .padding(.horizontal, 6)
                    .frame(height: 30)
                }
                .buttonStyle(DimPressStyle())
                .accessibilityLabel(reordering ? "Done reordering" : "Reorder habits")
            }
        }
        .padding(.bottom, 6)
    }

    private func milestoneRow(_ m: Milestone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Eyebrow(text: "Milestone")
            Text(m.title).font(.sans(15, weight: .heavy)).lineLimit(1)
            Spacer()
        }
        .foregroundStyle(Brand.ink)
        .padding(.vertical, 11)
        .rule(Brand.ink)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.isViewingToday ? "No habits yet." : "Nothing tracked.")
                .font(.display(28)).tracking(-1)
            if model.isViewingToday { starters }
        }
        .foregroundStyle(Brand.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 30)
        .rule(Brand.ink)
    }

    /// First run: one tap adds a sensible starter habit.
    private var starters: some View {
        let ideas: [APIClient.HabitFields] = [
            .init(title: String(localized: "Read"), goal: 10, unit: String(localized: "pages")),
            .init(title: String(localized: "Workout"), frequency: "weekly:1,3,5"),
            .init(title: String(localized: "Water"), goal: 8, unit: String(localized: "glasses")),
            .init(title: String(localized: "Walk"), goal: 10000, unit: String(localized: "steps")),
            .init(title: String(localized: "Smoking"), kind: HabitKind.avoid.rawValue),
        ]
        return VStack(spacing: 0) {
            ForEach(ideas.indices, id: \.self) { i in
                let idea = ideas[i]
                Button {
                    Task { await model.addHabit(idea) }
                } label: {
                    HStack {
                        if idea.kind == HabitKind.avoid.rawValue {
                            Image(systemName: "nosign").font(.system(size: 13)).foregroundStyle(Brand.muted)
                        }
                        Text(verbatim: idea.title).font(.sans(17))
                        Spacer()
                        if let g = idea.goal { Text(verbatim: "\(g) \(idea.unit ?? "")").font(.mono(9)).foregroundStyle(Brand.muted) }
                        Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Brand.ink)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DimPressStyle())
                .rule()
            }
        }
    }

    private var addButton: some View {
        Button { sheet = .new } label: {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Brand.paper)
                .frame(width: 58, height: 58)
                .background(Brand.ink)
        }
        .buttonStyle(DimPressStyle())
        .padding(.trailing, 20)
        .padding(.bottom, 18)
        .accessibilityLabel("Add habit")
    }

    private var calendarSheet: some View {
        NavigationStack {
            DatePicker("Go to day",
                       selection: Binding(get: { model.selectedDate }, set: { model.jump(to: $0); showCalendar = false }),
                       in: ...Date(),
                       displayedComponents: .date)
                .datePickerStyle(.graphical)
                .tint(model.palette.accentColor)
                .padding()
                .navigationTitle("Go to day")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { showCalendar = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Today") { model.jump(to: Date()); showCalendar = false }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
