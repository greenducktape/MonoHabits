import SwiftUI

/// Log an amount for a numeric habit (pages read, glasses, times…).
struct HabitValueSheet: View {
    let habit: Habit
    let onSave: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var value = 0

    private var range: ClosedRange<Double> {
        let top = max(Double(habit.goal) * 2, 10, Double(value))
        return 0...top
    }

    private var done: Bool { habit.status(forValue: value).map { $0 == .completed } ?? (habit.kind == .avoid) }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .firstTextBaseline) {
                Text(habit.title).font(.display(26)).tracking(-1).lineLimit(1)
                Spacer()
                Text(target).font(.mono(10)).foregroundStyle(Brand.muted)
            }
            .foregroundStyle(Brand.ink)

            HStack(spacing: 0) {
                step("minus") { value = max(0, value - 1) }
                    .accessibilityLabel("Decrease")
                VStack(spacing: 2) {
                    Text("\(value)")
                        .font(.display(76)).tracking(-4).monospacedDigit()
                        .contentTransition(.numericText(value: Double(value)))
                        .foregroundStyle(statusColor)
                    if let unit = habit.unit { Text(unit.uppercased()).font(.mono(10)).foregroundStyle(Brand.muted) }
                }
                .frame(maxWidth: .infinity)
                step("plus") { value += 1 }
                    .accessibilityLabel("Increase")
            }

            Slider(value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }), in: range, step: 1)
                .tint(statusColor)

            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { p in
                    Button { withAnimation(.snappy) { value = p } } label: {
                        Text("\(p)").font(.mono(12, weight: .bold))
                            .foregroundStyle(value == p ? Brand.paper : Brand.ink)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(value == p ? Brand.ink : Color.clear)
                            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            Button { onSave(value); dismiss() } label: { Text("Save") }
                .buttonStyle(.brutal)
        }
        .padding(22)
        .padding(.top, 6)
        .background(Brand.paper)
        .presentationDetents([.height(460)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(0)
        .presentationBackground(Brand.paper)
        .sensoryFeedback(.selection, trigger: value)
        .sensoryFeedback(.success, trigger: done) { old, new in !old && new && habit.kind == .build }
        .onAppear { value = habit.value ?? 0 }
    }

    private var statusColor: Color {
        switch habit.status(forValue: value) {
        case .completed: model.palette.accentColor
        case .slipped: Brand.red
        default: Brand.ink
        }
    }

    private var target: String {
        let u = habit.unit.map { " \($0)" } ?? ""
        return habit.kind == .avoid ? String(localized: "MAX \(habit.goal)\(u)") : String(localized: "GOAL \(habit.goal)\(u)")
    }

    /// Handy shortcuts around the goal.
    private var presets: [Int] {
        let g = max(habit.goal, 1)
        return Array(Set([0, g / 2, g, g * 2].filter { $0 >= 0 })).sorted().prefix(4).map { $0 }
    }

    private func step(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.snappy) { action() } }) {
            Image(systemName: icon).font(.system(size: 20, weight: .bold))
                .foregroundStyle(Brand.ink)
                .frame(width: 56, height: 56)
                .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
        }
        .buttonStyle(DimPressStyle())
        .buttonRepeatBehavior(.enabled)
    }
}
