import Foundation
import Observation
import SwiftUI
import WeShirtCore

public enum AppTab: Int, CaseIterable, Hashable, Identifiable, Sendable {
    case room = 0
    case laundry = 1
    case assistant = 2
    case channels = 3
    case settings = 4

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .room: return "洗衣房"
        case .laundry: return "我的洗衣"
        case .assistant: return "AI 助手"
        case .channels: return "频道"
        case .settings: return "我的"
        }
    }

    /// Balanced outline SF Symbols of uniform optical weight; iOS 18+/26 handles active highlight cleanly.
    public var systemImage: String {
        switch self {
        case .room: return "washer"
        case .laundry: return "tshirt"
        case .assistant: return "sparkles"
        case .channels: return "bubble.left.and.bubble.right"
        case .settings: return "person.crop.circle"
        }
    }
}

public enum RoomViewMode: String, CaseIterable, Hashable, Codable, Sendable {
    case room3D
    case list

    public var displayName: String {
        switch self {
        case .room3D: return "3D 洗衣房"
        case .list: return "机器列表"
        }
    }
}

public enum MachineListLayoutMode: String, CaseIterable, Hashable, Codable, Sendable {
    case list
    case cards

    public var displayName: String {
        switch self {
        case .list: return "列表"
        case .cards: return "卡片"
        }
    }
}

public enum RoomQualityPreference: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case auto
    case high
    case smooth
    case battery

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "自动适应"
        case .high: return "高画质（120 帧）"
        case .smooth: return "均衡流畅（60 帧）"
        case .battery: return "省电模式（30 帧）"
        }
    }
}

public struct AppInviteTicket: Identifiable, Equatable, Sendable {
    public let id: String
    public var ticket: String { id }

    public init(ticket: String) {
        self.id = ticket
    }
}

/// Persists appearance, 4-color accent palette, and 3D performance preferences
/// and mirrors theme changes into the App Group snapshot for WidgetKit.
@Observable
@MainActor
public final class WeShirtThemeStore {
    private static let appearanceKey = "weshirt.theme.appearance"
    private static let paletteKey = "weshirt.theme.palette"
    private static let roomQualityKey = "weshirt.theme.roomQuality"

    private let defaults: UserDefaults

    public var appearance: AppearanceMode {
        didSet {
            guard appearance != oldValue else { return }
            defaults.set(appearance.rawValue, forKey: Self.appearanceKey)
            onThemeChanged?()
        }
    }

    public var palette: AccentPalette {
        didSet {
            guard palette != oldValue else { return }
            defaults.set(palette.rawValue, forKey: Self.paletteKey)
            onThemeChanged?()
        }
    }

    public var roomQuality: RoomQualityPreference {
        didSet {
            guard roomQuality != oldValue else { return }
            defaults.set(roomQuality.rawValue, forKey: Self.roomQualityKey)
        }
    }

    @ObservationIgnored
    public var onThemeChanged: (() -> Void)?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let rawAppearance = defaults.string(forKey: Self.appearanceKey)
        let rawPalette = defaults.string(forKey: Self.paletteKey)
        let rawQuality = defaults.string(forKey: Self.roomQualityKey)

        self.appearance = rawAppearance.flatMap(AppearanceMode.init(rawValue:)) ?? .system
        self.palette = rawPalette.flatMap(AccentPalette.init(rawValue:)) ?? .blue
        self.roomQuality = rawQuality.flatMap(RoomQualityPreference.init(rawValue:)) ?? .auto
    }

    public var theme: WeShirtTheme {
        WeShirtTheme(appearance: appearance, palette: palette)
    }

    public var widgetThemePreference: WidgetThemePreference {
        WidgetThemePreference(
            appearance: WeShirtAppearance.normalize(appearance.rawValue),
            palette: WeShirtPalette.normalize(palette.rawValue),
            highContrast: false
        )
    }
}
