import SwiftUI

/// Direction C "Daylight": a light theme with an electric-blue accent and oversized numbers, plus its dark twin.
struct OhmPalette: Equatable {
    var background: Color
    var surface: Color
    var muted: Color
    var text: Color
    var secondary: Color
    var accent: Color
    var accentSoft: Color
    var onAccent: Color
    var success: Color
    var successSoft: Color
    var warning: Color
    var warningSoft: Color
    var dashed: Color

    static let light = OhmPalette(
        background: Color(hex: 0xF4F5F7),
        surface: Color(hex: 0xFFFFFF),
        muted: Color(hex: 0xE4E7EC),
        text: Color(hex: 0x0E1116),
        secondary: Color(hex: 0x5B6472),
        accent: Color(hex: 0x2F5BFF),
        accentSoft: Color(hex: 0xE9EEFF),
        onAccent: .white,
        success: Color(hex: 0x13683A),
        successSoft: Color(hex: 0xE3F6EA),
        warning: Color(hex: 0x8F4A00),
        warningSoft: Color(hex: 0xFFEFD6),
        dashed: Color(hex: 0xC9CED6)
    )

    static let dark = OhmPalette(
        background: Color(hex: 0x0B0D11),
        surface: Color(hex: 0x171A21),
        muted: Color(hex: 0x262A33),
        text: Color(hex: 0xF4F5F7),
        secondary: Color(hex: 0x9AA3B2),
        accent: Color(hex: 0x6E8BFF),
        accentSoft: Color(hex: 0x1E2747),
        onAccent: Color(hex: 0x0B0D11),
        success: Color(hex: 0x5FD68F),
        successSoft: Color(hex: 0x16301F),
        warning: Color(hex: 0xFFB454),
        warningSoft: Color(hex: 0x33240E),
        dashed: Color(hex: 0x2E333D)
    )
}

extension EnvironmentValues {
    @Entry var palette: OhmPalette = .light
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

// MARK: - Appearance setting

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// Owns the appearance choice and switches it with the circular reveal.
@Observable
final class ThemeController {
    private static let key = "appearance"

    private(set) var appearance: Appearance

    init() {
        appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .system
    }

    /// - Parameter origin: where the reveal starts, in window coordinates (e.g. the tapped button's center).
    func switchTo(_ newValue: Appearance, from origin: CGPoint?, reduceMotion: Bool) {
        guard newValue != appearance else { return }
        ThemeTransition.run(from: origin, reduceMotion: reduceMotion) {
            self.appearance = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.key)
        }
    }
}

/// Applies the palette and tint that match the effective color scheme.
struct ThemedRoot<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: Content

    var body: some View {
        let palette: OhmPalette = scheme == .dark ? .dark : .light
        content
            .environment(\.palette, palette)
            .tint(palette.accent)
    }
}
