import SwiftUI
import WeShirtCore

public struct LaundryTabView: View {
    public let store: AppStore

    @State private var historyQuery = ""
    @State private var showFriendsSheet = false
    @State private var showFavoritesSheet = false
    @State private var showInspectionSheet = false
    @State private var pendingTakeTask: LaundryTask?
    @State private var pendingDeleteTask: LaundryTask?
    @State private var actionBusyId: String?
    @State private var actionFeedback: String?
    @State private var actionError: APIError?
    @Environment(\.colorScheme) private var colorScheme

    public init(store: AppStore) {
        self.store = store
    }

    private var now: Date {
        store.clock.now()
    }

    private var machinesById: [String: MachineSnapshot] {
        Dictionary(uniqueKeysWithValues: (store.board?.machines ?? []).map { ($0.id, $0) })
    }

    private var partitioned: LaundryRecords {
        TaskLifecycle.partition(store.tasks, now: now)
    }

    private var filteredHistory: [LaundryTask] {
        let query = historyQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return partitioned.history }
        return partitioned.history.filter { task in
            task.machineName.localizedCaseInsensitiveContains(query)
                || task.note.localizedCaseInsensitiveContains(query)
                || task.id.localizedCaseInsensitiveContains(query)
        }
    }

    private var myQueueEntries: [QueueEntry] {
        store.queues.filter(\.mine)
    }

    private var canOpenInspection: Bool {
        if store.rawPermissionsJSON?["permissions"]?["inspections"]?["view"]?.boolValue == true {
            return true
        }
        return store.access?.canView(.inspection) == true
    }

    private var controlsLockedForRestore: Bool {
        !store.authReady && store.sessionRestoring
    }

    public var body: some View {
        NavigationStack {
            Group {
                if !store.isLoggedIn && !store.sessionRestoring && store.tasks.isEmpty {
                    unauthenticatedPlaceholder
                } else {
                    laundryScrollContent
                }
            }
            .background(WeShirtTheme.surfaceBackground(for: colorScheme))
            .navigationTitle("我的洗衣")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showFriendsSheet) {
                FriendsAndPickupSheet(store: store, initialInviteTicket: nil)
            }
            .sheet(isPresented: $showFavoritesSheet) {
                FavoriteScheduleSheet(store: store)
            }
            .sheet(isPresented: $showInspectionSheet) {
                NavigationStack {
                    InspectionView(store: store)
                }
            }
            .confirmationDialog(
                "确认已取走衣物？",
                isPresented: Binding(
                    get: { pendingTakeTask != nil },
                    set: { if !$0 { pendingTakeTask = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let task = pendingTakeTask {
                    Button("确认已取衣") {
                        Task { await executeTake(task) }
                    }
                }
                Button("取消", role: .cancel) { pendingTakeTask = nil }
            } message: {
                if let task = pendingTakeTask {
                    let display = LaundryTiming.displayTask(task, machine: machinesById[task.machineId], now: now)
                    if display.deviceStillRunning {
                        Text("\(task.machineName) 当前显示仍在运行，请确认确实已经把衣物拿走。")
                    } else {
                        Text("确认后将把「\(task.machineName)」标记为已取走，并释放对应机位占用。")
                    }
                }
            }
            .confirmationDialog(
                "删除这条登记？",
                isPresented: Binding(
                    get: { pendingDeleteTask != nil },
                    set: { if !$0 { pendingDeleteTask = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let task = pendingDeleteTask {
                    Button("删除登记", role: .destructive) {
                        Task { await executeDelete(task) }
                    }
                }
                Button("取消", role: .cancel) { pendingDeleteTask = nil }
            } message: {
                if let task = pendingDeleteTask {
                    Text("删除后会撤销「\(task.machineName)」的登记和占用记录。")
                }
            }
        }
    }

    private var unauthenticatedPlaceholder: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "washer")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                    .padding(.top, 36)
                Text("登录后查看我的洗衣记录")
                    .font(.title3.weight(.semibold))
                Text("登录钉钉账号后，可登记洗衣与烘干、接收洗完提醒、请朋友代取并同步桌面小组件。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Button {
                    Task { await store.startDingTalkLogin() }
                } label: {
                    Label("使用钉钉登录", systemImage: "person.badge.key.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 24)

                if let authError = store.authError, !authError.isEmpty {
                    WeShirtErrorBanner(
                        message: authError,
                        statusCode: 0,
                        eventId: store.lastErrorEventId ?? APIError.generateClientEventId()
                    ) {
                        Task { await store.startDingTalkLogin() }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .refreshable {
            await store.refreshAll(force: true)
        }
    }

    private var laundryScrollContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if controlsLockedForRestore {
                    restoreBanner
                }
                if let feedback = actionFeedback {
                    Text(feedback)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if let err = actionError {
                    WeShirtErrorBanner(message: err.message, statusCode: err.status, eventId: err.eventId) {
                        actionError = nil
                        Task { await store.refreshAll(force: true) }
                    }
                }

                quickEntryGrid

                if !myQueueEntries.isEmpty {
                    activeQueueSection
                }

                activeTasksSection
                historySection
            }
            .padding(16)
        }
        .refreshable {
            await store.refreshAll(force: true)
        }
    }

    private var restoreBanner: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text("正在恢复登录状态，先展示上次同步的洗衣任务。")
                    .font(.footnote.weight(.medium))
                if let syncedAt = store.savedLaundrySyncedAt {
                    Text("上次同步：\(Self.shortDateFormatter.string(from: syncedAt))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            WeShirtTheme.staleBannerBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .foregroundStyle(WeShirtTheme.staleBannerForeground(for: colorScheme))
    }

    private var quickEntryGrid: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                quickEntryCard(
                    title: "朋友与代取",
                    subtitle: "二维码加好友、请 TA 代取",
                    icon: "person.2.fill",
                    badge: nil
                ) {
                    showFriendsSheet = true
                }
                quickEntryCard(
                    title: "常用机器与提醒",
                    subtitle: "收藏机位、常洗时段提醒",
                    icon: "bell.badge.fill",
                    badge: store.hasUnreadQueueNotice ? "!" : nil
                ) {
                    showFavoritesSheet = true
                }
            }
            if canOpenInspection {
                quickEntryCard(
                    title: "楼栋巡检",
                    subtitle: "整轮登记本楼机器现场状态",
                    icon: "checklist.checked",
                    badge: nil
                ) {
                    showInspectionSheet = true
                }
            }
        }
    }

    private func quickEntryCard(
        title: String,
        subtitle: String,
        icon: String,
        badge: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 34, height: 34)
                    .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let badge {
                            Text(badge)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(WeShirtStatusColor.attention, in: Capsule())
                        }
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(controlsLockedForRestore)
    }

    private var activeQueueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("我的排队")
                .font(.headline)
            ForEach(myQueueEntries) { entry in
                let machineName = machinesById[entry.machineId]?.displayName ?? entry.machineId
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(machineName) · 第 \(entry.position) 位")
                            .font(.subheadline.weight(.semibold))
                        Text("预计等待约 \(entry.waitMin) 分钟 · 计划时长 \(entry.durationMin) 分钟")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("取消排队", role: .destructive) {
                        Task { await cancelQueue(machineId: entry.machineId) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(controlsLockedForRestore || actionBusyId != nil)
                }
                .padding(14)
                .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                )
            }
        }
    }

    private var activeTasksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("当前登记")
                    .font(.headline)
                Spacer()
                Text("\(partitioned.current.count) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if partitioned.current.isEmpty {
                VStack(spacing: 8) {
                    Text("当前没有进行中的洗衣或烘干登记")
                        .font(.subheadline.weight(.medium))
                    Text("前往「洗衣房」选择对应机器即可登记并开启提醒。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                ForEach(partitioned.current) { task in
                    activeTaskCard(task)
                }
            }
        }
    }

    private func activeTaskCard(_ task: LaundryTask) -> some View {
        let machine = machinesById[task.machineId]
        let display = LaundryTiming.displayTask(task, machine: machine, now: now)
        let isBusy = actionBusyId == task.id

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.machineName.isEmpty ? (machine?.displayName ?? task.machineId) : task.machineName)
                        .font(.headline)
                    HStack(spacing: 6) {
                        Text(task.kind == .dryer ? "烘干机" : "洗衣机")
                        if task.program == WashProgram.selfClean.rawValue {
                            Text("桶自洁")
                        }
                        if task.useDisinfectant {
                            Text("含消毒剂")
                        }
                        if task.selfCleaned {
                            Text("已自洁")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Text(display.timeLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(display.completionConfirmed ? WeShirtStatusColor.idle : WeShirtStatusColor.running)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        (display.completionConfirmed ? WeShirtStatusColor.idle : WeShirtStatusColor.running).opacity(0.14),
                        in: Capsule()
                    )
            }

            if let endAt = display.effectiveEndAt {
                Text("预计完成：\(Self.timeFormatter.string(from: endAt))\(task.timingSource == .upstream ? "（设备计时）" : "（登记计时）")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !task.note.isEmpty {
                Text("备注：\(task.note)")
                    .font(.footnote)
                    .foregroundStyle(.primary)
            }

            HStack(spacing: 10) {
                Button {
                    pendingTakeTask = task
                } label: {
                    if isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("确认取衣")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(controlsLockedForRestore || actionBusyId != nil)

                Button("请 TA 代取") {
                    showFriendsSheet = true
                }
                .buttonStyle(.bordered)
                .disabled(controlsLockedForRestore || actionBusyId != nil)

                Spacer()

                Button("删除登记", role: .destructive) {
                    pendingDeleteTask = task
                }
                .buttonStyle(.borderless)
                .font(.footnote)
                .disabled(controlsLockedForRestore || actionBusyId != nil)
            }
        }
        .padding(16)
        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("历史记录（72 小时归档，14 天自动清理）")
                    .font(.headline)
                Spacer()
                Text("\(filteredHistory.count) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            TextField("搜索机号或备注", text: $historyQuery)
                .textFieldStyle(.roundedBorder)

            if filteredHistory.isEmpty {
                Text(historyQuery.isEmpty ? "暂无归档洗衣记录" : "未找到匹配的洗衣记录")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else {
                ForEach(filteredHistory) { task in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(task.machineName.isEmpty ? task.machineId : task.machineName)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(task.done || task.takeState == "taken" ? "已取走" : "已归档")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let ref = TaskLifecycle.referenceTimestamp(for: task) {
                            Text("登记于 \(Self.shortDateFormatter.string(from: ref))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !task.note.isEmpty {
                            Text(task.note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func executeTake(_ task: LaundryTask) async {
        actionBusyId = task.id
        actionError = nil
        actionFeedback = nil
        defer {
            actionBusyId = nil
            pendingTakeTask = nil
        }
        do {
            try await store.confirmTakeTask(task)
            actionFeedback = "已确认取走「\(task.machineName)」，机位状态已同步刷新。"
        } catch let apiError as APIError {
            actionError = apiError
        } catch {
            actionError = APIError.local(code: "take_failed", message: error.localizedDescription)
        }
    }

    private func executeDelete(_ task: LaundryTask) async {
        actionBusyId = task.id
        actionError = nil
        actionFeedback = nil
        defer {
            actionBusyId = nil
            pendingDeleteTask = nil
        }
        do {
            try await store.deleteTask(task)
            actionFeedback = "已删除「\(task.machineName)」的登记。"
        } catch let apiError as APIError {
            actionError = apiError
        } catch {
            actionError = APIError.local(code: "delete_failed", message: error.localizedDescription)
        }
    }

    private func cancelQueue(machineId: String) async {
        actionBusyId = "queue:\(machineId)"
        actionError = nil
        defer { actionBusyId = nil }
        do {
            _ = try await store.apiClient.leaveQueue(machineId: machineId)
            await store.refreshAll(force: true)
            actionFeedback = "已取消排队。"
        } catch let apiError as APIError {
            actionError = apiError
        } catch {
            actionError = APIError.local(code: "queue_cancel_failed", message: error.localizedDescription)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()
}
