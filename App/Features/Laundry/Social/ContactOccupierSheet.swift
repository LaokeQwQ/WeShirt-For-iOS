import SwiftUI
import WeShirtCore

enum ClothingContactTemplate: String, CaseIterable, Identifiable, Sendable {
    case forgot
    case misplaced
    case takenWrong = "taken_wrong"
    case leftBehind = "left_behind"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .forgot: "衣物可能忘取"
        case .misplaced: "衣物放错位置"
        case .takenWrong: "衣物可能被误取"
        case .leftBehind: "现场发现遗留物品"
        }
    }

    var bodyText: String {
        switch self {
        case .forgot:
            return "你好，机器里似乎还有你的衣物，方便时请来确认并取走。"
        case .misplaced:
            return "你好，我的衣物可能放错了位置，想和你核对一下。"
        case .takenWrong:
            return "你好，衣物可能被误取了，想和你核对一下。"
        case .leftBehind:
            return "你好，现场发现了可能遗留的物品，方便时请来确认。"
        }
    }
}

struct ContactOccupierSheet: View {
    let store: AppStore
    let machine: MachineSnapshot

    @State private var selectedTemplate: ClothingContactTemplate = .forgot
    @State private var sending = false
    @State private var error: APIError?
    @State private var sentThreadId: String?
    @State private var sentNotice: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private var isSelfOccupied: Bool {
        guard let myId = store.profile?.id, !myId.isEmpty else { return false }
        return !machine.occupantId.isEmpty && machine.occupantId == myId
    }

