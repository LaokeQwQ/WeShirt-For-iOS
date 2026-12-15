import Foundation
import Observation
import SwiftUI
import WeShirtCore
#if canImport(WidgetKit)
import WidgetKit
#endif

@Observable
@MainActor
public final class AppStore {
    private static let selectedDormKey = "weshirt.selectedDorm"
    private static let roomViewModeKey = "weshirt.roomViewMode"
    private static let listLayoutModeKey = "weshirt.listLayoutMode"
    private static let pendingGuestNotifyKey = "weshirt.pendingGuestNotifyEnable"
    private static let telemetryEnabledKey = "weshirt.anonymousTelemetryEnabled"
    private static let ignoredUpdateBuildKey = "weshirt.ignoredUpdateBuild"

    // MARK: - Core Services

    public let apiClient: APIClient
    public let sessionStore: any SessionStorage
    public let tokenCoordinator: TokenRefreshCoordinator
    public let loginPreparation: NativeLoginPreparation
    public let roomCache: PublicRoomCache
    public let savedLaundryStore: SavedLaundryStore
    public let appGroupStore: AppGroupSnapshotStore
    public let pushCoordinator: PushNotificationCoordinator
    public let liveActivityManager: LaundryLiveActivityManager
    public let dingTalkBridge: any DingTalkAuthorizing
    public let themeStore: WeShirtThemeStore

    public var clock: PlatformClock

    // MARK: - Navigation & Global Modals

    public var selectedTab: AppTab = .room
    public var deepLinkNotice: String?
    public var pendingInviteTicket: String?
    public var activeSplashAnnouncement: AnnouncementItem?
    public var overduePromptTask: LaundryTask?
    public var pendingMachineFocusId: String?
    public var pendingChannelCode: String?
    public var pendingChannelMessageId: String?

    // MARK: - Auth & Cold-Start Non-Flicker State

    public var authReady: Bool = false
    public var sessionRestoring: Bool = false
    public var isLoggedIn: Bool = false
    public var isLoggingIn: Bool = false
    public var profile: UserProfile?
    public var access: AccessPermissions?
    public var rawPermissionsJSON: JSONValue?
    public var authError: String?
    public private(set) var authAPIError: APIError?
    public var showDingTalkOrganizationGuide: Bool { authAPIError?.requiresDingTalkOrganization == true }
    public private(set) var isCheckingDingTalkMembership = false
    public private(set) var isLoadingDingTalkInvite = false

    public var pendingGuestNotifyEnable: Bool {
        didSet {
            guard pendingGuestNotifyEnable != oldValue else { return }
            defaults.set(pendingGuestNotifyEnable, forKey: Self.pendingGuestNotifyKey)
        }
    }

    public var anonymousTelemetryEnabled: Bool {
        didSet {
            guard anonymousTelemetryEnabled != oldValue else { return }
            defaults.set(anonymousTelemetryEnabled, forKey: Self.telemetryEnabledKey)
        }
    }

    public var announcementsEnabled: Bool = true
    public var announcementSettings: UserAnnouncementSettings = UserAnnouncementSettings()

    // MARK: - Board, Tasks & App State

    public var site: SiteConfig?
    public var selectedDorm: String? {
        didSet {
            guard selectedDorm != oldValue else { return }
            if let selectedDorm, !selectedDorm.isEmpty {
                defaults.set(selectedDorm, forKey: Self.selectedDormKey)
            }
        }
    }
    public var board: BoardSnapshot?
    public var boardFromCache: Bool = false
    public var boardError: String?
    public var boardErrorStatusCode: Int = 0
    public var lastErrorEventId: String?

    public var roomViewMode: RoomViewMode {
        didSet {
            guard roomViewMode != oldValue else { return }
            defaults.set(roomViewMode.rawValue, forKey: Self.roomViewModeKey)
        }
    }

    public var listLayoutMode: MachineListLayoutMode {
        didSet {
            guard listLayoutMode != oldValue else { return }
            defaults.set(listLayoutMode.rawValue, forKey: Self.listLayoutModeKey)
        }
    }

    public var tasks: [LaundryTask] = []
    public var savedLaundrySyncedAt: Date?
    public var queues: [QueueEntry] = []
    public var queueNotices: [QueueNotice] = []
    public var favorites: LaundryPreferences?
    public var hasUnreadQueueNotice: Bool = false
    public var hasUnreadChannelMention: Bool = false
    public var mobileConfig: MobileConfig?
    public var updateCheckResult: IOSUpdateManifest?

    public var ignoredUpdateBuild: String? {
        didSet {
            guard ignoredUpdateBuild != oldValue else { return }
            defaults.set(ignoredUpdateBuild, forKey: Self.ignoredUpdateBuildKey)
        }
    }

    public var isRefreshing: Bool = false

    // MARK: - Private Coordination

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var tombstones = TaskTombstoneStore()
    @ObservationIgnored private var lastBoardRefreshAt: Date?
    @ObservationIgnored private var lastAccountRefreshAt: Date?
    @ObservationIgnored private var didBootstrap = false
    @ObservationIgnored private var dismissedOverdueTaskIds = Set<String>()
    @ObservationIgnored private var lastPublishedWidgetFingerprint: WidgetSnapshotFingerprint?
    @ObservationIgnored private var themeWidgetSyncTask: Task<Void, Never>?

    private struct WidgetSnapshotFingerprint: Equatable {
        let isLoggedIn: Bool
        let dormBuildingName: String
        let theme: WidgetThemePreference
        let tasks: [WidgetRedactedTask]
    }

    // MARK: - Computed Helpers

    public var currentTime: Date {
        clock.now()
    }

