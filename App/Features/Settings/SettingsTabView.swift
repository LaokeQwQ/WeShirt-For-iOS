import SwiftUI
import UserNotifications
import WeShirtCore
#if canImport(UIKit)
import UIKit
#endif

/// Full 11-section collapsible Settings tab matching Web PR #68 & Android v0.1.12 parity.
/// Only 4 sections are expanded by default: `account`, `building`, `update`, and `about`.
public struct SettingsTabView: View {
    @Bindable private var store: AppStore

    @State private var expandedSections: Set<String> = ["account", "building", "update", "about"]
    @State private var nickDraft: String = ""
    @State private var isSavingNick = false
    @State private var isGeneratingRandomNick = false
    @State private var profileNotice: String?
    @State private var profileError: APIError?
    @State private var notifyTestFeedback: String?
    @State private var isTestingNotify = false
    @State private var showLogoutConfirm = false
    @State private var showAvatarEditor = false
    @State private var showFavoriteSchedule = false
    @State private var showWidgetManagement = false
    @State private var showAdminPortal = false
    @State private var showInspectionSheet = false

    public init(store: AppStore) {
        self.store = store
    }

    private var canAccessAssistant: Bool {
        guard store.isLoggedIn else { return false }
        if let raw = store.rawPermissionsJSON?["permissions"]?["assistant"]?["view"]?.boolValue {
            return raw
        }
        return true
    }

    private var isAdminVisible: Bool {
        guard store.isLoggedIn else { return false }
        if store.rawPermissionsJSON?["adminVisible"]?.boolValue == true {
            return true
        }
        return store.access?.hasAnyAdminAccess == true
    }

    private var canInspect: Bool {
        guard store.isLoggedIn else { return false }
        if store.rawPermissionsJSON?["permissions"]?["inspections"]?["view"]?.boolValue == true {
            return true
        }
        return store.access?.canView(.inspection) == true
    }

