import SwiftUI
import WeShirtCore

// MARK: - 1. Dashboard & Sync

public struct AdminDashboardPanelView: View {
    let controller: AdminController
    let canOperate: Bool

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadDashboard() }
            }

            if canOperate {
                Section("快捷操作") {
                    Button {
                        Task { await controller.runSelfCheck() }
                    } label: {
                        Label("运行系统自检", systemImage: "stethoscope")
                    }
                    .disabled(controller.isMutating)

                    Button {
                        Task { await controller.triggerManualSync() }
                    } label: {
                        Label("手动同步一次设备状态", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(controller.isMutating)
                }
            }

            Section("服务状态概览") {
                if let payload = controller.dashboardData {
                    AdminJSONSummaryRows(value: payload)
                } else if controller.isLoading {
                    ProgressView("正在加载概览……")
                } else {
                    Text("暂无数据")
                        .foregroundStyle(.secondary)
                }
            }

            if let check = controller.selfCheckData {
                Section("最近一次自检结果") {
                    AdminJSONSummaryRows(value: check)
                }
            }
        }
        .navigationTitle("总览与同步")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await controller.loadDashboard()
        }
        .task {
            await controller.loadDashboard()
        }
    }
}

// MARK: - 2. Users

public struct AdminUsersPanelView: View {
    let controller: AdminController
    let buildings: [BuildingOption]
    let initialQuery: String
    let canOperate: Bool

    @State private var searchQuery: String = ""
    @State private var selectedDormFilter: String = ""
    @State private var selectedUserIds: Set<String> = []
    @State private var isSelectionMode = false
    @State private var inspectedUserId: String?
    @State private var pendingBatchAction: BatchUserAction?
    @State private var batchTargetDorm: String = ""
    @State private var batchNotifyValue: Bool = true
    @State private var showBatchConfirmAlert = false
    @State private var exportedCSVURL: URL?

    private enum BatchUserAction: String, Identifiable {
        case setDorm
        case setNotify
        case delete

        var id: String { rawValue }
        var title: String {
            switch self {
            case .setDorm: return "批量修改楼栋"
            case .setNotify: return "批量修改通知开关"
            case .delete: return "批量删除账号"
            }
        }
    }

