import SwiftUI
import WeShirtCore

struct FriendsAndPickupSheet: View {
    let store: AppStore
    var initialInviteTicket: String? = nil

    private enum SectionTab: String, CaseIterable, Identifiable {
        case friends
        case threads
        case pickups

        var id: String { rawValue }

        var title: String {
            switch self {
            case .friends: "好友与二维码"
            case .threads: "联系衣物"
            case .pickups: "代取衣"
            }
        }
    }

    private struct TicketPresentation: Identifiable {
        let id = UUID()
        let ticket: String
    }

    private struct QRKindPresentation: Identifiable {
        let id: String
    }

    @State private var selectedTab: SectionTab = .friends
    @State private var friends: [FriendItem] = []
    @State private var threads: [ClothingThread] = []
    @State private var receivedPickups: [PickupRequest] = []
    @State private var sentPickups: [PickupRequest] = []
    @State private var loading = false
    @State private var error: APIError?
    @State private var noticeMessage: String?

    @State private var qrKindSheet: QRKindPresentation?
    @State private var showScannerSheet = false
    @State private var previewTicket: TicketPresentation?
    @State private var showCreatePickupSheet = false
    @State private var preselectedFriendId: String?

    @State private var completingPickup: PickupRequest?
    @State private var respondingPickupId: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private var originURL: URL {
        URL(string: store.apiClient.endpoint.originString) ?? ShareLinks.defaultOrigin
    }

    private var activeUnpickedTasks: [LaundryTask] {
        store.tasks.filter { !$0.done && $0.takenAt == nil && !$0.archived && !$0.expired }
    }

