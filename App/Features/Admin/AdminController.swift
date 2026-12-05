import Foundation
import Observation
import WeShirtCore

public enum AdminPanelGroup: String, CaseIterable, Identifiable, Sendable {
    case daily
    case operations
    case system
    case superAdmin

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .daily: return "日常管理"
        case .operations: return "运营与治理"
        case .system: return "系统与 AI"
        case .superAdmin: return "总管专属"
        }
    }
}

public enum AdminPanelSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    // 12 regular panels
    case dashboard
    case users
    case machines
    case machineTime
    case messages
    case operations
    case announcements
    case site
    case telemetry
    case audits
    case assistant
    case system
    // 2 super-admin panels
    case permissions
    case accessCodes

    public var id: String { rawValue }

    public var group: AdminPanelGroup {
        switch self {
        case .dashboard, .users, .machines, .machineTime, .messages:
            return .daily
        case .operations, .announcements, .site, .telemetry, .audits:
            return .operations
        case .assistant, .system:
            return .system
        case .permissions, .accessCodes:
            return .superAdmin
        }
    }

    public var title: String {
        switch self {
        case .dashboard: return "总览与同步"
        case .users: return "用户管理"
        case .machines: return "机器与反馈"
        case .machineTime: return "时长校准"
        case .messages: return "社区与禁言"
        case .operations: return "运营与推送"
        case .announcements: return "公告管理"
        case .site: return "站点与楼栋"
        case .telemetry: return "监控遥测"
        case .audits: return "审计与留证"
        case .assistant: return "AI 助手配置"
        case .system: return "系统与账号池"
        case .permissions: return "成员权限"
        case .accessCodes: return "临时访问码"
        }
    }

    public var subtitle: String {
        switch self {
        case .dashboard: return "服务健康、自检与手动同步"
        case .users: return "检索、批量维护与脱敏导出"
        case .machines: return "机位映射、清除占用排队与反馈处理"
        case .machineTime: return "手动偏移、自动校准与重置学习"
        case .messages: return "消息清理、举报处理与禁言管理"
        case .operations: return "整点播报、告警确认与推送检测"
        case .announcements: return "发布、编辑与版本锁控制"
        case .site: return "站点信息、楼栋列表与楼栋分组"
        case .telemetry: return "接口延迟、错误与 3D 性能统计"
        case .audits: return "审计日志导出与催取留证照片"
        case .assistant: return "模型接入、探测与频控配置"
        case .system: return "上游状态、海尔诊断与账号池"
        case .permissions: return "18 项资源权限与楼栋范围"
        case .accessCodes: return "签发与吊销 12 至 720 小时临时码"
        }
    }

    public var systemImage: String {
        switch self {
        case .dashboard: return "gauge.with.dots.needle.33percent"
        case .users: return "person.3"
        case .machines: return "washer"
        case .machineTime: return "clock.badge.checkmark"
        case .messages: return "bubble.left.and.exclamationmark.bubble.right"
        case .operations: return "bell.badge"
        case .announcements: return "megaphone"
        case .site: return "building.2"
        case .telemetry: return "chart.xyaxis.line"
        case .audits: return "doc.text.magnifyingglass"
        case .assistant: return "cpu"
        case .system: return "server.rack"
        case .permissions: return "checkmark.shield"
        case .accessCodes: return "key.horizontal"
        }
    }

    public var isSuperAdminOnly: Bool {
        self == .permissions || self == .accessCodes
    }

    /// Server camelCase resource key returned by `GET /api/user/permissions`.
    public var serverPermissionKey: String {
        switch self {
        case .dashboard: return "adminDashboard"
        case .users: return "adminUsers"
        case .machines, .machineTime: return "adminMachines"
        case .messages: return "adminMessages"
        case .operations: return "adminOperations"
        case .announcements: return "adminAnnouncements"
        case .site: return "adminSite"
        case .telemetry: return "adminTelemetry"
        case .audits: return "adminAudit"
        case .assistant: return "adminAssistant"
        case .system, .permissions, .accessCodes: return "adminSystem"
        }
    }

    /// Fallback `WeShirtCore.PermissionResource` key.
    public var coreResource: PermissionResource {
        switch self {
        case .dashboard: return .dashboard
        case .users: return .user
        case .machines: return .machine
        case .machineTime: return .calibration
        case .messages: return .moderation
        case .operations: return .system
        case .announcements: return .announcement
        case .site: return .building
        case .telemetry: return .telemetry
        case .audits: return .audit
        case .assistant: return .assistant
        case .system: return .system
        case .permissions: return .user
        case .accessCodes: return .accessCode
        }
    }
}

