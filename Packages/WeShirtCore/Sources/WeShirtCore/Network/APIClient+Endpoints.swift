import Foundation

// MARK: - Request & Response Envelopes

public struct OccupancyResponse: Codable, Equatable, Sendable {
    public let occupancy: [String: PublicOccupancy]

    private enum CodingKeys: String, CodingKey { case occupancy }

    public init(occupancy: [String: PublicOccupancy] = [:]) {
        self.occupancy = occupancy
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        occupancy = try c.decodeIfPresent([String: PublicOccupancy].self, forKey: .occupancy) ?? [:]
    }
}

public struct MappingResponse: Codable, Equatable, Sendable {
    public let mapping: [String: String]

    private enum CodingKeys: String, CodingKey { case mapping }

    public init(mapping: [String: String] = [:]) {
        self.mapping = mapping
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mapping = try c.decodeIfPresent([String: String].self, forKey: .mapping) ?? [:]
    }
}

public struct MobileAuthExchangeRequest: Codable, Equatable, Sendable {
    public let authCode: String
    public let state: String
    public let codeVerifier: String
    public let installationId: String
    public let platform: String
    public let bundleId: String

    public init(
        authCode: String,
        state: String,
        codeVerifier: String,
        installationId: String,
        platform: String = "ios",
        bundleId: String = "com.laoke.weshirt"
    ) {
        self.authCode = authCode
        self.state = state
        self.codeVerifier = codeVerifier
        self.installationId = installationId
        self.platform = platform
        self.bundleId = bundleId
    }
}

public struct MobileRefreshRequest: Codable, Equatable, Sendable {
    public let refreshToken: String
    public let installationId: String
    public let platform: String

    public init(refreshToken: String, installationId: String, platform: String = "ios") {
        self.refreshToken = refreshToken
        self.installationId = installationId
        self.platform = platform
    }
}

public struct MobileInstallationRequest: Codable, Equatable, Sendable {
    public let provider: String?
    public let token: String?
    public let notificationsEnabled: Bool
    public let appVersion: String
    public let platform: String
    public let pushEnvironment: String?
    public let liveActivityPushToStartToken: String?

    public init(
        provider: String? = "apns",
        token: String?,
        notificationsEnabled: Bool = true,
        appVersion: String = "1.0.0",
        platform: String = "ios",
        pushEnvironment: String? = "production",
        liveActivityPushToStartToken: String? = nil
    ) {
        self.provider = provider
        self.token = token
        self.notificationsEnabled = notificationsEnabled
        self.appVersion = appVersion
        self.platform = platform
        self.pushEnvironment = pushEnvironment
        self.liveActivityPushToStartToken = liveActivityPushToStartToken
    }
}

public struct LiveActivityRegistrationRequest: Codable, Equatable, Sendable {
    public let installationId: String
    public let activityToken: String
    public let pushEnvironment: String

    public init(
        installationId: String,
        activityToken: String,
        pushEnvironment: String = "production"
    ) {
        self.installationId = installationId
        self.activityToken = activityToken
        self.pushEnvironment = pushEnvironment
    }
}

public struct ProfileUpdateRequest: Codable, Equatable, Sendable {
    public let nick: String?
    public let avatar: String?
    public let avatarUrl: String?
    public let dormBuilding: String?

    public init(
        nick: String? = nil,
        avatar: String? = nil,
        avatarUrl: String? = nil,
        dormBuilding: String? = nil
    ) {
        self.nick = nick
        self.avatar = avatar
        self.avatarUrl = avatarUrl
        self.dormBuilding = dormBuilding
    }
}

public struct RandomProfileResponse: Codable, Equatable, Sendable {
    public let nick: String
    public let avatar: String
}

public struct DingTalkAvatarResponse: Codable, Equatable, Sendable {
    public let url: String?
    public let user: UserProfile?
}

public struct UrgeRevealRequest: Codable, Equatable, Sendable {
    public let machineId: String
    public let confirmEmpty: Bool
    public let photoOccupied: String
    public let photoAround: String

    public init(
        machineId: String,
        confirmEmpty: Bool = true,
        photoOccupied: String,
        photoAround: String
    ) {
        self.machineId = machineId
        self.confirmEmpty = confirmEmpty
        self.photoOccupied = photoOccupied
        self.photoAround = photoAround
    }
}

public struct CreateTaskResponse: Codable, Equatable, Sendable {
    public let ok: Bool?
    public let task: LaundryTask
}

public struct LaundryPreferencesResponse: Codable, Equatable, Sendable {
    public let preferences: LaundryPreferences
    public let machines: [MachineSnapshot]?
}

public struct AssistantChatRequest: Codable, Equatable, Sendable {
    public let message: String
    public let messages: [AssistantChatMessage]?
    public let imageDataUrl: String?
    public let deepThinking: Bool
    public let dormBuilding: String?