    public var currentInstallationId: String {
        sessionStore.installationId()
    }

    public var currentBuildingOption: BuildingOption? {
        guard let code = selectedDorm else { return site?.enabledBuildings.first }
        return site?.buildings.first(where: { $0.code == code }) ?? site?.enabledBuildings.first
    }

    public var currentBuildingName: String {
        if let name = board?.buildingName, !name.isEmpty { return name }
        if let name = currentBuildingOption?.name, !name.isEmpty { return name }
        return selectedDorm ?? "洗衣房"
    }

    public var partitionedTasks: LaundryRecords {
        TaskLifecycle.partition(tasks, now: clock.now())
    }

    public var appVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    public var appBuildNumber: Int {
        let raw = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
        return Int(raw) ?? 1
    }

    // MARK: - Initialization

    public init(
        endpoint: ServiceEndpoint? = nil,
        sessionStore: (any SessionStorage)? = nil,
        dingTalkBridge: (any DingTalkAuthorizing)? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.defaults = defaults
        let resolvedEndpoint = endpoint ?? Self.resolveConfiguredEndpoint()
        let resolvedSessionStore = sessionStore ?? KeychainSessionStore()
        self.sessionStore = resolvedSessionStore

        let coordinator = TokenRefreshCoordinator(storage: resolvedSessionStore)
        self.tokenCoordinator = coordinator

        let client = APIClient(
            endpoint: resolvedEndpoint,
            session: .shared,
            tokenCoordinator: coordinator
        )
        self.apiClient = client

        // Wire refresh executor after APIClient creation.
        Task {
            await coordinator.setExecutor { refreshToken, installationId in
                try await client.refreshMobileToken(
                    refreshToken: refreshToken,
                    installationId: installationId
                )
            }
        }

        self.loginPreparation = NativeLoginPreparation(
            installationIdProvider: { resolvedSessionStore.installationId() },
            requester: { request in
                try await client.createNativeLoginChallenge(request)
            }
        )

        self.roomCache = PublicRoomCache()
        self.savedLaundryStore = SavedLaundryStore()
        self.appGroupStore = AppGroupSnapshotStore(
            suiteName: Self.resolveAppGroupIdentifier()
        )
        self.pushCoordinator = PushNotificationCoordinator()
        self.liveActivityManager = LaundryLiveActivityManager()
        self.dingTalkBridge = dingTalkBridge ?? DingTalkAuthBridge(
            expectedCallbackHost: resolvedEndpoint.baseURL.host ?? "weshirt.laoker.cc"
        )
        self.themeStore = WeShirtThemeStore(defaults: defaults)
        self.clock = PlatformClock(serverNow: Date())

        // Restore local UI preferences synchronously (zero flash).
        self.selectedDorm = defaults.string(forKey: Self.selectedDormKey)
        self.roomViewMode = defaults.string(forKey: Self.roomViewModeKey)
            .flatMap(RoomViewMode.init(rawValue:)) ?? .room3D
        self.listLayoutMode = defaults.string(forKey: Self.listLayoutModeKey)
            .flatMap(MachineListLayoutMode.init(rawValue:)) ?? .list
        self.pendingGuestNotifyEnable = defaults.bool(forKey: Self.pendingGuestNotifyKey)
        if defaults.object(forKey: Self.telemetryEnabledKey) == nil {
            self.anonymousTelemetryEnabled = true
        } else {
            self.anonymousTelemetryEnabled = defaults.bool(forKey: Self.telemetryEnabledKey)
        }
        self.ignoredUpdateBuild = defaults.string(forKey: Self.ignoredUpdateBuildKey)

        // Hydrate cached board & offline session immediately before first frame renders.
        hydrateColdStartCachesSynchronously()
        wireCallbacks()
    }

    private func wireCallbacks() {
        themeStore.onThemeChanged = { [weak self] in
            guard let self else { return }
            self.themeWidgetSyncTask?.cancel()
            self.themeWidgetSyncTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled, let self else { return }
                await self.syncWidgetsAndLiveActivities()
            }
        }

        pushCoordinator.onRouteDestination = { [weak self] destination in
            guard let self else { return }
            self.applyNotificationDestination(destination)
        }

        pushCoordinator.onSilentTaskRegisteredWakeup = { [weak self] in
            guard let self else { return false }
            return await self.handleSilentWidgetRefresh()
        }