public struct AdminResourceAccess: Equatable, Sendable {
    public let view: Bool
    public let operate: Bool
    public let viewBuildings: [String]?
    public let operateBuildings: [String]?

    public init(
        view: Bool = false,
        operate: Bool = false,
        viewBuildings: [String]? = nil,
        operateBuildings: [String]? = nil
    ) {
        self.view = view || operate
        self.operate = operate
        self.viewBuildings = viewBuildings
        self.operateBuildings = operateBuildings
    }
}

public struct AdminErrorState: Equatable, Sendable {
    public let message: String
    public let statusCode: Int
    public let eventId: String
}

/// Strictly memory-only controller for all 12 regular + 2 super-admin panels.
/// Never writes admin payloads or temporary `wac1.*` tokens to disk or `UserDefaults`.
@Observable
@MainActor
public final class AdminController {
    private let apiClient: APIClient

    // Isolated temporary admin token (`X-Admin-Token`), never mixed with DingTalk Bearer session.
    public private(set) var adminToken: String?
    public private(set) var sessionInfo: AdminSessionResponse?

    // Resolved permissions from `/api/user/permissions` (either Bearer or X-Admin-Token).
    public private(set) var identityRole: String = "user"
    public private(set) var identityLabel: String = ""
    public private(set) var identityBuildings: [String] = []
    public private(set) var adminVisible: Bool = false
    public private(set) var serverResources: [String: AdminResourceAccess] = [:]
    private var fallbackAccess: AccessPermissions?

    // Ephemeral UI status & error state
    public var isLoading: Bool = false
    public var isMutating: Bool = false
    public var statusMessage: String?
    public var errorState: AdminErrorState?

    // Strictly in-memory panel payloads
    public private(set) var dashboardData: JSONValue?
    public private(set) var selfCheckData: JSONValue?
    public private(set) var usersPayload: JSONValue?
    public private(set) var selectedUserDetail: JSONValue?
    public private(set) var machinesPayload: JSONValue?
    public private(set) var machineFeedbackPayload: JSONValue?
    public private(set) var machineTimePayload: JSONValue?
    public private(set) var messagesPayload: JSONValue?
    public private(set) var communityReportsPayload: JSONValue?
    public private(set) var mutesPayload: JSONValue?
    public private(set) var operationsPayload: JSONValue?
    public private(set) var notifyCheckPayload: JSONValue?
    public private(set) var announcementsPayload: JSONValue?
    public private(set) var sitePayload: JSONValue?
    public private(set) var buildingGroupsPayload: JSONValue?
    public private(set) var telemetryPayload: JSONValue?
    public private(set) var auditLogsPayload: JSONValue?
    public private(set) var urgeAuditsPayload: JSONValue?
    public private(set) var urgePhotoDataURL: String?
    public private(set) var assistantPayload: JSONValue?
    public private(set) var discoveredModels: [String] = []
    public private(set) var upstreamInfoPayload: JSONValue?
    public private(set) var haierDiagPayload: JSONValue?
    public private(set) var upstreamAccountsPayload: JSONValue?
    public private(set) var permissionsDirectoryPayload: JSONValue?
    public private(set) var accessCodes: [AdminAccessCode] = []
    public var newlyCreatedAccessCode: AdminAccessCodeCreated?

    // Temp CSV files created for ShareLink; deleted immediately in `clearAll()`.
    private var temporaryExportURLs: [URL] = []

    public init(apiClient: APIClient, fallbackAccess: AccessPermissions? = nil) {
        self.apiClient = apiClient
        self.fallbackAccess = fallbackAccess
    }

    public func updateFallbackAccess(_ access: AccessPermissions?) {
        self.fallbackAccess = access
    }

    public var isUsingTempAccessCode: Bool {
        adminToken != nil
    }

    public var isSuperAdmin: Bool {
        let normalized = identityRole.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "super" || normalized == "super_admin" || normalized == "superadmin" {
            return true
        }
        if let sessionRole = sessionInfo?.role?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           sessionRole == "super" || sessionRole == "super_admin" {
            return true
        }
        return fallbackAccess?.isSuperAdmin == true
    }

    public func canView(_ section: AdminPanelSection) -> Bool {
        if isSuperAdmin { return true }
        if section.isSuperAdminOnly { return false }
        if let explicit = serverResources[section.serverPermissionKey] {
            return explicit.view || explicit.operate
        }
        if let fallbackAccess {
            return fallbackAccess.canView(section.coreResource)
        }
        return false
    }

