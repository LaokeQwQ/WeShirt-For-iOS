import SwiftUI
import UniformTypeIdentifiers
import WeShirtCore
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 6. Operations & Push Diagnostics

public struct AdminOperationsPanelView: View {
    let controller: AdminController
    let canOperate: Bool

    @State private var hourlyBroadcastEnabled = false
    @State private var alertCheckEnabled = true

    private var alerts: [JSONValue] {
        controller.operationsPayload?["alerts"]?.arrayValue ?? []
    }

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadOperations() }
            }

            if canOperate {
                Section("运营开关") {
                    Toggle("整点空闲播报", isOn: $hourlyBroadcastEnabled)
                    Toggle("异常同步告警", isOn: $alertCheckEnabled)
                    Button("保存运营开关") {
                        Task {
                            await controller.updateOperations([
                                "hourlyBroadcast": .bool(hourlyBroadcastEnabled),
                                "alertsEnabled": .bool(alertCheckEnabled),
                            ])
                        }
                    }
                    .disabled(controller.isMutating)
                }

                Section("通知通道自检") {
                    Button {
                        Task { await controller.runNotifyCheck() }
                    } label: {
                        Label("检查通知通道状态", systemImage: "checkmark.bubble")
                    }
                    Button {
                        Task { await controller.sendAdminNotifyTest() }
                    } label: {
                        Label("发送管理员测试通知", systemImage: "paperplane")
                    }
                    Button(role: .destructive) {
                        Task { await controller.resetCallbackStats() }
                    } label: {
                        Label("重置回调统计", systemImage: "arrow.counterclockwise")
                    }
                }
            }

            if !alerts.isEmpty {
                Section("活动告警（\(alerts.count)）") {
                    ForEach(Array(alerts.enumerated()), id: \.offset) { _, alert in
                        let aid = alert["id"]?.stringValue ?? ""
                        let title = alert["title"]?.stringValue ?? alert["message"]?.stringValue ?? "告警"
                        let status = alert["status"]?.stringValue ?? "open"
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title)
                                    .font(.subheadline)
                                Text("状态：\(status)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if canOperate && !aid.isEmpty && status != "resolved" {
                                Button("确认") {
                                    Task {
                                        await controller.acknowledgeAlert(id: aid)
                                        await controller.loadOperations()
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }

            if let notifyCheck = controller.notifyCheckPayload {
                Section("通道检测结果") {
                    AdminJSONSummaryRows(value: notifyCheck)
                }
            }

            if let ops = controller.operationsPayload {
                Section("运营原始概览") {
                    AdminJSONSummaryRows(value: ops)
                }
            }
        }
        .navigationTitle("运营与推送")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await controller.loadOperations()
            syncFields()
        }
        .onChange(of: controller.operationsPayload) { _, _ in
            syncFields()
        }
    }

    private func syncFields() {
        hourlyBroadcastEnabled = controller.operationsPayload?["hourlyBroadcast"]?.boolValue ?? false
        alertCheckEnabled = controller.operationsPayload?["alertsEnabled"]?.boolValue ?? true
    }
}

// MARK: - 7. Announcements

public struct AdminAnnouncementsPanelView: View {
    let controller: AdminController
    let buildings: [BuildingOption]
    let canOperate: Bool

    @State private var showEditor = false
    @State private var editingId: String?
    @State private var editingVersion: Int?
    @State private var titleInput = ""
    @State private var markdownInput = ""
    @State private var enabledInput = true
    @State private var selectedDorms: Set<String> = []

