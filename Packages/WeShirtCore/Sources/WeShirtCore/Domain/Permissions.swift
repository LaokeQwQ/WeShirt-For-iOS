import Foundation

public enum PermissionResource: String, Codable, CaseIterable, Hashable, Sendable {
    case dashboard
    case machine
    case calibration
    case feedback
    case inspection
    case announcement
    case channel
    case moderation
    case assistant
    case user
    case accessCode = "access_code"
    case audit
    case system
    case building
    case occupancy
    case task
    case social
    case telemetry

    public var displayName: String {
        switch self {
        case .dashboard: return "总览"
        case .machine: return "机器管理"
        case .calibration: return "时长校准"
        case .feedback: return "反馈处理"
        case .inspection: return "巡检记录"
        case .announcement: return "公告发布"
        case .channel: return "频道管理"
        case .moderation: return "内容审核"
        case .assistant: return "AI 助手配置"
        case .user: return "用户权限"
        case .accessCode: return "临时访问码"
        case .audit: return "审计日志"
        case .system: return "系统与推送"
        case .building: return "楼栋配置"
        case .occupancy: return "占用记录"
        case .task: return "任务管理"
        case .social: return "代取与社交"
        case .telemetry: return "监控与遥测"
        }
    }
}

public struct ResourcePermission: Codable, Equatable, Hashable, Sendable {
    public let view: Bool
    public let operate: Bool

    public init(view: Bool = false, operate: Bool = false) {
        self.view = view || operate
        self.operate = operate
    }

    private enum CodingKeys: String, CodingKey {
        case view, operate
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let op = try c.decodeIfPresent(Bool.self, forKey: .operate) ?? false
        let vw = try c.decodeIfPresent(Bool.self, forKey: .view) ?? false
        self.view = vw || op
        self.operate = op
    }
}

public enum UserRole: String, Codable, CaseIterable, Hashable, Sendable {
    case user
    case inspector
    case `operator`
    case admin
    case superAdmin = "super_admin"

    public static func normalize(_ raw: String?) -> UserRole {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return .user
        }
        switch normalized {
        case "super_admin", "superadmin", "owner", "root":
            return .superAdmin
        case "admin":
            return .admin
        case "operator", "maintainer", "ops":
            return .operator
        case "inspector", "patrol":
            return .inspector
        default:
            return .user
        }
    }
}

public struct UserIdentity: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let role: UserRole
    public let dormBuilding: String
    public let scopeBuildings: [String]
    public let permissions: [PermissionResource: ResourcePermission]

    public init(
        id: String,
        role: UserRole = .user,
        dormBuilding: String = "",
        scopeBuildings: [String] = [],
        permissions: [PermissionResource: ResourcePermission] = [:]
    ) {
        self.id = id
        self.role = role
        self.dormBuilding = dormBuilding
        self.scopeBuildings = scopeBuildings
        self.permissions = permissions
    }

    public static func from(
        profile: UserProfile,
        rawPermissions: [String: ResourcePermission] = [:],
        scopeBuildings: [String] = []
    ) -> UserIdentity {
        var mapped: [PermissionResource: ResourcePermission] = [:]
        for (key, value) in rawPermissions {
            if let resource = PermissionResource(rawValue: key) {
                mapped[resource] = value
            }
        }
        return UserIdentity(
            id: profile.id,
            role: UserRole.normalize(profile.role),
            dormBuilding: profile.dormBuilding,
            scopeBuildings: scopeBuildings,
            permissions: mapped
        )
    }
}

public struct AccessPermissions: Equatable, Sendable {
    public let identity: UserIdentity

    public init(identity: UserIdentity) {
        self.identity = identity
    }

    public var isSuperAdmin: Bool {
        identity.role == .superAdmin
    }

    public func canView(_ resource: PermissionResource) -> Bool {
        if isSuperAdmin {
            return true
        }
        if let explicit = identity.permissions[resource] {
            return explicit.view || explicit.operate
        }
        switch identity.role {
        case .superAdmin:
            return true
        case .admin:
            return resource != .accessCode && resource != .system
        case .operator:
            switch resource {
            case .dashboard, .machine, .calibration, .feedback, .inspection, .announcement, .channel, .moderation, .occupancy, .task:
                return true
            default:
                return false
            }
        case .inspector:
            return resource == .inspection || resource == .feedback || resource == .machine
        case .user:
            return false
        }
    }

    public func canOperate(_ resource: PermissionResource) -> Bool {
        if isSuperAdmin {
            return true
        }
        if let explicit = identity.permissions[resource] {
            return explicit.operate
        }
        switch identity.role {
        case .superAdmin:
            return true
        case .admin:
            return resource != .accessCode && resource != .system && resource != .audit
        case .operator:
            switch resource {
            case .machine, .calibration, .feedback, .inspection, .announcement, .channel, .moderation:
                return true
            default:
                return false
            }
        case .inspector:
            return resource == .inspection
        case .user:
            return false
        }
    }

    public func canAccessBuilding(_ buildingCode: String) -> Bool {
        if isSuperAdmin || identity.scopeBuildings.isEmpty {
            return true
        }
        return identity.scopeBuildings.contains(buildingCode)
    }

    public var visibleAdminSections: [PermissionResource] {
        PermissionResource.allCases.filter { canView($0) }
    }

    public var hasAnyAdminAccess: Bool {
        !visibleAdminSections.isEmpty
    }
}