    private var activeFriends: [FriendItem] {
        friends.filter { !$0.blocked }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !store.isLoggedIn {
                    loggedOutView
                } else {
                    mainContent
                }
            }
            .navigationTitle("好友与代取衣")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if store.isLoggedIn {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await refreshAll() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(loading)
                        .accessibilityLabel("刷新好友与代取状态")
                    }
                }
            }
            .task {
                if let initial = initialInviteTicket, !initial.isEmpty {
                    previewTicket = TicketPresentation(ticket: initial)
                }
                if store.isLoggedIn {
                    await refreshAll()
                }
            }
            .sheet(item: $qrKindSheet) { kind in
                MyAndBoardQRSheet(store: store, initialKind: kind.id)
            }
            .sheet(isPresented: $showScannerSheet) {
                QRScannerSheet(expectedOrigin: originURL) { ticket in
                    previewTicket = TicketPresentation(ticket: ticket)
                }
            }
            .sheet(item: $previewTicket) { item in
                InvitePreviewSheet(store: store, ticket: item.ticket) {
                    Task { await refreshAll() }
                }
            }
            .sheet(isPresented: $showCreatePickupSheet) {
                CreatePickupRequestSheet(
                    store: store,
                    friends: activeFriends,
                    tasks: activeUnpickedTasks,
                    initialFriendId: preselectedFriendId
                ) {
                    noticeMessage = "已向好友发送代取衣请求。"
                    selectedTab = .pickups
                    Task { await refreshAll() }
                }
            }
            .alert(
                "二次确认：已完成代取？",
                isPresented: Binding(
                    get: { completingPickup != nil },
                    set: { if !$0 { completingPickup = nil } }
                )
            ) {
                Button("取消", role: .cancel) { completingPickup = nil }
                Button("确认已取走衣物", role: .destructive) {
                    if let target = completingPickup {
                        completingPickup = nil
                        Task { await respondPickup(target, action: "complete") }
                    }
                }
            } message: {
                let machineName = completingPickup?.task?.machineName ?? "该机器"
                Text("确认后，系统将把对方在「\(machineName)」的洗衣任务标记为已取，并立即释放对应机位占用。请务必确认衣物已安全取出。")
            }
        }
    }

    // MARK: - Logged Out

    private var loggedOutView: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 42))
                .foregroundStyle(theme.accent)
            Text("登录后使用好友协作与代取衣")
                .font(.headline)
            Text("支持二维码互加好友、衣物联系对话，以及委托好友代取衣物。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button {
                Task { await store.startDingTalkLogin() }
            } label: {
                Text(store.isLoggingIn ? "正在前往钉钉登录……" : "使用钉钉登录")
                    .font(.headline)
                    .frame(maxWidth: 220)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isLoggingIn)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
    }

    // MARK: - Main Content

    private var mainContent: some View {
        VStack(spacing: 0) {
            Picker("功能分区", selection: $selectedTab) {
                ForEach(SectionTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                VStack(spacing: 14) {
                    if let error {
                        WeShirtErrorBanner(
                            message: error.message,
                            statusCode: error.status,
                            eventId: error.eventId,
                            retryAction: { Task { await refreshAll() } }
                        )
                    }

                    if let noticeMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(WeShirtStatusColor.idle)
                            Text(noticeMessage)
                                .font(.caption.weight(.medium))
                            Spacer(minLength: 0)
                            Button {
                                self.noticeMessage = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(WeShirtStatusColor.idle.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    switch selectedTab {
                    case .friends:
                        friendsSection
                    case .threads:
                        threadsSection
                    case .pickups:
                        pickupsSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable {
                await refreshAll()
            }
        }
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
    }

    // MARK: - Tab 1: Friends & QR

    private var friendsSection: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                quickActionCard(title: "我的好友码", systemImage: "qrcode") {
                    qrKindSheet = QRKindPresentation(id: "friend")
                }
                quickActionCard(title: "分享看板码", systemImage: "square.and.arrow.up") {
                    qrKindSheet = QRKindPresentation(id: "share")
                }
                quickActionCard(title: "扫一扫", systemImage: "qrcode.viewfinder") {
                    showScannerSheet = true
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("我的好友")
                        .font(.headline)
                    Spacer()
                    Text("\(friends.count) 人")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if loading && friends.isEmpty {
                    ProgressView("正在加载好友列表……")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else if friends.isEmpty {
                    ContentUnavailableView(
                        "还没有好友",
                        systemImage: "person.2",
                        description: Text("点击上方「我的好友码」分享给室友，或直接「扫一扫」添加。")
                    )
                    .padding(.vertical, 12)
                } else {
                    ForEach(friends) { friend in
                        HStack(spacing: 12) {
                            avatarCircle(nick: friend.nick, urlString: friend.avatarUrl)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(friend.nick)
                                    .font(.subheadline.weight(.semibold))
                                if friend.blocked {
                                    Text("已屏蔽")
                                        .font(.caption2)
                                        .foregroundStyle(WeShirtStatusColor.fault)
                                } else {
                                    Text("可互邀代取衣")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer(minLength: 0)

                            if !friend.blocked {
                                Button("请 TA 代取") {
                                    preselectedFriendId = friend.id
                                    showCreatePickupSheet = true
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(activeUnpickedTasks.isEmpty)
                            }
                        }
                        .padding(12)
                        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    private func quickActionCard(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(theme.accent)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 2: Clothing Contact Threads

    private var threadsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if loading && threads.isEmpty {
                ProgressView("正在加载联系会话……")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else if threads.isEmpty {
                ContentUnavailableView(
                    "暂无衣物联系会话",
                    systemImage: "bubble.left.and.bubble.right",
                    description: Text("在机器详情页点击「联系机主」可发起防骚扰模板沟通。")
                )
                .padding(.vertical, 24)
            } else {
                ForEach(threads) { thread in
                    NavigationLink {
                        ClothingThreadDetailView(store: store, threadId: thread.id)
                    } label: {
                        HStack(spacing: 12) {
                            avatarCircle(nick: thread.peer?.nick ?? "同", urlString: thread.peer?.avatarUrl)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(thread.peer?.nick ?? "同学")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    threadStatusPill(thread)
                                }
                                Text(thread.lastMessage?.isEmpty == false ? thread.lastMessage! : thread.requestText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(14)
                        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func threadStatusPill(_ thread: ClothingThread) -> some View {
        let (label, color): (String, Color) = switch thread.state {
        case "pending":
            (thread.incoming ? "待你确认" : "待对方确认", WeShirtStatusColor.attention)
        case "accepted":
            ("对话中", WeShirtStatusColor.idle)
        case "rejected":
            ("已拒绝", .secondary)
        case "blocked":
            ("已屏蔽", WeShirtStatusColor.fault)
        default:
            (thread.state, .secondary)
        }
        return Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }

    // MARK: - Tab 3: Proxy Pickups

    private var pickupsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                preselectedFriendId = nil
                showCreatePickupSheet = true
            } label: {
                Label("邀请好友帮我代取衣", systemImage: "hands.and.sparkles.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .disabled(activeFriends.isEmpty || activeUnpickedTasks.isEmpty)

            if activeFriends.isEmpty {
                Text("需先添加至少一位好友后才能发起代取请求。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if activeUnpickedTasks.isEmpty {
                Text("当前没有进行中或待取出的洗衣任务。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("好友请我代取（\(receivedPickups.count)）")
                    .font(.headline)
                if receivedPickups.isEmpty {
                    Text("暂无收到的代取请求。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(receivedPickups) { req in
                        pickupCard(req, incoming: true)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("我发起的代取（\(sentPickups.count)）")
                    .font(.headline)
                if sentPickups.isEmpty {
                    Text("暂无发起的代取请求。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(sentPickups) { req in
                        pickupCard(req, incoming: false)
                    }
                }
            }
        }
    }

    private func pickupCard(_ req: PickupRequest, incoming: Bool) -> some View {
        let isBusy = respondingPickupId == req.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(req.task?.machineName ?? "洗衣任务")
                        .font(.subheadline.weight(.semibold))
                    Text(incoming ? "来自好友：\(req.peer?.nick ?? "好友")" : "邀请好友：\(req.peer?.nick ?? "好友")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                pickupStateBadge(req.state)
            }

            if let task = req.task {
                Text(pickupTaskDetail(task))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if incoming {
                if req.state == "pending" {
                    HStack(spacing: 10) {
                        Button("暂不方便") {
                            Task { await respondPickup(req, action: "reject") }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isBusy)

                        Button("接受代取") {
                            Task { await respondPickup(req, action: "accept") }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isBusy)
                    }
                } else if req.state == "accepted", req.task?.done != true, req.task?.unavailable != true {
                    Button {
                        completingPickup = req
                    } label: {
                        HStack(spacing: 6) {
                            if isBusy {
                                ProgressView().tint(.white).controlSize(.small)
                            }
                            Text("确认已完成代取")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isBusy)
                }
            }
        }
        .padding(14)
        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    private func pickupStateBadge(_ state: String) -> some View {
        let (label, color): (String, Color) = switch state {
        case "pending": ("待处理", WeShirtStatusColor.attention)
        case "accepted": ("已接受", theme.accent)
        case "completed": ("已完成", WeShirtStatusColor.idle)
        case "rejected": ("已拒绝", .secondary)
        default: (state, .secondary)
        }
        return Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func pickupTaskDetail(_ task: PickupTaskSummary) -> String {
        if task.unavailable {
            return "原洗衣任务已删除或过期。"
        }
        if task.done {
            return "该任务已标记取走。"
        }
        if task.completionConfirmed {
            return "机器已确认洗完，可以前往取衣。"
        }
        if let endAt = task.endAt {
            let remaining = endAt.timeIntervalSince(store.currentTime)
            if remaining <= 0 {
                return "倒计时已归零，请到场确认是否完成。"
            }
            let mins = Int(ceil(remaining / 60.0))
            return "预计还剩约 \(mins) 分钟完成。"
        }
        return "请前往现场确认机器状态。"
    }

    // MARK: - Helpers & Network

    private func avatarCircle(nick: String, urlString: String?) -> some View {
        let initial = nick.trimmingCharacters(in: .whitespacesAndNewlines).first.map(String.init) ?? "友"
        return Group {
            if let urlString, let url = URL(string: urlString),
               let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
                AsyncImage(url: url) { phase in
                    if case let .success(image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Circle().fill(theme.accentSoftSurface).overlay {
                            Text(initial).font(.subheadline.weight(.bold)).foregroundStyle(theme.accent)
                        }
                    }
                }
            } else {
                Circle().fill(theme.accentSoftSurface).overlay {
                    Text(initial).font(.subheadline.weight(.bold)).foregroundStyle(theme.accent)
                }
            }
        }
        .frame(width: 38, height: 38)
        .clipShape(Circle())
    }

    private func refreshAll() async {
        loading = true
        error = nil
        defer { loading = false }

        do {
            async let social = store.apiClient.fetchSocialDashboard()
            async let pickupList = store.apiClient.fetchPickups()
            let (dash, pk) = try await (social, pickupList)
            friends = dash.friends
            threads = dash.threads
            receivedPickups = pk.received
            sentPickups = pk.sent
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "social_load_failed", message: "加载好友与代取信息失败，请稍后重试")
        }
    }

    private func respondPickup(_ request: PickupRequest, action: String) async {
        respondingPickupId = request.id
        error = nil
        noticeMessage = nil
        defer { respondingPickupId = nil }

        do {
            _ = try await store.apiClient.respondPickupRequest(id: request.id, action: action)
            switch action {
            case "accept":
                noticeMessage = "已接受代取请求，取完衣物后请点击「确认已完成代取」。"
            case "reject":
                noticeMessage = "已婉拒本次代取请求。"
            case "complete":
                noticeMessage = "已确认代取完成，并同步刷新任务与机位状态。"
                await store.refreshAll(force: true)
            default:
                break
            }
            await refreshAll()
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "pickup_respond_failed", message: "处理代取请求失败，请稍后重试")
        }
    }
}

private struct CreatePickupRequestSheet: View {
    let store: AppStore
    let friends: [FriendItem]
    let tasks: [LaundryTask]
    let initialFriendId: String?
    let onCreated: () -> Void

    @State private var selectedFriendId: String
    @State private var selectedTaskId: String
    @State private var submitting = false
    @State private var error: APIError?

    @Environment(\.dismiss) private var dismiss

    init(
        store: AppStore,
        friends: [FriendItem],
        tasks: [LaundryTask],
        initialFriendId: String?,
        onCreated: @escaping () -> Void
    ) {
        self.store = store
        self.friends = friends
        self.tasks = tasks
        self.initialFriendId = initialFriendId
        self.onCreated = onCreated
        self._selectedFriendId = State(initialValue: initialFriendId ?? friends.first?.id ?? "")
        self._selectedTaskId = State(initialValue: tasks.first?.id ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Section {
                        WeShirtErrorBanner(
                            message: error.message,
                            statusCode: error.status,
                            eventId: error.eventId,
                            retryAction: nil
                        )
                    }
                }

                Section("选择好友") {
                    Picker("代取好友", selection: $selectedFriendId) {
                        ForEach(friends) { friend in
                            Text(friend.nick).tag(friend.id)
                        }
                    }
                }

                Section("选择未取洗衣任务") {
                    Picker("洗衣任务", selection: $selectedTaskId) {
                        ForEach(tasks) { task in
                            Text(task.machineName).tag(task.id)
                        }
                    }
                }

                Section {
                    Text("好友收到提醒后可查看剩余时间并决定是否接受；代取完成后将同步标记你的任务为已取并释放机位。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("发起代取邀请")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("发送邀请") {
                        Task { await submit() }
                    }
                    .disabled(submitting || selectedFriendId.isEmpty || selectedTaskId.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func submit() async {
        submitting = true
        error = nil
        defer { submitting = false }

        do {
            _ = try await store.apiClient.createPickupRequest(friendId: selectedFriendId, taskId: selectedTaskId)
            onCreated()
            dismiss()
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "pickup_create_failed", message: "发送代取邀请失败，请稍后重试")
        }
    }
}
