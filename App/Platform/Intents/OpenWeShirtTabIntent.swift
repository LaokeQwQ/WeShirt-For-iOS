import AppIntents
import Foundation

/// Opens a specific WeShirt tab/screen (suitable for Siri, Shortcuts, Spotlight, and iPhone Action Button).
public struct OpenWeShirtTabIntent: AppIntent {
    public static let title: LocalizedStringResource = "打开 WeShirt 页面"
    public static let description = IntentDescription("直接打开 WeShirt 的 3D 洗衣房、机器列表、我的洗衣、AI 洗衣助手或频道页面。")
    public static let openAppWhenRun: Bool = true

    @Parameter(title: "目标页面", default: .room3D)
    public var destination: WeShirtTabDestination

    public init() {
        self.destination = .room3D
    }

    public init(destination: WeShirtTabDestination) {
        self.destination = destination
    }

    public static var parameterSummary: some ParameterSummary {
        Summary("打开 WeShirt \(\.$destination)")
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = destination
        await MainActor.run {
            WeShirtIntentNavigationBridge.shared.route(to: target)
        }
        return .result(dialog: IntentDialog(stringLiteral: "正在打开 WeShirt \(target.displayName)"))
    }
}

/// Dedicated zero-parameter shortcut intent for Siri phrase「用 WeShirt 打开洗衣房」.
public struct OpenLaundryRoomIntent: AppIntent {
    public static let title: LocalizedStringResource = "打开洗衣房"
    public static let description = IntentDescription("快速打开 WeShirt 洗衣房页面。")
    public static let openAppWhenRun: Bool = true

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        await MainActor.run {
            WeShirtIntentNavigationBridge.shared.route(to: .room3D)
        }
        return .result(dialog: IntentDialog(stringLiteral: "正在打开 WeShirt 洗衣房"))
    }
}

/// Dedicated zero-parameter shortcut intent for Siri phrase「用 WeShirt 打开洗衣助手」.
public struct OpenAssistantIntent: AppIntent {
    public static let title: LocalizedStringResource = "打开洗衣助手"
    public static let description = IntentDescription("快速打开 WeShirt AI 洗衣助手页面。")
    public static let openAppWhenRun: Bool = true

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        await MainActor.run {
            WeShirtIntentNavigationBridge.shared.route(to: .assistant)
        }
        return .result(dialog: IntentDialog(stringLiteral: "正在打开 WeShirt 洗衣助手"))
    }
}