    var body: some View {
        NavigationStack {
            Group {
                if !store.isLoggedIn {
                    loggedOutCard
                } else if machine.occupantId.isEmpty {
                    unavailableCard(
                        icon: "person.slash",
                        title: "暂无可联系的登记人",
                        description: "该机器当前没有绑定到具体的等衣登记记录，无法直接发起联系。"
                    )
                } else if isSelfOccupied {
                    unavailableCard(
                        icon: "person.crop.circle.badge.checkmark",
                        title: "这是你自己登记的机器",
                        description: "无需向自己发送衣物联系请求。"
                    )
                } else {
                    templateForm
                }
            }
            .navigationTitle("联系机主 · \(machine.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { sentThreadId != nil },
                set: { if !$0 { sentThreadId = nil } }
            )) {
                if let threadId = sentThreadId {
                    ClothingThreadDetailView(store: store, threadId: threadId)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var loggedOutCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "envelope.badge.person.crop")
                .font(.system(size: 40))
                .foregroundStyle(theme.accent)
            Text("登录后可向机主发送模板提醒")
                .font(.headline)
            Text("为防骚扰，首次联系仅支持固定模板，对方接受后才会开启双向对话。")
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

    private func unavailableCard(icon: String, title: String, description: String) -> some View {
        ContentUnavailableView(title, systemImage: icon, description: Text(description))
            .background(WeShirtTheme.surfaceBackground(for: colorScheme))
    }

    private var templateForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .foregroundStyle(theme.accent)
                        .padding(.top, 2)
                    Text("防骚扰机制：首次仅发送固定模板（24 小时内最多一条待确认请求），对方接受后才会显示真实昵称并开启双向沟通。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(theme.accentSoftSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                if let error {
                    WeShirtErrorBanner(
                        message: error.message,
                        statusCode: error.status,
                        eventId: error.eventId,
                        retryAction: { Task { await sendRequest() } }
                    )
                }

                if let sentNotice {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(WeShirtStatusColor.idle)
                        Text(sentNotice)
                            .font(.footnote.weight(.medium))
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(WeShirtStatusColor.idle.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(spacing: 10) {
                    ForEach(ClothingContactTemplate.allCases) { template in
                        let isSelected = selectedTemplate == template
                        Button {
                            selectedTemplate = template
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected ? theme.accent : .secondary)
                                    .font(.title3)
                                    .padding(.top, 1)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(template.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(template.bodyText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(14)
                            .background(
                                isSelected ? theme.accentSoftSurface : WeShirtTheme.cardBackground(for: colorScheme),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? theme.accent : WeShirtTheme.cardBorder(for: colorScheme),
                                        lineWidth: isSelected ? 1.5 : 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    Task { await sendRequest() }
                } label: {
                    HStack(spacing: 8) {
                        if sending {
                            ProgressView().tint(.white).controlSize(.small)
                        }
                        Text(sending ? "正在发送……" : "发送模板联系请求")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(sending)
            }
            .padding(16)
        }
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
    }

    private func sendRequest() async {
        sending = true
        error = nil
        sentNotice = nil
        defer { sending = false }

        do {
            let response = try await store.apiClient.sendClothingContactRequest(
                toUserId: machine.occupantId,
                template: selectedTemplate.rawValue,
                machineId: machine.id
            )
            if let threadObj = response.objectValue?["thread"]?.objectValue,
               let id = threadObj["id"]?.stringValue, !id.isEmpty {
                sentNotice = "已发送衣物联系请求，可在好友协作中查看进展。"
                sentThreadId = id
            } else {
                sentNotice = "已发送衣物联系请求，请等待对方确认。"
            }
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "contact_failed", message: "发送联系请求失败，请稍后重试")
        }
    }
}

struct ClothingThreadDetailView: View {
    let store: AppStore
    let threadId: String

    @State private var thread: ClothingThread?
    @State private var loading = false
    @State private var sending = false
    @State private var mutatingState = false
    @State private var draft = ""
    @State private var error: APIError?
    @State private var showBlockConfirm = false
    @State private var pollTask: Task<Void, Never>?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private static let pollIntervalSeconds: UInt64 = 8

    var body: some View {
        VStack(spacing: 0) {
            if let error {
                WeShirtErrorBanner(
                    message: error.message,
                    statusCode: error.status,
                    eventId: error.eventId,
                    retryAction: { Task { await refresh(silent: false) } }
                )
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }

            if loading && thread == nil {
                ProgressView("正在加载会话……")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let thread {
                threadHeader(thread)
                if thread.state == "pending" && thread.incoming {
                    pendingActionCard
                }
                messagesList(thread)
                if thread.state == "accepted" {
                    Divider()
                    replyComposer
                }
            } else {
                ContentUnavailableView("无法加载该会话", systemImage: "bubble.left.and.exclamationmark.bubble.right")
            }
        }
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
        .navigationTitle(thread?.peer?.nick ?? "衣物联系会话")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Task { await refresh(silent: false) }
                    } label: {
                        Label("刷新消息", systemImage: "arrow.clockwise")
                    }
                    if thread?.state != "blocked" {
                        Button(role: .destructive) {
                            showBlockConfirm = true
                        } label: {
                            Label("屏蔽对方", systemImage: "hand.raised")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task(id: threadId) {
            await refresh(silent: false)
            if scenePhase == .active {
                startPolling()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await refresh(silent: true) }
                startPolling()
            } else {
                stopPolling()
            }
        }
        .onDisappear {
            stopPolling()
        }
        .alert("确认屏蔽对方？", isPresented: $showBlockConfirm) {
            Button("取消", role: .cancel) {}
            Button("屏蔽", role: .destructive) {
                Task { await blockThread() }
            }
        } message: {
            Text("屏蔽后双方将无法继续在此会话发送消息，也无法再发起新的联系请求。")
        }
    }

    private func threadHeader(_ thread: ClothingThread) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("初始模板")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                stateBadge(for: thread.state)
            }
            Text(thread.requestText)
                .font(.footnote)
                .foregroundStyle(.primary)
        }
        .padding(12)
        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    private var pendingActionCard: some View {
        HStack(spacing: 12) {
            Button {
                Task { await respond(action: "reject") }
            } label: {
                Text("拒绝")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(mutatingState)

            Button {
                Task { await respond(action: "accept") }
            } label: {
                Text("接受并开启对话")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(mutatingState)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    private func messagesList(_ thread: ClothingThread) -> some View {
        let items = thread.messages ?? []
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if items.isEmpty {
                        Text(emptyStateHint(for: thread))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.vertical, 32)
                            .padding(.horizontal, 20)
                    } else {
                        ForEach(items) { msg in
                            let isMine = msg.sender == "me"
                            HStack {
                                if isMine { Spacer(minLength: 48) }
                                VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
                                    Text(msg.text)
                                        .font(.subheadline)
                                        .foregroundStyle(isMine ? Color.white : Color.primary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .background(
                                            isMine ? theme.accent : WeShirtTheme.cardBackground(for: colorScheme),
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        )
                                        .textSelection(.enabled)
                                    if let date = msg.at {
                                        Text(formatTime(date))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                if !isMine { Spacer(minLength: 48) }
                            }
                            .id(msg.id)
                        }
                    }
                    Color.clear.frame(height: 1).id("thread-bottom")
                }
                .padding(14)
            }
            .onChange(of: items.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("thread-bottom", anchor: .bottom)
                }
            }
        }
    }

    private var replyComposer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("输入回复（1–500 字）……", text: $draft, axis: .vertical)
                .font(.subheadline)
                .lineLimit(1...4)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                )
                .onChange(of: draft) { _, newValue in
                    if newValue.count > 500 {
                        draft = String(newValue.prefix(500))
                    }
                }

            Button {
                Task { await sendReply() }
            } label: {
                if sending {
                    ProgressView().controlSize(.small).frame(width: 32, height: 32)
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(canSendReply ? theme.accent : Color.secondary.opacity(0.45))
                }
            }
            .buttonStyle(.plain)
            .disabled(!canSendReply)
            .accessibilityLabel("发送私聊回复")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var canSendReply: Bool {
        !sending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func stateBadge(for state: String) -> some View {
        let (label, color): (String, Color) = switch state {
        case "accepted": ("已开启对话", WeShirtStatusColor.idle)
        case "pending": ("待对方确认", WeShirtStatusColor.attention)
        case "rejected": ("已拒绝", .secondary)
        case "blocked": ("已屏蔽", WeShirtStatusColor.fault)
        default: (state, .secondary)
        }
        return Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func emptyStateHint(for thread: ClothingThread) -> String {
        switch thread.state {
        case "pending":
            return thread.incoming ? "接受请求后即可互相发消息核对衣物。" : "已发送模板请求，等待对方确认后开启双向聊天。"
        case "accepted":
            return "双向聊天已开启，可直接沟通衣物核对事宜。"
        case "rejected":
            return "对方已拒绝本次联系请求。"
        case "blocked":
            return "该会话已屏蔽，无法继续发送消息。"
        default:
            return "暂无聊天记录。"
        }
    }

    // MARK: - Actions & Polling

    private func startPolling() {
        stopPolling()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.pollIntervalSeconds * 1_000_000_000)
                if Task.isCancelled { break }
                if let current = thread, current.state == "rejected" || current.state == "blocked" {
                    break
                }
                await refresh(silent: true)
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func refresh(silent: Bool) async {
        if !silent {
            loading = true
            error = nil
        }
        defer {
            if !silent { loading = false }
        }
        do {
            thread = try await store.apiClient.fetchClothingThread(threadId: threadId)
        } catch let apiError as APIError {
            if !silent { error = apiError }
        } catch {
            if !silent {
                self.error = APIError.local(code: "thread_failed", message: "加载会话失败")
            }
        }
    }

    private func respond(action: String) async {
        mutatingState = true
        error = nil
        defer { mutatingState = false }
        do {
            _ = try await store.apiClient.respondClothingThread(threadId: threadId, action: action)
            await refresh(silent: false)
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "thread_respond_failed", message: "操作失败，请重试")
        }
    }

    private func sendReply() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sending = true
        error = nil
        defer { sending = false }
        do {
            _ = try await store.apiClient.replyClothingThread(threadId: threadId, text: text)
            draft = ""
            await refresh(silent: true)
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "thread_reply_failed", message: "发送消息失败，请稍后重试")
        }
    }

    private func blockThread() async {
        mutatingState = true
        error = nil
        defer { mutatingState = false }
        do {
            _ = try await store.apiClient.blockClothingThread(threadId: threadId)
            stopPolling()
            await refresh(silent: false)
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "thread_block_failed", message: "屏蔽失败，请稍后重试")
        }
    }

    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
