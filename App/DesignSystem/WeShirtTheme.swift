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
        case .blue: Color(hex: 0x2965D9)
        case .green: Color(hex: 0x28765D)
        case .purple: Color(hex: 0x7452B0)
        case .system: .accentColor
        }
    }

    public var softSurfaceColor: Color {
        color.opacity(0.14)
    }
}

public enum WeShirtStatusColor {
    public static let idle = Color(hex: 0x22C55E)
    public static let running = Color(hex: 0xF59E0B)
    public static let finishing = Color(hex: 0xE2BD68)
    public static let attention = Color(hex: 0xF97316)
    public static let fault = Color(hex: 0xEF4444)
    public static let unknown = Color(hex: 0x6B7280)
    public static let mentionBadge = Color(hex: 0xD87717)

    public static let staleBannerLightBackground = Color(hex: 0xFFE7A3)
    public static let staleBannerLightForeground = Color(hex: 0x534119)
    public static let staleBannerDarkBackground = Color(hex: 0x534119)
    public static let staleBannerDarkForeground = Color(hex: 0xFFE7A3)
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
        colorScheme == .dark ? Color(hex: 0x12151A) : Color(hex: 0xF5F7FA)
    }

    public static func cardBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: 0x1B2028) : Color(hex: 0xFFFFFF)
    }

    public static func cardBorder(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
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
