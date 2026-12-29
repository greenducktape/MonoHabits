import SwiftUI

/// One day at a glance (from the heatmap). Same numbers as Today for that day.
struct DayDetailSheet: View {
    let date: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var detail: DayDetail?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Day.date(date).map { Day.format($0, "d") } ?? "")
                        .font(.display(56)).tracking(-3)
                    Text(Day.date(date).map { Day.format($0, "EEEE · MMM yyyy").uppercased() } ?? date)
                        .font(.mono(10))
                }
                Spacer()
                if let detail {
                    (Text("\(detail.done)").foregroundColor(Brand.ink) + Text("/\(detail.total)").foregroundColor(Brand.skippedStrong))
                        .font(.display(34)).tracking(-2).monospacedDigit()
                }
            }
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 12)
            .rule(Brand.ink)

            ScrollView {
                VStack(spacing: 0) {
                    if let detail {
                        if detail.completions.isEmpty {
                            Text("—").font(.display(28)).foregroundStyle(Brand.muted).padding(.vertical, 40)
                        }
                        ForEach(Array(detail.completions.enumerated()), id: \.offset) { _, c in row(c) }
                    } else if failed {
                        Text("Couldn't load this day").font(.sans(16)).foregroundStyle(Brand.muted).padding(.vertical, 40)
                    } else {
                        PulsingLabel().padding(.vertical, 40)
                    }

                    if let d = Day.date(date) {
                        Button {
                            model.jump(to: d)
                            dismiss()
                            NotificationCenter.default.post(name: .showTodayTab, object: nil)
                        } label: { Label("Edit", systemImage: "pencil") }
                        .buttonStyle(.brutal(Brand.card, Brand.ink, compact: true))
                        .padding(.top, 22)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .background(Brand.paper)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(0)
        .presentationBackground(Brand.paper)
        .task {
            do { detail = try await APIClient.shared.dayDetail(date) } catch { failed = true }
        }
    }

    private func row(_ c: DayCompletion) -> some View {
        let done = c.outcome == .done
        let skipped = c.outcome == .skipped
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(c.title)
                .font(.sans(17, weight: done ? .heavy : .regular))
                .strikethrough(skipped, color: Brand.muted)
                .foregroundStyle(skipped ? Brand.muted : Brand.ink)
            Spacer()
            if let v = c.value, let g = c.goal, c.unit != nil || g > 1 {
                Text("\(v)/\(g)").font(.mono(10)).foregroundStyle(Brand.muted)
            }
            Image(systemName: done ? "checkmark" : skipped ? "forward.end" : "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(done ? model.palette.accentColor : skipped ? Brand.muted : Brand.red)
        }
        .padding(.vertical, 13)
        .rule()
        .accessibilityElement(children: .combine)
    }
}

extension Notification.Name {
    static let showTodayTab = Notification.Name("showTodayTab")
    static let showFriendsTab = Notification.Name("showFriendsTab")
}
