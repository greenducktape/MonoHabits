import SwiftUI

// MARK: - Card: in Stadion a "card" is a flat panel framed by a hairline.
// (Kept the brutalCard name so every screen picks up the new look.)

struct BrutalCard: ViewModifier {
    var fill: Color = Brand.paper
    var shadow: CGFloat = 0   // ignored: Stadion has no shadows
    var border: CGFloat = Brand.border

    func body(content: Content) -> some View {
        content
            .background(fill)
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: border))
    }
}

extension View {
    func brutalCard(fill: Color = Brand.paper, shadow: CGFloat = 0, border: CGFloat = Brand.border) -> some View {
        modifier(BrutalCard(fill: fill, shadow: shadow, border: border))
    }

    /// A full-width hairline under the view (Swiss rule).
    func rule(_ color: Color = Brand.hairline, height: CGFloat = 1) -> some View {
        overlay(alignment: .bottom) { Rectangle().fill(color).frame(height: height) }
    }
}

// MARK: - Buttons

/// Flat block button: ink (or any) fill, uppercase grotesk label, dims when pressed.
struct BrutalButtonStyle: ButtonStyle {
    var fill: Color = Brand.ink
    var foreground: Color = Brand.paper
    var shadow: CGFloat = 0
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.sans(compact ? 12 : 14, weight: .heavy))
            .textCase(.uppercase)
            .tracking(compact ? 1 : 1.4)
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 13 : 17)
            .padding(.horizontal, 12)
            .background(fill)
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: fill == Brand.paper || fill == Brand.card ? 1 : 0))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == BrutalButtonStyle {
    static var brutal: BrutalButtonStyle { BrutalButtonStyle() }
    static func brutal(_ fill: Color, _ foreground: Color = Brand.paper, compact: Bool = false) -> BrutalButtonStyle {
        BrutalButtonStyle(fill: fill, foreground: foreground, compact: compact)
    }
}

/// Small square icon button (date arrows, period arrows): hairline square.
struct SquareIconButton: View {
    let systemName: String
    var size: CGFloat = 34
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.ink)
                .frame(width: size, height: size)
                .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(DimPressStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.25 : 1)
    }
}

struct DimPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.5 : 1)
    }
}
typealias SquarePressStyle = DimPressStyle

// MARK: - Text styles

/// Small uppercase mono label above content.
struct Eyebrow: View {
    private let content: Text
    var color: Color = Brand.muted

    init(text: LocalizedStringKey, color: Color = Brand.muted) { content = Text(text); self.color = color }
    /// Already-localized or dynamic text (dates, names).
    init(verbatim: String, color: Color = Brand.muted) { content = Text(verbatim: verbatim); self.color = color }

    var body: some View {
        content
            .font(.mono(10))
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(color)
    }
}

struct SectionTitle: View {
    private let content: Text
    init(text: LocalizedStringKey) { content = Text(text) }
    init(verbatim: String) { content = Text(verbatim: verbatim) }
    var body: some View {
        content
            .font(.mono(11))
            .textCase(.uppercase)
            .tracking(0.8)
            .foregroundStyle(Brand.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
            .rule(Brand.ink)
            .padding(.bottom, 4)
    }
}

// MARK: - Screen header: bold caps title left, ink rule below

struct ScreenHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.sans(14, weight: .black))
                .textCase(.uppercase)
                .tracking(0.4)
                .lineLimit(1)
                .contentTransition(.numericText())
            Spacer()
            trailing()
        }
        .foregroundStyle(Brand.ink)
        .padding(.horizontal, 20)
        .frame(height: 48)
        .frame(maxWidth: .infinity)
        .background(Brand.paper)
        .rule(Brand.ink)
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: LocalizedStringKey) {
        self.title = title
        self.trailing = { EmptyView() }
    }
}

// MARK: - Toast

struct Toast: Equatable, Identifiable {
    let id = UUID()
    let message: String
    var isError = false
    var actionLabel: String?
    var action: (() -> Void)?

    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

struct ToastView: View {
    let toast: Toast
    var body: some View {
        HStack(spacing: 16) {
            Rectangle().fill(toast.isError ? Brand.red : Brand.accent).frame(width: 4, height: 18)
            Text(toast.message)
                .font(.sans(14, weight: .semibold))
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let label = toast.actionLabel, let action = toast.action {
                Button(action: action) {
                    Text(label)
                        .font(.mono(12, weight: .bold))
                        .textCase(.uppercase)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(Brand.paper)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Brand.ink)
        .padding(.horizontal, 16)
    }
}

// MARK: - Loading

struct PulsingLabel: View {
    var text = "Loading…"
    @State private var on = false
    var body: some View {
        Text(text)
            .font(.mono(11))
            .textCase(.uppercase)
            .foregroundStyle(Brand.ink)
            .opacity(on ? 1 : 0.35)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.75).repeatForever()) { on = true }
            }
    }
}
