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

enum Brand {
    /// Light/dark adaptive color. Dark mode is "true black": black paper, cream ink.
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
    }

    static let paper = dynamic(0xF5F5F0, 0x000000)
    /// Borders, hard shadows, primary text. Cream in dark mode.
    static let ink = dynamic(0x000000, 0xF5F5F0)
    static let card = dynamic(0xFFFFFF, 0x141414)
    static let empty = dynamic(0xE8E8E3, 0x232323)
    static let skipped = dynamic(0xE5E7EB, 0x2C2C2C)
    static let skippedStrong = dynamic(0xB8BCC4, 0x4A4A4A)
    /// Always black regardless of mode (contrast on bright fills like yellow).
    static let pureBlack = Color(hex: 0x000000)
    static let blue = Color(hex: 0x0033FF)
    static let yellow = Color(hex: 0xFFCC00)
    static let red = Color(hex: 0xFF2A00)
    static let green = Color(hex: 0x00592D)
    static let muted = Color(hex: 0x6B7280)

    /// Completed-habit fill, cycling by habit id like the web app.
    static func habitColor(_ id: Int) -> Color {
        [blue, yellow, red, green][abs(id) % 4]
    }

    /// Yellow is the only fill that needs dark text.
    static func onHabitColor(_ id: Int) -> Color {
        abs(id) % 4 == 1 ? pureBlack : .white
    }

    static let border: CGFloat = 3
}

// MARK: - Fonts

enum Fonts {
    static let displayName = "ArchivoBlack-Regular"
    static let serifName = "CormorantGaramond-Italic"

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
    /// Heavy uppercase display face (Archivo Black).
    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(Fonts.displayName, size: size, relativeTo: style)
    }

    /// Elegant italic serif (Cormorant Garamond).
    static func serif(_ size: CGFloat, weight: Font.Weight = .semibold, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(Fonts.serifName, size: size, relativeTo: style).weight(weight)
    }
}

// MARK: - Heatmap palettes

struct Palette: Identifiable, Hashable {
    let id: String
    let name: String
    /// [empty, ≤33 %, ≤66 %, <100 %, 100 %]
    let colors: [Color]

    /// Levels (1–4) whose fill is light enough to need black text.
    var darkTextLevels: Set<Int> = []

    static func level(for ratio: Double) -> Int {
        if ratio <= 0 { return 0 }
        if ratio <= 0.33 { return 1 }
        if ratio <= 0.66 { return 2 }
        if ratio < 1 { return 3 }
        return 4
    }

    func color(for ratio: Double, tracked: Bool = true) -> Color {
        tracked ? colors[Palette.level(for: ratio)] : colors[0]
    }

    func textColor(for ratio: Double) -> Color {
        let l = Palette.level(for: ratio)
        if l == 0 { return Brand.ink }
        return darkTextLevels.contains(l) ? Brand.pureBlack : .white
    }

    static let all: [Palette] = [
        Palette(id: "traffic", name: "Traffic Light",
                colors: [Brand.empty, Brand.red, Brand.yellow, Color(hex: 0x4ADE80), Brand.green], darkTextLevels: [2, 3]),
        Palette(id: "original", name: "Original",
                colors: [Brand.empty, Brand.red, Brand.yellow, Brand.blue, Brand.green], darkTextLevels: [2]),
        Palette(id: "ocean", name: "Ocean",
                colors: [Brand.empty, Color(hex: 0x93C5FD), Color(hex: 0x3B82F6), Color(hex: 0x1D4ED8), Color(hex: 0x1E3A8A)], darkTextLevels: [1]),
        Palette(id: "monochrome", name: "Monochrome",
                colors: [Brand.empty, Color(hex: 0xD1D5DB), Color(hex: 0x6B7280), Color(hex: 0x374151), Brand.ink], darkTextLevels: [1]),
        Palette(id: "sunset", name: "Sunset",
                colors: [Brand.empty, Color(hex: 0xFDE047), Color(hex: 0xFB923C), Color(hex: 0xEF4444), Color(hex: 0x6B21A8)], darkTextLevels: [1, 2]),
    ]

    static func named(_ id: String) -> Palette {
        all.first { $0.id == id } ?? all[0]
    }

    static var current: Palette {
        named(AppGroup.defaults.string(forKey: "palette") ?? "traffic")
    }
}
