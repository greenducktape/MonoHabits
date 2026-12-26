import SwiftUI

// MARK: - Brutalist card: white fill, thick black border, hard offset shadow

struct BrutalCard: ViewModifier {
    var fill: Color = Brand.card
    var shadow: CGFloat = 4
    var border: CGFloat = Brand.border

    func body(content: Content) -> some View {
        content
            .background(fill)
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: border))
            .background(Brand.ink.offset(x: shadow, y: shadow))
    }
}

extension View {
    func brutalCard(fill: Color = Brand.card, shadow: CGFloat = 4, border: CGFloat = Brand.border) -> some View {
        modifier(BrutalCard(fill: fill, shadow: shadow, border: border))
    }
}

// MARK: - Buttons

struct BrutalButtonStyle: ButtonStyle {
    var fill: Color = Brand.ink
    var foreground: Color = Brand.paper
    var shadow: CGFloat = 4
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .font(.display(compact ? 11 : 13))
            .textCase(.uppercase)
            .tracking(compact ? 1.2 : 2)
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 12 : 18)
            .padding(.horizontal, 12)
            .background(fill)
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: Brand.border))
            .offset(x: pressed ? shadow : 0, y: pressed ? shadow : 0)
            .background(Brand.ink.offset(x: shadow, y: shadow))
            .animation(.spring(duration: 0.15), value: pressed)
    }
}

extension ButtonStyle where Self == BrutalButtonStyle {
    static var brutal: BrutalButtonStyle { BrutalButtonStyle() }
    static func brutal(_ fill: Color, _ foreground: Color = Brand.paper, compact: Bool = false) -> BrutalButtonStyle {
        BrutalButtonStyle(fill: fill, foreground: foreground, compact: compact)
    }
}

/// Small square icon button (date arrows, month arrows).
struct SquareIconButton: View {
    let systemName: String
    var size: CGFloat = 38
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .black))
                .foregroundStyle(Brand.ink)
                .frame(width: size, height: size)
        }
        .buttonStyle(SquarePressStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
    }
}

struct SquarePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .background(pressed ? Brand.yellow : Brand.card)
            .overlay(Rectangle().strokeBorder(Brand.ink, lineWidth: Brand.border))
            .offset(x: pressed ? 2 : 0, y: pressed ? 2 : 0)
            .background(Brand.ink.offset(x: 2, y: 2))
    }
}

// MARK: - Text styles

struct Eyebrow: View {
    let text: String
    var color: Color = Brand.ink.opacity(0.5)
    var body: some View {
        Text(text)
            .font(.display(10))
            .textCase(.uppercase)
            .tracking(1.6)
            .foregroundStyle(color)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.display(14))
            .textCase(.uppercase)
            .tracking(2)
            .foregroundStyle(Brand.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)
    }
}

// MARK: - Screen header (thick bottom rule, centered caps title)

struct ScreenHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ZStack {
            Text(title)
                .font(.display(15))
                .textCase(.uppercase)
                .tracking(2)
                .lineLimit(1)
                .contentTransition(.numericText())
            HStack {
                Spacer()
                trailing()
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .background(Brand.paper)
        .overlay(alignment: .bottom) { Rectangle().fill(Brand.ink).frame(height: Brand.border) }
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String) {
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
        HStack(spacing: 14) {
            Text(toast.message)
                .multilineTextAlignment(.center)
            if let label = toast.actionLabel, let action = toast.action {
                Button(action: action) {
                    Text(label)
                        .underline()
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
            .font(.display(11))
            .textCase(.uppercase)
            .tracking(1.4)
            .foregroundStyle(toast.isError ? .white : Brand.pureBlack)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .brutalCard(fill: toast.isError ? Brand.red : Brand.yellow)
            .padding(.horizontal, 24)
    }
}

// MARK: - Loading

struct PulsingLabel: View {
    var text = "Loading…"
    @State private var on = false
    var body: some View {
        Text(text)
            .font(.display(13))
            .textCase(.uppercase)
            .tracking(2)
            .opacity(on ? 1 : 0.35)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.75).repeatForever()) { on = true }
            }
    }
}