    private var userItems: [JSONValue] {
        if let arr = controller.usersPayload?["users"]?.arrayValue { return arr }
        if let arr = controller.usersPayload?["items"]?.arrayValue { return arr }
        if let arr = controller.usersPayload?.arrayValue { return arr }
        return []
    }

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadUsers(query: searchQuery, dorm: selectedDormFilter) }
            }

            Section("筛选与导出") {
                HStack(spacing: 8) {
                    TextField("搜索昵称、用户 ID 或钉钉名", text: $searchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await controller.loadUsers(query: searchQuery, dorm: selectedDormFilter) }
                        }
                    Button("搜索") {
                        Task { await controller.loadUsers(query: searchQuery, dorm: selectedDormFilter) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                Picker("按楼栋筛选", selection: $selectedDormFilter) {
                    Text("全部楼栋").tag("")
                    ForEach(buildings) { b in
                        Text(b.name).tag(b.code)
                    }
                }
                .onChange(of: selectedDormFilter) { _, newValue in
                    Task { await controller.loadUsers(query: searchQuery, dorm: newValue) }
                }

                HStack(spacing: 12) {
                    Button {
                        Task {
                            exportedCSVURL = await controller.exportUsersCSV()
                        }
                    } label: {
                        Label("导出脱敏 CSV", systemImage: "square.and.arrow.up")
                    }
                    .disabled(controller.isMutating)

                    if let exportedCSVURL {
                        ShareLink("分享文件", item: exportedCSVURL)
                            .font(.footnote.weight(.semibold))
                    }
                }

                if canOperate {
                    Button {
                        Task { await controller.backfillDingProfile() }
                    } label: {
                        Label("补全钉钉资料", systemImage: "person.badge.clock")
                    }
                    .disabled(controller.isMutating)
                }
            }

            if canOperate && isSelectionMode {
                Section("批量操作（已选 \(selectedUserIds.count) / 最多 50 人）") {
                    Picker("目标楼栋", selection: $batchTargetDorm) {
                        Text("请选择楼栋").tag("")
                        ForEach(buildings) { b in
                            Text(b.name).tag(b.code)
                        }
                    }
                    Toggle("批量通知目标状态", isOn: $batchNotifyValue)

                    HStack(spacing: 10) {
                        Button("改楼栋") {
                            pendingBatchAction = .setDorm
                            showBatchConfirmAlert = true
                        }
                        .disabled(selectedUserIds.isEmpty || batchTargetDorm.isEmpty)

                        Button("改通知") {
                            pendingBatchAction = .setNotify
                            showBatchConfirmAlert = true
                        }
                        .disabled(selectedUserIds.isEmpty)

                        Button("批量删除", role: .destructive) {
                            pendingBatchAction = .delete
                            showBatchConfirmAlert = true
                        }
                        .disabled(selectedUserIds.isEmpty)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Section("用户列表（\(userItems.count)）") {
                if userItems.isEmpty && !controller.isLoading {
                    Text("没有匹配的用户记录")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(userItems.enumerated()), id: \.offset) { _, user in
                        AdminUserListRow(
                            user: user,
                            isSelectionMode: isSelectionMode,
                            isSelected: selectedUserIds.contains(user["id"]?.stringValue ?? ""),
                            onTap: {
                                let uid = user["id"]?.stringValue ?? ""
                                if isSelectionMode {
                                    toggleUserSelection(uid)
                                } else if !uid.isEmpty {
                                    inspectedUserId = uid
                                }
                            }
                        )
                    }
                }
            }
        }
        .navigationTitle("用户管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canOperate {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSelectionMode ? "完成" : "多选") {
                        isSelectionMode.toggle()
                        if !isSelectionMode {
                            selectedUserIds.removeAll()
                        }
                    }
                }
            }
        }
        .sheet(item: Binding(
            get: { inspectedUserId.map(AdminUserDetailToken.init(id:)) },
            set: { inspectedUserId = $0?.id }
        )) { token in
            AdminUserDetailSheet(
                controller: controller,
                userId: token.id,
                buildings: buildings,
                canOperate: canOperate,
                onMutated: {
                    Task { await controller.loadUsers(query: searchQuery, dorm: selectedDormFilter) }
                }
            )
        }
        .alert(
            pendingBatchAction?.title ?? "确认批量操作",
            isPresented: $showBatchConfirmAlert
        ) {
            Button("取消", role: .cancel) {}
            Button("确认执行", role: pendingBatchAction == .delete ? .destructive : nil) {
                guard let action = pendingBatchAction else { return }
                let ids = Array(selectedUserIds)
                Task {
                    let ok = await controller.batchUpdateUsers(
                        ids: ids,
                        action: action.rawValue,
                        dorm: action == .setDorm ? batchTargetDorm : nil,
                        notifyOn: action == .setNotify ? batchNotifyValue : nil
                    )
                    if ok {
                        selectedUserIds.removeAll()
                        isSelectionMode = false
                        await controller.loadUsers(query: searchQuery, dorm: selectedDormFilter)
                    }
                }
            }
        } message: {
            Text("将对已选的 \(selectedUserIds.count) 位用户执行「\(pendingBatchAction?.title ?? "")」，确认继续吗？")
        }
        .task {
            if !initialQuery.isEmpty && searchQuery.isEmpty {
                searchQuery = initialQuery
            }
            if batchTargetDorm.isEmpty {
                batchTargetDorm = buildings.first?.code ?? ""
            }
            await controller.loadUsers(query: searchQuery, dorm: selectedDormFilter)
        }
    }

    private func toggleUserSelection(_ uid: String) {
        guard !uid.isEmpty else { return }
        if selectedUserIds.contains(uid) {
            selectedUserIds.remove(uid)
        } else if selectedUserIds.count < 50 {
            selectedUserIds.insert(uid)
        }
    }
}

private struct AdminUserDetailToken: Identifiable {
    let id: String
}

private struct AdminUserListRow: View {
    let user: JSONValue
    let isSelectionMode: Bool
    let isSelected: Bool
    let onTap: () -> Void

