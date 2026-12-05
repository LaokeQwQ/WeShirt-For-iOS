import Foundation
import Observation
import WeShirtCore

enum MessageReportReason: String, CaseIterable, Identifiable, Sendable {
    case spam
    case abuse
    case privacy
    case unsafe
    case other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .spam: "刷屏或垃圾广告"
        case .abuse: "辱骂或人身攻击"
        case .privacy: "泄露他人隐私"
        case .unsafe: "违规或不当内容"
        case .other: "其他原因"
        }
    }
}

@Observable
@MainActor
final class ChannelDirectoryViewModel {
    var channels: [ChannelInfo] = []
    var notices: [ChannelNotice] = []
    var loading = false
    var error: APIError?

    var unreadMachineCommentNotices: [ChannelNotice] {
        notices.filter { $0.readAt == nil && ($0.machineId?.isEmpty == false) }
    }

    func unreadMentionCount(for channelCode: String) -> Int {
        notices.filter { $0.readAt == nil && $0.channel == channelCode && ($0.machineId?.isEmpty != false) }.count
    }

    func sortedChannels(currentDorm: String?) -> [ChannelInfo] {
        channels.sorted { lhs, rhs in
            let leftRank = rank(lhs.code, currentDorm: currentDorm)
            let rightRank = rank(rhs.code, currentDorm: currentDorm)
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func refresh(using store: AppStore) async {
        guard store.isLoggedIn else { return }
        loading = true
        error = nil
        defer { loading = false }

        do {
            async let loadedChannels = store.apiClient.fetchChannels()
            async let loadedNotices = store.apiClient.fetchChannelNotices()
            let (ch, nt) = try await (loadedChannels, loadedNotices)
            channels = ch
            notices = nt
            store.hasUnreadChannelMention = nt.contains { $0.readAt == nil }
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "channels_failed", message: "加载频道列表失败，请稍后重试")
        }
    }

    func markNoticesRead(channel: String, machineId: String? = nil, using store: AppStore) async {
        try? await store.apiClient.markChannelNoticesRead(channel: channel, machineId: machineId)
        await refresh(using: store)
    }

    static func unreadBadgeText(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 99 ? "99+" : String(count)
    }

    private func rank(_ code: String, currentDorm: String?) -> Int {
        if code == "public" { return 0 }
        if let currentDorm, !currentDorm.isEmpty, code == currentDorm { return 1 }
        return 2
    }
}

@Observable
@MainActor
final class ChannelConversationViewModel {
    static let pageSize = 50
    static let pollIntervalSeconds: UInt64 = 30
    static let minReadStayMilliseconds: UInt64 = 350

    let channelCode: String
    let machineId: String?

    var messages: [ChannelMessage] = []
    var participants: [ChannelParticipant] = []
    var muteState: MessagesPageResponse.MuteState?
    var hasMore = false
    var currentPage = 1

    var loading = false
    var loadingOlder = false
    var sending = false
    var uploadingMedia = false

    struct SelectedMention: Equatable, Hashable, Sendable {
        let ref: String
        let nick: String
    }

    var composerText = ""
    var replyingTo: ChannelMessage?
    var selectedMentions: [SelectedMention] = []
    var mentionAll = false
    var asAnnouncement = false
    var pinAnnouncement = false
    var pendingMedia: PreparedChannelMedia?

    var error: APIError?
    var noticeBanner: String?

    private var reportedReadIds: Set<String> = []
    private var visibilityTasks: [String: Task<Void, Never>] = [:]
    private var pendingReadBatch: Set<String> = []
    private var readFlushTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?

    init(channelCode: String, machineId: String? = nil) {
        self.channelCode = channelCode
        self.machineId = machineId
    }

    var isMuted: Bool {
        muteState?.active == true
    }

    var canSend: Bool {
        guard !sending, !uploadingMedia, !isMuted else { return false }
        let hasText = !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasText || pendingMedia != nil
    }

