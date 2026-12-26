import SwiftUI

/// "The Wall": long-term milestones laid as bricks, built bottom-up.
/// Rows alternate 3 (offset by half a brick) and 4 bricks, like real masonry.
struct WallView: View {
    @Environment(AppModel.self) private var model

    @State private var selected: Milestone?
    @State private var prompt: Prompt?
    @State private var promptText = ""

    enum Prompt: Identifiable {
        case add
        case rename(Milestone)
        var id: String {
            switch self {
            case .add: "add"
            case .rename(let m): "rename-\(m.id)"
            }
        }
    }

    private enum Item: Identifiable, Hashable {
        case brick(Milestone)
        case add
        var id: Int {
            switch self {
            case .brick(let m): m.id
            case .add: -1
            }
        }
    }

    private struct Row: Identifiable {
        let id: Int
        let items: [Item]
        var offset: Bool { id % 2 == 0 }
    }

    private var rows: [Row] {
        let items = model.milestones.map(Item.brick) + [.add]
        var rows: [Row] = []
        var i = 0
        var r = 0
        while i < items.count {
            let size = r % 2 == 0 ? 3 : 4
            rows.append(Row(id: r, items: Array(items[i..<min(i + size, items.count)])))
            i += size
            r += 1
        }
        return rows
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "The Wall")
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        summary
                            .padding(.bottom, 30)
                        GeometryReader { geo in
                            wall(width: geo.size.width)
                        }
                        .frame(height: CGFloat(rows.count) * 88)
                        Rectangle().fill(Brand.ink).frame(height: 6).padding(.top, 4)
                            .id("ground")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 24)
                    .frame(minHeight: 400, alignment: .bottom)
                }
                .defaultScrollAnchor(.bottom)
                .onAppear { proxy.scrollTo("ground", anchor: .bottom) }
            }
        }
        .background(Brand.paper)
        .task { await model.loadMilestones() }
        .confirmationDialog(selected?.title ?? "", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), titleVisibility: .visible, presenting: selected) { m in
            if m.status != .active {
                Button("Set as current (shows on Today)") { Task { await model.setMilestoneStatus(m, .active) } }
            }
            if m.status != .completed {
                Button("Mark completed") { Task { await model.setMilestoneStatus(m, .completed) } }
            }
            if m.status != .locked {
                Button("Lock (not started)") { Task { await model.setMilestoneStatus(m, .locked) } }
            }
            Button("Rename") {
                promptText = m.title
                prompt = .rename(m)
            }
            Button("Delete brick", role: .destructive) { Task { await model.deleteMilestone(m) } }
        }
        .alert(promptTitle, isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } })) {
            TextField("Milestone", text: $promptText)
            Button("Cancel", role: .cancel) { prompt = nil }
            Button("Save") {
                let text = promptText
                let p = prompt
                prompt = nil
                Task {
                    switch p {
                    case .add: await model.addMilestone(title: text)
                    case .rename(let m):
                        var copy = m
                        copy.title = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !copy.title.isEmpty { await model.updateMilestone(copy) }
                    case nil: break
                    }
                }
            }
        } message: {
            Text("A milestone is a big goal your habits build toward.")
        }
    }

    private var promptTitle: String {
        if case .rename = prompt { return "Rename brick" }
        return "Lay a new brick"
    }

    private var summary: some View {
        let done = model.milestones.filter { $0.status == .completed }.count
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(text: "Bricks laid")
                Text("\(done) of \(model.milestones.count)")
                    .font(.serif(34))
            }
            Spacer()
            HStack(spacing: 10) {
                legendDot(Brand.card, "Locked")
                legendDot(Brand.yellow, "Current")
                legendDot(Brand.green, "Done")
            }
        }
        .padding(16)
        .brutalCard()
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        VStack(spacing: 4) {
            Rectangle().fill(color).frame(width: 16, height: 12).overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 2))
            Text(label).font(.display(7)).textCase(.uppercase)
        }
    }

    private func wall(width: CGFloat) -> some View {
        let gap: CGFloat = 8
        let col = (width - 7 * gap) / 8
        let brick = col * 2 + gap
        return VStack(spacing: gap) {
            ForEach(rows.reversed()) { row in
                HStack(spacing: gap) {
                    ForEach(row.items) { item in
                        brickView(item)
                            .frame(width: brick, height: 80)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, row.offset ? col + gap : 0)
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    @ViewBuilder
    private func brickView(_ item: Item) -> some View {
        switch item {
        case .add:
            Button {
                promptText = ""
                prompt = .add
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "plus").font(.system(size: 16, weight: .heavy))
                    Text("Lay brick").font(.display(9)).textCase(.uppercase).tracking(0.8)
                }
                    .foregroundStyle(Brand.ink.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(Rectangle().strokeBorder(Brand.ink.opacity(0.6), style: StrokeStyle(lineWidth: 3, dash: [6, 4])))
            }
            .buttonStyle(.plain)
        case .brick(let m):
            Button { selected = m } label: {
                ZStack {
                    // mortar detail
                    Rectangle().fill(Brand.ink.opacity(0.08)).frame(height: 2)
                    Text(m.title)
                        .font(.display(10))
                        .textCase(.uppercase)
                        .tracking(0.8)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.7)
                        .lineLimit(3)
                        .padding(.horizontal, 6)
                        .foregroundStyle(m.status == .completed ? .white : m.status == .active ? Brand.pureBlack : Brand.ink)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(m.status == .completed ? Brand.green : m.status == .active ? Brand.yellow : Brand.card)
                .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 4))
                .background(Brand.ink.offset(x: 4, y: 4))
                .overlay(alignment: .top) {
                    if m.status == .active {
                        Image(systemName: "hammer.fill")
                            .font(.system(size: 14, weight: .bold))
                            .padding(5)
                            .background(Circle().fill(Brand.card).overlay(Circle().strokeBorder(Brand.ink, lineWidth: 2)))
                            .offset(y: -14)
                            .symbolEffect(.pulse)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(m.title), \(m.status.rawValue)")
        }
    }
}
