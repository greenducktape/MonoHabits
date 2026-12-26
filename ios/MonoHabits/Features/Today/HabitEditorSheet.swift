import SwiftUI

struct HabitEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let habit: Habit?
    let dateLabel: String

    @State private var title = ""
    @State private var saving = false
    @State private var confirmArchive = false
    @FocusState private var focused: Bool

    private var trimmed: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(habit == nil ? "New Habit" : "Edit Habit")
                    .font(.display(24))
                    .textCase(.uppercase)
                    .tracking(-0.5)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 22, weight: .heavy))
                        .foregroundStyle(Brand.ink)
                }
                .accessibilityLabel("Close")
            }
            .padding(.bottom, 28)

            TextField("", text: $title, prompt: Text("Drink water…").foregroundStyle(Brand.ink.opacity(0.3)), axis: .vertical)
                .font(.serif(32))
                .lineLimit(1...3)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(save)
                .onChange(of: title) { _, new in
                    if new.contains("\n") { title = new.replacingOccurrences(of: "\n", with: ""); save() }
                    if new.count > 100 { title = String(new.prefix(100)) }
                }
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(focused ? Brand.blue : Brand.ink).frame(height: Brand.border)
                }

            if habit == nil {
                suggestions
            }

            Spacer(minLength: 24)

            VStack(spacing: 14) {
                Button(action: save) {
                    Text(habit == nil ? "Create" : "Update")
                }
                .buttonStyle(.brutal)
                .disabled(trimmed.isEmpty || saving)
                .opacity(trimmed.isEmpty ? 0.5 : 1)

                if let habit {
                    Button {
                        model.skip(habit)
                        dismiss()
                    } label: {
                        Text(habit.isSkipped ? "Unskip for \(dateLabel)" : "Skip for \(dateLabel)")
                    }
                    .buttonStyle(.brutal(Brand.paper, Brand.ink))

                    Button { confirmArchive = true } label: { Text("Archive habit") }
                        .buttonStyle(.brutal(Brand.red, .white))
                }
            }
        }
        .padding(24)
        .padding(.top, 8)
        .background(Brand.paper)
        .presentationDetents(habit == nil ? [.height(440), .large] : [.height(470), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(0)
        .onAppear {
            title = habit?.title ?? ""
            focused = true
        }
        .confirmationDialog("Archive “\(habit?.title ?? "")”?", isPresented: $confirmArchive, titleVisibility: .visible) {
            Button("Archive", role: .destructive) {
                if let habit { model.archive(habit) }
                dismiss()
            }
        } message: {
            Text("History is kept. You can restore it from Settings.")
        }
    }

    private var suggestions: some View {
        let ideas = ["Read 20 pages", "Workout", "No phone in bed", "Pray", "10k steps", "Journal"]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ideas, id: \.self) { idea in
                    Button { title = idea } label: {
                        Text(idea)
                            .font(.serif(16))
                            .foregroundStyle(Brand.ink)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
        .padding(.top, 16)
    }

    private func save() {
        guard !trimmed.isEmpty, !saving else { return }
        saving = true
        Task {
            if let habit {
                await model.rename(habit, to: trimmed)
            } else {
                await model.addHabit(title: trimmed)
            }
            saving = false
            dismiss()
        }
    }
}
