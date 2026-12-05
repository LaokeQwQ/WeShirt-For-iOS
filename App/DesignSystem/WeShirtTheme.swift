import SwiftUI

public enum AppearanceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

public enum AccentPalette: String, CaseIterable, Identifiable, Codable, Sendable {
    case blue
    case green
    case purple
    case system

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .blue: "海蓝"
        case .green: "青绿"
        case .purple: "暮紫"
        case .system: "系统配色"
        }
    }

    public var color: Color {
        switch self {
        case .blue: Color(hex: 0x2563EB)
        case .green: Color(hex: 0x1F7A5C)
        case .purple: Color(hex: 0x6D4CC2)
        case .system: .accentColor
        }
    }

    public var softSurfaceColor: Color {
        color.opacity(0.12)
    }
}

public enum WeShirtStatusColor {
    public static let idle = Color(hex: 0x16A34A)
    public static let running = Color(hex: 0xD97706)
    public static let finishing = Color(hex: 0xD4A64A)
    public static let attention = Color(hex: 0xEA580C)
    public static let fault = Color(hex: 0xDC2626)
    public static let unknown = Color(hex: 0x6B7280)
    public static let mentionBadge = Color(hex: 0xD87717)

    public static let staleBannerLightBackground = Color(hex: 0xFEF0C7)
    public static let staleBannerLightForeground = Color(hex: 0x5C4310)
    public static let staleBannerDarkBackground = Color(hex: 0x4A3916)
    public static let staleBannerDarkForeground = Color(hex: 0xFCE39D)
}

public struct WeShirtTheme: Equatable, Sendable {
    public var appearance: AppearanceMode
    public var palette: AccentPalette

    public init(appearance: AppearanceMode = .system, palette: AccentPalette = .blue) {
        self.appearance = appearance
        self.palette = palette
    }

    public var accent: Color { palette.color }
    public var accentSoftSurface: Color { palette.softSurfaceColor }

    public static func surfaceBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: 0x0F1216) : Color(hex: 0xF3F5F8)
    }

    public static func cardBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: 0x181D25) : Color(hex: 0xFFFFFF)
    }

    public static func cardBorder(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
    }

    public static func cardShadow(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.clear : Color.black.opacity(0.04)
    }

    public static func staleBannerBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? WeShirtStatusColor.staleBannerDarkBackground
            : WeShirtStatusColor.staleBannerLightBackground
    }

    public static func staleBannerForeground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? WeShirtStatusColor.staleBannerDarkForeground
            : WeShirtStatusColor.staleBannerLightForeground
    }
}

private struct WeShirtThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue = WeShirtTheme()
}

public extension EnvironmentValues {
    var weShirtTheme: WeShirtTheme {
        get { self[WeShirtThemeEnvironmentKey.self] }
        set { self[WeShirtThemeEnvironmentKey.self] = newValue }
    }
}

public extension View {
    func weShirtTheme(_ theme: WeShirtTheme) -> some View {
        self
            .environment(\.weShirtTheme, theme)
            .tint(theme.accent)
            .preferredColorScheme(theme.appearance.preferredColorScheme)
    }
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