    func startPolling(using store: AppStore) {
        stopPolling()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.pollIntervalSeconds * 1_000_000_000)
                guard let self, !Task.isCancelled else { break }
                await self.refreshLatest(using: store, silent: true)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        for (_, task) in visibilityTasks { task.cancel() }
        visibilityTasks.removeAll()
        readFlushTask?.cancel()
        readFlushTask = nil
    }

    func loadInitial(using store: AppStore) async {
        await refreshLatest(using: store, silent: false)
        await loadParticipants(using: store)
        try? await store.apiClient.markChannelNoticesRead(channel: channelCode, machineId: machineId)
    }

    func refreshLatest(using store: AppStore, silent: Bool = false) async {
        guard store.isLoggedIn else { return }
        if !silent {
            loading = true
            error = nil
        }
        defer {
            if !silent { loading = false }
        }
        do {
            let page = try await store.apiClient.fetchChannelMessages(
                channel: channelCode,
                page: 1,
                limit: Self.pageSize,
                machineId: machineId
            )
            muteState = page.mute
            hasMore = page.pagination?.hasMore ?? false
            currentPage = 1
            messages = mergeSortedChronologically(existing: messages, incoming: page.messages, replacePageOne: true)
        } catch let apiError as APIError {
            if !silent { error = apiError }
        } catch {
            if !silent {
                self.error = APIError.local(code: "messages_failed", message: "加载消息失败，请稍后重试")
            }
        }
    }

