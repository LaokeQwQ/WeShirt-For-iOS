import SwiftUI
import WeShirtCore
#if canImport(UIKit)
import UIKit
#endif

/// Full Admin portal covering all 12 regular panels and 2 super-admin panels.
/// Enforces memory-only retention (`clearAll()` on exit) and screen-capture blur protection.
public struct AdminRootView: View {
    private let store: AppStore
    @State private var controller: AdminController
    @State private var navigationPath: [AdminPanelSection] = []
    @State private var showAccessCodeSheet = false
    @State private var accessCodeInput = ""
    @State private var jumpUserQuery: String = ""
    @State private var isScreenCaptured = false

    public init(store: AppStore) {
        self.store = store
        self._controller = State(initialValue: AdminController(
            apiClient: store.apiClient,
            fallbackAccess: store.access
        ))
    }

    public var body: some View {
        ZStack {
            NavigationStack(path: $navigationPath) {
                List {
                    identitySection

                    if let error = controller.errorState {
                        Section {
                            WeShirtErrorBanner(
                                message: error.message,
                                statusCode: error.statusCode,
                                eventId: error.eventId,
                                retryAction: {
                                    Task { await controller.loadPermissions() }
                                }
                            )
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                            .listRowBackground(Color.clear)
                        }
                    }

                    if let status = controller.statusMessage, !status.isEmpty {
                        Section {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(WeShirtStatusColor.idle)
                                Text(status)
                                    .font(.footnote)
                                Spacer()
                                Button("关闭") { controller.clearBanner() }
                                    .font(.caption)
                            }
                        }
                    }

                    ForEach(AdminPanelGroup.allCases) { group in
                        let sections = controller.visibleSections(in: group)
                        if !sections.isEmpty {
                            Section(group.title) {
                                ForEach(sections) { section in
                                    NavigationLink(value: section) {
                                        AdminSectionRow(
                                            section: section,
                                            canOperate: controller.canOperate(section)
                                        )
                                    }
                                }
                            }
                        }
                    }

                    if !controller.isLoading && !controller.hasAnyVisibleSection {
                        Section {
                            ContentUnavailableView(
                                "暂无后台权限",
                                systemImage: "lock.shield",
                                description: Text("当前账号没有可查看的管理面板。如有临时访问码，可点击上方入口进入。")
                            )
                        }
                    }
                }
                .navigationTitle("管理后台")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await controller.loadPermissions() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel("刷新权限")
                    }
                }
                .navigationDestination(for: AdminPanelSection.self) { section in
                    destinationView(for: section)
                }
            }
            .blur(radius: isScreenCaptured ? 16 : 0)
            .allowsHitTesting(!isScreenCaptured)

            if isScreenCaptured {
                AdminCaptureShieldOverlay()
            }
        }
        .sheet(isPresented: $showAccessCodeSheet) {
            tempAccessCodeLoginSheet
        }
        .task {
            updateCaptureStatus()
            controller.updateFallbackAccess(store.access)
            await controller.loadPermissions()
        }
        .onDisappear {
            controller.clearAll()
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            updateCaptureStatus()
        }
        #endif
    }

    @ViewBuilder
    private var identitySection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: controller.isSuperAdmin ? "crown.fill" : "shield.lefthalf.filled")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text(roleDisplayTitle)
                        .font(.headline)
                    Text(controller.isUsingTempAccessCode
                         ? "当前使用独立临时访问码会话，不改动钉钉登录态"
                         : "所有后台数据仅保留在内存中，离开页面自动清空")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)

            if controller.isUsingTempAccessCode {
                Button(role: .destructive) {
                    Task { await controller.logoutTempAdminSession() }
                } label: {
                    Label("退出临时访问码会话", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } else {
                Button {
                    accessCodeInput = ""
                    showAccessCodeSheet = true
                } label: {
                    Label("使用临时访问码进入（wac1.*）", systemImage: "key.horizontal")
                }
            }
        }
    }

    private var roleDisplayTitle: String {
        if !controller.identityLabel.isEmpty {
            return controller.identityLabel
        }
        switch controller.identityRole.lowercased() {
        case "super", "super_admin": return "总管"
        case "admin": return "管理员"
        case "operator": return "只读运营"
        case "volunteer", "inspector": return "志愿巡检"
        default: return "后台访客"
        }
    }

    @ViewBuilder
    private func destinationView(for section: AdminPanelSection) -> some View {
        switch section {
        case .dashboard:
            AdminDashboardPanelView(controller: controller, canOperate: controller.canOperate(.dashboard))
        case .users:
            AdminUsersPanelView(
                controller: controller,
                buildings: store.site?.buildings ?? [],
                initialQuery: jumpUserQuery,
                canOperate: controller.canOperate(.users)
            )
        case .machines:
            AdminMachinesPanelView(
                controller: controller,
                buildings: store.site?.buildings ?? [],
                defaultDorm: store.selectedDorm ?? "",
                canOperate: controller.canOperate(.machines),
                onJumpToUser: { userId in
                    jumpUserQuery = userId
                    navigationPath.append(.users)
                }
            )
        case .machineTime:
            AdminMachineTimePanelView(
                controller: controller,
                buildings: store.site?.buildings ?? [],
                defaultDorm: store.selectedDorm ?? "",
                canOperate: controller.canOperate(.machineTime)
            )
        case .messages:
            AdminMessagesPanelView(controller: controller, canOperate: controller.canOperate(.messages))
        case .operations:
            AdminOperationsPanelView(controller: controller, canOperate: controller.canOperate(.operations))
        case .announcements:
            AdminAnnouncementsPanelView(
                controller: controller,
                buildings: store.site?.buildings ?? [],
                canOperate: controller.canOperate(.announcements)
            )
        case .site:
            AdminSitePanelView(controller: controller, canOperate: controller.canOperate(.site))
        case .telemetry:
            AdminTelemetryPanelView(controller: controller)
        case .audits:
            AdminAuditsPanelView(controller: controller, canOperate: controller.canOperate(.audits))
        case .assistant:
            AdminAssistantPanelView(controller: controller, canOperate: controller.canOperate(.assistant))
        case .system:
            AdminSystemPanelView(controller: controller, canOperate: controller.canOperate(.system))
        case .permissions:
            AdminPermissionsPanelView(
                controller: controller,
                buildings: store.site?.buildings ?? [],
                canOperate: controller.canOperate(.permissions)
            )
        case .accessCodes:
            AdminAccessCodesPanelView(controller: controller, canOperate: controller.canOperate(.accessCodes))
        }
    }

    private var tempAccessCodeLoginSheet: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("粘贴 wac1. 开头的临时访问码", text: $accessCodeInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("临时访问码")
                } footer: {
                    Text("该访问码仅用于当前后台会话的 X-Admin-Token 校验，不会覆盖或影响你的钉钉账号登录状态。")
                }
            }
            .navigationTitle("临时访问码登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAccessCodeSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("进入") {
                        Task {
                            let ok = await controller.loginWithAccessCode(accessCodeInput)
                            if ok {
                                accessCodeInput = ""
                                showAccessCodeSheet = false
                            }
                        }
                    }
                    .disabled(accessCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || controller.isMutating)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func updateCaptureStatus() {
        #if canImport(UIKit)
        isScreenCaptured = UIScreen.main.isCaptured
        #endif
    }
}

private struct AdminSectionRow: View {
    let section: AdminPanelSection
    let canOperate: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: section.systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(section.title)
                        .font(.body.weight(.medium))
                    if !canOperate {
                        Text("只读")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.secondary.opacity(0.15), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(section.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

public struct AdminCaptureShieldOverlay: View {
    public init() {}

    public var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.primary)
                Text("已启用防录屏保护")
                    .font(.headline)
                Text("检测到正在录屏或投屏，后台敏感数据、手机号与留证照片已自动隐藏。停止录屏后自动恢复显示。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .padding(24)
        }
        .accessibilityIdentifier("admin-capture-shield")
    }
}
