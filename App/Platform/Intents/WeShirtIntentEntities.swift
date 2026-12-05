import AppIntents
import Foundation
import WeShirtCore

public enum LaundryMachineKindFilter: String, AppEnum, Sendable {
    case all
    case washer
    case dryer

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "设备类型"

    public static let caseDisplayRepresentations: [LaundryMachineKindFilter: DisplayRepresentation] = [
        .all: "全部",
        .washer: "洗衣机",
        .dryer: "烘干机",
    ]

    public var displayName: String {
        switch self {
        case .all: return "洗衣机和烘干机"
        case .washer: return "洗衣机"
        case .dryer: return "烘干机"
        }
    }

    public func matches(_ kind: MachineKind) -> Bool {
        switch self {
        case .all: return true
        case .washer: return kind == .washer
        case .dryer: return kind == .dryer
        }
    }
}

public enum WeShirtTabDestination: String, AppEnum, Sendable {
    case room3D
    case roomList
    case laundry
    case assistant
    case channels

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "页面"

    public static let caseDisplayRepresentations: [WeShirtTabDestination: DisplayRepresentation] = [
        .room3D: "3D 洗衣房",
        .roomList: "机器列表",
        .laundry: "我的洗衣",
        .assistant: "AI 洗衣助手",
        .channels: "频道",
    ]

    public var displayName: String {
        switch self {
        case .room3D: return "3D 洗衣房"
        case .roomList: return "机器列表"
        case .laundry: return "我的洗衣"
        case .assistant: return "AI 洗衣助手"
        case .channels: return "频道"
        }
    }

    public var appTab: AppTab {
        switch self {
        case .room3D, .roomList: return .room
        case .laundry: return .laundry
        case .assistant: return .assistant
        case .channels: return .channels
        }
    }

    public var preferredRoomViewMode: RoomViewMode? {
        switch self {
        case .room3D: return .room3D
        case .roomList: return .list
        case .laundry, .assistant, .channels: return nil
        }
    }
}

public extension Notification.Name {
    /// Posted on main queue when an App Intent requests navigating to a specific WeShirt tab/view.
    static let weShirtOpenDestination = Notification.Name("com.laoke.weshirt.intent.openDestination")

    /// Posted on main queue when a background App Intent (e.g. ConfirmPickupIntent) mutates laundry tasks.
    static let weShirtTasksDidChange = Notification.Name("com.laoke.weshirt.intent.tasksDidChange")
}

/// Lightweight navigation bridge decoupled from `AppStore` so App Intents can route both
/// warm-foreground sessions (via NotificationCenter) and cold launches (via UserDefaults).
@MainActor
public final class WeShirtIntentNavigationBridge {
    public static let shared = WeShirtIntentNavigationBridge()
    public static let pendingDestinationDefaultsKey = "weshirt.intent.pendingDestination"
    public static let destinationUserInfoKey = "destination"

    public private(set) var pendingDestination: WeShirtTabDestination?

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Self.pendingDestinationDefaultsKey) {
            self.pendingDestination = WeShirtTabDestination(rawValue: raw)
        }
    }

    public func route(to destination: WeShirtTabDestination) {
        pendingDestination = destination
        UserDefaults.standard.set(destination.rawValue, forKey: Self.pendingDestinationDefaultsKey)
        NotificationCenter.default.post(
            name: .weShirtOpenDestination,
            object: nil,
            userInfo: [Self.destinationUserInfoKey: destination.rawValue]
        )
    }

    public func consumePendingDestination() -> WeShirtTabDestination? {
        let resolved: WeShirtTabDestination?
        if let pendingDestination {
            resolved = pendingDestination
        } else if let raw = UserDefaults.standard.string(forKey: Self.pendingDestinationDefaultsKey) {
            resolved = WeShirtTabDestination(rawValue: raw)
        } else {
            resolved = nil
        }
        pendingDestination = nil
        UserDefaults.standard.removeObject(forKey: Self.pendingDestinationDefaultsKey)
        return resolved
    }

    public func notifyTasksDidChange(takenTaskId: String? = nil) {
        var userInfo: [AnyHashable: Any] = [:]
        if let takenTaskId, !takenTaskId.isEmpty {
            userInfo["takenTaskId"] = takenTaskId
        }
        NotificationCenter.default.post(
            name: .weShirtTasksDidChange,
            object: nil,
            userInfo: userInfo.isEmpty ? nil : userInfo
        )
    }
}

/// Shared runtime helpers allowing App Intents to execute directly in background Siri/Shortcuts
/// without requiring a warm `AppStore` instance.
enum WeShirtIntentRuntime {
    static let selectedDormDefaultsKey = "weshirt.selectedDorm"

    static func resolveEndpoint() -> ServiceEndpoint {
        let raw = Bundle.main.object(forInfoDictionaryKey: "WESHIRT_API_ORIGIN") as? String
        return ServiceEndpoint.resolveOrProduction(overrideRaw: raw)
    }

    static func resolveAppGroupIdentifier() -> String {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "WESHIRT_APP_GROUP") as? String,
           !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return configured
        }
        return AppGroupSnapshotStore.appGroupIdentifier
    }

    static func makePublicAPIClient() -> APIClient {
        APIClient(endpoint: resolveEndpoint(), session: .shared, tokenCoordinator: nil)
    }

    static func makeAuthenticatedAPIClient() async -> (client: APIClient, sessionStore: KeychainSessionStore) {
        let sessionStore = KeychainSessionStore()
        let coordinator = TokenRefreshCoordinator(storage: sessionStore)
        let client = APIClient(
            endpoint: resolveEndpoint(),
            session: .shared,
            tokenCoordinator: coordinator
        )
        await coordinator.setExecutor { refreshToken, installationId in
            try await client.refreshMobileToken(
                refreshToken: refreshToken,
                installationId: installationId
            )
        }
        return (client, sessionStore)
    }

    static func resolveDefaultDormCode(explicit: String?) -> String? {
        if let explicit = explicit?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return explicit
        }
        if let saved = UserDefaults.standard.string(forKey: selectedDormDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty {
            return saved
        }
        if let cachedDorm = KeychainSessionStore().readSession()?.cachedProfile?.dormBuilding
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !cachedDorm.isEmpty {
            return cachedDorm
        }
        return nil
    }
}