    func loadOlder(using store: AppStore) async {
        guard hasMore, !loadingOlder, store.isLoggedIn else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        let nextPage = currentPage + 1
        do {
            let page = try await store.apiClient.fetchChannelMessages(
                channel: channelCode,
                page: nextPage,
                limit: Self.pageSize,
                machineId: machineId
            )
            currentPage = nextPage
            hasMore = page.pagination?.hasMore ?? false
            messages = mergeSortedChronologically(existing: messages, incoming: page.messages, replacePageOne: false)
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "older_messages_failed", message: "加载更早消息失败")
        }
    }

    func loadParticipants(using store: AppStore) async {
        guard store.isLoggedIn else { return }
        if let list = try? await store.apiClient.fetchChannelParticipants(channel: channelCode, machineId: machineId) {
            participants = list
        }
    }

    func addMention(ref: String, nick: String) {
        guard !ref.isEmpty else { return }
        if !selectedMentions.contains(where: { $0.ref == ref }) {
            selectedMentions.append(SelectedMention(ref: ref, nick: nick))
        }
        let token = "@\(nick) "
        if !composerText.contains(token) {
            if !composerText.isEmpty && !composerText.hasSuffix(" ") {
                composerText += " "
            }
            composerText += token
        }
    }

    func sendMessage(using store: AppStore) async {
        guard canSend else { return }
        sending = true
        error = nil
        noticeBanner = nil
        defer { sending = false }

        do {
            var uploadedMediaId: String?
            if let pending = pendingMedia {
                uploadingMedia = true
                defer { uploadingMedia = false }
                let uploaded = try await store.apiClient.uploadChannelMedia(
                    channel: channelCode,
                    data: pending.data,
                    mimeType: pending.mimeType
                )
                uploadedMediaId = uploaded.id
            }

            let trimmed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
            let mentionRefs = selectedMentions.map(\.ref)
            let sent = try await store.apiClient.sendChannelMessage(
                channel: channelCode,
                text: trimmed,
                machineId: machineId,
                replyTo: replyingTo?.id,
                mediaId: uploadedMediaId,
                mentions: mentionRefs.isEmpty ? nil : mentionRefs,
                mentionAll: mentionAll,
                asAnnouncement: asAnnouncement,
                pinned: asAnnouncement ? pinAnnouncement : nil
            )

            composerText = ""
            replyingTo = nil
            selectedMentions = []
            mentionAll = false
            asAnnouncement = false
            pinAnnouncement = false
            pendingMedia = nil

            messages = mergeSortedChronologically(existing: messages, incoming: [sent], replacePageOne: false)
        } catch let apiError as APIError {
            handleWriteError(apiError)
        } catch {
            self.error = APIError.local(code: "send_failed", message: "发送失败，请稍后重试")
        }
    }

    func deleteMessage(_ message: ChannelMessage, using store: AppStore) async {
        error = nil
        do {
            try await store.apiClient.deleteChannelMessage(messageId: message.id)
            messages.removeAll { $0.id == message.id }
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "delete_failed", message: "删除消息失败")
        }
    }

    func togglePin(_ message: ChannelMessage, using store: AppStore) async {
        error = nil
        do {
            try await store.apiClient.pinChannelMessage(messageId: message.id, pinned: !message.pinned)
            await refreshLatest(using: store, silent: true)
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "pin_failed", message: "更新置顶状态失败")
        }
    }

    func reportMessage(_ message: ChannelMessage, reason: MessageReportReason, detail: String, using store: AppStore) async -> Bool {
        error = nil
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        if reason == .other && trimmed.isEmpty {
            noticeBanner = "选择「其他原因」时请填写补充说明"
            return false
        }
        do {
            _ = try await store.apiClient.reportChannelMessage(
                messageId: message.id,
                reason: reason.rawValue,
                detail: String(trimmed.prefix(300))
            )
            noticeBanner = "已提交举报，感谢反馈"
            return true
        } catch let apiError as APIError {
            error = apiError
            return false
        } catch {
            self.error = APIError.local(code: "report_failed", message: "提交举报失败")
            return false
        }
    }

    /// Tracks viewport visibility (`>= 65%` visible and staying `>= 350 ms`) before batching read receipts.
    func updateMessageVisibility(messageId: String, visibleFraction: CGFloat, using store: AppStore) {
        guard !reportedReadIds.contains(messageId) else { return }
        if visibleFraction >= 0.65 {
            guard visibilityTasks[messageId] == nil else { return }
            visibilityTasks[messageId] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.minReadStayMilliseconds * 1_000_000)
                guard let self, !Task.isCancelled else { return }
                self.visibilityTasks.removeValue(forKey: messageId)
                guard !self.reportedReadIds.contains(messageId) else { return }
                self.reportedReadIds.insert(messageId)
                self.pendingReadBatch.insert(messageId)
                self.scheduleReadFlush(using: store)
            }
        } else {
            visibilityTasks[messageId]?.cancel()
            visibilityTasks.removeValue(forKey: messageId)
        }
    }

    private func scheduleReadFlush(using store: AppStore) {
        readFlushTask?.cancel()
        readFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            let ids = Array(self.pendingReadBatch)
            self.pendingReadBatch.removeAll()
            guard !ids.isEmpty else { return }
            try? await store.apiClient.markChannelMessagesRead(
                channel: self.channelCode,
                messageIds: ids,
                machineId: self.machineId
            )
        }
    }

    private func handleWriteError(_ apiError: APIError) {
        if apiError.isModerationPending || (apiError.status == 409 && apiError.code == "moderation_pending") {
            noticeBanner = "内容或媒体正在安全审核中，审核通过后会自动展示。"
            pendingMedia = nil
            composerText = ""
            replyingTo = nil
        } else if apiError.status == 422 {
            noticeBanner = apiError.message
        } else if apiError.status == 429 {
            noticeBanner = "发言过于频繁，请稍后再试。"
        } else {
            error = apiError
        }
    }

    private func mergeSortedChronologically(
        existing: [ChannelMessage],
        incoming: [ChannelMessage],
        replacePageOne: Bool
    ) -> [ChannelMessage] {
        var map: [String: ChannelMessage] = [:]
        if !replacePageOne {
            for msg in existing { map[msg.id] = msg }
        } else {
            let incomingIds = Set(incoming.map(\.id))
            let oldestIncoming = incoming.compactMap(\.at).min()
            for msg in existing {
                if incomingIds.contains(msg.id) { continue }
                if let oldestIncoming, let at = msg.at, at < oldestIncoming {
                    map[msg.id] = msg
                }
            }
        }
        for msg in incoming {
            map[msg.id] = msg
        }
        return map.values.sorted { lhs, rhs in
            let lDate = lhs.at ?? .distantPast
            let rDate = rhs.at ?? .distantPast
            if lDate != rDate { return lDate < rDate }
            return lhs.id < rhs.id
        }
    }
}