    private var uid: String { user["id"]?.stringValue ?? "" }
    private var nick: String { user["nick"]?.stringValue ?? "未设置昵称" }
    private var dorm: String { user["dormBuilding"]?.stringValue ?? "未绑定" }
    private var role: String { user["role"]?.stringValue ?? "user" }
    private var notifyOn: Bool { user["notifyOn"]?.boolValue ?? false }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                if isSelectionMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(nick)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                        if role != "user" {
                            Text(role)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.tint.opacity(0.14), in: Capsule())
                        }
                    }
                    Text("ID \(uid) · 楼栋 \(dorm) · 通知 \(notifyOn ? "开" : "关")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !isSelectionMode {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private struct AdminUserDetailSheet: View {
    let controller: AdminController
    let userId: String
    let buildings: [BuildingOption]
    let canOperate: Bool
    let onMutated: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var includePhone = false
    @State private var editNick = ""
    @State private var editDorm = ""
    @State private var editNotifyOn = true
    @State private var showDeleteConfirm = false
    @State private var forceDelete = false

    private var userObj: JSONValue? {
        controller.selectedUserDetail?["user"] ?? controller.selectedUserDetail
    }

    var body: some View {
        NavigationStack {
            Form {
                if let userObj {
                    Section("基础信息") {
                        LabeledContent("用户 ID", value: userObj["id"]?.stringValue ?? userId)
                        LabeledContent("角色", value: userObj["role"]?.stringValue ?? "user")
                        LabeledContent("钉钉昵称", value: userObj["dingNick"]?.stringValue ?? "未绑定")
                        if includePhone {
                            LabeledContent("手机号", value: userObj["mobile"]?.stringValue ?? userObj["phone"]?.stringValue ?? "无记录")
                        } else {
                            Button("查看明文手机号（计入审计）") {
                                includePhone = true
                                Task { await controller.loadUserDetail(userId: userId, includePhone: true) }
                            }
                        }
                    }

                    if canOperate {
                        Section("编辑用户") {
                            TextField("昵称", text: $editNick)
                            Picker("楼栋", selection: $editDorm) {
                                Text("未绑定").tag("")
                                ForEach(buildings) { b in
                                    Text(b.name).tag(b.code)
                                }
                            }
                            Toggle("开启通知", isOn: $editNotifyOn)

                            Button("保存资料修改") {
                                Task {
                                    let ok = await controller.updateUser(
                                        userId: userId,
                                        nick: editNick,
                                        dormBuilding: editDorm,
                                        notifyOn: editNotifyOn
                                    )
                                    if ok {
                                        onMutated()
                                        dismiss()
                                    }
                                }
                            }
                            .disabled(controller.isMutating)
                        }

                        Section("危险操作") {
                            Toggle("强制删除（含活动任务）", isOn: $forceDelete)
                            Button("删除该用户", role: .destructive) {
                                showDeleteConfirm = true
                            }
                            .disabled(controller.isMutating)
                        }
                    }
                } else {
                    ProgressView("正在加载用户详情……")
                }
            }
            .navigationTitle("用户详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert("确认删除用户", isPresented: $showDeleteConfirm) {
                Button("取消", role: .cancel) {}
                Button("确认删除", role: .destructive) {
                    Task {
                        let ok = await controller.deleteUser(userId: userId, force: forceDelete)
                        if ok {
                            onMutated()
                            dismiss()
                        }
                    }
                }
            } message: {
                Text("删除后账号数据不可恢复，确定继续吗？")
            }
            .task {
                await controller.loadUserDetail(userId: userId, includePhone: false)
                syncFormFields()
            }
            .onChange(of: controller.selectedUserDetail) { _, _ in
                syncFormFields()
            }
            .onDisappear {
                controller.clearSelectedUserDetail()
            }
        }
    }

    private func syncFormFields() {
        guard let userObj else { return }
        editNick = userObj["nick"]?.stringValue ?? ""
        editDorm = userObj["dormBuilding"]?.stringValue ?? ""
        editNotifyOn = userObj["notifyOn"]?.boolValue ?? true
    }
}

// MARK: - 3. Machines & Feedback

public struct AdminMachinesPanelView: View {
    let controller: AdminController
    let buildings: [BuildingOption]
    let defaultDorm: String
    let canOperate: Bool
    let onJumpToUser: (String) -> Void