    private var announcements: [JSONValue] {
        controller.announcementsPayload?["announcements"]?.arrayValue
            ?? controller.announcementsPayload?.arrayValue
            ?? []
    }

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadAdminAnnouncements() }
            }

            Section("公告列表（\(announcements.count)）") {
                if announcements.isEmpty && !controller.isLoading {
                    Text("暂无公告")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(announcements.enumerated()), id: \.offset) { _, ann in
                        let aid = ann["id"]?.stringValue ?? ""
                        let title = ann["title"]?.stringValue ?? "未命名公告"
                        let md = ann["markdown"]?.stringValue ?? ann["content"]?.stringValue ?? ""
                        let version = ann["version"]?.intValue ?? 1
                        let enabled = ann["enabled"]?.boolValue ?? true
                        let dorms = ann["dorms"]?.arrayValue?.compactMap(\.stringValue) ?? []

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(title)
                                    .font(.headline)
                                Spacer()
                                Text("v\(version) · \(enabled ? "已发布" : "草稿")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !md.isEmpty {
                                Text(md)
                                    .font(.footnote)
                                    .lineLimit(3)
                                    .foregroundStyle(.secondary)
                            }
                            if canOperate {
                                HStack(spacing: 8) {
                                    Button("编辑") {
                                        editingId = aid
                                        editingVersion = version
                                        titleInput = title
                                        markdownInput = md
                                        enabledInput = enabled
                                        selectedDorms = Set(dorms)
                                        showEditor = true
                                    }
                                    if !aid.isEmpty {
                                        Button("删除", role: .destructive) {
                                            Task {
                                                await controller.deleteAnnouncement(id: aid)
                                                await controller.loadAdminAnnouncements()
                                            }
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("公告管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canOperate {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editingId = nil
                        editingVersion = nil
                        titleInput = ""
                        markdownInput = ""
                        enabledInput = true
                        selectedDorms = []
                        showEditor = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建公告")
                }
            }
        }
        .sheet(isPresented: $showEditor) {
            NavigationStack {
                Form {
                    Section("内容") {
                        TextField("公告标题", text: $titleInput)
                        Toggle("启用展示", isOn: $enabledInput)
                        TextEditor(text: $markdownInput)
                            .frame(minHeight: 160)
                    }
                    Section("覆盖楼栋（留空为全站）") {
                        ForEach(buildings) { b in
                            Toggle(b.name, isOn: Binding(
                                get: { selectedDorms.contains(b.code) },
                                set: { included in
                                    if included { selectedDorms.insert(b.code) }
                                    else { selectedDorms.remove(b.code) }
                                }
                            ))
                        }
                    }
                    if let editingVersion {
                        Section {
                            LabeledContent("乐观锁版本", value: "v\(editingVersion)")
                        }
                    }
                }
                .navigationTitle(editingId == nil ? "发布公告" : "编辑公告")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showEditor = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            Task {
                                let ok = await controller.saveAnnouncement(
                                    id: editingId,
                                    title: titleInput,
                                    markdown: markdownInput,
                                    version: editingVersion,
                                    enabled: enabledInput,
                                    dorms: Array(selectedDorms).sorted()
                                )
                                if ok {
                                    showEditor = false
                                    await controller.loadAdminAnnouncements()
                                }
                            }
                        }
                        .disabled(titleInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || controller.isMutating)
                    }
                }
            }
        }
        .task {
            await controller.loadAdminAnnouncements()
        }
    }
}

// MARK: - 8. Site & Building Groups

public struct AdminSitePanelView: View {
    let controller: AdminController
    let canOperate: Bool

    @State private var siteName = ""
    @State private var schoolName = ""
    @State private var editableBuildings: [EditableBuildingRow] = []

