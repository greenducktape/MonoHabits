import SwiftUI

/// Long-press options for a habit, drawn in the app's own style instead of the
/// system context menu (which looked like a different app on top of ours).
struct HabitActionsSheet: View {
    let habit: Habit
    let dateLabel: String
    var onStats: () -> Void
    var onToggle: () -> Void
    var onSkip: () -> Void
    var onEdit: () -> Void
    var onArchive: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmArchive = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(verbatim: dateLabel)
                Text(habit.title)
                    .font(.display(30)).tracking(-1.2)
                    .foregroundStyle(Brand.ink)
                    .lineLimit(2)
                if let label = Schedule.label(habit.frequency) {
                    Text(label).font(.display(9)).textCase(.uppercase).tracking(1.2).foregroundStyle(Brand.ink.opacity(0.5))
                }
            }
            .padding(.bottom, 20)

            VStack(spacing: 10) {
                if habit.isNumeric {
                    action("Log amount", icon: "plusminus") { run(onToggle) }
                } else if habit.kind == .avoid {
                    action(habit.isSlipped ? "Clean" : "Slipped",
                           icon: habit.isSlipped ? "arrow.uturn.backward" : "xmark",
                           fill: habit.isSlipped ? Brand.card : Brand.red,
                           text: habit.isSlipped ? Brand.ink : .white) { run(onToggle) }
                } else {
                    action(habit.isCompleted ? "Not done" : "Done",
                           icon: habit.isCompleted ? "arrow.uturn.backward" : "checkmark",
                           fill: habit.isCompleted ? Brand.card : Brand.habitColor(habit.id),
                           text: habit.isCompleted ? Brand.ink : Brand.onHabitColor(habit.id)) { run(onToggle) }
                }
                action(habit.isSkipped ? "Unskip" : "Skip", icon: "forward.end") { run(onSkip) }
                HStack(spacing: 10) {
                    action("Stats", icon: "chart.bar.xaxis") { run(onStats) }
                    action("Edit", icon: "pencil") { run(onEdit) }
                }
                action("Archive", icon: "archivebox", fill: Brand.card, text: Brand.red) { confirmArchive = true }
            }
        }
        .padding(22)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.paper)
        .presentationDetents([.height(habit.scheduledDays == nil ? 400 : 420)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(0)
        .presentationBackground(Brand.paper)
        .confirmationDialog("Archive “\(habit.title)”?", isPresented: $confirmArchive, titleVisibility: .visible) {
            Button("Archive", role: .destructive) { run(onArchive) }
        } message: {
            Text("Restore it anytime in Settings.")
        }
    }

    private func run(_ f: @escaping () -> Void) {
        dismiss()
        // Let the sheet start closing before the action (some open another sheet).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: f)
    }

    private func action(_ title: LocalizedStringKey, icon: String, fill: Color = Brand.card, text: Color = Brand.ink,
                        _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 15, weight: .bold)).frame(width: 20)
                Text(title).font(.sans(14, weight: .heavy)).textCase(.uppercase).tracking(0.4)
                Spacer(minLength: 0)
            }
            .foregroundStyle(text)
            .padding(.horizontal, 16)
            .frame(height: 52)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(ActionPressStyle(fill: fill))
    }
}

private struct ActionPressStyle: ButtonStyle {
    let fill: Color
    func makeBody(configuration: Configuration) -> some View {
        let p = configuration.isPressed
        configuration.label
            .background(fill)
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
            .opacity(p ? 0.6 : 1)
            .animation(.easeOut(duration: 0.1), value: p)
    }
}
