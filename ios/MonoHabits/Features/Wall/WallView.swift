import SwiftUI

/// "Results": long-term milestones as an athletics results board.
/// The current one is "on track"; finished ones are "finished"; the rest "DNS" (did not start).
struct WallView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Milestone?
    @State private var adding = false

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Results") {
                Text("\(model.milestones.filter { $0.status == .completed }.count)/\(model.milestones.count) FINISHED")
                    .font(.mono(9)).foregroundStyle(Brand.muted)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Milestones.")
                        .font(.display(34)).tracking(-1.5)
                        .padding(.top, 18)
                    Text("The big goals your habits train for. Set one as current and it shows on Today.")
                        .font(.sans(15)).foregroundStyle(Brand.muted)
                        .padding(.top, 4)

                    HStack {
                        Text("POS").frame(width: 34, alignment: .leading)
                        Text("MILESTONE")
                        Spacer()
                        Text("STATUS")
                    }
                    .font(.mono(9))
                    .foregroundStyle(Brand.muted)
                    .padding(.top, 26).padding(.bottom, 8)
                    .rule(Brand.ink)

                    ForEach(Array(model.milestones.enumerated()), id: \.element.id) { i, m in
                        row(m, pos: i + 1)
                            .contentShape(Rectangle())
                            .onTapGesture { editing = m }
                    }

                    Button { adding = true } label: {
                        HStack {
                            Text("+").frame(width: 34, alignment: .leading)
                            Text("ADD MILESTONE")
                            Spacer()
                        }
                        .font(.mono(10))
                        .foregroundStyle(Brand.ink)
                        .padding(.vertical, 16)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DimPressStyle())
                    .rule()
                }
                .foregroundStyle(Brand.ink)
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
        }
        .background(Brand.paper)
        .task { await model.loadMilestones() }
        .sheet(item: $editing) { m in MilestoneSheet(milestone: model.milestones.first { $0.id == m.id } ?? m) }
        .sheet(isPresented: $adding) { MilestoneSheet(milestone: nil) }
    }

    private func row(_ m: Milestone, pos: Int) -> some View {
        let active = m.status == .active
        return HStack(alignment: .firstTextBaseline) {
            Text(String(format: "%02d", pos)).font(.mono(11)).frame(width: 34, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(m.title)
                    .font(.sans(active ? 22 : 17, weight: m.status == .completed ? .regular : .heavy))
                    .tracking(active ? -0.8 : -0.3)
                    .foregroundStyle(m.status == .locked ? Brand.muted : Brand.ink)
                if active {
                    Rectangle().fill(model.palette.accentColor).frame(width: 64, height: 4)
                }
            }
            Spacer(minLength: 8)
            Text(active ? "ON TRACK" : m.status == .completed ? "FINISHED" : "DNS")
                .font(.mono(10, weight: active ? .bold : .regular))
                .foregroundStyle(active ? model.palette.accentColor : m.status == .completed ? Brand.ink : Brand.muted)
        }
        .padding(.vertical, active ? 18 : 14)
        .rule()
    }
}

/// Add or edit a milestone, in the app's own style.
struct MilestoneSheet: View {
    let milestone: Milestone?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var confirmDelete = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Eyebrow(text: milestone == nil ? "New milestone" : "Milestone")
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .medium)) }
                    .foregroundStyle(Brand.ink)
                    .accessibilityLabel("Close")
            }
            TextField("", text: $title, prompt: Text("Run a marathon").foregroundStyle(Brand.muted))
                .font(.display(30)).tracking(-1.2)
                .foregroundStyle(Brand.ink)
                .tint(model.palette.accentColor)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(save)
                .padding(.vertical, 12)
                .rule(Brand.ink)
                .padding(.top, 8)

            if let m = milestone {
                VStack(spacing: 0) {
                    option("Set as current", sub: "Shows on Today", on: m.status == .active) { set(.active) }
                    option("Mark finished", sub: nil, on: m.status == .completed) { set(.completed) }
                    option("Not started", sub: nil, on: m.status == .locked) { set(.locked) }
                }
                .padding(.top, 18)
            }

            Spacer(minLength: 20)

            Button(action: save) { Text(milestone == nil ? "Add" : "Save name") }
                .buttonStyle(.brutal)
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            if milestone != nil {
                Button("Delete milestone") { confirmDelete = true }
                    .font(.mono(11))
                    .foregroundStyle(Brand.red)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
            }
        }
        .padding(22)
        .background(Brand.paper)
        .presentationDetents([.height(milestone == nil ? 280 : 470)])
        .presentationCornerRadius(0)
        .presentationBackground(Brand.paper)
        .onAppear {
            title = milestone?.title ?? ""
            if milestone == nil { focused = true }
        }
        .confirmationDialog("Delete “\(milestone?.title ?? "")”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let m = milestone { Task { await model.deleteMilestone(m) } }
                dismiss()
            }
        }
    }

    private func option(_ label: String, sub: String?, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.sans(17, weight: on ? .heavy : .regular))
                if let sub { Text(sub.uppercased()).font(.mono(8)).foregroundStyle(Brand.muted) }
                Spacer()
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 16, weight: .light))
                    .foregroundStyle(on ? model.palette.accentColor : Brand.muted)
            }
            .foregroundStyle(Brand.ink)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(DimPressStyle())
        .rule()
    }

    private func set(_ status: MilestoneStatus) {
        guard let m = milestone else { return }
        Task { await model.setMilestoneStatus(m, status) }
    }

    private func save() {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        Task {
            if var m = milestone {
                m.title = clean
                await model.updateMilestone(m)
            } else {
                await model.addMilestone(title: clean)
            }
        }
        dismiss()
    }
}