    private var enabledBuildings: [BuildingOption] {
        store.site?.enabledBuildings ?? []
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    // 1. 资料与账号 (expanded by default)
                    CollapsibleSettingsSection(
                        id: "account",
                        title: "资料与账号",
                        subtitle: store.isLoggedIn ? (store.profile?.nick ?? "已登录") : "使用钉钉账号登录",
                        systemImage: "person.crop.circle",
                        isExpanded: binding(for: "account")
                    ) {
                        accountSectionContent
                    }

                    // 2. 宿舍楼 (expanded by default)
                    CollapsibleSettingsSection(
                        id: "building",
                        title: "宿舍楼",
                        subtitle: store.currentBuildingName,
                        systemImage: "building.2",
                        isExpanded: binding(for: "building")
                    ) {
                        buildingSectionContent
                    }

                    // 3. 通知 (collapsed by default)
                    CollapsibleSettingsSection(
                        id: "notify",
                        title: "通知",
                        subtitle: notifySummarySubtitle,
                        systemImage: "bell.badge",
                        isExpanded: binding(for: "notify")
                    ) {
                        notifySectionContent
                    }

                    // 4. 常用机器与洗衣时段 (collapsed by default)
                    CollapsibleSettingsSection(
                        id: "favorites",
                        title: "常用机器与洗衣时段",
                        subtitle: favoritesSummarySubtitle,
                        systemImage: "star.circle",
                        isExpanded: binding(for: "favorites")
                    ) {
                        favoritesSectionContent
                    }

                    // 5. 桌面与锁屏小组件 (collapsed by default)
                    CollapsibleSettingsSection(
                        id: "widgets",
                        title: "桌面与锁屏小组件",
                        subtitle: "桌面 2×2、4×2 与锁屏圆形、矩形组件",
                        systemImage: "square.grid.2x2",
                        isExpanded: binding(for: "widgets")
                    ) {
                        widgetsSectionContent
                    }

                    // 6. 显示与性能 (collapsed by default)
                    CollapsibleSettingsSection(
                        id: "display",
                        title: "显示与性能",
                        subtitle: "\(store.themeStore.appearance.displayName) · \(store.themeStore.palette.displayName)",
                        systemImage: "paintbrush",
                        isExpanded: binding(for: "display")
                    ) {
                        displaySectionContent
                    }

                    // 7. 隐私 (collapsed by default)
                    CollapsibleSettingsSection(
                        id: "privacy",
                        title: "隐私",
                        subtitle: store.anonymousTelemetryEnabled ? "已开启匿名统计" : "已关闭匿名统计",
                        systemImage: "hand.raised",
                        isExpanded: binding(for: "privacy")
                    ) {
                        privacySectionContent
                    }

                    // 8. AI 助手 (collapsed by default, logged-in + permitted)
                    if canAccessAssistant {
                        CollapsibleSettingsSection(
                            id: "assistant",
                            title: "AI 助手",
                            subtitle: "个人记忆与只读 MCP 令牌管理",
                            systemImage: "sparkles",
                            isExpanded: binding(for: "assistant")
                        ) {
                            assistantSectionContent
                        }
                    }

                    // 9. 管理 (collapsed by default, when admin/inspector visible)
                    if isAdminVisible || canInspect {
                        CollapsibleSettingsSection(
                            id: "admin",
                            title: "管理",
                            subtitle: isAdminVisible ? "管理后台与志愿巡检" : "志愿巡检",
                            systemImage: "shield.lefthalf.filled",
                            isExpanded: binding(for: "admin")
                        ) {
                            adminSectionContent
                        }
                    }

                    // 10. 应用更新 (expanded by default)
                    CollapsibleSettingsSection(
                        id: "update",
                        title: "应用更新",
                        subtitle: "当前 v\(store.appVersionString)（Build \(store.appBuildNumber)）",
                        systemImage: "arrow.down.circle",
                        isExpanded: binding(for: "update")
                    ) {
                        updateSectionContent
                    }

                    // 11. 关于 WeShirt (expanded by default)
                    CollapsibleSettingsSection(
                        id: "about",
                        title: "关于 WeShirt",
                        subtitle: "开源校园洗衣助手",
                        systemImage: "info.circle",
                        isExpanded: binding(for: "about")
                    ) {
                        aboutSectionContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showAvatarEditor) {
                ProfileAvatarEditorSheet(store: store)
            }
            .sheet(isPresented: $showFavoriteSchedule) {
                FavoriteScheduleSheet(store: store)
            }
            .sheet(isPresented: $showWidgetManagement) {
                WidgetManagementView(store: store)
            }
            .sheet(isPresented: $showAdminPortal) {
                AdminRootView(store: store)
            }
            .sheet(isPresented: $showInspectionSheet) {
                NavigationStack {
                    InspectionView(store: store)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { showInspectionSheet = false }
                            }
                        }
                }
            }
            .confirmationDialog("确认退出登录", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    Task { await store.logout() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("退出后将清除本机登录凭据、离线洗衣缓存与小组件数据，并停止正在进行的灵动岛活动。")
            }
            .onAppear {
                syncNickDraft()
            }
            .onChange(of: store.profile?.nick) { _, _ in
                syncNickDraft()
            }
        }
    }

    // MARK: - Section 1: Account

    @ViewBuilder
    private var accountSectionContent: some View {
        if store.sessionRestoring && !store.authReady {
            HStack(spacing: 10) {
                ProgressView()
                Text("正在恢复登录状态……")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else if store.isLoggedIn, let profile = store.profile {
            HStack(spacing: 14) {
                SettingsAvatarPreview(avatarUrl: profile.avatarUrl, avatarCode: profile.avatar, nick: profile.nick)
                    .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(profile.nick)
                        .font(.headline)
                    if !profile.dingNick.isEmpty {
                        Text("钉钉：\(profile.dingNick)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !profile.mobile.isEmpty {
                        Text("手机号：\(profile.mobile)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("更换头像") {
                    showAvatarEditor = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("修改昵称")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("输入新昵称", text: $nickDraft)
                        .textFieldStyle(.roundedBorder)
                    Button("随机") {
                        Task { await generateRandomNick() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isGeneratingRandomNick)
                }
                HStack(spacing: 10) {
                    Button {
                        Task { await saveNickDraft() }
                    } label: {
                        Text(isSavingNick ? "保存中……" : "保存昵称")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(
                        isSavingNick
                            || nickDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || nickDraft.trimmingCharacters(in: .whitespacesAndNewlines) == profile.nick
                    )

                    if let profileNotice, !profileNotice.isEmpty {
                        Text(profileNotice)
                            .font(.caption)
                            .foregroundStyle(WeShirtStatusColor.idle)
                    }
                }
            }

            if let err = profileError {
                WeShirtErrorBanner(message: err.message, statusCode: err.status, eventId: err.eventId)
            }

            Divider()
                .padding(.top, 4)

            Button(role: .destructive) {
                showLogoutConfirm = true
            } label: {
                Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .padding(.top, 6)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("登录后可登记洗衣任务、接收洗完推送与灵动岛进度、参与楼栋频道交流，并使用 AI 洗衣助手。首次使用将自动创建账号。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if let authError = store.authError, !authError.isEmpty {
                    Text(authError)
                        .font(.footnote)
                        .foregroundStyle(WeShirtStatusColor.fault)
                }

                if store.showDingTalkOrganizationGuide {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("请用刚才授权的钉钉账号加入组织，加入后回到这里重新登录。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let invite = store.site?.dingTalkOrganizationInvite {
                            Link(destination: invite) {
                                Label("打开钉钉组织邀请", systemImage: "person.badge.plus")
                            }
                            .buttonStyle(.bordered)
                        } else if store.isLoadingDingTalkInvite {
                            ProgressView("正在读取组织邀请")
                                .controlSize(.small)
                        } else {
                            Text("请向管理员获取组织邀请。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    Task { await store.startDingTalkLogin() }
                } label: {
                    HStack(spacing: 8) {
                        if store.isLoggingIn {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "person.badge.key.fill")
                        }
                        Text(dingTalkLoginTitle)
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isLoggingIn)

                Text("仅支持通过官方钉钉客户端完成授权。如尚未安装钉钉，请先在 App Store 安装后再登录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var dingTalkLoginTitle: String {
        if store.isCheckingDingTalkMembership { return "正在核验钉钉账号组织身份……" }
        if store.isLoggingIn { return "正在登录……" }
        if store.showDingTalkOrganizationGuide { return "已加入，重新登录" }
        return "使用钉钉客户端登录"
    }

    // MARK: - Section 2: Building

    @ViewBuilder
    private var buildingSectionContent: some View {
        if enabledBuildings.isEmpty {
            Text("正在加载楼栋列表……")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            Picker(
                "当前楼栋",
                selection: Binding(
                    get: { store.selectedDorm ?? enabledBuildings.first?.code ?? "" },
                    set: { newCode in
                        Task {
                            await store.selectDorm(newCode, persistToProfile: store.isLoggedIn)
                        }
                    }
                )
            ) {
                ForEach(enabledBuildings) { building in
                    Text(building.name).tag(building.code)
                }
            }
            .pickerStyle(.menu)

            if store.isLoggedIn, let remaining = store.profile?.dormChangesRemaining {
                Text("账号剩余可修改楼栋次数：\(remaining) 次")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("访客状态下切换楼栋仅影响本地看板浏览，登录后将同步到个人账号。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Section 3: Notifications

    private var notifySummarySubtitle: String {
        if !store.isLoggedIn {
            return store.pendingGuestNotifyEnable ? "已预约登录后开启推送" : "未登录（可提前预约开启）"
        }
        let enabled = (store.profile?.notifyOn ?? true) && store.pushCoordinator.isSystemAuthorized
        return enabled ? "系统推送已开启" : "推送未完全开启"
    }

    @ViewBuilder
    private var notifySectionContent: some View {
        Toggle(
            "洗衣完成与排队提醒",
            isOn: Binding(
                get: {
                    store.isLoggedIn
                        ? (store.profile?.notifyOn ?? true)
                        : store.pendingGuestNotifyEnable
                },
                set: { newValue in
                    Task { await store.setGuestNotificationIntent(newValue) }
                }
            )
        )

        if !store.isLoggedIn {
            Text("未登录也可先打开此开关，下次完成钉钉登录后会自动开启提醒并向系统申请推送权限。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        if store.isLoggedIn {
            Toggle(
                "站点公告提醒",
                isOn: Binding(
                    get: { store.announcementsEnabled },
                    set: { newValue in
                        Task { try? await store.setAnnouncementsEnabled(newValue) }
                    }
                )
            )

            Picker(
                "洗完提前提醒",
                selection: Binding(
                    get: { store.profile?.notifyLeadMin ?? 0 },
                    set: { newLead in
                        Task { try? await store.updateNotifyPreferences(on: nil, leadMin: newLead) }
                    }
                )
            ) {
                Text("准点提醒（0 分钟）").tag(0)
                Text("提前 3 分钟").tag(3)
                Text("提前 5 分钟").tag(5)
                Text("提前 10 分钟").tag(10)
            }
            .pickerStyle(.menu)
        }

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("系统通知权限")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(notificationStatusText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(store.pushCoordinator.isSystemAuthorized ? WeShirtStatusColor.idle : WeShirtStatusColor.attention)
            }
            HStack {
                Text("APNs 通道状态")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(apnsStatusText)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        if store.pushCoordinator.authorizationStatus == .denied {
            Button {
                openSystemSettings()
            } label: {
                Label("前往 iOS 系统设置开启通知", systemImage: "gear")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }

        if store.isLoggedIn {
            Button {
                Task {
                    isTestingNotify = true
                    defer { isTestingNotify = false }
                    notifyTestFeedback = await store.testCurrentClientNotification()
                }
            } label: {
                HStack(spacing: 8) {
                    if isTestingNotify {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                    Text(isTestingNotify ? "正在发送本机测试推送……" : "测试本机推送")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(isTestingNotify)

            if let notifyTestFeedback, !notifyTestFeedback.isEmpty {
                Text(notifyTestFeedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var notificationStatusText: String {
        switch store.pushCoordinator.authorizationStatus {
        case .authorized: return "已授权"
        case .provisional: return "临时授权"
        case .ephemeral: return "短暂授权"
        case .denied: return "已拒绝"
        case .notDetermined: return "未申请"
        @unknown default: return "未知"
        }
    }

    private var apnsStatusText: String {
        let env = store.pushCoordinator.apnsEnvironment
        if store.pushCoordinator.isRegisteredWithServer {
            return "已注册（\(env)）"
        }
        if store.pushCoordinator.apnsTokenHex != nil {
            return "已获令牌待同步（\(env)）"
        }
        return "待注册（\(env)）"
    }

    // MARK: - Section 4: Favorites

    private var favoritesSummarySubtitle: String {
        guard let fav = store.favorites else { return "收藏机器与常洗时段提醒" }
        return "已收藏 \(fav.favorites.count) 台机器 · \(fav.timeWindows.count) 个时段"
    }

    @ViewBuilder
    private var favoritesSectionContent: some View {
        Text("收藏常用机器并设置每周习惯洗衣时段，系统会在空闲时优先展示并在列表顶部提示。")
            .font(.footnote)
            .foregroundStyle(.secondary)
        Button {
            showFavoriteSchedule = true
        } label: {
            Label("管理常用机器与时段", systemImage: "slider.horizontal.3")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!store.isLoggedIn)
    }

    // MARK: - Section 5: Widgets

    @ViewBuilder
    private var widgetsSectionContent: some View {
        Text("支持桌面 2×2、4×2 与锁屏圆形水波纹、锁屏矩形条 4 种原生小组件，自动跟随应用主题配色，退出登录自动清空。")
            .font(.footnote)
            .foregroundStyle(.secondary)
        Button {
            showWidgetManagement = true
        } label: {
            Label("预览小组件与添加说明", systemImage: "square.grid.2x2")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    // MARK: - Section 6: Display & 3D Performance

    @ViewBuilder
    private var displaySectionContent: some View {
        Picker(
            "外观模式",
            selection: Binding(
                get: { store.themeStore.appearance },
                set: { store.themeStore.appearance = $0 }
            )
        ) {
            ForEach(AppearanceMode.allCases) { mode in
                Text(mode.displayName).tag(mode)
            }
        }
        .pickerStyle(.segmented)

        HStack {
            Text("主题配色")
                .font(.subheadline)
            Spacer()
            Menu {
                ForEach(AccentPalette.allCases) { palette in
                    Button {
                        store.themeStore.palette = palette
                    } label: {
                        HStack {
                            Text(palette.displayName)
                            if store.themeStore.palette == palette {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(store.themeStore.palette.color)
                        .frame(width: 12, height: 12)
                    Text(store.themeStore.palette.displayName)
                        .font(.subheadline.weight(.medium))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.secondary.opacity(0.12), in: Capsule())
            }
        }

        Picker(
            "3D 洗衣房帧率与画质",
            selection: Binding(
                get: { store.themeStore.roomQuality },
                set: { store.themeStore.roomQuality = $0 }
            )
        ) {
            ForEach(RoomQualityPreference.allCases) { quality in
                Text(quality.displayName).tag(quality)
            }
        }
        .pickerStyle(.menu)

        Text("“自动适应”会根据本机屏幕刷新率、散热与 GPU 耗时在 120 / 80 / 60 / 30 帧之间自动平衡，静止画面时降为 0 帧休眠以节省电量。")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    // MARK: - Section 7: Privacy

    @ViewBuilder
    private var privacySectionContent: some View {
        Toggle("匿名性能与故障统计", isOn: $store.anonymousTelemetryEnabled)
        Text("仅汇总接口响应耗时、客户端错误码与 3D 渲染帧率档位，用于持续改进稳定性；绝不采集账号标识、聊天内容或设备识别码。")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    // MARK: - Section 8: AI Assistant

    @ViewBuilder
    private var assistantSectionContent: some View {
        Button {
            store.selectedTab = .assistant
        } label: {
            Label("打开 AI 助手对话", systemImage: "sparkles")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)

        AssistantMemoryAndMCPView(store: store)
    }

    // MARK: - Section 9: Admin & Inspection

    @ViewBuilder
    private var adminSectionContent: some View {
        if canInspect {
            Button {
                showInspectionSheet = true
            } label: {
                Label("进入整楼志愿巡检", systemImage: "checklist")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        if isAdminVisible {
            Button {
                showAdminPortal = true
            } label: {
                Label("打开管理后台", systemImage: "shield.lefthalf.filled")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    // MARK: - Section 10: App Update

    @ViewBuilder
    private var updateSectionContent: some View {
        HStack {
            Text("当前版本")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text("v\(store.appVersionString) (Build \(store.appBuildNumber))")
                .font(.subheadline.monospacedDigit())
        }

        if let manifest = store.updateCheckResult {
            VStack(alignment: .leading, spacing: 8) {
                if manifest.isNewer(thanBuild: store.appBuildNumber) {
                    Text("发现新版本：v\(manifest.version) (Build \(manifest.build))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                } else {
                    Text("当前已是最新测试版（v\(manifest.version)）")
                        .font(.footnote)
                        .foregroundStyle(WeShirtStatusColor.idle)
                }

                if let notes = manifest.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if manifest.isNewer(thanBuild: store.appBuildNumber) {
                    HStack(spacing: 10) {
                        if let rawURL = manifest.testflightUrl,
                           let url = URL(string: rawURL),
                           url.scheme?.lowercased() == "https" {
                            Link(destination: url) {
                                Label("前往 TestFlight 更新", systemImage: "arrow.up.right.square")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        Button("忽略此版本") {
                            store.ignoreUpdateBuild(String(manifest.build))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(10)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }

        Button {
            Task { await store.checkForAppUpdates(manual: true) }
        } label: {
            Label("检查新版本", systemImage: "arrow.clockwise")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    // MARK: - Section 11: About

    @ViewBuilder
    private var aboutSectionContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("WeShirt for iOS · v\(store.appVersionString)（Build \(store.appBuildNumber)）")
                .font(.subheadline.weight(.semibold))

            Text("WeShirt 是一款面向自助洗衣房场景的开源客户端，帮助你随时查看空闲机器、提前规划洗衣时间、接收洗完推送与灵动岛进度，并减少跑空与误拿衣物。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("当前服务运行于独立部署的 VPS 后端环境，支持原生 Metal 3D 洗衣房视图、APNs 系统推送、ActivityKit 灵动岛与桌面锁屏小组件。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let repoURL = URL(string: "https://github.com/LaokeQwQ/WeShirt-For-iOS") {
                Link(destination: repoURL) {
                    Label("项目开源仓库（GitHub）", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.footnote.weight(.medium))
                }
            }

            Text("Made by Laoke")
                .font(.caption.monospaced())
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
        }
    }

    // MARK: - Helpers

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { expandedSections.contains(id) },
            set: { expanded in
                if expanded {
                    expandedSections.insert(id)
                } else {
                    expandedSections.remove(id)
                }
            }
        )
    }

    private func syncNickDraft() {
        if let current = store.profile?.nick, !current.isEmpty {
            nickDraft = current
        }
    }

    private func generateRandomNick() async {
        isGeneratingRandomNick = true
        defer { isGeneratingRandomNick = false }
        profileNotice = nil
        profileError = nil
        do {
            let result = try await store.apiClient.fetchRandomProfile(field: "nick")
            if !result.nick.isEmpty {
                nickDraft = result.nick
                profileNotice = "已生成候选昵称，点击保存后生效"
            }
        } catch let err as APIError {
            profileError = err
        } catch {
            profileError = APIError.local(code: "random_failed", message: error.localizedDescription, status: 0)
        }
    }

    private func saveNickDraft() async {
        let trimmed = nickDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSavingNick = true
        defer { isSavingNick = false }
        profileNotice = nil
        profileError = nil
        do {
            _ = try await store.updateProfile(nick: trimmed)
            profileNotice = "昵称已保存"
        } catch let err as APIError {
            profileError = err
        } catch {
            profileError = APIError.local(code: "save_failed", message: error.localizedDescription, status: 0)
        }
    }

    private func openSystemSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #endif
    }
}

struct SettingsAvatarPreview: View {
    let avatarUrl: String
    let avatarCode: String
    let nick: String

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.accentColor.opacity(0.16))
            if let image = decodedDataURLImage(avatarUrl) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let url = URL(string: avatarUrl), url.scheme?.lowercased() == "https" {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().scaledToFill()
                    default:
                        fallbackBadge
                    }
                }
            } else {
                fallbackBadge
            }
        }
        .clipShape(Circle())
    }

    @ViewBuilder
    private var fallbackBadge: some View {
        if let preset = PresetAvatarCatalog.item(for: avatarCode) {
            ZStack {
                Circle().fill(preset.color.gradient)
                Image(systemName: preset.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
            }
        } else {
            Text(String(nick.prefix(1)).isEmpty ? "衣" : String(nick.prefix(1)))
                .font(.headline)
                .foregroundStyle(.tint)
        }
    }

    #if canImport(UIKit)
    private func decodedDataURLImage(_ raw: String) -> UIImage? {
        guard raw.hasPrefix("data:image/"), let comma = raw.firstIndex(of: ",") else { return nil }
        let base64 = String(raw[raw.index(after: comma)...])
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else { return nil }
        return UIImage(data: data)
    }
    #else
    private func decodedDataURLImage(_ raw: String) -> Never? { nil }
    #endif
}