    private struct EditableBuildingRow: Identifiable {
        let id = UUID()
        var code: String
        var name: String
        var enabled: Bool
    }

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadSiteSettings() }
            }

            Section("站点基础信息") {
                TextField("站点名称", text: $siteName)
                    .disabled(!canOperate)
                TextField("所属单位或校区标识", text: $schoolName)
                    .disabled(!canOperate)
            }

            Section("楼栋配置（最多 30 栋）") {
                ForEach($editableBuildings) { $row in
                    HStack(spacing: 8) {
                        TextField("编码", text: $row.code)
                            .frame(maxWidth: 96)
                            .textInputAutocapitalization(.never)
                            .disabled(!canOperate)
                        TextField("显示名称", text: $row.name)
                            .disabled(!canOperate)
                        Toggle("", isOn: $row.enabled)
                            .labelsHidden()
                            .disabled(!canOperate)
                    }
                }
                if canOperate && editableBuildings.count < 30 {
                    Button {
                        editableBuildings.append(EditableBuildingRow(code: "", name: "", enabled: true))
                    } label: {
                        Label("新增一栋楼", systemImage: "plus.circle")
                    }
                }
            }

            if canOperate {
                Section {
                    Button("保存站点与楼栋配置") {
                        let validBuildings: [JSONValue] = editableBuildings
                            .filter { !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                            .prefix(30)
                            .map { row in
                                .object([
                                    "code": .string(row.code.trimmingCharacters(in: .whitespacesAndNewlines)),
                                    "name": .string(row.name.trimmingCharacters(in: .whitespacesAndNewlines)),
                                    "enabled": .bool(row.enabled),
                                ])
                            }
                        Task {
                            _ = await controller.updateSiteSettings([
                                "siteName": .string(siteName.trimmingCharacters(in: .whitespacesAndNewlines)),
                                "schoolName": .string(schoolName.trimmingCharacters(in: .whitespacesAndNewlines)),
                                "buildings": .array(validBuildings),
                            ])
                        }
                    }
                    .disabled(controller.isMutating)
                }
            }

            if let groups = controller.buildingGroupsPayload {
                Section("楼栋分组") {
                    AdminJSONSummaryRows(value: groups)
                }
            }
        }
        .navigationTitle("站点与楼栋")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await controller.loadSiteSettings()
            syncSiteFields()
        }
        .onChange(of: controller.sitePayload) { _, _ in
            syncSiteFields()
        }
    }

    private func syncSiteFields() {
        guard let payload = controller.sitePayload else { return }
        siteName = payload["siteName"]?.stringValue ?? payload["name"]?.stringValue ?? ""
        schoolName = payload["schoolName"]?.stringValue ?? ""
        if let rawBuildings = payload["buildings"]?.arrayValue {
            editableBuildings = rawBuildings.map { item in
                EditableBuildingRow(
                    code: item["code"]?.stringValue ?? "",
                    name: item["name"]?.stringValue ?? "",
                    enabled: item["enabled"]?.boolValue ?? true
                )
            }
        }
    }
}

// MARK: - 9. Telemetry

public struct AdminTelemetryPanelView: View {
    let controller: AdminController

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadTelemetry() }
            }

            Section("接口与 3D 性能统计（匿名聚合）") {
                if let payload = controller.telemetryPayload {
                    AdminJSONSummaryRows(value: payload)
                } else if controller.isLoading {
                    ProgressView("正在加载遥测汇总……")
                } else {
                    Text("暂无遥测数据")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("监控遥测")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await controller.loadTelemetry()
        }
        .task {
            await controller.loadTelemetry()
        }
    }
}

// MARK: - 10. Audits & Urge Proof Photos

public struct AdminAuditsPanelView: View {
    let controller: AdminController
    let canOperate: Bool

    private enum SubTab: String, CaseIterable, Identifiable {
        case logs = "审计日志"
        case urgePhotos = "催取留证"
        var id: String { rawValue }
    }

    @State private var subTab: SubTab = .logs
    @State private var searchQuery = ""
    @State private var exportedCSVURL: URL?
    @State private var viewingPhotoTitle: String?

    private var logs: [JSONValue] {
        controller.auditLogsPayload?["logs"]?.arrayValue
            ?? controller.auditLogsPayload?["items"]?.arrayValue
            ?? controller.auditLogsPayload?.arrayValue
            ?? []
    }