        pushCoordinator.onDeviceTokenUpdated = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.syncPushInstallationIfAuthenticated()
            }
        }

        liveActivityManager.onPushToStartTokenUpdated = { [weak self] tokenHex in
            guard let self else { return }
            Task { @MainActor in
                await self.pushCoordinator.updateLiveActivityPushToStartToken(tokenHex)
                await self.syncPushInstallationIfAuthenticated()
            }
        }
    }

    private func hydrateColdStartCachesSynchronously() {
        let origin = apiClient.endpoint.originString
        if let building = selectedDorm,
           let cached = roomCache.load(building: building, origin: origin) {
            self.board = cached.snapshot
            self.boardFromCache = true
        }

        if let stored = sessionStore.readSession() {
            self.isLoggedIn = true
            self.sessionRestoring = true
            self.profile = stored.cachedProfile
            if let cachedProfile = stored.cachedProfile, !cachedProfile.dormBuilding.isEmpty, selectedDorm == nil {
                self.selectedDorm = cachedProfile.dormBuilding
            }
            if let offline = savedLaundryStore.load(
                origin: origin,
                userId: stored.userId,
                sessionId: stored.sessionId
            ) {
                self.tasks = offline.tasks
                self.savedLaundrySyncedAt = offline.syncedAt
            }
        }
    }

    // MARK: - App Lifecycle

    public func bootstrapOnLaunch() async {
        guard !didBootstrap else { return }
        didBootstrap = true

        pushCoordinator.configureCategoriesAndDelegate()
        await pushCoordinator.refreshAuthorizationStatus()
        liveActivityManager.startObservingPushToStartToken()

        async let configTask: Void = loadMobileConfig()
        async let roomTask: Void = refreshPublicRoom(force: true)
        async let accountTask: Void = refreshAccountAndTasks()
        async let updateTask: Void = checkForAppUpdates(manual: false)

        _ = await (configTask, roomTask, accountTask, updateTask)

        assignIfChanged(\.authReady, true)
        assignIfChanged(\.sessionRestoring, false)

        if !isLoggedIn {
            Task { [loginPreparation] in
                _ = try? await loginPreparation.prepare()
            }
        }

        await checkSplashAnnouncements()
    }

    public func handleSceneDidBecomeActive() async {
        dingTalkBridge.handleApplicationDidBecomeActive()
        await pushCoordinator.refreshAuthorizationStatus()

        let now = Date()
        let shouldRefreshBoard = lastBoardRefreshAt.map { now.timeIntervalSince($0) >= 20 } ?? true
        if shouldRefreshBoard {
            await refreshAll(force: false)
        }
    }

    public func handleSceneEnteredBackground() {
        let activeCount = partitionedTasks.current.count
        pushCoordinator.scheduleNextBackgroundRefresh(hasActiveTasks: isLoggedIn && activeCount > 0)
    }

    // MARK: - Refresh Pipelines

    public func refreshAll(force: Bool = false) async {
        assignIfChanged(\.isRefreshing, true)
        defer { assignIfChanged(\.isRefreshing, false) }

        async let roomTask: Void = refreshPublicRoom(force: force)
        async let accountTask: Void = refreshAccountAndTasks()
        _ = await (roomTask, accountTask)
    }

    public func refreshPublicRoom(force: Bool = false) async {
        if !force, let last = lastBoardRefreshAt, Date().timeIntervalSince(last) < 5, board != nil {
            return
        }

        do {
            if site == nil || force {
                let loadedSite = try await apiClient.fetchSiteConfig()
                assignIfChanged(\.site, loadedSite)
                if selectedDorm == nil || !(loadedSite.buildings.contains(where: { $0.code == selectedDorm })) {
                    let fallback = loadedSite.enabledBuildings.first?.code ?? loadedSite.buildings.first?.code ?? "guiyuan"
                    assignIfChanged(\.selectedDorm, fallback)
                }
            }
            let building = selectedDorm ?? site?.enabledBuildings.first?.code ?? "guiyuan"
            if selectedDorm == nil {
                selectedDorm = building
            }

            async let machinesFetch = apiClient.fetchMachines(dorm: building)
            async let occupancyFetch: [String: PublicOccupancy]? = try? await apiClient.fetchOccupancy(dorm: building)
            async let queueFetch: [QueueEntry]? = try? await apiClient.fetchQueue(dorm: building)

            var incoming = try await machinesFetch
            if let occMap = await occupancyFetch {
                incoming = incoming.applyingOccupancy(occMap)
            }

            let merged = BoardSnapshot.preferLatest(incoming: incoming, current: board)
            let boardDidChange = (self.board != merged)
            if boardDidChange {
                self.board = merged
            }
            assignIfChanged(\.boardFromCache, false)
            assignIfChanged(\.boardError, nil)
            assignIfChanged(\.boardErrorStatusCode, 0)
            self.lastBoardRefreshAt = Date()

            if let incomingClock = merged.clock, incomingClock.serverNow != self.clock.serverNow {
                self.clock = incomingClock
            }
            if let loadedQueues = await queueFetch {
                assignIfChanged(\.queues, loadedQueues)
            }

            if boardDidChange {
                persistRoomCacheOffMain(snapshot: merged, origin: apiClient.endpoint.originString)
            }
        } catch {
            recordBoardError(error)
        }
    }

    public func refreshAccountAndTasks() async {
        guard let stored = sessionStore.readSession() else {
            assignIfChanged(\.isLoggedIn, false)
            assignIfChanged(\.sessionRestoring, false)
            assignIfChanged(\.authReady, true)
            return
        }

        do {
            let loadedProfile = try await apiClient.fetchProfile()
            let profileChanged = (self.profile != loadedProfile)
            if profileChanged {
                self.profile = loadedProfile
                let sessionStoreRef = self.sessionStore
                let sessionId = stored.sessionId
                Task.detached(priority: .utility) {
                    _ = try? sessionStoreRef.updateCachedProfile(loadedProfile, ifSessionMatches: sessionId)
                }
            }
            assignIfChanged(\.isLoggedIn, true)
            clearLoginFeedback()

            if selectedDorm == nil && !loadedProfile.dormBuilding.isEmpty {
                selectedDorm = loadedProfile.dormBuilding
            }

            async let permsFetch: JSONValue? = try? await apiClient.fetchUserPermissions()
            async let tasksFetch: TasksResponse? = try? await apiClient.fetchTasks()
            async let favsFetch: LaundryPreferences? = try? await apiClient.fetchFavorites()
            async let queueNoticesFetch: [QueueNotice]? = try? await apiClient.fetchQueueNotices()
            async let channelNoticesFetch: [ChannelNotice]? = try? await apiClient.fetchChannelNotices()
            async let annSettingsFetch: UserAnnouncementSettings? = try? await apiClient.fetchAnnouncementSettings()

            let (permsJSON, tasksResponse, loadedFavs, loadedQueueNotices, loadedChannelNotices, loadedAnnSettings) = await (
                permsFetch, tasksFetch, favsFetch, queueNoticesFetch, channelNoticesFetch, annSettingsFetch
            )

            assignIfChanged(\.rawPermissionsJSON, permsJSON)
            let nextAccess = Self.buildAccessPermissions(profile: loadedProfile, rawJSON: permsJSON)
            assignIfChanged(\.access, nextAccess)

            if let tasksResponse {
                if let srvNow = tasksResponse.serverNow, srvNow != self.clock.serverNow {
                    self.clock = PlatformClock(serverNow: srvNow)
                }
                let reconciled = tombstones.reconcile(incomingTasks: tasksResponse.tasks, now: clock.now())
                let tasksChanged = (self.tasks != reconciled)
                if tasksChanged {
                    self.tasks = reconciled
                }
                let syncedAt = clock.now()
                self.savedLaundrySyncedAt = syncedAt
                if tasksChanged {
                    persistLaundryStoreOffMain(
                        tasks: reconciled,
                        origin: apiClient.endpoint.originString,
                        userId: loadedProfile.id,
                        sessionId: stored.sessionId,
                        syncedAt: syncedAt
                    )
                }
                evaluateOverduePrompt()
            }

            if let loadedFavs {
                assignIfChanged(\.favorites, loadedFavs)
            }
            if let loadedQueueNotices {
                assignIfChanged(\.queueNotices, loadedQueueNotices)
                let nextQueueUnread = loadedQueueNotices.contains { $0.active && $0.readAt == nil }
                assignIfChanged(\.hasUnreadQueueNotice, nextQueueUnread)
            }
            if let loadedChannelNotices {
                let nextChannelUnread = loadedChannelNotices.contains { $0.readAt == nil }
                assignIfChanged(\.hasUnreadChannelMention, nextChannelUnread)
            }
            if let loadedAnnSettings {
                assignIfChanged(\.announcementSettings, loadedAnnSettings)
                assignIfChanged(\.announcementsEnabled, loadedAnnSettings.enabled)
            }

            self.lastAccountRefreshAt = Date()

            if pendingGuestNotifyEnable {
                pendingGuestNotifyEnable = false
                _ = try? await apiClient.updateNotificationPreferences(on: true, leadMin: nil)
                _ = await pushCoordinator.requestAuthorizationAndRegister()
            }

            await syncPushInstallationIfAuthenticated()
            await syncWidgetsAndLiveActivities()
        } catch let apiError as APIError where apiError.isAccessRejection {
            // Session was rejected even after refresh attempt.
            if sessionStore.readSession() == nil {
                await clearLocalAuthenticatedState()
                self.authError = "登录状态已失效，请重新使用钉钉登录。"
            }
        } catch {
            // Preserve offline tasks and profile during transient network outages.
            assignIfChanged(\.lastErrorEventId, (error as? APIError)?.eventId)
        }
    }

    // MARK: - Building Selection

    public func selectDorm(_ code: String, persistToProfile: Bool = false) async {
        guard !code.isEmpty else { return }
        selectedDorm = code

        if let cached = roomCache.load(building: code, origin: apiClient.endpoint.originString) {
            board = cached.snapshot
            boardFromCache = true
        } else {
            board = nil
            boardFromCache = false
        }

        if persistToProfile && isLoggedIn {
            if let updated = try? await apiClient.updateProfile(ProfileUpdateRequest(dormBuilding: code)) {
                assignIfChanged(\.profile, updated)
            }
        }

        await refreshPublicRoom(force: true)
    }

    // MARK: - DingTalk Native Login & Universal Links

    func dingTalkLoginButtonTitle(defaultTitle: String = "使用钉钉登录") -> String {
        if isCheckingDingTalkMembership { return "正在核验组织身份……" }
        if isLoggingIn { return "正在登录……" }
        if showDingTalkOrganizationGuide { return "已加入，重新登录" }
        return defaultTitle
    }

    private func clearLoginFeedback() {
        assignIfChanged(\.authError, nil)
        assignIfChanged(\.authAPIError, nil)
    }

    public func startDingTalkLogin() async {
        await performDingTalkLogin(callback: nil)
    }

    private func requestDingTalkAuthorization() async throws -> DingTalkAuthCallback {
        let prepared = try await loginPreparation.prepare()
        let redirect = prepared.redirectUri?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let request = DingTalkAuthRequest(
            clientId: prepared.appId ?? "",
            redirectUri: redirect.isEmpty ? "\(apiClient.endpoint.originString)/auth/ios-callback" : redirect,
            state: prepared.state,
            issuedAt: prepared.createdAt
        )
        return try await dingTalkBridge.startAuthorization(request)
    }

    private func performDingTalkLogin(callback incoming: DingTalkAuthCallback?) async {
        guard !isLoggingIn else { return }
        isLoggingIn = true
        clearLoginFeedback()
        defer { isLoggingIn = false }

        do {
            let callback: DingTalkAuthCallback
            if let incoming {
                callback = incoming
            } else {
                callback = try await requestDingTalkAuthorization()
            }
            let validated = try await loginPreparation.consumeAndValidateCallback(
                authCode: callback.authCode,
                state: callback.state
            )

            let tokens = try await exchangeDingTalkLogin(validated)
            let storedSession = tokens.toStoredSession(now: clock.now())
            try await tokenCoordinator.saveNewLogin(storedSession)

            self.isLoggedIn = true
            self.profile = storedSession.cachedProfile
            self.authReady = true
            self.sessionRestoring = false

            await refreshAccountAndTasks()
            await refreshPublicRoom(force: true)
        } catch {
            if incoming == nil && (error as? DingTalkAuthError) != .concurrentRequest {
                await loginPreparation.clear()
            }
            await presentDingTalkLoginFailure(error)
        }
    }

    private func exchangeDingTalkLogin(_ callback: NativeLoginCallbackValidation) async throws -> MobileAuthTokensResponse {
        isCheckingDingTalkMembership = true
        defer { isCheckingDingTalkMembership = false }
        return try await apiClient.exchangeNativeLogin(
            MobileAuthExchangeRequest(
                challengeId: callback.challengeId,
                authCode: callback.authCode,
                state: callback.state,
                codeVerifier: callback.codeVerifier
            )
        )
    }

    private func presentDingTalkLoginFailure(_ error: any Error) async {
        guard let apiError = error as? APIError else {
            authError = error.localizedDescription
            return
        }
        authError = apiError.formattedDisplayText
        authAPIError = apiError
        lastErrorEventId = apiError.eventId
        if showDingTalkOrganizationGuide && site?.dingTalkOrganizationInvite == nil {
            isLoadingDingTalkInvite = true
            defer { isLoadingDingTalkInvite = false }
            if let result = try? await apiClient.fetchSiteConfig() {
                assignIfChanged(\.site, result)
            }
        }
    }

    public func handleIncomingURL(_ url: URL) async {
        // 1. Hand off active DingTalk OAuth callbacks directly to the bridge first.
        if dingTalkBridge.handleIncomingURL(url) {
            return
        }

        // 2. Parse strictly same-origin HTTPS Universal Links.
        guard let route = UniversalLinkRouter.resolve(
            url: url,
            expectedOrigin: apiClient.endpoint.baseURL
        ) else {
            return
        }

        switch route {
        case let .authCallback(authCode, state, error, errorDescription):
            guard !isLoggingIn, !isLoggedIn, let state else { return }
            if let error, !error.isEmpty {
                guard let prepared = await loginPreparation.currentPrepared(),
                      PKCEGenerator.constantTimeEqual(prepared.state, state), !isLoggingIn else { return }
                await loginPreparation.clear()
                clearLoginFeedback()
                authError = errorDescription ?? "钉钉授权失败（\(error)）"
            } else if let authCode {
                await performDingTalkLogin(callback: DingTalkAuthCallback(authCode: authCode, state: state))
            }
        case let .invite(ticket):
            self.pendingInviteTicket = ticket
        case let .room(building):
            self.selectedTab = .room
            if let building, !building.isEmpty {
                await selectDorm(building)
            }
        case .myLaundry:
            self.selectedTab = .laundry
        case let .channels(channel):
            self.pendingChannelCode = channel
            self.selectedTab = .channels
        case .settings:
            self.selectedTab = .settings
        case .deprecatedSkillLink:
            self.selectedTab = .assistant
            self.deepLinkNotice = "旧版技能链接已下线，请在「我的 → AI 助手」配置 MCP 服务。"
        }
    }

    public func logout() async {
        let existingSession = sessionStore.readSession()
        let instId = currentInstallationId

        // 1. Best-effort server-side token revocation & push cleanup.
        if existingSession != nil {
            _ = try? await apiClient.disableInstallationNotifications(
                installationId: instId,
                appVersion: appVersionString
            )
            if let refreshToken = existingSession?.refreshToken {
                try? await apiClient.logoutMobile(refreshToken: refreshToken, installationId: instId)
            }
        }

        // 2. End all Live Activities & cancel all local notifications immediately.
        await liveActivityManager.endAllActivities(apiClient: apiClient, installationId: instId)
        pushCoordinator.localScheduler.cancelAllTaskReminders()

        // 3. Wipe private session, offline tasks, and shared App Group widget snapshot.
        try? await tokenCoordinator.clearAll()
        await clearLocalAuthenticatedState()
    }

    private func clearLocalAuthenticatedState() async {
        themeWidgetSyncTask?.cancel()
        lastPublishedWidgetFingerprint = nil
        savedLaundryStore.clearAll()
        appGroupStore.clear()
        reloadWidgets()
        tombstones.clearAll()

        isLoggedIn = false
        sessionRestoring = false
        authReady = true
        clearLoginFeedback()
        profile = nil
        access = nil
        rawPermissionsJSON = nil
        tasks = []
        savedLaundrySyncedAt = nil
        favorites = nil
        queueNotices = []
        hasUnreadQueueNotice = false
        hasUnreadChannelMention = false
        overduePromptTask = nil
        dismissedOverdueTaskIds.removeAll()
        pushCoordinator.scheduleNextBackgroundRefresh(hasActiveTasks: false)
    }

    // MARK: - Laundry Registration, Optimistic Pickup & Deletion

    public func registerLaundry(_ payload: TaskRegistrationPayload) async throws -> LaundryTask {
        let response = try await apiClient.registerTask(payload)
        let created = response.task
        let now = clock.now()

        tombstones.recordRegistered(created, now: now)
        tasks = tombstones.reconcile(incomingTasks: tasks + [created], now: now)

        persistCurrentTasksLocally()
        await syncWidgetsAndLiveActivities()

        Task { [weak self] in
            await self?.refreshPublicRoom(force: true)
        }
        return created
    }

    public func registerLaundry(
        machineId: String,
        kind: MachineKind,
        mode: String = "duration",
        minutes: Int? = nil,
        endAt: Date? = nil,
        program: WashProgram? = nil,
        note: String = "",
        useDisinfectant: Bool = false,
        selfCleaned: Bool = false
    ) async throws -> LaundryTask {
        let payload = TaskRegistrationPayload(
            machineId: machineId,
            kind: kind,
            mode: mode,
            minutes: minutes,
            endAt: endAt,
            program: program,
            note: note,
            useDisinfectant: useDisinfectant,
            selfCleaned: selfCleaned
        )
        return try await registerLaundry(payload)
    }

    public func confirmTakeTask(_ task: LaundryTask) async throws {
        let result = try await apiClient.takeTask(taskId: task.id)
        let now = clock.now()

        let applied = tombstones.applyTakeResult(
            taskId: task.id,
            machineId: task.machineId,
            result: result,
            tasks: tasks,
            board: board,
            now: now
        )
        self.tasks = applied.tasks
        self.board = applied.board
        if overduePromptTask?.id == task.id {
            overduePromptTask = nil
        }

        pushCoordinator.localScheduler.cancelReminders(forTaskId: task.id)
        persistCurrentTasksLocally()
        await syncWidgetsAndLiveActivities(confirmedRemovalTaskId: task.id)
    }

    public func deleteTask(_ task: LaundryTask) async throws {
        let result = try await apiClient.deleteTask(taskId: task.id)
        let now = clock.now()

        tombstones.recordDeleted(taskId: task.id, now: now)
        tasks.removeAll { $0.id == task.id }
        if overduePromptTask?.id == task.id {
            overduePromptTask = nil
        }

        if result.occupancyReleased, let currentBoard = board {
            let updatedMachines = currentBoard.machines.map { machine in
                machine.id == task.machineId ? machine.clearingOccupancy() : machine
            }
            self.board = BoardSnapshot(
                dormBuilding: currentBoard.dormBuilding,
                buildingName: currentBoard.buildingName,
                machines: updatedMachines,
                updatedAt: currentBoard.updatedAt,
                serverNow: currentBoard.serverNow,
                clock: currentBoard.clock,
                freshness: currentBoard.freshness,
                mapping: currentBoard.mapping,
                warning: currentBoard.warning
            )
        }

        pushCoordinator.localScheduler.cancelReminders(forTaskId: task.id)
        persistCurrentTasksLocally()
        await syncWidgetsAndLiveActivities(confirmedRemovalTaskId: task.id)
    }

    // MARK: - Widgets, Live Activities & Notifications

    public func syncWidgetsAndLiveActivities(confirmedRemovalTaskId: String? = nil) async {
        let now = clock.now()
        let activeTasks = partitionedTasks.current

        if let removedId = confirmedRemovalTaskId {
            await liveActivityManager.endActivity(
                taskId: removedId,
                confirmed: true,
                apiClient: isLoggedIn ? apiClient : nil,
                installationId: isLoggedIn ? currentInstallationId : nil
            )
        }

        // Write strictly redacted snapshot to App Group ONLY when content fingerprint changed.
        if isLoggedIn {
            let snapshot = WidgetRedactedSnapshot.redacted(
                from: activeTasks,
                dormBuildingName: currentBuildingName,
                theme: themeStore.widgetThemePreference,
                serverNow: now,
                generatedAt: Date()
            )
            let fingerprint = WidgetSnapshotFingerprint(
                isLoggedIn: true,
                dormBuildingName: snapshot.dormBuildingName,
                theme: snapshot.theme,
                tasks: snapshot.tasks
            )
            if fingerprint != lastPublishedWidgetFingerprint || confirmedRemovalTaskId != nil {
                try? appGroupStore.save(snapshot)
                lastPublishedWidgetFingerprint = fingerprint
                reloadWidgets()
            }
        } else if lastPublishedWidgetFingerprint != nil || appGroupStore.load() != nil {
            appGroupStore.clear()
            lastPublishedWidgetFingerprint = nil
            reloadWidgets()
        }

        guard isLoggedIn else { return }

        // Synchronize Live Activities and local fallback reminders.
        await liveActivityManager.reconcile(
            activeTasks: activeTasks,
            board: board,
            dormBuilding: selectedDorm ?? profile?.dormBuilding ?? "",
            now: now,
            apiClient: apiClient,
            installationId: currentInstallationId,
            pushEnvironment: pushCoordinator.apnsEnvironment
        )

        let notifyOn = profile?.notifyOn ?? true
        let leadMin = profile?.notifyLeadMin ?? 0
        await pushCoordinator.localScheduler.syncReminders(
            for: activeTasks,
            notifyEnabled: notifyOn,
            leadMinutes: leadMin,
            now: now
        )
    }

    public func testCurrentClientNotification() async -> String {
        guard isLoggedIn else {
            return "请先登录账号后再测试本机推送。"
        }
        await pushCoordinator.refreshAuthorizationStatus()
        if pushCoordinator.authorizationStatus == .notDetermined {
            _ = await pushCoordinator.requestAuthorizationAndRegister()
        }
        await syncPushInstallationIfAuthenticated()

        do {
            let response = try await apiClient.sendCurrentClientTestNotification(
                installationId: currentInstallationId
            )
            return response.userDisplayMessage
        } catch let apiError as APIError {
            lastErrorEventId = apiError.eventId
            return apiError.formattedDisplayText
        } catch {
            return "测试请求发送失败：\(error.localizedDescription)"
        }
    }

    public func setGuestNotificationIntent(_ enabled: Bool) async {
        if isLoggedIn {
            try? await updateNotifyPreferences(on: enabled, leadMin: nil)
            if enabled {
                _ = await pushCoordinator.requestAuthorizationAndRegister()
            }
            await syncPushInstallationIfAuthenticated()
        } else {
            pendingGuestNotifyEnable = enabled
            if enabled {
                _ = await pushCoordinator.requestAuthorizationAndRegister()
            }
        }
    }

    // MARK: - Profile, Notify Preferences, Announcements & App Updates

    public func updateProfile(_ request: ProfileUpdateRequest) async throws -> UserProfile {
        let updated = try await apiClient.updateProfile(request)
        assignIfChanged(\.profile, updated)
        if let session = sessionStore.readSession() {
            let storeRef = self.sessionStore
            let sid = session.sessionId
            Task.detached(priority: .utility) {
                _ = try? storeRef.updateCachedProfile(updated, ifSessionMatches: sid)
            }
        }
        if let dorm = request.dormBuilding, !dorm.isEmpty {
            selectedDorm = dorm
            await refreshPublicRoom(force: true)
        }
        return updated
    }

    public func updateProfile(
        nick: String? = nil,
        avatar: String? = nil,
        avatarUrl: String? = nil,
        dormBuilding: String? = nil
    ) async throws -> UserProfile {
        try await updateProfile(
            ProfileUpdateRequest(
                nick: nick,
                avatar: avatar,
                avatarUrl: avatarUrl,
                dormBuilding: dormBuilding
            )
        )
    }

    public func updateNotifyPreferences(on: Bool? = nil, leadMin: Int? = nil) async throws {
        let updated = try await apiClient.updateNotificationPreferences(on: on, leadMin: leadMin)
        assignIfChanged(\.profile, updated)
        if let session = sessionStore.readSession() {
            let storeRef = self.sessionStore
            let sid = session.sessionId
            Task.detached(priority: .utility) {
                _ = try? storeRef.updateCachedProfile(updated, ifSessionMatches: sid)
            }
        }
        await syncPushInstallationIfAuthenticated()
        await syncWidgetsAndLiveActivities()
    }

    public func setAnnouncementsEnabled(_ enabled: Bool) async throws {
        let updated = try await apiClient.updateAnnouncementsEnabled(enabled)
        assignIfChanged(\.announcementSettings, updated)
        assignIfChanged(\.announcementsEnabled, updated.enabled)
    }

    public func toggleFavorite(machineId: String) async throws {
        let updated = try await apiClient.toggleFavoriteMachine(machineId: machineId)
        assignIfChanged(\.favorites, updated)
    }

    public func updateFavorites(_ prefs: LaundryPreferences) async throws {
        let updated = try await apiClient.updateFavorites(prefs)
        assignIfChanged(\.favorites, updated)
    }

    public func dismissSplashAnnouncement(neverAgain: Bool) async {
        guard let item = activeSplashAnnouncement else { return }
        activeSplashAnnouncement = nil
        if neverAgain && isLoggedIn {
            if let updated = try? await apiClient.dismissAnnouncement(id: item.id, version: item.version) {
                assignIfChanged(\.announcementSettings, updated)
                assignIfChanged(\.announcementsEnabled, updated.enabled)
            }
        }
    }

    public func dismissOverduePrompt(for task: LaundryTask) {
        dismissedOverdueTaskIds.insert(task.id)
        if overduePromptTask?.id == task.id {
            overduePromptTask = nil
        }
    }

    public func checkForAppUpdates(manual: Bool = false) async {
        do {
            let manifest = try await apiClient.fetchIOSUpdateManifest()
            if manifest.isNewer(thanBuild: appBuildNumber) {
                if manual || ignoredUpdateBuild != String(manifest.build) {
                    assignIfChanged(\.updateCheckResult, manifest)
                }
            } else if manual {
                assignIfChanged(\.updateCheckResult, manifest)
            }
        } catch {
            if manual {
                self.deepLinkNotice = "检查更新失败，请稍后重试。"
            }
        }
    }

    public func ignoreUpdateBuild(_ build: String) {
        ignoredUpdateBuild = build
        if let result = updateCheckResult, String(result.build) == build {
            updateCheckResult = nil
        }
    }

    public func clearBoardError() {
        assignIfChanged(\.boardError, nil)
        assignIfChanged(\.boardErrorStatusCode, 0)
    }

    public func clearDeepLinkNotice() {
        assignIfChanged(\.deepLinkNotice, nil)
    }

    // MARK: - Internal Helpers

    private func assignIfChanged<T: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<AppStore, T>,
        _ newValue: T
    ) {
        if self[keyPath: keyPath] != newValue {
            self[keyPath: keyPath] = newValue
        }
    }

    private func persistRoomCacheOffMain(snapshot: BoardSnapshot, origin: String) {
        let cacheRef = self.roomCache
        Task.detached(priority: .utility) {
            cacheRef.save(snapshot: snapshot, origin: origin)
        }
    }

    private func persistLaundryStoreOffMain(
        tasks: [LaundryTask],
        origin: String,
        userId: String,
        sessionId: String,
        syncedAt: Date
    ) {
        let storeRef = self.savedLaundryStore
        Task.detached(priority: .utility) {
            storeRef.save(
                tasks: tasks,
                origin: origin,
                userId: userId,
                sessionId: sessionId,
                syncedAt: syncedAt
            )
        }
    }

    private func loadMobileConfig() async {
        if let config = try? await apiClient.fetchMobileConfig() {
            assignIfChanged(\.mobileConfig, config)
        }
    }

    private func checkSplashAnnouncements() async {
        guard announcementsEnabled else { return }
        guard let items = try? await apiClient.fetchAnnouncements(dorm: selectedDorm),
              !items.isEmpty else {
            return
        }
        for item in items {
            if announcementSettings.dismissed[item.id] != item.version {
                assignIfChanged(\.activeSplashAnnouncement, item)
                break
            }
        }
    }

    private func evaluateOverduePrompt() {
        let machinesById = Dictionary(
            uniqueKeysWithValues: (board?.machines ?? []).map { ($0.id, $0) }
        )
        let candidate = TaskLifecycle.overdueCollectionCandidate(
            from: tasks,
            machinesById: machinesById,
            now: clock.now()
        )
        if let candidate, !dismissedOverdueTaskIds.contains(candidate.id) {
            assignIfChanged(\.overduePromptTask, candidate)
        }
    }

    private func syncPushInstallationIfAuthenticated() async {
        guard isLoggedIn else { return }
        let enabled = (profile?.notifyOn ?? true) && pushCoordinator.isSystemAuthorized
        await pushCoordinator.syncInstallationRegistration(
            apiClient: apiClient,
            installationId: currentInstallationId,
            appVersion: appVersionString,
            notificationsEnabled: enabled
        )
    }

    private func handleSilentWidgetRefresh() async -> Bool {
        guard isLoggedIn else { return false }
        do {
            let remote = try await apiClient.fetchMobileWidgetSnapshot()
            let mappedTasks = remote.tasks.map(WidgetRedactedTask.init(from:))
            let snapshot = WidgetRedactedSnapshot(
                generatedAt: Date(),
                serverNow: remote.serverNow,
                dormBuildingName: currentBuildingName,
                theme: themeStore.widgetThemePreference,
                tasks: mappedTasks
            )
            try appGroupStore.save(snapshot)
            lastPublishedWidgetFingerprint = WidgetSnapshotFingerprint(
                isLoggedIn: true,
                dormBuildingName: snapshot.dormBuildingName,
                theme: snapshot.theme,
                tasks: snapshot.tasks
            )
            reloadWidgets()
            return true
        } catch {
            return false
        }
    }

    private func applyNotificationDestination(_ destination: NotificationDestination) {
        switch destination {
        case let .room(building):
            selectedTab = .room
            if let building, !building.isEmpty {
                Task { await selectDorm(building) }
            }
        case .myLaundry:
            selectedTab = .laundry
            Task { await refreshAccountAndTasks() }
        case let .channels(channel, messageId):
            pendingChannelCode = channel
            pendingChannelMessageId = messageId
            selectedTab = .channels
        case .settings:
            selectedTab = .settings
        }
    }

    private func persistCurrentTasksLocally() {
        guard let stored = sessionStore.readSession(), !stored.userId.isEmpty else { return }
        let syncedAt = clock.now()
        savedLaundrySyncedAt = syncedAt
        persistLaundryStoreOffMain(
            tasks: tasks,
            origin: apiClient.endpoint.originString,
            userId: stored.userId,
            sessionId: stored.sessionId,
            syncedAt: syncedAt
        )
    }

    private func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    private func recordBoardError(_ error: any Error) {
        if let apiError = error as? APIError {
            assignIfChanged(\.boardError, apiError.message)
            assignIfChanged(\.boardErrorStatusCode, apiError.status)
            assignIfChanged(\.lastErrorEventId, apiError.eventId)
        } else {
            assignIfChanged(\.boardError, error.localizedDescription)
            assignIfChanged(\.boardErrorStatusCode, 0)
            assignIfChanged(\.lastErrorEventId, APIError.generateClientEventId())
        }
    }

    private static func resolveConfiguredEndpoint() -> ServiceEndpoint {
        let info = Bundle.main.infoDictionary
        let allowOverride = (info?["WeShirtAllowEndpointOverride"] as? String)?.lowercased() == "yes"
            || (info?["WeShirtAllowEndpointOverride"] as? Bool) == true
        let rawOverride = info?["WeShirtBaseURL"] as? String
        return ServiceEndpoint.resolveOrProduction(
            overrideRaw: rawOverride,
            allowDebugOverride: allowOverride && ServiceEndpoint.defaultAllowDebugOverride
        )
    }

    private static func resolveAppGroupIdentifier() -> String {
        if let configured = Bundle.main.infoDictionary?["WeShirtAppGroup"] as? String,
           !configured.isEmpty,
           !configured.contains("$(") {
            return configured
        }
        return AppGroupSnapshotStore.appGroupIdentifier
    }

    private static func buildAccessPermissions(
        profile: UserProfile,
        rawJSON: JSONValue?
    ) -> AccessPermissions {
        var mapped: [String: ResourcePermission] = [:]
        var scopes: [String] = []
        var roleOverride: String?

        if case let .object(root) = rawJSON {
            if case let .object(identity) = root["identity"] {
                roleOverride = identity["role"]?.stringValue
                if case let .array(bArray) = identity["buildings"] {
                    scopes = bArray.compactMap(\.stringValue)
                }
            }
            if case let .object(perms) = root["permissions"] {
                for (key, value) in perms {
                    if case let .object(permObj) = value {
                        let view = permObj["view"]?.boolValue ?? false
                        let operate = permObj["operate"]?.boolValue ?? false
                        mapped[key] = ResourcePermission(view: view, operate: operate)
                    }
                }
            }
        }

        let effectiveRole = UserRole.normalize(roleOverride ?? profile.role)
        var resourceMap: [PermissionResource: ResourcePermission] = [:]
        for (key, value) in mapped {
            if let resource = PermissionResource(rawValue: key) {
                resourceMap[resource] = value
            }
        }

        let identity = UserIdentity(
            id: profile.id,
            role: effectiveRole,
            dormBuilding: profile.dormBuilding,
            scopeBuildings: scopes,
            permissions: resourceMap
        )
        return AccessPermissions(identity: identity)
    }
}
