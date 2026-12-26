import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model

    enum Sheet: Identifiable {
        case new
        case edit(Habit)
        case stats(Habit)
        var id: String {
            switch self {
            case .new: "new"
            case .edit(let h): "edit-\(h.id)"
            case .stats(let h): "stats-\(h.id)"
            }
        }
    }

    @State private var sheet: Sheet?
    @State private var showCalendar = false
    @State private var celebrate = 0
    @State private var reordering = false
    @State private var showInactive = false

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: model.isViewingToday ? "Today" : Day.format(model.selectedDate, "EEE, MMM d")) {
                if model.habits.count > 1 {
                    Button {
                        withAnimation(.snappy) { reordering.toggle() }
                    } label: {
                        if reordering {
                            Text("Done").font(.display(11)).textCase(.uppercase).tracking(1.2)
                        } else {
                            Image(systemName: "arrow.up.arrow.down").font(.system(size: 15, weight: .bold))
                        }
                    }
                    .foregroundStyle(Brand.ink)
                    .accessibilityLabel(reordering ? "Done reordering" : "Reorder habits")
                }
            }

            List {
              Group {
                Group {
                    dateNav
                    progressBar
                    if let m = model.activeMilestone { milestoneBanner(m) }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

                if model.isLoadingHabits && model.habits.isEmpty {
                    PulsingLabel()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 80)
                } else if model.habits.isEmpty {
                    emptyState
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 20))
                } else {
                    if reordering {
                        ForEach(model.habits) { habit in
                            HabitRow(habit: habit, showSchedule: true) {}
                                .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 9, trailing: 8))
                        }
                        .onMove { model.move(from: $0, to: $1) }
                    } else {
                        ForEach(dueToday) { habitRow($0) }
                        if !notToday.isEmpty {
                            Eyebrow(text: "Not scheduled \(model.isViewingToday ? "today" : "this day")")
                                .padding(.top, 14)
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 2, trailing: 16))
                            ForEach(notToday) { habitRow($0).opacity(0.55) }
                        }
                        if !inactive.isEmpty {
                            Button {
                                withAnimation(.snappy) { showInactive.toggle() }
                            } label: {
                                HStack {
                                    Eyebrow(text: "Inactive · \(inactive.count)")
                                    Image(systemName: showInactive ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(Brand.ink.opacity(0.5))
                                    Spacer()
                                    if showInactive {
                                        Text("Tick one to bring it back")
                                            .font(.serif(14))
                                            .foregroundStyle(Brand.ink.opacity(0.5))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 14)
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 2, trailing: 16))
                            if showInactive {
                                ForEach(inactive) { habitRow($0).opacity(0.45) }
                            }
                        }
                    }
                }

                if !model.habits.isEmpty {
                    Text("Tap: done · Swipe →: skip\nSwipe ←: edit · Hold: more")
                        .font(.display(8))
                        .textCase(.uppercase)
                        .tracking(1.2)
                        .lineSpacing(4)
                        .foregroundStyle(Brand.ink.opacity(0.3))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 90)
                        .padding(.top, 6)
                        .padding(.bottom, 80)
                }
              }
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .listRowSpacing(0)
            .environment(\.defaultMinListRowHeight, 0)
            .environment(\.editMode, .constant(reordering ? .active : .inactive))
            .refreshable { await model.loadHabits(showSpinner: false) }
            .animation(.snappy, value: model.habits.map(\.id))
        }
        .background(Brand.paper)
        .overlay(alignment: .bottomTrailing) { addButton }
        .sensoryFeedback(.success, trigger: celebrate)
        .sheet(item: $sheet) { s in
            switch s {
            case .new:
                HabitEditorSheet(habit: nil, dateLabel: dateLabel)
            case .edit(let h):
                HabitEditorSheet(habit: model.habits.first { $0.id == h.id } ?? h, dateLabel: dateLabel)
            case .stats(let h):
                HabitDetailSheet(habit: h)
            }
        }
        .sheet(isPresented: $showCalendar) { calendarSheet }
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
        }
        #endif
    }


    private var dueToday: [Habit] { model.habits.filter { !$0.isInactive && $0.isDue(on: model.selectedDate) } }
    private var notToday: [Habit] { model.habits.filter { !$0.isInactive && !$0.isDue(on: model.selectedDate) } }
    private var inactive: [Habit] { model.habits.filter(\.isInactive) }

    private func habitRow(_ habit: Habit) -> some View {
        HabitRow(habit: habit, showSchedule: true) { toggle(habit) }
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 9, trailing: 20))
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { model.archive(habit) } label: { Label("Archive", systemImage: "archivebox") }
                    .tint(Brand.red)
                Button { sheet = .edit(habit) } label: { Label("Edit", systemImage: "pencil") }
                    .tint(Brand.blue)
            }
            .swipeActions(edge: .leading) {
                Button { model.skip(habit) } label: {
                    Label(habit.isSkipped ? "Unskip" : "Skip", systemImage: habit.isSkipped ? "arrow.uturn.backward" : "forward.end")
                }
                .tint(.gray)
            }
            .contextMenu {
                Button { sheet = .stats(habit) } label: { Label("Stats & history", systemImage: "chart.bar.xaxis") }
                Button { toggle(habit) } label: {
                    Label(habit.isCompleted ? "Mark not done" : "Mark done", systemImage: "checkmark.square")
                }
                Button { model.skip(habit) } label: {
                    Label(habit.isSkipped ? "Unskip" : "Skip \(dateLabel)", systemImage: "forward.end")
                }
                Button { sheet = .edit(habit) } label: { Label("Edit name & days", systemImage: "pencil") }
                Divider()
                Button(role: .destructive) { model.archive(habit) } label: {
                    Label("Archive", systemImage: "archivebox")
                }
            }
    }

    private var dateLabel: String {
        model.isViewingToday ? "today" : Day.format(model.selectedDate, "MMM d")
    }

    private func toggle(_ habit: Habit) {
        let willComplete = !habit.isCompleted
        model.toggle(habit)
        if willComplete, model.dueCount > 0, model.completedCount == model.dueCount {
            celebrate += 1
            model.show(model.isViewingToday ? "All done today. Nice." : "Day complete")
        }
    }

    // MARK: - Header rows

    private var dateNav: some View {
        HStack(spacing: 8) {
            SquareIconButton(systemName: "chevron.left") { model.goToDay(-1) }
            Button { showCalendar = true } label: {
                HStack(spacing: 6) {
                    Text(Day.format(model.selectedDate, "EEE, MMM d"))
                        .font(.display(12))
                        .textCase(.uppercase)
                        .tracking(1.6)
                    Image(systemName: "calendar")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(Brand.ink)
                .padding(.horizontal, 4)
            }
            .buttonStyle(.plain)
            SquareIconButton(systemName: "chevron.right", disabled: model.isViewingToday) { model.goToDay(1) }

            Spacer()

            if !model.isViewingToday {
                Button("Today") { model.jump(to: Date()) }
                    .font(.display(10))
                    .textCase(.uppercase)
                    .tracking(1.2)
                    .foregroundStyle(Brand.paper)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Brand.ink)
                    .buttonStyle(.plain)
            }

            Text("\(model.completedCount)/\(model.dueCount)")
                .font(.display(14))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.snappy, value: model.completedCount)
        }
        .padding(.top, 10)
    }

    private var progressBar: some View {
        let ratio = model.dueCount > 0 ? Double(model.completedCount) / Double(model.dueCount) : 0
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Brand.card)
                Rectangle()
                    .fill(ratio >= 1 ? Brand.green : Brand.ink)
                    .frame(width: geo.size.width * ratio)
                    .animation(.spring(duration: 0.4), value: ratio)
            }
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 2))
        }
        .frame(height: 10)
        .padding(.bottom, 6)
        .accessibilityElement()
        .accessibilityLabel("\(model.completedCount) of \(model.dueCount) habits done")
    }

    private func milestoneBanner(_ m: Milestone) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 18, weight: .bold))
            VStack(alignment: .leading, spacing: 2) {
                Eyebrow(text: "Current milestone", color: .white.opacity(0.7))
                Text(m.title)
                    .font(.display(14))
                    .textCase(.uppercase)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(12)
        .brutalCard(fill: Brand.blue)
        .padding(.trailing, 4)
        .padding(.bottom, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text(model.isViewingToday ? "No habits yet" : "No records for this day")
                .font(.display(15))
                .textCase(.uppercase)
                .tracking(2)
            Text(model.isViewingToday ? "Tap + to start your journey" : "Nothing was tracked on this date")
                .font(.serif(19))
                .foregroundStyle(Brand.ink.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .brutalCard()
    }

    private var addButton: some View {
        Button { sheet = .new } label: {
            Image(systemName: "plus")
                .font(.system(size: 26, weight: .heavy))
                .foregroundStyle(Brand.paper)
                .frame(width: 60, height: 60)
        }
        .buttonStyle(FABStyle())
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
                .tint(Brand.ink)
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

struct FABStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let p = configuration.isPressed
        configuration.label
            .background(p ? Brand.blue : Brand.ink)
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: Brand.border))
            .offset(x: p ? 4 : 0, y: p ? 4 : 0)
            .background(Brand.ink.offset(x: 4, y: 4))
            .animation(.spring(duration: 0.15), value: p)
    }
}