    public func canOperate(_ section: AdminPanelSection) -> Bool {
        if isSuperAdmin { return true }
        if section.isSuperAdminOnly { return false }
        if let explicit = serverResources[section.serverPermissionKey] {
            return explicit.operate
        }
        if let fallbackAccess {
            return fallbackAccess.canOperate(section.coreResource)
        }
        return false
    }

    public func visibleSections(in group: AdminPanelGroup) -> [AdminPanelSection] {
        AdminPanelSection.allCases.filter { $0.group == group && canView($0) }
    }

    public var hasAnyVisibleSection: Bool {
        AdminPanelSection.allCases.contains { canView($0) }
    }

    /// Wipes every in-memory admin payload, temporary access token, and exported CSV temp file.
    public func clearAll() {
        adminToken = nil
        sessionInfo = nil
        identityRole = "user"
        identityLabel = ""
        identityBuildings = []
        adminVisible = false
        serverResources = [:]
        statusMessage = nil
        errorState = nil
        dashboardData = nil
        selfCheckData = nil
        usersPayload = nil
        selectedUserDetail = nil
        machinesPayload = nil
        machineFeedbackPayload = nil
        machineTimePayload = nil
        messagesPayload = nil
        communityReportsPayload = nil
        mutesPayload = nil
        operationsPayload = nil
        notifyCheckPayload = nil
        announcementsPayload = nil
        sitePayload = nil
        buildingGroupsPayload = nil
        telemetryPayload = nil
        auditLogsPayload = nil
        urgeAuditsPayload = nil
        urgePhotoDataURL = nil
        assistantPayload = nil
        discoveredModels = []
        upstreamInfoPayload = nil
        haierDiagPayload = nil
        upstreamAccountsPayload = nil
        permissionsDirectoryPayload = nil
        accessCodes = []
        newlyCreatedAccessCode = nil

        for url in temporaryExportURLs {
            try? FileManager.default.removeItem(at: url)
        }
        temporaryExportURLs.removeAll()
    }

    public func clearBanner() {
        errorState = nil
        statusMessage = nil
    }

    // MARK: - Auth & Permissions

    private var activeAuthMode: RequestAuthMode {
        if let adminToken, !adminToken.isEmpty {
            return .adminToken(adminToken)
        }
        return .bearer
    }

    private func makeOptions(
        allow401RefreshRetry: Bool = false,
        idempotencyKey: String? = nil,
        timeoutSeconds: TimeInterval = 25,
        extraHeaders: [String: String] = [:]
    ) -> RequestOptions {
        RequestOptions(
            authMode: activeAuthMode,
            allow401RefreshRetry: allow401RefreshRetry && adminToken == nil,
            idempotencyKey: idempotencyKey,
            timeoutSeconds: timeoutSeconds,
            extraHeaders: extraHeaders
        )
    }

