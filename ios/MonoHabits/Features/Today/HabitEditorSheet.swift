import SwiftUI

/// Create / edit a habit: name, do-or-avoid, optional number goal, weekdays.
struct HabitEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let habit: Habit?
    let dateLabel: String

    @State private var title = ""
    @State private var kind: HabitKind = .build
    @State private var counted = false
    @State private var goal = 1
    @State private var unit = ""
    @State private var period: HabitPeriod = .day
    /// Weekly habits: show every day, or only on Sundays.
    @State private var sundaysOnly = false
    /// Variants, comma-separated in the field ("Running, Gym, Other").
    @State private var optionsText = ""
    /// Empty = every day. Otherwise ISO weekdays (1 = Mon).
    @State private var days: Set<Int> = []
    @State private var saving = false
    @State private var health: HealthSync.Metric?
    @State private var remind = false
    @State private var remindAt = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    @FocusState private var focus: Field?

    enum Field { case title, unit, options }

    private var trimmed: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack {
                    Eyebrow(text: habit == nil ? "New habit" : "Edit habit")
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundStyle(Brand.ink)
                    }
                    .accessibilityLabel("Close")
                }

                TextField("", text: $title,
                          prompt: Text(kind == .avoid ? "Smoking" : "Read").foregroundStyle(Brand.ink.opacity(0.25)),
                          axis: .vertical)
                    .font(.display(34)).tracking(-1)
                    .foregroundStyle(Brand.ink)
                    .tint(Brand.ink)
                    .lineLimit(1...3)
                    .focused($focus, equals: .title)
                    .accessibilityIdentifier("habitTitle")
                    .submitLabel(.done)
                    .onChange(of: title) { _, new in
                        if new.contains("\n") { title = new.replacingOccurrences(of: "\n", with: ""); focus = nil }
                        if new.count > 100 { title = String(new.prefix(100)) }
                    }
                    .padding(.bottom, 8)
                    .rule(focus == .title ? model.palette.accentColor : Brand.ink)

                if habit == nil && trimmed.isEmpty { suggestions }

                kindPicker
                periodSection
                if period == .day { countSection }
                if kind == .build { variantsSection }
                if period == .day { schedulePicker } else { weeklyVisibility }
                reminderSection
            }
            .padding(22)
            .padding(.top, 6)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button(action: save) { Text(habit == nil ? "Create" : "Save") }
                .buttonStyle(.brutal)
                .disabled(trimmed.isEmpty || saving)
                .opacity(trimmed.isEmpty ? 0.4 : 1)
                .padding(.horizontal, 22)
                .padding(.bottom, 10)
                .background(Brand.paper)
        }
        .background(Brand.paper)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(0)
        .presentationBackground(Brand.paper)
        .sensoryFeedback(.selection, trigger: kind)
        .sensoryFeedback(.selection, trigger: goal)
        .onAppear(perform: load)
    }

    // MARK: - Sections

    private var kindPicker: some View {
        HStack(spacing: 0) {
            segment("Do it", selected: kind == .build) { setKind(.build) }
            segment("Avoid it", selected: kind == .avoid) { setKind(.avoid) }
        }
        .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
    }

    private var periodSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                segment("Per day", selected: period == .day) { setPeriod(.day) }
                segment("Per week", selected: period == .week) { setPeriod(.week) }
            }
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
            if period == .week {
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(text: kind == .avoid ? "Max per week" : "Goal per week")
                    HStack(spacing: 0) {
                        stepButton("minus") { goal = max(kind == .avoid ? 0 : 1, goal - 1) }
                        Text("\(goal)")
                            .font(.display(28)).monospacedDigit()
                            .frame(minWidth: 56)
                            .contentTransition(.numericText())
                        stepButton("plus") { goal = min(100, goal + 1) }
                    }
                }
                Text(weekHint).font(.mono(9)).foregroundStyle(Brand.muted)
            }
        }
    }

    private var weekHint: String {
        if kind == .avoid { return goal == 0 ? String(localized: "Any time this week breaks the week") : String(localized: "More than \(goal)× this week breaks the week") }
        return String(localized: "\(goal)× this week = week done. Judged on Sundays.")
    }

    private var weeklyVisibility: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "Show")
            HStack(spacing: 0) {
                segment("Every day", selected: !sundaysOnly) { sundaysOnly = false }
                segment("Sundays only", selected: sundaysOnly) { sundaysOnly = true }
            }
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
        }
    }

    private var variantsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow(text: "Variants")
            TextField("", text: $optionsText, prompt: Text("Running, Gym, Other").foregroundStyle(Brand.ink.opacity(0.3)))
                .font(.sans(17))
                .foregroundStyle(Brand.ink)
                .tint(Brand.ink)
                .focused($focus, equals: .options)
                .padding(.vertical, 8)
                .rule(Brand.ink)
            Text("Optional. Pick one when you tick it; stats count each.").font(.mono(9)).foregroundStyle(Brand.muted)
        }
    }

    private var options: [String] {
        var seen = Set<String>()
        return optionsText.split(separator: ",")
            .map { String($0.trimmingCharacters(in: .whitespaces).prefix(24)) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .prefix(8).map { $0 }
    }

    private func setPeriod(_ p: HabitPeriod) {
        guard p != period else { return }
        withAnimation(.snappy) {
            period = p
            if p == .week { counted = false; goal = kind == .avoid ? 1 : 3 }
            else { goal = kind == .avoid ? 0 : 1 }
        }
    }

    private func segment(_ label: LocalizedStringKey, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.mono(11, weight: .bold))
                .textCase(.uppercase)
                .foregroundStyle(selected ? Brand.paper : Brand.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(selected ? Brand.ink : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var countSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $counted.animation(.snappy)) {
                Text(kind == .avoid ? "Count how many" : "Count a number")
                    .font(.sans(16, weight: .heavy))
                    .foregroundStyle(Brand.ink)
            }
            .tint(model.palette.accentColor)

            if counted {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow(text: kind == .avoid ? "Max per day" : "Goal per day")
                        HStack(spacing: 0) {
                            stepButton("minus") { goal = max(kind == .avoid ? 0 : 1, goal - 1) }
                            Text("\(goal)")
                                .font(.display(28)).monospacedDigit()
                                .frame(minWidth: 56)
                                .contentTransition(.numericText())
                            stepButton("plus") { goal = min(100_000, goal + 1) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow(text: "Unit")
                        TextField("", text: $unit, prompt: Text(kind == .avoid ? "times" : "pages").foregroundStyle(Brand.ink.opacity(0.3)))
                            .font(.sans(18))
                            .foregroundStyle(Brand.ink)
                            .tint(Brand.ink)
                            .focused($focus, equals: .unit)
                            .textInputAutocapitalization(.never)
                            .onChange(of: unit) { _, new in if new.count > 20 { unit = String(new.prefix(20)) } }
                            .padding(.vertical, 8)
                            .rule(Brand.ink)
                    }
                }
                Text(goalHint).font(.mono(9)).foregroundStyle(Brand.muted)
                if kind == .build && HealthSync.isAvailable { healthPicker }
            }
        }
    }

    private var goalHint: String {
        let u = unit.isEmpty ? "" : " \(unit)"
        if kind == .avoid { return goal == 0 ? String(localized: "Any amount breaks the day") : String(localized: "More than \(goal)\(u) breaks the day") }
        return goal <= 1 ? String(localized: "1\(u) counts as done") : String(localized: "\(goal)\(u) counts as done")
    }

    private func stepButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.snappy) { action() } }) {
            Image(systemName: icon).font(.system(size: 15, weight: .bold))
                .foregroundStyle(Brand.ink)
                .frame(width: 40, height: 40)
                .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
        }
        .buttonStyle(DimPressStyle())
        .buttonRepeatBehavior(.enabled)
    }

    private var schedulePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(verbatim: Schedule.label(Schedule.frequency(for: days.isEmpty ? nil : days)) ?? String(localized: "Every day"))
            HStack(spacing: 6) {
                ForEach(1...7, id: \.self) { d in
                    let on = days.isEmpty || days.contains(d)
                    Button { toggleDay(d) } label: {
                        Text(Schedule.shortNames[d - 1])
                            .font(.mono(12, weight: .bold))
                            .foregroundStyle(on ? Brand.paper : Brand.ink.opacity(0.45))
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(on ? Brand.ink : Color.clear)
                            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Schedule.names[d - 1])
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .sensoryFeedback(.selection, trigger: days)
        }
    }

    private var healthPicker: some View {
        HStack {
            Image(systemName: "heart.fill").foregroundStyle(Brand.red).font(.system(size: 12))
            Text("Apple Health").font(.sans(15)).foregroundStyle(Brand.ink)
            Spacer()
            Menu {
                Button("Off") { health = nil }
                ForEach(HealthSync.Metric.allCases) { m in
                    Button(m.label) {
                        health = m
                        if unit.isEmpty { unit = m.defaultUnit }
                        Task { _ = await HealthSync.requestAccess(m) }
                    }
                }
            } label: {
                Text(verbatim: health?.label ?? String(localized: "Off"))
                    .font(.mono(11, weight: .bold)).foregroundStyle(model.palette.accentColor)
            }
        }
        .padding(.top, 4)
    }

    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: $remind.animation(.snappy)) {
                Text("Reminder").font(.sans(16, weight: .heavy)).foregroundStyle(Brand.ink)
            }
            .tint(model.palette.accentColor)
            if remind {
                DatePicker("", selection: $remindAt, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .padding(.top, 8)
            }
        }
        .onChange(of: remind) { _, on in
            guard on else { return }
            Task { if !(await Reminders.requestPermission()) { remind = false } }
        }
    }

    private var suggestions: some View {
        let ideas: [(String, Int, String)] = kind == .avoid
            ? [(String(localized: "Smoking"), 0, ""), (String(localized: "Fast food"), 0, ""), (String(localized: "Alcohol"), 0, ""),
               (String(localized: "Social media"), 30, "min")]
            : [(String(localized: "Read"), 10, String(localized: "pages")), (String(localized: "Workout"), 1, ""),
               (String(localized: "Water"), 8, String(localized: "glasses")), (String(localized: "Pray"), 1, ""),
               (String(localized: "Walk"), 10000, String(localized: "steps"))]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(ideas.enumerated()), id: \.offset) { _, idea in
                    Button {
                        title = idea.0
                        counted = !idea.2.isEmpty
                        goal = counted ? idea.1 : (kind == .avoid ? 0 : 1)
                        unit = idea.2
                    } label: {
                        Text(verbatim: idea.0)
                            .font(.sans(14))
                            .foregroundStyle(Brand.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Logic

    private func setKind(_ k: HabitKind) {
        guard k != kind else { return }
        withAnimation(.snappy) {
            kind = k
            if period == .week { goal = k == .avoid ? 1 : 3 }
            else if !counted { goal = k == .avoid ? 0 : 1 } else { goal = max(k == .avoid ? 0 : 1, goal) }
        }
    }

    private func toggleDay(_ d: Int) {
        var set = days.isEmpty ? Set(1...7) : days
        if set.contains(d) { set.remove(d) } else { set.insert(d) }
        // All 7 (or none) means every day.
        days = (set.count == 7 || set.isEmpty) ? [] : set
    }

    private func load() {
        if let habit {
            title = habit.title
            kind = habit.kind
            counted = habit.isNumeric
            goal = habit.goal
            unit = habit.unit ?? ""
            days = habit.scheduledDays ?? []
            period = habit.period
            sundaysOnly = habit.isWeekly && habit.scheduledDays == [7]
            optionsText = habit.options.joined(separator: ", ")
            if habit.isWeekly { counted = false; days = [] }
            health = HealthSync.metric(for: habit.id)
            if let m = Reminders.habitMinute(habit.id) {
                remind = true
                remindAt = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? remindAt
            }
        } else {
            focus = .title
        }
    }

    private func save() {
        guard !trimmed.isEmpty, !saving else { return }
        saving = true
        let u = unit.trimmingCharacters(in: .whitespaces)
        let weekly = period == .week
        let fields = APIClient.HabitFields(
            title: trimmed,
            frequency: weekly ? (sundaysOnly ? "weekly:7" : "daily") : Schedule.frequency(for: days.isEmpty ? nil : days),
            kind: kind.rawValue,
            goal: weekly || counted ? goal : nil,
            // A counted habit always has a unit, so it stays a number habit even at goal 1.
            unit: !weekly && counted ? (u.isEmpty ? String(localized: "times") : u) : nil,
            period: period.rawValue,
            options: kind == .build ? options : []
        )
        let c = Calendar.current.dateComponents([.hour, .minute], from: remindAt)
        let minute: Int? = remind ? (c.hour ?? 8) * 60 + (c.minute ?? 0) : nil
        Task {
            let id: Int?
            if let habit { await model.update(habit, fields: fields); id = habit.id } else { id = await model.addHabit(fields) }
            if let id {
                HealthSync.setMetric(counted && kind == .build ? health : nil, for: id)
                Reminders.setHabitMinute(id, minute)
                Reminders.rescheduleHabits(model.habits)
            }
            await model.syncHealth()
            saving = false
            dismiss()
        }
    }
}