    private var urgeAudits: [JSONValue] {
        controller.urgeAuditsPayload?["audits"]?.arrayValue
            ?? controller.urgeAuditsPayload?["items"]?.arrayValue
            ?? controller.urgeAuditsPayload?.arrayValue
            ?? []
    }

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await reloadTab() }
            }

            Section {
                Picker("模块", selection: $subTab) {
                    ForEach(SubTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
            }

            if subTab == .logs {
                Section("检索与导出") {
                    HStack(spacing: 8) {
                        TextField("按事件编号（evt_...）或操作过滤", text: $searchQuery)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("查询") {
                            Task { await controller.loadAuditLogs(query: searchQuery) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    HStack(spacing: 12) {
                        Button("导出 CSV") {
                            Task { exportedCSVURL = await controller.exportAuditLogsCSV() }
                        }
                        if let exportedCSVURL {
                            ShareLink("分享文件", item: exportedCSVURL)
                                .font(.footnote.weight(.semibold))
                        }
                    }

                    if canOperate {
                        Button("清理过期审计日志", role: .destructive) {
                            Task {
                                await controller.pruneAuditLogs()
                                await controller.loadAuditLogs(query: searchQuery)
                            }
                        }
                    }
                }

                Section("日志记录（\(logs.count)）") {
                    ForEach(Array(logs.enumerated()), id: \.offset) { _, row in
                        let eventId = row["eventId"]?.stringValue ?? ""
                        let action = row["action"]?.stringValue ?? row["path"]?.stringValue ?? "操作"
                        let at = row["at"]?.stringValue ?? row["createdAt"]?.stringValue ?? ""
                        VStack(alignment: .leading, spacing: 3) {
                            Text(action)
                                .font(.subheadline.weight(.medium))
                            Text("\(eventId) · \(at)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                if canOperate {
                    Section {
                        Button("清理过期留证照片", role: .destructive) {
                            Task {
                                await controller.purgeAuditPhotos()
                                await controller.loadUrgeAudits()
                            }
                        }
                    }
                }

                Section("催取留证记录（\(urgeAudits.count)）") {
                    if urgeAudits.isEmpty && !controller.isLoading {
                        Text("暂无催取留证记录")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(urgeAudits.enumerated()), id: \.offset) { _, row in
                            let auditId = row["id"]?.stringValue ?? ""
                            let machineName = row["machineName"]?.stringValue ?? row["machineId"]?.stringValue ?? ""
                            let at = row["at"]?.stringValue ?? row["createdAt"]?.stringValue ?? ""
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(machineName) · \(at)")
                                    .font(.subheadline.weight(.semibold))
                                if !auditId.isEmpty {
                                    HStack(spacing: 8) {
                                        Button("查看机内照") {
                                            viewingPhotoTitle = "机内留证照片"
                                            Task { await controller.loadUrgeAuditPhoto(auditId: auditId, kind: "occupied") }
                                        }
                                        Button("查看周边照") {
                                            viewingPhotoTitle = "周边留证照片"
                                            Task { await controller.loadUrgeAuditPhoto(auditId: auditId, kind: "around") }
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .navigationTitle("审计与留证")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: Binding(
            get: { viewingPhotoTitle != nil },
            set: { if !$0 { viewingPhotoTitle = nil; controller.clearUrgePhoto() } }
        )) {
            NavigationStack {
                Group {
                    if let dataURL = controller.urgePhotoDataURL,
                       let image = decodeBase64DataURLImage(dataURL) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .padding()
                    } else if controller.isLoading {
                        ProgressView("正在加载留证照片……")
                    } else {
                        ContentUnavailableView("无法加载照片", systemImage: "photo")
                    }
                }
                .navigationTitle(viewingPhotoTitle ?? "留证照片")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") {
                            viewingPhotoTitle = nil
                            controller.clearUrgePhoto()
                        }
                    }
                }
            }
        }
        .onChange(of: subTab) { _, _ in
            Task { await reloadTab() }
        }
        .task {
            await reloadTab()
        }
    }

    private func reloadTab() async {
        switch subTab {
        case .logs: await controller.loadAuditLogs(query: searchQuery)
        case .urgePhotos: await controller.loadUrgeAudits()
        }
    }

    #if canImport(UIKit)
    private func decodeBase64DataURLImage(_ dataURL: String) -> UIImage? {
        let base64Part: String
        if let comma = dataURL.firstIndex(of: ",") {
            base64Part = String(dataURL[dataURL.index(after: comma)...])
        } else {
            base64Part = dataURL
        }
        guard let data = Data(base64Encoded: base64Part, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return UIImage(data: data)
    }
    #endif
}

// MARK: - 11. AI Assistant Config

public struct AdminAssistantPanelView: View {
    let controller: AdminController
    let canOperate: Bool

    @State private var enabled = true
    @State private var providerProtocol = "openai_responses"
    @State private var baseUrl = ""
    @State private var modelName = ""
    @State private var apiKeyInput = ""
    @State private var dailyLimit = 1000
    @State private var minuteLimit = 30
    @State private var deepThinkingEnabled = false

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadAdminAssistant() }
            }

            Section("模型与协议配置") {
                Toggle("启用全站 AI 助手", isOn: $enabled)
                    .disabled(!canOperate)
                Picker("接口协议", selection: $providerProtocol) {
                    Text("OpenAI Responses").tag("openai_responses")
                    Text("OpenAI Chat Completions").tag("openai_chat")
                    Text("Anthropic Messages").tag("anthropic_messages")
                }
                .disabled(!canOperate)

                TextField("Base URL（https://...）", text: $baseUrl)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(!canOperate)

                TextField("模型名称", text: $modelName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(!canOperate)

                if canOperate {
                    SecureField("更新 API Key（留空保持不变）", text: $apiKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task {
                            await controller.discoverAssistantModels(
                                provider: providerProtocol,
                                baseUrl: baseUrl,
                                apiKey: apiKeyInput
                            )
                        }
                    } label: {
                        Label("探测可用模型", systemImage: "sparkle.magnifyingglass")
                    }
                    .disabled(baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || controller.isMutating)
                }
            }

            if !controller.discoveredModels.isEmpty {
                Section("探测到的模型（点击填入）") {
                    ForEach(controller.discoveredModels, id: \.self) { model in
                        Button(model) {
                            modelName = model
                        }
                    }
                }
            }

            Section("思考模式与限流") {
                Toggle("开放深度思考开关", isOn: $deepThinkingEnabled)
                    .disabled(!canOperate)
                Stepper("单人每日上限：\(dailyLimit) 次", value: $dailyLimit, in: 10...5000, step: 50)
                    .disabled(!canOperate)
                Stepper("单人每分钟上限：\(minuteLimit) 次", value: $minuteLimit, in: 1...60)
                    .disabled(!canOperate)

                if canOperate {
                    Button("保存 AI 助手配置") {
                        var patch: [String: JSONValue] = [
                            "enabled": .bool(enabled),
                            "protocol": .string(providerProtocol),
                            "baseUrl": .string(baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)),
                            "model": .string(modelName.trimmingCharacters(in: .whitespacesAndNewlines)),
                            "deepThinkingEnabled": .bool(deepThinkingEnabled),
                            "dailyLimit": .int(dailyLimit),
                            "minuteLimit": .int(minuteLimit),
                        ]
                        let trimmedKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedKey.isEmpty {
                            patch["apiKey"] = .string(trimmedKey)
                        }
                        Task {
                            if await controller.updateAdminAssistant(patch) {
                                apiKeyInput = ""
                            }
                        }
                    }
                    .disabled(controller.isMutating)
                }
            }
        }
        .navigationTitle("AI 助手配置")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await controller.loadAdminAssistant()
            syncFields()
        }
        .onChange(of: controller.assistantPayload) { _, _ in
            syncFields()
        }
    }

    private func syncFields() {
        guard let p = controller.assistantPayload else { return }
        enabled = p["enabled"]?.boolValue ?? true
        providerProtocol = p["protocol"]?.stringValue ?? p["provider"]?.stringValue ?? "openai_responses"
        baseUrl = p["baseUrl"]?.stringValue ?? ""
        modelName = p["model"]?.stringValue ?? ""
        deepThinkingEnabled = p["deepThinkingEnabled"]?.boolValue ?? false
        dailyLimit = p["dailyLimit"]?.intValue ?? 1000
        minuteLimit = p["minuteLimit"]?.intValue ?? 30
    }
}

// MARK: - 12. System & Upstream Accounts

public struct AdminSystemPanelView: View {
    let controller: AdminController
    let canOperate: Bool

    @State private var phoneInput = ""
    @State private var smsCodeInput = ""

    private var accounts: [JSONValue] {
        controller.upstreamAccountsPayload?["accounts"]?.arrayValue
            ?? controller.upstreamAccountsPayload?.arrayValue
            ?? []
    }

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadSystemOverview() }
            }

            Section("诊断工具") {
                Button {
                    Task { await controller.runHaierDiagnostics() }
                } label: {
                    Label("运行上游海尔诊断", systemImage: "waveform.path.ecg")
                }
                if canOperate {
                    Button {
                        Task { await controller.probeUpstreamAccounts() }
                    } label: {
                        Label("探测账号池状态", systemImage: "antenna.radiowaves.left.and.right")
                    }
                }
            }

            if canOperate {
                Section("短信登录新增上游账号") {
                    TextField("手机号", text: $phoneInput)
                        .keyboardType(.phonePad)
                    HStack {
                        TextField("短信验证码", text: $smsCodeInput)
                            .keyboardType(.numberPad)
                        Button("发验证码") {
                            Task { _ = await controller.sendUpstreamLoginCode(phone: phoneInput) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(phoneInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || controller.isMutating)
                    }
                    Button("登录入池") {
                        Task {
                            if await controller.loginUpstreamAccount(phone: phoneInput, code: smsCodeInput) {
                                phoneInput = ""
                                smsCodeInput = ""
                            }
                        }
                    }
                    .disabled(phoneInput.isEmpty || smsCodeInput.isEmpty || controller.isMutating)
                }
            }

            Section("上游账号池（\(accounts.count)）") {
                if accounts.isEmpty && !controller.isLoading {
                    Text("暂无上游账号")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(accounts.enumerated()), id: \.offset) { _, acc in
                        let aid = acc["id"]?.stringValue ?? ""
                        let label = acc["maskedPhone"]?.stringValue ?? acc["name"]?.stringValue ?? aid
                        let status = acc["status"]?.stringValue ?? "unknown"
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(label)
                                    .font(.subheadline.weight(.medium))
                                Text("状态：\(status)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if canOperate && !aid.isEmpty {
                                Button("移除", role: .destructive) {
                                    Task { await controller.deleteUpstreamAccount(id: aid) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }

            if let info = controller.upstreamInfoPayload {
                Section("上游接口信息") {
                    AdminJSONSummaryRows(value: info)
                }
            }

            if let diag = controller.haierDiagPayload {
                Section("海尔诊断结果") {
                    AdminJSONSummaryRows(value: diag)
                }
            }
        }
        .navigationTitle("系统与账号池")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await controller.loadSystemOverview()
        }
    }
}

// MARK: - 13. Super-Admin Permissions

public struct AdminPermissionsPanelView: View {
    let controller: AdminController
    let buildings: [BuildingOption]
    let canOperate: Bool

    private static let all18Resources: [(key: String, title: String)] = [
        ("board", "看板浏览"),
        ("tasks", "洗衣任务"),
        ("queue", "排队预约"),
        ("messages", "社区频道"),
        ("social", "好友与代取"),
        ("assistant", "个人 AI 助手"),
        ("inspections", "志愿巡检"),
        ("adminDashboard", "后台总览"),
        ("adminUsers", "用户管理"),
        ("adminMachines", "机器与校准"),
        ("adminMessages", "社区治理"),
        ("adminOperations", "运营与推送"),
        ("adminTelemetry", "监控遥测"),
        ("adminAnnouncements", "公告管理"),
        ("adminSite", "站点与楼栋"),
        ("adminAssistant", "AI 助手配置"),
        ("adminSystem", "系统与账号池"),
        ("adminAudit", "审计日志"),
    ]

    @State private var editingTarget: JSONValue?
    @State private var editRole = "user"
    @State private var editBuildings: Set<String> = []
    @State private var editOverrides: [String: [String: Bool]] = [:]

    private var members: [JSONValue] {
        controller.permissionsDirectoryPayload?["users"]?.arrayValue
            ?? controller.permissionsDirectoryPayload?["items"]?.arrayValue
            ?? controller.permissionsDirectoryPayload?.arrayValue
            ?? []
    }

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadPermissionsDirectory() }
            }

            Section("已授权成员（\(members.count)）") {
                if members.isEmpty && !controller.isLoading {
                    Text("暂无成员权限记录")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(members.enumerated()), id: \.offset) { _, member in
                        let uid = member["id"]?.stringValue ?? member["userId"]?.stringValue ?? ""
                        let nick = member["nick"]?.stringValue ?? uid
                        let role = member["role"]?.stringValue ?? "user"
                        let bList = member["buildings"]?.arrayValue?.compactMap(\.stringValue) ?? []
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(nick)（\(role)）")
                                    .font(.subheadline.weight(.semibold))
                                Text(bList.isEmpty ? "范围：全部楼栋" : "范围：\(bList.joined(separator: "、"))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if canOperate && !uid.isEmpty {
                                Button("配置") {
                                    prepareEditor(for: member)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("成员权限")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: Binding(
            get: { editingTarget != nil },
            set: { if !$0 { editingTarget = nil } }
        )) {
            NavigationStack {
                Form {
                    Section("基础角色") {
                        Picker("角色", selection: $editRole) {
                            Text("普通用户（user）").tag("user")
                            Text("志愿巡检（volunteer）").tag("volunteer")
                            Text("只读运营（operator）").tag("operator")
                            Text("管理员（admin）").tag("admin")
                            Text("总管（super）").tag("super")
                        }
                    }

                    Section("楼栋范围（留空代表全部楼栋）") {
                        ForEach(buildings) { b in
                            Toggle(b.name, isOn: Binding(
                                get: { editBuildings.contains(b.code) },
                                set: { included in
                                    if included { editBuildings.insert(b.code) }
                                    else { editBuildings.remove(b.code) }
                                }
                            ))
                        }
                    }

                    Section("18 项资源权限覆盖") {
                        ForEach(Self.all18Resources, id: \.key) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.title)
                                    .font(.subheadline.weight(.medium))
                                HStack(spacing: 20) {
                                    Toggle("查看", isOn: resourceBinding(key: item.key, field: "view"))
                                    Toggle("操作", isOn: resourceBinding(key: item.key, field: "operate"))
                                }
                                .font(.caption)
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    if let uid = editingTarget?["id"]?.stringValue ?? editingTarget?["userId"]?.stringValue {
                        Section {
                            Button("重置为默认角色权限", role: .destructive) {
                                Task {
                                    await controller.resetUserPermissions(userId: uid)
                                    editingTarget = nil
                                    await controller.loadPermissionsDirectory()
                                }
                            }
                        }
                    }
                }
                .navigationTitle("配置成员权限")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { editingTarget = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            guard let uid = editingTarget?["id"]?.stringValue ?? editingTarget?["userId"]?.stringValue else { return }
                            Task {
                                let ok = await controller.updateUserPermissions(
                                    userId: uid,
                                    role: editRole,
                                    buildings: Array(editBuildings).sorted(),
                                    overrides: editOverrides
                                )
                                if ok {
                                    editingTarget = nil
                                    await controller.loadPermissionsDirectory()
                                }
                            }
                        }
                    }
                }
            }
        }
        .task {
            await controller.loadPermissionsDirectory()
        }
    }

    private func prepareEditor(for member: JSONValue) {
        editingTarget = member
        editRole = member["role"]?.stringValue ?? "user"
        editBuildings = Set(member["buildings"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        var mapped: [String: [String: Bool]] = [:]
        if let rawPerms = member["permissions"]?.objectValue {
            for (k, v) in rawPerms {
                mapped[k] = [
                    "view": v["view"]?.boolValue ?? false,
                    "operate": v["operate"]?.boolValue ?? false,
                ]
            }
        }
        editOverrides = mapped
    }

    private func resourceBinding(key: String, field: String) -> Binding<Bool> {
        Binding(
            get: { editOverrides[key]?[field] ?? false },
            set: { newValue in
                var entry = editOverrides[key] ?? ["view": false, "operate": false]
                entry[field] = newValue
                if field == "operate" && newValue {
                    entry["view"] = true
                }
                editOverrides[key] = entry
            }
        )
    }
}

// MARK: - 14. Super-Admin Temporary Access Codes

public struct AdminAccessCodesPanelView: View {
    let controller: AdminController
    let canOperate: Bool

    @State private var showCreateSheet = false
    @State private var codeName = ""
    @State private var codeNote = ""
    @State private var ttlHours = 12
    @State private var copiedOnce = false

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadAccessCodes() }
            }

            Section("已签发访问码（\(controller.accessCodes.count)）") {
                if controller.accessCodes.isEmpty && !controller.isLoading {
                    Text("当前没有有效的临时访问码")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(controller.accessCodes) { code in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(code.name)
                                    .font(.headline)
                                Spacer()
                                Text(code.revoked == true ? "已吊销" : "有效")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(code.revoked == true ? Color.secondary : WeShirtStatusColor.idle)
                            }
                            if let preview = code.preview, !preview.isEmpty {
                                Text("前缀：\(preview)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            if let note = code.note, !note.isEmpty {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let exp = code.expiresAt {
                                Text("过期时间：\(exp.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if canOperate && code.revoked != true {
                                Button("吊销此访问码", role: .destructive) {
                                    Task { await controller.revokeAccessCode(id: code.id) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("临时访问码")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canOperate {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        codeName = ""
                        codeNote = ""
                        ttlHours = 12
                        showCreateSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("签发访问码")
                }
            }
        }
        .sheet(isPresented: $showCreateSheet) {
            NavigationStack {
                Form {
                    Section {
                        TextField("用途名称（例如 夜间值班巡检）", text: $codeName)
                        TextField("备注（选填）", text: $codeNote)
                        Picker("有效期", selection: $ttlHours) {
                            Text("12 小时（默认）").tag(12)
                            Text("24 小时").tag(24)
                            Text("72 小时（3 天）").tag(72)
                            Text("168 小时（7 天）").tag(168)
                            Text("720 小时（30 天上限）").tag(720)
                        }
                    } header: {
                        Text("访问码信息")
                    } footer: {
                        Text("提交时携带幂等键，明文仅在生成后展示一次，关闭后无法再次查看。")
                    }
                }
                .navigationTitle("签发临时访问码")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showCreateSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("生成") {
                            Task {
                                let ok = await controller.createAccessCode(
                                    name: codeName,
                                    note: codeNote,
                                    ttlHours: ttlHours
                                )
                                if ok {
                                    showCreateSheet = false
                                    copiedOnce = false
                                }
                            }
                        }
                        .disabled(codeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || controller.isMutating)
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: Binding(
            get: { controller.newlyCreatedAccessCode != nil },
            set: { if !$0 { controller.newlyCreatedAccessCode = nil } }
        )) {
            if let created = controller.newlyCreatedAccessCode {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("请立即保存此临时访问码")
                            .font(.headline)
                        Text("此明文仅展示一次，关闭后服务端和客户端都不会再次显示。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(created.code)
                            .font(.footnote.monospaced())
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .textSelection(.enabled)

                        Button {
                            copySensitiveCode(created.code)
                            copiedOnce = true
                        } label: {
                            Label(copiedOnce ? "已安全复制到本机剪贴板（120 秒过期）" : "仅本机安全复制", systemImage: copiedOnce ? "checkmark" : "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Spacer()
                    }
                    .padding(20)
                    .navigationTitle("新临时访问码")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("我已保存并关闭") {
                                controller.newlyCreatedAccessCode = nil
                            }
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
        .task {
            await controller.loadAccessCodes()
        }
    }

    private func copySensitiveCode(_ plaintext: String) {
        #if canImport(UIKit)
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: plaintext]],
            options: [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(120),
            ]
        )
        #endif
    }
}