    public func loadPermissions() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let raw: JSONValue = try await apiClient.sendJSON(
                method: .get,
                path: "/api/user/permissions",
                options: makeOptions(allow401RefreshRetry: true)
            )
            applyPermissionsPayload(raw)
            errorState = nil
        } catch {
            recordError(error)
        }
    }

    public func loginWithAccessCode(_ rawCode: String) async -> Bool {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorState = AdminErrorState(
                message: "请输入临时访问码",
                statusCode: 400,
                eventId: APIError.generateClientEventId()
            )
            return false
        }
        isMutating = true
        defer { isMutating = false }
        do {
            let response = try await apiClient.loginAdmin(token: trimmed)
            let tokenToUse = (response.session?.isEmpty == false) ? response.session! : trimmed
            self.adminToken = tokenToUse
            self.sessionInfo = response
            self.statusMessage = "已通过临时访问码进入后台"
            self.errorState = nil
            await loadPermissions()
            return true
        } catch {
            recordError(error)
            return false
        }
    }

    public func logoutTempAdminSession() async {
        guard let token = adminToken else { return }
        isMutating = true
        defer { isMutating = false }
        try? await apiClient.logoutAdmin(adminToken: token)
        clearAll()
        statusMessage = "已退出临时后台会话"
        await loadPermissions()
    }

    private func applyPermissionsPayload(_ raw: JSONValue) {
        if let identity = raw["identity"] {
            identityRole = identity["role"]?.stringValue ?? "user"
            identityLabel = identity["label"]?.stringValue ?? ""
            identityBuildings = identity["buildings"]?.arrayValue?.compactMap(\.stringValue) ?? []
        }
        adminVisible = raw["adminVisible"]?.boolValue ?? false

        var parsed: [String: AdminResourceAccess] = [:]
        if let perms = raw["permissions"]?.objectValue {
            for (key, value) in perms {
                let view = value["view"]?.boolValue ?? false
                let operate = value["operate"]?.boolValue ?? false
                let viewBuildings = value["viewBuildings"]?.arrayValue?.compactMap(\.stringValue)
                let operateBuildings = value["operateBuildings"]?.arrayValue?.compactMap(\.stringValue)
                parsed[key] = AdminResourceAccess(
                    view: view,
                    operate: operate,
                    viewBuildings: viewBuildings,
                    operateBuildings: operateBuildings
                )
            }
        }
        serverResources = parsed
    }

    // MARK: - 1. Dashboard & Sync

    public func loadDashboard() async {
        await runLoad {
            self.dashboardData = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/status",
                adminToken: self.adminToken
            )
        }
    }

    public func runSelfCheck() async {
        await runMutation(successMessage: "系统自检已完成") {
            self.selfCheckData = try await self.apiClient.postAdminAction(
                path: "/api/admin/self-check",
                adminToken: self.adminToken
            )
        }
    }

    public func triggerManualSync() async {
        await runMutation(successMessage: "已触发一次设备数据同步") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/cron/sync",
                adminToken: self.adminToken
            )
            self.dashboardData = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/status",
                adminToken: self.adminToken
            )
        }
    }

    // MARK: - 2. Users

    public func loadUsers(query: String = "", dorm: String = "") async {
        var items: [URLQueryItem] = []
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            items.append(URLQueryItem(name: "q", value: trimmedQuery))
        }
        if !dorm.isEmpty {
            items.append(URLQueryItem(name: "dorm", value: dorm))
        }
        await runLoad {
            self.usersPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/users",
                queryItems: items,
                adminToken: self.adminToken
            )
        }
    }

    public func loadUserDetail(userId: String, includePhone: Bool) async {
        let items = includePhone ? [URLQueryItem(name: "phone", value: "1")] : []
        await runLoad {
            self.selectedUserDetail = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/user/\(userId)",
                queryItems: items,
                adminToken: self.adminToken
            )
        }
    }

    public func clearSelectedUserDetail() {
        selectedUserDetail = nil
    }

    public func updateUser(userId: String, nick: String?, dormBuilding: String?, notifyOn: Bool?) async -> Bool {
        var payload: [String: JSONValue] = [:]
        if let nick { payload["nick"] = .string(nick) }
        if let dormBuilding { payload["dormBuilding"] = .string(dormBuilding) }
        if let notifyOn { payload["notifyOn"] = .bool(notifyOn) }
        return await runMutationBool(successMessage: "用户资料已更新") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/user/\(userId)",
                body: payload,
                adminToken: self.adminToken
            )
        }
    }

    public func deleteUser(userId: String, force: Bool) async -> Bool {
        return await runMutationBool(successMessage: "用户已删除") {
            let path = force ? "/api/admin/users/\(userId)" : "/api/admin/user/\(userId)"
            let items = force ? [URLQueryItem(name: "force", value: "1")] : []
            try await self.apiClient.sendVoid(
                method: .delete,
                path: path,
                queryItems: items,
                options: self.makeOptions()
            )
        }
    }

    public func batchUpdateUsers(ids: [String], action: String, dorm: String? = nil, notifyOn: Bool? = nil) async -> Bool {
        let limitedIds = Array(ids.prefix(50))
        guard !limitedIds.isEmpty else { return false }
        var payload: [String: JSONValue] = [
            "ids": .array(limitedIds.map { .string($0) }),
            "action": .string(action),
            "confirmed": .bool(true),
        ]
        if let dorm { payload["dormBuilding"] = .string(dorm) }
        if let notifyOn { payload["notifyOn"] = .bool(notifyOn) }
        return await runMutationBool(successMessage: "批量操作已完成（共 \(limitedIds.count) 人）") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/users/batch",
                body: payload,
                adminToken: self.adminToken
            )
        }
    }

    public func exportUsersCSV() async -> URL? {
        await exportCSV(path: "/api/admin/users.csv", filenamePrefix: "weshirt-users")
    }

    public func backfillDingProfile() async {
        await runMutation(successMessage: "已触发钉钉资料补全") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/backfill-ding-profile",
                adminToken: self.adminToken
            )
        }
    }

    // MARK: - 3. Machines & Feedback

    public func loadMachines(dorm: String) async {
        let items = dorm.isEmpty ? [] : [URLQueryItem(name: "dorm", value: dorm)]
        await runLoad {
            self.machinesPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/machines",
                queryItems: items,
                adminToken: self.adminToken
            )
        }
    }

    public func updateMachineMapping(dorm: String, machineId: String, slot: String) async -> Bool {
        let payload: [String: JSONValue] = [
            "dorm": .string(dorm),
            "machineId": .string(machineId),
            "slot": .string(slot.trimmingCharacters(in: .whitespacesAndNewlines)),
        ]
        return await runMutationBool(successMessage: "机位映射已保存") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/mapping",
                body: payload,
                adminToken: self.adminToken
            )
        }
    }

    public func clearMachineOccupancy(machineId: String) async {
        await runMutation(successMessage: "已清除机器占用状态") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/machine/\(machineId)/clear-occupancy",
                adminToken: self.adminToken
            )
        }
    }

    public func clearMachineQueue(machineId: String) async {
        await runMutation(successMessage: "已清空机器排队队列") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/machine/\(machineId)/clear-queue",
                adminToken: self.adminToken
            )
        }
    }

    public func loadMachineFeedback() async {
        await runLoad {
            self.machineFeedbackPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/machine-feedback",
                adminToken: self.adminToken
            )
        }
    }

    public func handleMachineFeedback(id: String, status: String, note: String) async -> Bool {
        let payload: [String: JSONValue] = [
            "status": .string(status),
            "note": .string(note.trimmingCharacters(in: .whitespacesAndNewlines)),
        ]
        return await runMutationBool(successMessage: "反馈状态已更新") {
            let _: JSONValue = try await self.apiClient.sendJSON(
                method: .patch,
                path: "/api/admin/machine-feedback/\(id)",
                body: payload,
                options: self.makeOptions()
            )
        }
    }

    // MARK: - 4. Machine Time Calibration

    public func loadMachineTimeCalibration(dorm: String) async {
        let items = dorm.isEmpty ? [] : [URLQueryItem(name: "dorm", value: dorm)]
        await runLoad {
            self.machineTimePayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/machine-time-calibration",
                queryItems: items,
                adminToken: self.adminToken
            )
        }
    }

    public func updateMachineTimeCalibration(
        machineId: String,
        offsetMinutes: Int?,
        autoEnabled: Bool?,
        resetLearning: Bool = false
    ) async -> Bool {
        var payload: [String: JSONValue] = [:]
        if let offsetMinutes {
            payload["offsetMinutes"] = .int(min(max(offsetMinutes, -120), 120))
        }
        if let autoEnabled {
            payload["autoEnabled"] = .bool(autoEnabled)
        }
        if resetLearning {
            payload["resetLearning"] = .bool(true)
        }
        return await runMutationBool(successMessage: resetLearning ? "学习记录已重置" : "时长校准已保存") {
            let _: JSONValue = try await self.apiClient.sendJSON(
                method: .patch,
                path: "/api/admin/machine-time-calibration/\(machineId)",
                body: payload,
                options: self.makeOptions()
            )
        }
    }

    // MARK: - 5. Messages, Community Reports & Mutes

    public func loadAdminMessages(channel: String = "") async {
        let items = channel.isEmpty ? [] : [URLQueryItem(name: "channel", value: channel)]
        await runLoad {
            self.messagesPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/messages",
                queryItems: items,
                adminToken: self.adminToken
            )
        }
    }

    public func deleteAdminMessage(id: String) async {
        await runMutation(successMessage: "消息已删除") {
            try await self.apiClient.sendVoid(
                method: .delete,
                path: "/api/admin/message/\(id)",
                options: self.makeOptions()
            )
        }
    }

    public func loadCommunityReports() async {
        await runLoad {
            self.communityReportsPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/community-reports",
                adminToken: self.adminToken
            )
        }
    }

    public func resolveCommunityReport(id: String, status: String, note: String = "") async {
        let payload: [String: JSONValue] = [
            "status": .string(status),
            "note": .string(note),
        ]
        await runMutation(successMessage: "举报工单已更新") {
            let _: JSONValue = try await self.apiClient.sendJSON(
                method: .patch,
                path: "/api/admin/community-reports/\(id)",
                body: payload,
                options: self.makeOptions()
            )
        }
    }

    public func loadMutes() async {
        await runLoad {
            self.mutesPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/moderation/mutes",
                adminToken: self.adminToken
            )
        }
    }

    public func createMute(userId: String, hours: Int?, reason: String) async -> Bool {
        var payload: [String: JSONValue] = [
            "userId": .string(userId.trimmingCharacters(in: .whitespacesAndNewlines)),
            "reason": .string(reason.trimmingCharacters(in: .whitespacesAndNewlines)),
        ]
        if let hours {
            payload["durationHours"] = .int(hours)
        } else {
            payload["permanent"] = .bool(true)
        }
        return await runMutationBool(successMessage: "禁言已生效") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/moderation/mutes",
                body: payload,
                adminToken: self.adminToken
            )
        }
    }

    public func removeMute(userId: String) async {
        await runMutation(successMessage: "已解除禁言") {
            try await self.apiClient.sendVoid(
                method: .delete,
                path: "/api/moderation/mutes/\(userId)",
                options: self.makeOptions()
            )
        }
    }

    // MARK: - 6. Operations & Push Diagnostics

    public func loadOperations() async {
        await runLoad {
            self.operationsPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/operations",
                adminToken: self.adminToken
            )
        }
    }

    public func updateOperations(_ patch: [String: JSONValue]) async {
        await runMutation(successMessage: "运营配置已保存") {
            self.operationsPayload = try await self.apiClient.sendJSON(
                method: .patch,
                path: "/api/admin/operations",
                body: patch,
                options: self.makeOptions()
            )
        }
    }

    public func acknowledgeAlert(id: String) async {
        let payload: [String: JSONValue] = ["status": .string("resolved")]
        await runMutation(successMessage: "告警已确认") {
            let _: JSONValue = try await self.apiClient.sendJSON(
                method: .patch,
                path: "/api/admin/operations/alerts/\(id)",
                body: payload,
                options: self.makeOptions()
            )
        }
    }

    public func runNotifyCheck() async {
        await runLoad {
            self.notifyCheckPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/notify-check",
                adminToken: self.adminToken
            )
        }
    }

    public func sendAdminNotifyTest() async {
        await runMutation(successMessage: "已发送管理员测试通知") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/notify-test",
                adminToken: self.adminToken
            )
        }
    }

    public func resetCallbackStats() async {
        await runMutation(successMessage: "回调统计已重置") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/reset-callback-stats",
                adminToken: self.adminToken
            )
        }
    }

    // MARK: - 7. Announcements

    public func loadAdminAnnouncements() async {
        await runLoad {
            self.announcementsPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/announcements",
                adminToken: self.adminToken
            )
        }
    }

    public func saveAnnouncement(
        id: String?,
        title: String,
        markdown: String,
        version: Int?,
        enabled: Bool,
        dorms: [String]
    ) async -> Bool {
        var payload: [String: JSONValue] = [
            "title": .string(title.trimmingCharacters(in: .whitespacesAndNewlines)),
            "markdown": .string(markdown),
            "enabled": .bool(enabled),
            "dorms": .array(dorms.map { .string($0) }),
        ]
        if let id, !id.isEmpty {
            payload["id"] = .string(id)
        }
        if let version {
            payload["version"] = .int(version)
        }
        return await runMutationBool(successMessage: "公告已保存") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/announcements",
                body: payload,
                adminToken: self.adminToken
            )
        }
    }

    public func deleteAnnouncement(id: String) async {
        await runMutation(successMessage: "公告已删除") {
            try await self.apiClient.sendVoid(
                method: .delete,
                path: "/api/admin/announcements/\(id)",
                options: self.makeOptions()
            )
        }
    }

    // MARK: - 8. Site & Building Groups

    public func loadSiteSettings() async {
        await runLoad {
            self.sitePayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/site",
                adminToken: self.adminToken
            )
            self.buildingGroupsPayload = try? await self.apiClient.fetchAdminSection(
                path: "/api/admin/building-groups",
                adminToken: self.adminToken
            )
        }
    }

    public func updateSiteSettings(_ patch: [String: JSONValue]) async -> Bool {
        return await runMutationBool(successMessage: "站点配置已保存") {
            self.sitePayload = try await self.apiClient.sendJSON(
                method: .patch,
                path: "/api/admin/site",
                body: patch,
                options: self.makeOptions()
            )
        }
    }

    public func updateBuildingGroups(_ patch: [String: JSONValue]) async -> Bool {
        return await runMutationBool(successMessage: "楼栋分组已保存") {
            self.buildingGroupsPayload = try await self.apiClient.sendJSON(
                method: .patch,
                path: "/api/admin/building-groups",
                body: patch,
                options: self.makeOptions()
            )
        }
    }

    // MARK: - 9. Telemetry

    public func loadTelemetry() async {
        await runLoad {
            self.telemetryPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/telemetry",
                adminToken: self.adminToken
            )
        }
    }

    // MARK: - 10. Audits & Urge Proof Photos

    public func loadAuditLogs(query: String = "") async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = trimmed.isEmpty ? [] : [URLQueryItem(name: "q", value: trimmed)]
        await runLoad {
            self.auditLogsPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/audit-logs",
                queryItems: items,
                adminToken: self.adminToken
            )
        }
    }

    public func exportAuditLogsCSV() async -> URL? {
        await exportCSV(path: "/api/admin/audit-logs.csv", filenamePrefix: "weshirt-audit-logs")
    }

    public func pruneAuditLogs() async {
        await runMutation(successMessage: "过期审计日志已清理") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/audit-logs/prune",
                adminToken: self.adminToken
            )
        }
    }

    public func loadUrgeAudits() async {
        await runLoad {
            self.urgeAuditsPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/urge-audits",
                adminToken: self.adminToken
            )
        }
    }

    public func loadUrgeAuditPhoto(auditId: String, kind: String) async {
        await runLoad {
            let result = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/urge-audit/\(auditId)/photo/\(kind)",
                adminToken: self.adminToken
            )
            self.urgePhotoDataURL = result["photoData"]?.stringValue ?? result["dataUrl"]?.stringValue
        }
    }

    public func clearUrgePhoto() {
        urgePhotoDataURL = nil
    }

    public func purgeAuditPhotos() async {
        await runMutation(successMessage: "过期留证照片已清理") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/purge-audit-photos",
                adminToken: self.adminToken
            )
        }
    }

    // MARK: - 11. AI Assistant Config

    public func loadAdminAssistant() async {
        await runLoad {
            self.assistantPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/assistant",
                adminToken: self.adminToken
            )
        }
    }

    public func updateAdminAssistant(_ patch: [String: JSONValue]) async -> Bool {
        return await runMutationBool(successMessage: "AI 助手配置已更新") {
            self.assistantPayload = try await self.apiClient.sendJSON(
                method: .patch,
                path: "/api/admin/assistant",
                body: patch,
                options: self.makeOptions()
            )
        }
    }

    public func discoverAssistantModels(provider: String, baseUrl: String, apiKey: String) async {
        var payload: [String: JSONValue] = [
            "provider": .string(provider),
            "baseUrl": .string(baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)),
        ]
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            payload["apiKey"] = .string(trimmedKey)
        }
        await runMutation(successMessage: "模型列表探测完成") {
            let result = try await self.apiClient.postAdminAction(
                path: "/api/admin/assistant/models",
                body: payload,
                adminToken: self.adminToken
            )
            let models = result["models"]?.arrayValue ?? []
            self.discoveredModels = models.compactMap { item in
                item.stringValue ?? item["id"]?.stringValue ?? item["name"]?.stringValue
            }
        }
    }

    // MARK: - 12. System & Upstream Accounts

    public func loadSystemOverview() async {
        await runLoad {
            self.upstreamInfoPayload = try? await self.apiClient.fetchAdminSection(
                path: "/api/upstream-info",
                adminToken: self.adminToken
            )
            self.upstreamAccountsPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/accounts",
                adminToken: self.adminToken
            )
        }
    }

    public func runHaierDiagnostics() async {
        await runLoad {
            self.haierDiagPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/diag-haier",
                adminToken: self.adminToken
            )
        }
    }

    public func probeUpstreamAccounts() async {
        await runMutation(successMessage: "已完成上游账号探测") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/accounts/probe",
                adminToken: self.adminToken
            )
            self.upstreamAccountsPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/accounts",
                adminToken: self.adminToken
            )
        }
    }

    public func sendUpstreamLoginCode(phone: String) async -> Bool {
        let payload: [String: JSONValue] = ["phone": .string(phone.trimmingCharacters(in: .whitespacesAndNewlines))]
        return await runMutationBool(successMessage: "验证码已发送") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/accounts/send-code",
                body: payload,
                adminToken: self.adminToken
            )
        }
    }

    public func loginUpstreamAccount(phone: String, code: String) async -> Bool {
        let payload: [String: JSONValue] = [
            "phone": .string(phone.trimmingCharacters(in: .whitespacesAndNewlines)),
            "code": .string(code.trimmingCharacters(in: .whitespacesAndNewlines)),
        ]
        return await runMutationBool(successMessage: "上游账号已登录入池") {
            _ = try await self.apiClient.postAdminAction(
                path: "/api/admin/accounts/login",
                body: payload,
                adminToken: self.adminToken
            )
            self.upstreamAccountsPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/accounts",
                adminToken: self.adminToken
            )
        }
    }

    public func deleteUpstreamAccount(id: String) async {
        await runMutation(successMessage: "上游账号已移除") {
            try await self.apiClient.sendVoid(
                method: .delete,
                path: "/api/admin/accounts",
                queryItems: [URLQueryItem(name: "id", value: id)],
                options: self.makeOptions()
            )
            self.upstreamAccountsPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/accounts",
                adminToken: self.adminToken
            )
        }
    }

    // MARK: - 13. Super-Admin Permissions

    public func loadPermissionsDirectory() async {
        await runLoad {
            self.permissionsDirectoryPayload = try await self.apiClient.fetchAdminSection(
                path: "/api/admin/permissions",
                adminToken: self.adminToken
            )
        }
    }

    public func updateUserPermissions(
        userId: String,
        role: String,
        buildings: [String],
        overrides: [String: [String: Bool]]
    ) async -> Bool {
        var mappedOverrides: [String: JSONValue] = [:]
        for (resource, flags) in overrides {
            mappedOverrides[resource] = .object([
                "view": .bool(flags["view"] ?? false),
                "operate": .bool(flags["operate"] ?? false),
            ])
        }
        let payload: [String: JSONValue] = [
            "role": .string(role),
            "buildings": .array(buildings.map { .string($0) }),
            "permissions": .object(mappedOverrides),
        ]
        return await runMutationBool(successMessage: "成员权限已保存") {
            let _: JSONValue = try await self.apiClient.sendJSON(
                method: .patch,
                path: "/api/admin/permissions/\(userId)",
                body: payload,
                options: self.makeOptions()
            )
        }
    }

    public func resetUserPermissions(userId: String) async {
        await runMutation(successMessage: "成员自定义权限已重置") {
            try await self.apiClient.sendVoid(
                method: .delete,
                path: "/api/admin/permissions/\(userId)",
                options: self.makeOptions()
            )
        }
    }

    // MARK: - 14. Super-Admin Temporary Access Codes

    public func loadAccessCodes() async {
        await runLoad {
            self.accessCodes = try await self.apiClient.fetchAdminAccessCodes(adminToken: self.adminToken)
        }
    }

    public func createAccessCode(name: String, note: String, ttlHours: Int) async -> Bool {
        let clampedHours = min(max(ttlHours, 12), 720)
        struct Payload: Encodable, Sendable {
            let name: String
            let note: String?
            let ttlHours: Int
        }
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return await runMutationBool(successMessage: "临时访问码已生成，明文仅展示一次") {
            let created: AdminAccessCodeCreated = try await self.apiClient.sendJSON(
                method: .post,
                path: "/api/admin/access-codes",
                body: Payload(
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    note: trimmedNote.isEmpty ? nil : trimmedNote,
                    ttlHours: clampedHours
                ),
                options: self.makeOptions(idempotencyKey: UUID().uuidString.lowercased())
            )
            self.newlyCreatedAccessCode = created
            self.accessCodes = try await self.apiClient.fetchAdminAccessCodes(adminToken: self.adminToken)
        }
    }

    public func revokeAccessCode(id: String) async {
        await runMutation(successMessage: "临时访问码已吊销") {
            try await self.apiClient.revokeAdminAccessCode(id: id, adminToken: self.adminToken)
            self.accessCodes.removeAll { $0.id == id }
        }
    }

    // MARK: - Internal Execution Helpers

    private func exportCSV(path: String, filenamePrefix: String) async -> URL? {
        isMutating = true
        defer { isMutating = false }
        do {
            let data = try await apiClient.exportAdminCSV(path: path, adminToken: adminToken)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(filenamePrefix)-\(Int(Date().timeIntervalSince1970)).csv")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            temporaryExportURLs.append(url)
            statusMessage = "CSV 已准备好，可通过系统分享保存"
            errorState = nil
            return url
        } catch {
            recordError(error)
            return nil
        }
    }

    private func runLoad(_ work: () async throws -> Void) async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await work()
            errorState = nil
        } catch {
            recordError(error)
        }
    }

    private func runMutation(successMessage: String, _ work: () async throws -> Void) async {
        _ = await runMutationBool(successMessage: successMessage, work)
    }

    private func runMutationBool(successMessage: String, _ work: () async throws -> Void) async -> Bool {
        isMutating = true
        defer { isMutating = false }
        do {
            try await work()
            statusMessage = successMessage
            errorState = nil
            return true
        } catch {
            recordError(error)
            return false
        }
    }

    private func recordError(_ error: any Error) {
        if let apiError = error as? APIError {
            errorState = AdminErrorState(
                message: apiError.message,
                statusCode: apiError.status,
                eventId: apiError.eventId
            )
        } else {
            errorState = AdminErrorState(
                message: error.localizedDescription,
                statusCode: 0,
                eventId: APIError.generateClientEventId()
            )
        }
    }
}
