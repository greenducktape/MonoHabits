import SwiftUI

struct DayDetailSheet: View {
    let date: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var detail: DayDetail?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow(text: "Day summary")
                    Text(Day.date(date).map { Day.format($0, "EEEE, MMM d yyyy") } ?? date)
                        .font(.display(17))
                        .textCase(.uppercase)
                }
                Spacer()
                if let detail {
                    let done = detail.completions.filter { $0.status == .completed }.count
                    let total = max(detail.dayTotal ?? detail.monthTotal, detail.completions.count)
                    Text("\(done)/\(total)")
                        .font(.display(16))
                        .monospacedDigit()
                }
            }
            .padding(18)
            .overlay(alignment: .bottom) { Rectangle().frame(height: Brand.border) }

            ScrollView {
                VStack(spacing: 8) {
                    if let detail {
                        if detail.completions.isEmpty {
                            Text("No habits tracked").font(.serif(20)).foregroundStyle(Brand.ink.opacity(0.4)).padding(.vertical, 40)
                        }
                        ForEach(Array(detail.completions.enumerated()), id: \.offset) { _, c in
                            let done = c.status == .completed
                            HStack {
                                Text(c.title)
                                    .font(.serif(19))
                                    .strikethrough(!done, color: .gray)
                                    .foregroundStyle(done ? .white : .gray)
                                Spacer()
                                Image(systemName: done ? "checkmark" : "xmark")
                                    .font(.system(size: 13, weight: .black))
                                    .foregroundStyle(done ? .white : .gray)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(done ? Brand.green : Brand.skipped)
                            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 2))
                        }
                    } else if failed {
                        Text("Couldn't load this day").font(.serif(19)).padding(.vertical, 40)
                    } else {
                        PulsingLabel().padding(.vertical, 40)
                    }

                    if let d = Day.date(date) {
                        Button {
                            model.jump(to: d)
                            dismiss()
                            NotificationCenter.default.post(name: .showTodayTab, object: nil)
                        } label: { Text("Edit this day") }
                        .buttonStyle(.brutal(Brand.card, Brand.ink, compact: true))
                        .padding(.top, 14)
                    }
                }
                .padding(18)
            }
        }
        .background(Brand.paper)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(0)
        .task {
            do { detail = try await APIClient.shared.dayDetail(date) } catch { failed = true }
        }
    }
}

extension Notification.Name {
    static let showTodayTab = Notification.Name("showTodayTab")
    static let showFriendsTab = Notification.Name("showFriendsTab")
}