    public init(
        message: String,
        messages: [AssistantChatMessage]? = nil,
        imageDataUrl: String? = nil,
        deepThinking: Bool = false,
        dormBuilding: String? = nil
    ) {
        self.message = message
        self.messages = messages
        self.imageDataUrl = imageDataUrl
        self.deepThinking = deepThinking
        self.dormBuilding = dormBuilding
    }
}

public struct AssistantHistoryResponse: Codable, Equatable, Sendable {
    public let messages: [AssistantChatMessage]
}

public struct AnnouncementsResponse: Codable, Equatable, Sendable {
    public let announcements: [AnnouncementItem]

    private enum CodingKeys: String, CodingKey { case announcements }

    public init(announcements: [AnnouncementItem] = []) {
        self.announcements = announcements
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        announcements = try c.decodeIfPresent([AnnouncementItem].self, forKey: .announcements) ?? []
    }
}

public struct ChannelsResponse: Codable, Equatable, Sendable {
    public let channels: [ChannelInfo]

    private enum CodingKeys: String, CodingKey { case channels }

    public init(channels: [ChannelInfo] = []) {
        self.channels = channels
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channels = try c.decodeIfPresent([ChannelInfo].self, forKey: .channels) ?? []
    }
}

public struct ChannelNoticesResponse: Codable, Equatable, Sendable {
    public let notices: [ChannelNotice]

    private enum CodingKeys: String, CodingKey { case notices }

    public init(notices: [ChannelNotice] = []) {
        self.notices = notices
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notices = try c.decodeIfPresent([ChannelNotice].self, forKey: .notices) ?? []
    }
}

public struct ChannelParticipantsResponse: Codable, Equatable, Sendable {
    public let participants: [ChannelParticipant]

    private enum CodingKeys: String, CodingKey { case participants }

    public init(participants: [ChannelParticipant] = []) {
        self.participants = participants
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        participants = try c.decodeIfPresent([ChannelParticipant].self, forKey: .participants) ?? []
    }
}

public struct QueueResponse: Codable, Equatable, Sendable {
    public let queue: [QueueEntry]

    private enum CodingKeys: String, CodingKey { case queue }

    public init(queue: [QueueEntry] = []) {
        self.queue = queue
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        queue = try c.decodeIfPresent([QueueEntry].self, forKey: .queue) ?? []
    }
}

public struct QueueNoticesResponse: Codable, Equatable, Sendable {
    public let notices: [QueueNotice]

    private enum CodingKeys: String, CodingKey { case notices }

    public init(notices: [QueueNotice] = []) {
        self.notices = notices
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notices = try c.decodeIfPresent([QueueNotice].self, forKey: .notices) ?? []
    }
}

public struct AdminAccessCodesResponse: Codable, Equatable, Sendable {
    public let codes: [AdminAccessCode]
}

public struct ClothingThreadResponse: Codable, Equatable, Sendable {
    public let thread: ClothingThread
}

public struct GenericOKResponse: Codable, Equatable, Sendable {
    public let ok: Bool?
    public let message: String?
    public let data: JSONValue?
}

// MARK: - Typed Endpoint Methods

public extension APIClient {
    // MARK: Site & Public Board

    func fetchSiteConfig() async throws -> SiteConfig {
        try await sendJSON(
            method: .get,
            path: "/api/site",
            options: RequestOptions(authMode: .none, allow401RefreshRetry: false)
        )
    }

    func fetchMachines(
        dorm: String,
        receivedUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) async throws -> BoardSnapshot {
        let response: MachinesAPIResponse = try await sendJSON(
            method: .get,
            path: "/api/machines",
            queryItems: [URLQueryItem(name: "dorm", value: dorm)],
            options: RequestOptions(authMode: .optionalBearer, allow401RefreshRetry: true)
        )
        return try response.toBoardSnapshot(expectedBuilding: dorm, receivedUptime: receivedUptime)
    }

    func fetchOccupancy(dorm: String) async throws -> [String: PublicOccupancy] {
        let response: OccupancyResponse = try await sendJSON(
            method: .get,
            path: "/api/occupancy",
            queryItems: [URLQueryItem(name: "dorm", value: dorm)],
            options: RequestOptions(authMode: .optionalBearer, allow401RefreshRetry: true)
        )
        return response.occupancy
    }

    func fetchMapping(dorm: String) async throws -> [String: String] {
        let response: MappingResponse = try await sendJSON(
            method: .get,
            path: "/api/mapping",
            queryItems: [URLQueryItem(name: "dorm", value: dorm)],
            options: RequestOptions(authMode: .none)
        )
        return response.mapping
    }

