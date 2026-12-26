#if DEBUG
import SwiftUI
import WidgetKit

/// Debug-only: renders the widgets at real iPhone sizes (launch with -debug_widgets YES).
struct WidgetPreview: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let entry = HabitsEntry(date: Date(), snapshot: DaySnapshot(date: model.selectedKey, habits: model.habits))
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 18) {
                    frame(170, 170) { TodayHabitsView(entry: entry, family: .systemSmall) }
                    frame(170, 170) { ProgressView_(entry: entry, family: .systemSmall) }
                }
                frame(364, 170) { TodayHabitsView(entry: entry, family: .systemMedium) }
                frame(364, 382) { TodayHabitsView(entry: entry, family: .systemLarge) }
                HStack(spacing: 18) {
                    ProgressView_(entry: entry, family: .accessoryCircular).frame(width: 76, height: 76)
                    ProgressView_(entry: entry, family: .accessoryRectangular).frame(width: 172, height: 76)
                }
                .padding(10)
                .background(Color.black.opacity(0.85))
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
            }
            .padding(19)
        }
        .background(Color(hex: 0x6A7FA0))
    }

    private func frame<V: View>(_ w: CGFloat, _ h: CGFloat, @ViewBuilder _ v: () -> V) -> some View {
        v().padding(16).frame(width: w, height: h)
            .background(Brand.paper)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
#endif