    private enum SubTab: String, CaseIterable, Identifiable {
        case machines = "机器与机位"
        case feedback = "用户反馈"
        var id: String { rawValue }
    }

    @State private var subTab: SubTab = .machines
    @State private var selectedDorm: String = ""
    @State private var mappingTargetMachineId: String?
    @State private var mappingSlotInput: String = ""

    private var machineItems: [JSONValue] {
        if let arr = controller.machinesPayload?["machines"]?.arrayValue { return arr }
        if let arr = controller.machinesPayload?.arrayValue { return arr }
        return []
    }

    private var feedbackItems: [JSONValue] {
        if let arr = controller.machineFeedbackPayload?["items"]?.arrayValue { return arr }
        if let arr = controller.machineFeedbackPayload?["feedback"]?.arrayValue { return arr }
        if let arr = controller.machineFeedbackPayload?.arrayValue { return arr }
        return []
    }

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await reloadCurrentTab() }
            }

            Section {
                Picker("视图", selection: $subTab) {
                    ForEach(SubTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)

                if subTab == .machines {
                    Picker("楼栋", selection: $selectedDorm) {
                        ForEach(buildings) { b in
                            Text(b.name).tag(b.code)
                        }
                    }
                    .onChange(of: selectedDorm) { _, newDorm in
                        Task { await controller.loadMachines(dorm: newDorm) }
                    }
                }
            }

            if subTab == .machines {
                Section("机器列表（\(machineItems.count)）") {
                    if machineItems.isEmpty && !controller.isLoading {
                        Text("当前楼栋暂无机器数据")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(machineItems.enumerated()), id: \.offset) { _, m in
                            let mid = m["id"]?.stringValue ?? ""
                            let name = m["displayName"]?.stringValue ?? m["name"]?.stringValue ?? mid
                            let slot = m["slot"]?.stringValue ?? "未绑定"
                            let state = m["state"]?.stringValue ?? "unknown"
                            let occupantId = m["occupantId"]?.stringValue ?? m["userId"]?.stringValue ?? ""

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(name)
                                        .font(.headline)
                                    Spacer()
                                    Text("机位 \(slot)")
                                        .font(.caption.monospaced())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(.secondary.opacity(0.14), in: Capsule())
                                }
                                Text("ID \(mid) · 状态 \(state)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                if !occupantId.isEmpty {
                                    Button {
                                        onJumpToUser(occupantId)
                                    } label: {
                                        Label("定位当前占用用户（\(occupantId)）", systemImage: "person.crop.circle.badge.magnifyingglass")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                if canOperate {
                                    HStack(spacing: 8) {
                                        Button("绑定机位") {
                                            mappingTargetMachineId = mid
                                            mappingSlotInput = slot == "未绑定" ? "" : slot
                                        }
                                        Button("清除占用") {
                                            Task {
                                                await controller.clearMachineOccupancy(machineId: mid)
                                                await controller.loadMachines(dorm: selectedDorm)
                                            }
                                        }
                                        Button("清空排队") {
                                            Task {
                                                await controller.clearMachineQueue(machineId: mid)
                                                await controller.loadMachines(dorm: selectedDorm)
                                            }
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(controller.isMutating)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            } else {
                Section("用户反馈（\(feedbackItems.count)）") {
                    if feedbackItems.isEmpty && !controller.isLoading {
                        Text("暂无待处理反馈")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(feedbackItems.enumerated()), id: \.offset) { _, item in
                            let fid = item["id"]?.stringValue ?? ""
                            let type = item["type"]?.stringValue ?? "other"
                            let detail = item["detail"]?.stringValue ?? ""
                            let status = item["status"]?.stringValue ?? "open"
                            let machineName = item["machineName"]?.stringValue ?? item["machineId"]?.stringValue ?? ""

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("\(machineName) · \(type)")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(status)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if !detail.isEmpty {
                                    Text(detail)
                                        .font(.footnote)
                                }
                                if canOperate && !fid.isEmpty {
                                    HStack(spacing: 8) {
                                        Button("标记已处理") {
                                            Task {
                                                if await controller.handleMachineFeedback(id: fid, status: "resolved", note: "") {
                                                    await controller.loadMachineFeedback()
                                                }
                                            }
                                        }
                                        Button("忽略") {
                                            Task {
                                                if await controller.handleMachineFeedback(id: fid, status: "dismissed", note: "") {
                                                    await controller.loadMachineFeedback()
                                                }
                                            }
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(controller.isMutating)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .navigationTitle("机器与反馈")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(
            get: { mappingTargetMachineId.map(AdminUserDetailToken.init(id:)) },
            set: { mappingTargetMachineId = $0?.id }
        )) { token in
            NavigationStack {
                Form {
                    Section("机位编号") {
                        TextField("例如 1、D1、2F-3", text: $mappingSlotInput)
                            .textInputAutocapitalization(.characters)
                    }
                }
                .navigationTitle("绑定机位")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { mappingTargetMachineId = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            Task {
                                let ok = await controller.updateMachineMapping(
                                    dorm: selectedDorm,
                                    machineId: token.id,
                                    slot: mappingSlotInput
                                )
                                if ok {
                                    mappingTargetMachineId = nil
                                    await controller.loadMachines(dorm: selectedDorm)
                                }
                            }
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .onChange(of: subTab) { _, _ in
            Task { await reloadCurrentTab() }
        }
        .task {
            if selectedDorm.isEmpty {
                selectedDorm = defaultDorm.isEmpty ? (buildings.first?.code ?? "") : defaultDorm
            }
            await reloadCurrentTab()
        }
    }

    private func reloadCurrentTab() async {
        switch subTab {
        case .machines:
            await controller.loadMachines(dorm: selectedDorm)
        case .feedback:
            await controller.loadMachineFeedback()
        }
    }
}

// MARK: - 4. Machine Time Calibration

public struct AdminMachineTimePanelView: View {
    let controller: AdminController
    let buildings: [BuildingOption]
    let defaultDorm: String
    let canOperate: Bool

    @State private var selectedDorm: String = ""
    @State private var editingMachineId: String?
    @State private var editOffsetMinutes: Int = 0
    @State private var editAutoEnabled: Bool = true

    private var rows: [JSONValue] {
        if let arr = controller.machineTimePayload?["items"]?.arrayValue { return arr }
        if let arr = controller.machineTimePayload?["machines"]?.arrayValue { return arr }
        if let arr = controller.machineTimePayload?.arrayValue { return arr }
        return []
    }

    public var body: some View {
        List {
            AdminFeedbackBanners(controller: controller) {
                Task { await controller.loadMachineTimeCalibration(dorm: selectedDorm) }
            }

            Section {
                Picker("楼栋", selection: $selectedDorm) {
                    ForEach(buildings) { b in
                        Text(b.name).tag(b.code)
                    }
                }
                .onChange(of: selectedDorm) { _, newValue in
                    Task { await controller.loadMachineTimeCalibration(dorm: newValue) }
                }
            }

            Section("机器校准列表（\(rows.count)）") {
                if rows.isEmpty && !controller.isLoading {
                    Text("暂无时长校准记录")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        let mid = row["machineId"]?.stringValue ?? row["id"]?.stringValue ?? ""
                        let name = row["displayName"]?.stringValue ?? row["name"]?.stringValue ?? mid
                        let offset = row["offsetMinutes"]?.intValue ?? 0
                        let autoEnabled = row["autoEnabled"]?.boolValue ?? true
                        let sampleCount = row["sampleCount"]?.intValue ?? 0

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(name)
                                    .font(.headline)
                                Spacer()
                                Text(offset >= 0 ? "+\(offset) 分钟" : "\(offset) 分钟")
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(offset == 0 ? Color.secondary : Color.accentColor)
                            }
                            Text("自动学习 \(autoEnabled ? "开启" : "关闭") · 样本数 \(sampleCount)")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            if canOperate && !mid.isEmpty {
                                HStack(spacing: 8) {
                                    Button("调整校准") {
                                        editingMachineId = mid
                                        editOffsetMinutes = offset
                                        editAutoEnabled = autoEnabled
                                    }
                                    Button("重置学习", role: .destructive) {
                                        Task {
                                            if await controller.updateMachineTimeCalibration(
                                                machineId: mid,
                                                offsetMinutes: nil,
                                                autoEnabled: nil,
                                                resetLearning: true
                                            ) {
                                                await controller.loadMachineTimeCalibration(dorm: selectedDorm)
                                            }
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(controller.isMutating)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("时长校准")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(
            get: { editingMachineId.map(AdminUserDetailToken.init(id:)) },
            set: { editingMachineId = $0?.id }
        )) { token in
            NavigationStack {
                Form {
                    Section("校准参数") {
                        Stepper("手动偏移：\(editOffsetMinutes) 分钟", value: $editOffsetMinutes, in: -120...120)
                        Toggle("允许自动校准学习", isOn: $editAutoEnabled)
                    }
                }
                .navigationTitle("编辑时长校准")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { editingMachineId = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            Task {
                                let ok = await controller.updateMachineTimeCalibration(
                                    machineId: token.id,
                                    offsetMinutes: editOffsetMinutes,
                                    autoEnabled: editAutoEnabled,
                                    resetLearning: false
                                )
                                if ok {
                                    editingMachineId = nil
                                    await controller.loadMachineTimeCalibration(dorm: selectedDorm)
                                }
                            }
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .task {
            if selectedDorm.isEmpty {
                selectedDorm = defaultDorm.isEmpty ? (buildings.first?.code ?? "") : defaultDorm
            }
            await controller.loadMachineTimeCalibration(dorm: selectedDorm)
        }
    }
}

// MARK: - 5. Messages, Community Reports & Mutes

public struct AdminMessagesPanelView: View {
    let controller: AdminController
    let canOperate: Bool

    private enum SubTab: String, CaseIterable, Identifiable {
        case messages = "频道消息"
        case reports = "举报工单"
        case mutes = "禁言名单"
        var id: String { rawValue }
    }

    @State private var subTab: SubTab = .messages
    @State private var muteUserIdInput = ""
    @State private var muteReasonInput = ""
    @State private var muteDurationSelection: Int = 24 // 0 == permanent

    private var messages: [JSONValue] {
        controller.messagesPayload?["messages"]?.arrayValue ?? controller.messagesPayload?.arrayValue ?? []
    }

    private var reports: [JSONValue] {
        controller.communityReportsPayload?["reports"]?.arrayValue
            ?? controller.communityReportsPayload?["items"]?.arrayValue
            ?? controller.communityReportsPayload?.arrayValue
            ?? []
    }

    private var mutes: [JSONValue] {
        controller.mutesPayload?["mutes"]?.arrayValue
            ?? controller.mutesPayload?["items"]?.arrayValue
            ?? controller.mutesPayload?.arrayValue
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

            switch subTab {
            case .messages:
                Section("近期消息（\(messages.count)）") {
                    if messages.isEmpty && !controller.isLoading {
                        Text("暂无消息")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(messages.enumerated()), id: \.offset) { _, msg in
                            let mid = msg["id"]?.stringValue ?? ""
                            let nick = msg["nick"]?.stringValue ?? "匿名"
                            let text = msg["text"]?.stringValue ?? "[媒体消息]"
                            let channel = msg["channel"]?.stringValue ?? ""
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(nick)
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(channel)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text(text)
                                    .font(.footnote)
                                if canOperate && !mid.isEmpty {
                                    Button("删除消息", role: .destructive) {
                                        Task {
                                            await controller.deleteAdminMessage(id: mid)
                                            await controller.loadAdminMessages()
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

            case .reports:
                Section("社区举报（\(reports.count)）") {
                    if reports.isEmpty && !controller.isLoading {
                        Text("暂无举报工单")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(reports.enumerated()), id: \.offset) { _, rep in
                            let rid = rep["id"]?.stringValue ?? ""
                            let reason = rep["reason"]?.stringValue ?? ""
                            let detail = rep["detail"]?.stringValue ?? ""
                            let status = rep["status"]?.stringValue ?? "open"
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("原因：\(reason)")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(status)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if !detail.isEmpty {
                                    Text(detail)
                                        .font(.footnote)
                                }
                                if canOperate && !rid.isEmpty {
                                    HStack(spacing: 8) {
                                        Button("标记已处理") {
                                            Task {
                                                await controller.resolveCommunityReport(id: rid, status: "resolved")
                                                await controller.loadCommunityReports()
                                            }
                                        }
                                        Button("驳回") {
                                            Task {
                                                await controller.resolveCommunityReport(id: rid, status: "dismissed")
                                                await controller.loadCommunityReports()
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

            case .mutes:
                if canOperate {
                    Section("新增禁言") {
                        TextField("目标用户 ID", text: $muteUserIdInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("禁言原因（选填）", text: $muteReasonInput)
                        Picker("时长", selection: $muteDurationSelection) {
                            Text("1 小时").tag(1)
                            Text("6 小时").tag(6)
                            Text("24 小时").tag(24)
                            Text("72 小时").tag(72)
                            Text("7 天").tag(168)
                            Text("永久禁言").tag(0)
                        }
                        Button("执行禁言") {
                            Task {
                                let hours: Int? = muteDurationSelection == 0 ? nil : muteDurationSelection
                                if await controller.createMute(
                                    userId: muteUserIdInput,
                                    hours: hours,
                                    reason: muteReasonInput
                                ) {
                                    muteUserIdInput = ""
                                    muteReasonInput = ""
                                    await controller.loadMutes()
                                }
                            }
                        }
                        .disabled(muteUserIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || controller.isMutating)
                    }
                }

                Section("当前禁言名单（\(mutes.count)）") {
                    if mutes.isEmpty && !controller.isLoading {
                        Text("当前没有被禁言的用户")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(mutes.enumerated()), id: \.offset) { _, row in
                            let uid = row["userId"]?.stringValue ?? row["uid"]?.stringValue ?? ""
                            let reason = row["reason"]?.stringValue ?? "违规发言"
                            let until = row["until"]?.stringValue ?? "永久"
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(uid)
                                        .font(.subheadline.monospaced())
                                    Text("\(reason) · 截止 \(until)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if canOperate && !uid.isEmpty {
                                    Button("解禁") {
                                        Task {
                                            await controller.removeMute(userId: uid)
                                            await controller.loadMutes()
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("社区与禁言")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: subTab) { _, _ in
            Task { await reloadTab() }
        }
        .task {
            await reloadTab()
        }
    }

    private func reloadTab() async {
        switch subTab {
        case .messages: await controller.loadAdminMessages()
        case .reports: await controller.loadCommunityReports()
        case .mutes: await controller.loadMutes()
        }
    }
}

// MARK: - Shared Admin Presentation Helpers

struct AdminFeedbackBanners: View {
    let controller: AdminController
    let onRetry: () -> Void

    var body: some View {
        if let err = controller.errorState {
            Section {
                WeShirtErrorBanner(
                    message: err.message,
                    statusCode: err.statusCode,
                    eventId: err.eventId,
                    retryAction: onRetry
                )
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            }
        }
        if let msg = controller.statusMessage, !msg.isEmpty {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(WeShirtStatusColor.idle)
                    Text(msg)
                        .font(.footnote)
                    Spacer()
                    Button("关闭") { controller.clearBanner() }
                        .font(.caption)
                }
            }
        }
    }
}

struct AdminJSONSummaryRows: View {
    let value: JSONValue

    var body: some View {
        switch value {
        case .object(let dict):
            let sortedKeys = dict.keys.sorted()
            ForEach(sortedKeys, id: \.self) { key in
                if let entry = dict[key] {
                    LabeledContent(key) {
                        Text(formatSummaryValue(entry))
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
        case .array(let items):
            Text("共 \(items.count) 条记录")
                .font(.footnote)
                .foregroundStyle(.secondary)
        default:
            Text(formatSummaryValue(value))
                .font(.footnote.monospaced())
        }
    }

    private func formatSummaryValue(_ item: JSONValue) -> String {
        switch item {
        case .string(let s): return s.count > 120 ? String(s.prefix(120)) + "…" : s
        case .int(let i): return "\(i)"
        case .double(let d): return String(format: "%.2f", d)
        case .bool(let b): return b ? "是" : "否"
        case .array(let arr): return "列表（\(arr.count) 项）"
        case .object(let obj): return "对象（\(obj.count) 项）"
        case .null: return "空"
        }
    }
}