    func submitMachineFeedback(
        machineId: String,
        type: MachineFeedbackType,
        detail: String
    ) async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable {
            let type: String
            let detail: String
        }
        return try await sendJSON(
            method: .post,
            path: "/api/machines/\(machineId)/feedback",
            body: Payload(type: type.rawValue, detail: detail),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func submitUrge(machineId: String, message: String? = nil) async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable {
            let machineId: String
            let message: String?
        }
        return try await sendJSON(
            method: .post,
            path: "/api/urge",
            body: Payload(machineId: machineId, message: message),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func submitUrgeReveal(_ request: UrgeRevealRequest) async throws -> JSONValue {
        try await sendJSON(
            method: .post,
            path: "/api/urge/reveal",
            body: request,
            options: RequestOptions(authMode: .bearer)
        )
    }

    func recoverMachineFault(machineId: String) async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable { let machineId: String }
        return try await sendJSON(
            method: .post,
            path: "/api/faults/recover",
            body: Payload(machineId: machineId),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func reportDryerStuck(machineId: String) async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable { let machineId: String }
        return try await sendJSON(
            method: .post,
            path: "/api/dryer/stuck",
            body: Payload(machineId: machineId),
            options: RequestOptions(authMode: .bearer)
        )
    }

    // MARK: Mobile Auth, Config, Installations, Live Activities & Updates

    func fetchMobileConfig() async throws -> MobileConfig {
        try await sendJSON(
            method: .get,
            path: "/api/mobile/config",
            options: RequestOptions(authMode: .none)
        )
    }

    func createNativeLoginChallenge(_ request: NativeLoginChallengeRequest) async throws -> NativeLoginChallengeResponse {
        try await sendJSON(
            method: .post,
            path: "/api/mobile/auth/challenge",
            body: request,
            options: RequestOptions(authMode: .none)
        )
    }

    func exchangeNativeLogin(_ request: MobileAuthExchangeRequest) async throws -> MobileAuthTokensResponse {
        try await sendJSON(
            method: .post,
            path: "/api/mobile/auth/exchange",
            body: request,
            options: RequestOptions(authMode: .none)
        )
    }

    func refreshMobileToken(refreshToken: String, installationId: String) async throws -> MobileAuthTokensResponse {
        try await sendJSON(
            method: .post,
            path: "/api/mobile/auth/refresh",
            body: MobileRefreshRequest(refreshToken: refreshToken, installationId: installationId),
            options: RequestOptions(authMode: .none)
        )
    }

    func logoutMobile(refreshToken: String, installationId: String) async throws {
        try await sendVoid(
            method: .post,
            path: "/api/mobile/auth/logout",
            body: MobileRefreshRequest(refreshToken: refreshToken, installationId: installationId),
            options: RequestOptions(authMode: .optionalBearer)
        )
    }

    func registerInstallation(
        installationId: String,
        _ request: MobileInstallationRequest
    ) async throws -> GenericOKResponse {
        try await sendJSON(
            method: .put,
            path: "/api/mobile/installations/\(installationId)",
            body: request,
            options: RequestOptions(authMode: .bearer)
        )
    }

    func disableInstallationNotifications(
        installationId: String,
        appVersion: String = "1.0.0"
    ) async throws -> GenericOKResponse {
        try await registerInstallation(
            installationId: installationId,
            MobileInstallationRequest(
                provider: nil,
                token: nil,
                notificationsEnabled: false,
                appVersion: appVersion,
                platform: "ios",
                pushEnvironment: nil,
                liveActivityPushToStartToken: nil
            )
        )
    }

    func registerLiveActivity(
        taskId: String,
        _ request: LiveActivityRegistrationRequest
    ) async throws -> GenericOKResponse {
        try await sendJSON(
            method: .put,
            path: "/api/mobile/live-activities/\(taskId)",
            body: request,
            options: RequestOptions(authMode: .bearer)
        )
    }

    func unregisterLiveActivity(taskId: String, installationId: String) async throws {
        try await sendVoid(
            method: .delete,
            path: "/api/mobile/live-activities/\(taskId)",
            queryItems: [URLQueryItem(name: "installationId", value: installationId)],
            options: RequestOptions(authMode: .bearer)
        )
    }

    func fetchMobileWidgetSnapshot() async throws -> MobileWidgetSnapshotResponse {
        try await sendJSON(
            method: .get,
            path: "/api/mobile/widget-snapshot",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func sendCurrentClientTestNotification(installationId: String) async throws -> TestNotificationResponse {
        struct Payload: Encodable, Sendable {
            let channel: String
            let installationId: String
        }
        return try await sendJSON(
            method: .post,
            path: "/api/user/test-notify",
            body: Payload(channel: "mobile", installationId: installationId),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func fetchIOSUpdateManifest() async throws -> IOSUpdateManifest {
        try await sendJSON(
            method: .get,
            path: "/updates/ios/latest.json",
            options: RequestOptions(authMode: .none)
        )
    }

    // MARK: Profile, Permissions, Tasks, Queue, Favorites & Announcements

    func fetchProfile() async throws -> UserProfile {
        struct ProfileWrapper: Decodable, Sendable {
            let user: UserProfile?
            let profile: UserProfile?
        }
        let (data, _) = try await sendRawData(
            method: .get,
            path: "/api/auth/me",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
        let decoder = WeShirtDateCoding.makeDecoder()
        if let wrapped = try? decoder.decode(ProfileWrapper.self, from: data),
           let user = wrapped.user ?? wrapped.profile, !user.id.isEmpty {
            return user
        }
        return try decoder.decode(UserProfile.self, from: data)
    }

    func updateProfile(_ request: ProfileUpdateRequest) async throws -> UserProfile {
        struct ProfileWrapper: Decodable, Sendable {
            let user: UserProfile?
        }
        let (data, _) = try await sendRawData(
            method: .post,
            path: "/api/user/profile",
            bodyData: try WeShirtDateCoding.makeEncoder().encode(request),
            contentType: "application/json; charset=utf-8",
            options: RequestOptions(authMode: .bearer)
        )
        let decoder = WeShirtDateCoding.makeDecoder()
        if let wrapped = try? decoder.decode(ProfileWrapper.self, from: data), let user = wrapped.user {
            return user
        }
        return try decoder.decode(UserProfile.self, from: data)
    }

    func fetchUserPermissions() async throws -> JSONValue {
        try await sendJSON(
            method: .get,
            path: "/api/user/permissions",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func fetchDingTalkAvatar() async throws -> DingTalkAvatarResponse {
        try await sendJSON(
            method: .get,
            path: "/api/user/dingtalk-avatar",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func fetchRandomProfile(field: String = "both") async throws -> RandomProfileResponse {
        try await sendJSON(
            method: .get,
            path: "/api/user/random",
            queryItems: [URLQueryItem(name: "field", value: field)],
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func updateNotificationPreferences(on: Bool? = nil, leadMin: Int? = nil) async throws -> UserProfile {
        struct Payload: Encodable, Sendable {
            let on: Bool?
            let leadMin: Int?
        }
        struct Wrapper: Decodable, Sendable { let user: UserProfile }
        let wrapped: Wrapper = try await sendJSON(
            method: .post,
            path: "/api/user/notify",
            body: Payload(on: on, leadMin: leadMin),
            options: RequestOptions(authMode: .bearer)
        )
        return wrapped.user
    }

    func fetchTasks() async throws -> TasksResponse {
        try await sendJSON(
            method: .get,
            path: "/api/tasks",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    /// Registers a laundry task with stable `Idempotency-Key`, 1x 401 refresh retry, and bounded 1.5s/4s transient retries.
    func registerTask(
        _ payload: TaskRegistrationPayload,
        idempotencyKey: String = UUID().uuidString.lowercased()
    ) async throws -> CreateTaskResponse {
        let validated = try TaskRegistrationValidator.validate(payload)
        return try await sendJSON(
            method: .post,
            path: "/api/tasks",
            body: validated,
            options: RequestOptions(
                authMode: .bearer,
                allow401RefreshRetry: true,
                idempotencyKey: idempotencyKey,
                retryTransientRegistration: true
            )
        )
    }

    /// Marks a task as picked up with stable `Idempotency-Key` and 1x 401 refresh retry.
    func takeTask(
        taskId: String,
        idempotencyKey: String = UUID().uuidString.lowercased()
    ) async throws -> TakeTaskResponse {
        try await sendJSON(
            method: .post,
            path: "/api/tasks/\(taskId)/take",
            options: RequestOptions(
                authMode: .bearer,
                allow401RefreshRetry: true,
                idempotencyKey: idempotencyKey
            )
        )
    }

    func deleteTask(taskId: String) async throws -> DeleteTaskResponse {
        try await sendJSON(
            method: .delete,
            path: "/api/tasks/\(taskId)",
            options: RequestOptions(authMode: .bearer)
        )
    }

    func fetchQueue(machineId: String? = nil, dorm: String? = nil) async throws -> [QueueEntry] {
        var items: [URLQueryItem] = []
        if let machineId, !machineId.isEmpty { items.append(URLQueryItem(name: "machineId", value: machineId)) }
        if let dorm, !dorm.isEmpty { items.append(URLQueryItem(name: "dorm", value: dorm)) }
        let response: QueueResponse = try await sendJSON(
            method: .get,
            path: "/api/queue",
            queryItems: items,
            options: RequestOptions(authMode: .optionalBearer, allow401RefreshRetry: true)
        )
        return response.queue
    }

    func joinQueue(machineId: String, durationMin: Int, dorm: String? = nil) async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable {
            let machineId: String
            let durationMin: Int
            let dorm: String?
        }
        return try await sendJSON(
            method: .post,
            path: "/api/queue",
            body: Payload(machineId: machineId, durationMin: durationMin, dorm: dorm),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func leaveQueue(machineId: String? = nil) async throws -> GenericOKResponse {
        let items: [URLQueryItem] = machineId.map { [URLQueryItem(name: "machineId", value: $0)] } ?? []
        return try await sendJSON(
            method: .delete,
            path: "/api/queue",
            queryItems: items,
            options: RequestOptions(authMode: .bearer)
        )
    }

    func fetchQueueNotices() async throws -> [QueueNotice] {
        let response: QueueNoticesResponse = try await sendJSON(
            method: .get,
            path: "/api/queue/notices",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
        return response.notices
    }

    func ackQueueNotice(id: String) async throws {
        try await sendVoid(
            method: .post,
            path: "/api/queue/notices/\(id)/read",
            options: RequestOptions(authMode: .bearer)
        )
    }

    func fetchFavorites() async throws -> LaundryPreferences {
        let (data, _) = try await sendRawData(
            method: .get,
            path: "/api/user/laundry-preferences",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
        let decoder = WeShirtDateCoding.makeDecoder()
        if let wrapped = try? decoder.decode(LaundryPreferencesResponse.self, from: data) {
            return wrapped.preferences
        }
        return try decoder.decode(LaundryPreferences.self, from: data)
    }

    func updateFavorites(_ prefs: LaundryPreferences) async throws -> LaundryPreferences {
        let (data, _) = try await sendRawData(
            method: .patch,
            path: "/api/user/laundry-preferences",
            bodyData: try WeShirtDateCoding.makeEncoder().encode(prefs),
            contentType: "application/json; charset=utf-8",
            options: RequestOptions(authMode: .bearer)
        )
        let decoder = WeShirtDateCoding.makeDecoder()
        if let wrapped = try? decoder.decode(LaundryPreferencesResponse.self, from: data) {
            return wrapped.preferences
        }
        return try decoder.decode(LaundryPreferences.self, from: data)
    }

    func toggleFavoriteMachine(machineId: String) async throws -> LaundryPreferences {
        struct Payload: Encodable, Sendable { let machineId: String }
        let (data, _) = try await sendRawData(
            method: .post,
            path: "/api/user/favorites/toggle",
            bodyData: try WeShirtDateCoding.makeEncoder().encode(Payload(machineId: machineId)),
            contentType: "application/json; charset=utf-8",
            options: RequestOptions(authMode: .bearer)
        )
        let decoder = WeShirtDateCoding.makeDecoder()
        if let wrapped = try? decoder.decode(LaundryPreferencesResponse.self, from: data) {
            return wrapped.preferences
        }
        return try decoder.decode(LaundryPreferences.self, from: data)
    }

    func fetchAnnouncements(dorm: String? = nil) async throws -> [AnnouncementItem] {
        let items: [URLQueryItem] = (dorm?.isEmpty == false) ? [URLQueryItem(name: "dorm", value: dorm)] : []
        let response: AnnouncementsResponse = try await sendJSON(
            method: .get,
            path: "/api/announcements",
            queryItems: items,
            options: RequestOptions(authMode: .optionalBearer, allow401RefreshRetry: true)
        )
        return response.announcements
    }

    func fetchAnnouncementSettings() async throws -> UserAnnouncementSettings {
        try await sendJSON(
            method: .get,
            path: "/api/user/announcements",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func dismissAnnouncement(id: String, version: String) async throws -> UserAnnouncementSettings {
        let versionValue: JSONValue = Int(version).map { .int($0) } ?? .string(version)
        let payload: [String: JSONValue] = [
            "dismiss": .object([
                "id": .string(id),
                "version": versionValue,
            ]),
        ]
        return try await sendJSON(
            method: .patch,
            path: "/api/user/announcements",
            body: payload,
            options: RequestOptions(authMode: .bearer)
        )
    }

    func updateAnnouncementsEnabled(_ enabled: Bool) async throws -> UserAnnouncementSettings {
        struct Payload: Encodable, Sendable { let enabled: Bool }
        return try await sendJSON(
            method: .patch,
            path: "/api/user/announcements",
            body: Payload(enabled: enabled),
            options: RequestOptions(authMode: .bearer)
        )
    }

    // MARK: AI Assistant, Voice, Memory & MCP

    func fetchAssistantStatus() async throws -> AssistantStatus {
        try await sendJSON(
            method: .get,
            path: "/api/assistant/status",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func fetchAssistantHistory() async throws -> [AssistantChatMessage] {
        let response: AssistantHistoryResponse = try await sendJSON(
            method: .get,
            path: "/api/assistant/history",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
        return response.messages
    }

    func clearAssistantHistory() async throws {
        try await sendVoid(
            method: .delete,
            path: "/api/assistant/history",
            options: RequestOptions(authMode: .bearer)
        )
    }

    func streamAssistant(
        _ request: AssistantChatRequest,
        decoder: AssistantSSEDecoder = AssistantSSEDecoder()
    ) -> AsyncThrowingStream<AssistantSSEEvent, any Error> {
        streamAssistantRaw(path: "/api/assistant/chat/stream", queryItems: [], body: request, decoder: decoder)
    }

    func fetchAssistantMemory() async throws -> AssistantMemory {
        try await sendJSON(
            method: .get,
            path: "/api/assistant/memory",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func updateAssistantMemory(enabled: Bool? = nil, note: String? = nil) async throws -> AssistantMemory {
        struct Payload: Encodable, Sendable {
            let enabled: Bool?
            let note: String?
        }
        return try await sendJSON(
            method: .patch,
            path: "/api/assistant/memory",
            body: Payload(enabled: enabled, note: note),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func clearAssistantMemory() async throws -> AssistantMemory {
        try await sendJSON(
            method: .delete,
            path: "/api/assistant/memory",
            options: RequestOptions(authMode: .bearer)
        )
    }

    func fetchMCPTokenStatus() async throws -> MCPTokenStatus {
        try await sendJSON(
            method: .get,
            path: "/api/assistant/mcp-token",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func issueOrResetMCPToken() async throws -> MCPTokenIssued {
        try await sendJSON(
            method: .post,
            path: "/api/assistant/mcp-token",
            options: RequestOptions(authMode: .bearer)
        )
    }

    // MARK: Channels & Community Media (`/api/messages/*`)

    func fetchChannels() async throws -> [ChannelInfo] {
        let response: ChannelsResponse = try await sendJSON(
            method: .get,
            path: "/api/messages/channels",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
        return response.channels
    }

    func fetchChannelMessages(
        channel: String,
        page: Int = 1,
        limit: Int = 30,
        machineId: String? = nil
    ) async throws -> MessagesPageResponse {
        var items = [
            URLQueryItem(name: "channel", value: channel),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        if let machineId, !machineId.isEmpty {
            items.append(URLQueryItem(name: "machineId", value: machineId))
        }
        return try await sendJSON(
            method: .get,
            path: "/api/messages",
            queryItems: items,
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func sendChannelMessage(
        channel: String,
        text: String,
        machineId: String? = nil,
        replyTo: String? = nil,
        mediaId: String? = nil,
        mentions: [String]? = nil,
        mentionAll: Bool = false,
        asAnnouncement: Bool = false,
        pinned: Bool? = nil
    ) async throws -> ChannelMessage {
        struct Payload: Encodable, Sendable {
            let channel: String
            let text: String
            let machineId: String?
            let replyTo: String?
            let mediaId: String?
            let mentions: [String]?
            let mentionAll: Bool?
            let type: String?
            let pinned: Bool?
        }
        struct Wrapper: Decodable, Sendable {
            let message: ChannelMessage
        }
        let (data, _) = try await sendRawData(
            method: .post,
            path: "/api/messages",
            bodyData: try WeShirtDateCoding.makeEncoder().encode(
                Payload(
                    channel: channel,
                    text: text,
                    machineId: machineId,
                    replyTo: replyTo,
                    mediaId: mediaId,
                    mentions: mentions,
                    mentionAll: mentionAll ? true : nil,
                    type: asAnnouncement ? "announcement" : nil,
                    pinned: asAnnouncement ? pinned : nil
                )
            ),
            contentType: "application/json; charset=utf-8",
            options: RequestOptions(authMode: .bearer)
        )
        let decoder = WeShirtDateCoding.makeDecoder()
        if let wrapped = try? decoder.decode(Wrapper.self, from: data) {
            return wrapped.message
        }
        return try decoder.decode(ChannelMessage.self, from: data)
    }

    func deleteChannelMessage(messageId: String) async throws {
        try await sendVoid(
            method: .delete,
            path: "/api/messages/\(messageId)",
            options: RequestOptions(authMode: .bearer)
        )
    }

    func pinChannelMessage(messageId: String, pinned: Bool) async throws {
        struct Payload: Encodable, Sendable { let pinned: Bool }
        try await sendVoid(
            method: .patch,
            path: "/api/messages/\(messageId)/pin",
            body: Payload(pinned: pinned),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func reportChannelMessage(messageId: String, reason: String, detail: String = "") async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable {
            let reason: String
            let detail: String
        }
        return try await sendJSON(
            method: .post,
            path: "/api/messages/\(messageId)/report",
            body: Payload(reason: reason, detail: detail),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func markChannelRead(
        channel: String,
        throughMessageId: String,
        machineId: String? = nil
    ) async throws {
        struct Payload: Encodable, Sendable {
            let channel: String
            let machineId: String?
            let throughMessageId: String
        }
        try await sendVoid(
            method: .post,
            path: "/api/messages/read",
            body: Payload(channel: channel, machineId: machineId, throughMessageId: throughMessageId),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func markChannelMessagesRead(
        channel: String,
        messageIds: [String],
        machineId: String? = nil
    ) async throws {
        struct Payload: Encodable, Sendable {
            let channel: String
            let machineId: String?
            let messageIds: [String]
        }
        try await sendVoid(
            method: .post,
            path: "/api/messages/read",
            body: Payload(channel: channel, machineId: machineId, messageIds: messageIds),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func fetchChannelNotices() async throws -> [ChannelNotice] {
        let response: ChannelNoticesResponse = try await sendJSON(
            method: .get,
            path: "/api/messages/notices",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
        return response.notices
    }

    func markChannelNoticesRead(channel: String, machineId: String? = nil) async throws {
        struct Payload: Encodable, Sendable {
            let channel: String
            let machineId: String?
        }
        try await sendVoid(
            method: .post,
            path: "/api/messages/notices/read",
            body: Payload(channel: channel, machineId: machineId),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func fetchChannelParticipants(channel: String, machineId: String? = nil) async throws -> [ChannelParticipant] {
        var items = [URLQueryItem(name: "channel", value: channel)]
        if let machineId, !machineId.isEmpty {
            items.append(URLQueryItem(name: "machineId", value: machineId))
        }
        let response: ChannelParticipantsResponse = try await sendJSON(
            method: .get,
            path: "/api/messages/participants",
            queryItems: items,
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
        return response.participants
    }

    /// Uploads raw binary image/video directly to `/api/messages/media?channel=...` (never multipart).
    func uploadChannelMedia(
        channel: String,
        data: Data,
        mimeType: String
    ) async throws -> MessageMedia {
        struct Wrapper: Decodable, Sendable { let media: MessageMedia }
        let (responseData, _) = try await sendRawData(
            method: .post,
            path: "/api/messages/media",
            queryItems: [URLQueryItem(name: "channel", value: channel)],
            bodyData: data,
            contentType: mimeType,
            options: RequestOptions(authMode: .bearer, timeoutSeconds: 60)
        )
        let decoder = WeShirtDateCoding.makeDecoder()
        if let wrapped = try? decoder.decode(Wrapper.self, from: responseData) {
            return wrapped.media
        }
        return try decoder.decode(MessageMedia.self, from: responseData)
    }

    func downloadChannelMedia(mediaId: String) async throws -> (Data, String?) {
        let (data, response) = try await sendRawData(
            method: .get,
            path: "/api/messages/media/\(mediaId)",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true, timeoutSeconds: 60)
        )
        return (data, response.mimeType)
    }

    // MARK: Social, Invites, Contact Threads & Proxy Pickups

    func fetchSocialDashboard() async throws -> SocialDashboard {
        try await sendJSON(
            method: .get,
            path: "/api/social",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func createInviteTicket(kind: String = "friend") async throws -> InviteTicketResponse {
        struct Payload: Encodable, Sendable { let kind: String }
        return try await sendJSON(
            method: .post,
            path: "/api/social/invite",
            body: Payload(kind: kind),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func previewInvite(ticket: String) async throws -> InvitePreviewResponse {
        try await sendJSON(
            method: .get,
            path: "/api/social/invite",
            queryItems: [URLQueryItem(name: "ticket", value: ticket)],
            options: RequestOptions(authMode: .optionalBearer, allow401RefreshRetry: true)
        )
    }

    func acceptInvite(ticket: String) async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable { let ticket: String }
        return try await sendJSON(
            method: .post,
            path: "/api/social/accept",
            body: Payload(ticket: ticket),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func sendClothingContactRequest(
        toUserId: String,
        template: String,
        machineId: String? = nil
    ) async throws -> JSONValue {
        struct Payload: Encodable, Sendable {
            let toUserId: String
            let template: String
            let machineId: String?
        }
        return try await sendJSON(
            method: .post,
            path: "/api/social/contact",
            body: Payload(toUserId: toUserId, template: template, machineId: machineId),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func fetchClothingThread(threadId: String) async throws -> ClothingThread {
        let (data, _) = try await sendRawData(
            method: .get,
            path: "/api/social/threads/\(threadId)",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
        let decoder = WeShirtDateCoding.makeDecoder()
        if let wrapped = try? decoder.decode(ClothingThreadResponse.self, from: data) {
            return wrapped.thread
        }
        return try decoder.decode(ClothingThread.self, from: data)
    }

    func respondClothingThread(threadId: String, action: String = "accept") async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable { let action: String }
        return try await sendJSON(
            method: .post,
            path: "/api/social/threads/\(threadId)/accept",
            body: Payload(action: action),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func replyClothingThread(threadId: String, text: String) async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable { let text: String }
        return try await sendJSON(
            method: .post,
            path: "/api/social/threads/\(threadId)/messages",
            body: Payload(text: text),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func blockClothingThread(threadId: String) async throws -> GenericOKResponse {
        try await sendJSON(
            method: .post,
            path: "/api/social/threads/\(threadId)/block",
            options: RequestOptions(authMode: .bearer)
        )
    }

    func fetchPickups() async throws -> PickupsResponse {
        try await sendJSON(
            method: .get,
            path: "/api/social/pickups",
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
    }

    func createPickupRequest(friendId: String, taskId: String) async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable {
            let friendId: String
            let taskId: String
        }
        return try await sendJSON(
            method: .post,
            path: "/api/social/pickup",
            body: Payload(friendId: friendId, taskId: taskId),
            options: RequestOptions(authMode: .bearer)
        )
    }

    func respondPickupRequest(id: String, action: String) async throws -> GenericOKResponse {
        struct Payload: Encodable, Sendable { let action: String }
        return try await sendJSON(
            method: .post,
            path: "/api/social/pickups/\(id)/respond",
            body: Payload(action: action),
            options: RequestOptions(authMode: .bearer)
        )
    }

    // MARK: Inspection

    func fetchInspections(dorm: String) async throws -> [InspectionRecord] {
        let response: InspectionsResponse = try await sendJSON(
            method: .get,
            path: "/api/inspections",
            queryItems: [URLQueryItem(name: "dorm", value: dorm)],
            options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
        )
        return response.records
    }

    func submitInspectionRound(_ payload: InspectionRoundPayload) async throws -> GenericOKResponse {
        let validated = try InspectionValidator.validate(payload)
        return try await sendJSON(
            method: .post,
            path: "/api/inspections",
            body: validated,
            options: RequestOptions(authMode: .bearer)
        )
    }

    // MARK: Admin & Temporary Access Codes

    func loginAdmin(token: String) async throws -> AdminSessionResponse {
        struct Payload: Encodable, Sendable { let token: String }
        return try await sendJSON(
            method: .post,
            path: "/api/admin/login",
            body: Payload(token: token),
            options: RequestOptions(authMode: .none)
        )
    }

    func fetchAdminSession(adminToken: String) async throws -> AdminSessionResponse {
        try await sendJSON(
            method: .get,
            path: "/api/admin/session",
            options: RequestOptions(authMode: .adminToken(adminToken), allow401RefreshRetry: false)
        )
    }

    func logoutAdmin(adminToken: String) async throws {
        try await sendVoid(
            method: .post,
            path: "/api/admin/logout",
            options: RequestOptions(authMode: .adminToken(adminToken))
        )
    }

    func fetchAdminSection(
        path: String,
        queryItems: [URLQueryItem] = [],
        adminToken: String? = nil
    ) async throws -> JSONValue {
        let mode: RequestAuthMode = adminToken.map { .adminToken($0) } ?? .bearer
        return try await sendJSON(
            method: .get,
            path: path,
            queryItems: queryItems,
            options: RequestOptions(authMode: mode, allow401RefreshRetry: adminToken == nil)
        )
    }

    func postAdminAction(
        path: String,
        body: (any Encodable & Sendable)? = nil,
        adminToken: String? = nil
    ) async throws -> JSONValue {
        let mode: RequestAuthMode = adminToken.map { .adminToken($0) } ?? .bearer
        return try await sendJSON(
            method: .post,
            path: path,
            body: body,
            options: RequestOptions(authMode: mode)
        )
    }

    func exportAdminCSV(
        path: String,
        queryItems: [URLQueryItem] = [],
        adminToken: String? = nil
    ) async throws -> Data {
        let mode: RequestAuthMode = adminToken.map { .adminToken($0) } ?? .bearer
        let (data, _) = try await sendRawData(
            method: .get,
            path: path,
            queryItems: queryItems,
            options: RequestOptions(
                authMode: mode,
                allow401RefreshRetry: adminToken == nil,
                extraHeaders: ["Accept": "text/csv"]
            )
        )
        return data
    }

    func fetchAdminAccessCodes(adminToken: String? = nil) async throws -> [AdminAccessCode] {
        let mode: RequestAuthMode = adminToken.map { .adminToken($0) } ?? .bearer
        let response: AdminAccessCodesResponse = try await sendJSON(
            method: .get,
            path: "/api/admin/access-codes",
            options: RequestOptions(authMode: mode, allow401RefreshRetry: adminToken == nil)
        )
        return response.codes
    }

    func createAdminAccessCode(
        name: String,
        note: String? = nil,
        ttlHours: Int = 24,
        adminToken: String? = nil
    ) async throws -> AdminAccessCodeCreated {
        struct Payload: Encodable, Sendable {
            let name: String
            let note: String?
            let ttlHours: Int
        }
        let mode: RequestAuthMode = adminToken.map { .adminToken($0) } ?? .bearer
        return try await sendJSON(
            method: .post,
            path: "/api/admin/access-codes",
            body: Payload(name: name, note: note, ttlHours: ttlHours),
            options: RequestOptions(authMode: mode)
        )
    }

    func revokeAdminAccessCode(id: String, adminToken: String? = nil) async throws {
        let mode: RequestAuthMode = adminToken.map { .adminToken($0) } ?? .bearer
        try await sendVoid(
            method: .delete,
            path: "/api/admin/access-codes/\(id)",
            options: RequestOptions(authMode: mode)
        )
    }

    // MARK: Telemetry

    func sendTelemetryEvent(name: String, properties: [String: JSONValue] = [:]) async throws {
        struct Payload: Encodable, Sendable {
            let event: String
            let platform: String
            let properties: [String: JSONValue]
        }
        try await sendVoid(
            method: .post,
            path: "/api/telemetry",
            body: Payload(event: name, platform: "ios", properties: properties),
            options: RequestOptions(authMode: .optionalBearer)
        )
    }
}
