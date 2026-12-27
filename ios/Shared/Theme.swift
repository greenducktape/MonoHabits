import SwiftUI
import UIKit
import CoreText

// MARK: - Colors

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

/// Stadion design tokens: Swiss typographic style on a running track.
/// Paper, ink and hairlines; one accent colour that comes from the user's palette.
enum Brand {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
    }

    static let paper = dynamic(0xF4F3EF, 0x0E0E0D)
    static let ink = dynamic(0x0E0E0E, 0xF2EFE8)
    static let card = dynamic(0xFFFFFF, 0x181816)
    /// Thin rules between rows and around controls.
    static let hairline = dynamic(0xCFCBC2, 0x34322E)
    static let muted = dynamic(0x8A877F, 0x8A857B)
    /// Untracked / 0 % cells.
    static let empty = dynamic(0xE7E5DF, 0x22211F)
    static let skipped = empty
    static let skippedStrong = dynamic(0xB8B4AB, 0x4A4740)
    static let pureBlack = Color(hex: 0x0E0E0E)
    /// Signal red: destructive actions and the start line. Not the accent.
    static let red = Color(hex: 0xE1251B)

    /// The accent of the chosen palette (completed habits, today, progress).
    static var accent: Color { Palette.current.accentColor }
    /// Text/icon colour on top of the accent.
    static var onAccent: Color { Palette.current.onAccent }

    // Legacy names still used by a few views; mapped onto the Stadion system.
    static var green: Color { accent }
    static var blue: Color { ink }
    static var yellow: Color { accent }
    static func habitColor(_ id: Int) -> Color { accent }
    static func onHabitColor(_ id: Int) -> Color { onAccent }

    /// Rules are hairlines in Stadion (was 3 pt in the brutalist theme).
    static let border: CGFloat = 1
}

// MARK: - Fonts

enum Fonts {
    static let sans = "Inter Tight"
    static let mono = "JetBrains Mono"

    private static var registered = false

    /// Registers the bundled TTFs (no Info.plist entry needed). Call once at launch.
    static func register() {
        guard !registered else { return }
        registered = true
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

extension Font {
    /// Heavy grotesk for titles and big numerals (Inter Tight Black).
    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(Fonts.sans, size: size, relativeTo: style).weight(.black)
    }

    /// Text face (Inter Tight). Kept under the old name so existing call sites keep working.
    static func serif(_ size: CGFloat, weight: Font.Weight = .medium, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(Fonts.sans, size: size, relativeTo: style).weight(weight)
    }

    static func sans(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(Fonts.sans, size: size, relativeTo: style).weight(weight)
    }

    /// Numbers, labels, captions (JetBrains Mono).
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .caption) -> Font {
        .custom(Fonts.mono, size: size, relativeTo: style).weight(weight)
    }
}

// MARK: - Track palettes (user-selectable)

/// Colours for the year track and every heatmap. The user picks one in Settings;
/// its accent tints the whole app.
struct Palette: Identifiable, Hashable {
    let id: String
    let name: String
    /// 4 stops from "a little done" to "everything done" (0 % uses Brand.empty).
    let stops: [UInt32]
    let accent: UInt32
    var accentDark: UInt32? = nil
    /// Lawn-style alternating month stripes on the track.
    var stripedMonths = false

    var accentColor: Color { Brand.dynamic(accent, accentDark ?? accent) }
    var onAccent: Color { Palette.luminance(accent) > 0.55 ? Brand.pureBlack : .white }
    var colors: [Color] { [Brand.empty] + stops.map { Color(hex: $0) } } // swatches

    /// Days are drawn in 7 steps (0, 1/6 … 6/6) so a 4-of-6 day always looks the same.
    static func stepped(_ ratio: Double) -> Double { (min(max(ratio, 0), 1) * 6).rounded() / 6 }

    func hex(for ratio: Double) -> UInt32? {
        let v = Palette.stepped(ratio)
        guard v > 0 else { return nil }
        let x = v * Double(stops.count - 1)
        let i = min(stops.count - 2, Int(x)), t = x - Double(i)
        return Palette.mix(stops[i], stops[i + 1], t)
    }

    func color(for ratio: Double, tracked: Bool = true) -> Color {
        guard tracked, let h = hex(for: ratio) else { return Brand.empty }
        return Color(hex: h)
    }

    func textColor(for ratio: Double) -> Color {
        guard let h = hex(for: ratio) else { return Brand.ink }
        return Palette.luminance(h) > 0.55 ? Brand.pureBlack : .white
    }

    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        func c(_ v: UInt32, _ s: UInt32) -> Double { Double((v >> s) & 0xFF) }
        func m(_ s: UInt32) -> UInt32 { UInt32((c(a, s) + (c(b, s) - c(a, s)) * t).rounded()) << s }
        return m(16) | m(8) | m(0)
    }

    static func luminance(_ h: UInt32) -> Double {
        (0.2126 * Double((h >> 16) & 0xFF) + 0.7152 * Double((h >> 8) & 0xFF) + 0.0722 * Double(h & 0xFF)) / 255
    }

    static let all: [Palette] = [
        Palette(id: "cesped", name: "Césped", stops: [0xD5DBB0, 0x9DB57A, 0x4F7D45, 0x1F4626],
                accent: 0x2F5D34, accentDark: 0x7FA866, stripedMonths: true),
        Palette(id: "tartan", name: "Tartán", stops: [0xE2C2AC, 0xC8735A, 0xA63A24, 0x6E2414],
                accent: 0xA63A24, accentDark: 0xD0664A),
        Palette(id: "stadion", name: "Stadion", stops: [0xC9C5BC, 0x8C887F, 0x46433E, 0x0E0E0E],
                accent: 0xE1251B),
        Palette(id: "focos", name: "Focos", stops: [0x6A4B2C, 0xC27C30, 0xEFB55A, 0xFFE9BD],
                accent: 0xC27C30, accentDark: 0xEFB55A),
        Palette(id: "bosque", name: "Bosque", stops: [0xC7D3C3, 0x7E9F86, 0x3D6C52, 0x173F2C],
                accent: 0x1F5C3F, accentDark: 0x6FA487),
    ]

    static func named(_ id: String) -> Palette {
        all.first { $0.id == id } ?? all[0]
    }

    static var current: Palette {
        named(AppGroup.defaults.string(forKey: "palette") ?? "cesped")
    }
}
