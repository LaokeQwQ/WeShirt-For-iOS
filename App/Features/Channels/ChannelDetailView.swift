import PhotosUI
import SwiftUI
import UIKit
import WeShirtCore

struct ChannelDetailView: View {
    let store: AppStore
    let channelCode: String
    let channelTitle: String
    let permissions: ChannelPermissions
    let machineId: String?
    let highlightMessageId: String?

    @State private var vm: ChannelConversationViewModel
    @State private var showAttachmentDrawer = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var selectedVideoItem: PhotosPickerItem?
    @State private var activeCameraKind: CameraKindWrapper?
    @State private var preparingMedia = false

    @State private var showMentionSheet = false
    @State private var reportingMessage: ChannelMessage?
    @State private var reportReason: MessageReportReason = .spam
    @State private var reportDetail = ""
    @State private var submittingReport = false
    @State private var deletingMessage: ChannelMessage?

    @State private var viewportRect: CGRect = .zero
    @State private var didInitialScroll = false

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private struct CameraKindWrapper: Identifiable {
        let id = UUID()
        let kind: CameraCaptureView.CaptureKind
    }

    init(
        store: AppStore,
        channelCode: String,
        channelTitle: String,
        permissions: ChannelPermissions = ChannelPermissions(),
        machineId: String? = nil,
        highlightMessageId: String? = nil
    ) {
        self.store = store
        self.channelCode = channelCode
        self.channelTitle = channelTitle
        self.permissions = permissions
        self.machineId = machineId
        self.highlightMessageId = highlightMessageId
        self._vm = State(initialValue: ChannelConversationViewModel(channelCode: channelCode, machineId: machineId))
    }

    var body: some View {
        VStack(spacing: 0) {
            statusBanners
            messageStream
            Divider()
            composerArea
            if showAttachmentDrawer {
                attachmentDrawer
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
        .navigationTitle(channelTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await vm.refreshLatest(using: store, silent: false) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(vm.loading)
                .accessibilityLabel("刷新消息")
            }
        }
        .task(id: "\(channelCode)|\(machineId ?? "")") {
            await vm.loadInitial(using: store)
            if scenePhase == .active {
                vm.startPolling(using: store)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await vm.refreshLatest(using: store, silent: true) }
                vm.startPolling(using: store)
            } else {
                vm.stopPolling()
            }
        }
        .onDisappear {
            vm.stopPolling()
            PrivateMediaTempStore.purgeAll()
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task { await handlePickedPhoto(newItem) }
        }
        .onChange(of: selectedVideoItem) { _, newItem in
            guard let newItem else { return }
            Task { await handlePickedVideo(newItem) }
        }
        .sheet(item: $activeCameraKind) { wrapper in
            CameraCaptureView(
                kind: wrapper.kind,
                onPhoto: { image in
                    Task { await handleCapturedImage(image) }
                },
                onVideoURL: { url in
                    Task { await handleVideoURL(url, cleanupSourceAfter: true) }
                }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showMentionSheet) {
            mentionPickerSheet
        }
        .sheet(item: $reportingMessage) { message in
            reportMessageSheet(message)
        }
        .alert(
            "删除这条消息？",
            isPresented: Binding(
                get: { deletingMessage != nil },
                set: { if !$0 { deletingMessage = nil } }
            )
        ) {
            Button("取消", role: .cancel) { deletingMessage = nil }
            Button("删除", role: .destructive) {
                if let target = deletingMessage {
                    deletingMessage = nil
                    Task { await vm.deleteMessage(target, using: store) }
                }
            }
        } message: {
            Text("删除后将无法恢复。")
        }
    }

    // MARK: - Banners

    @ViewBuilder
    private var statusBanners: some View {
        VStack(spacing: 8) {
            if vm.isMuted {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.slash.fill")
                        .foregroundStyle(WeShirtStatusColor.fault)
                    if let until = vm.muteState?.until {
                        Text("当前处于禁言状态，解除时间：\(formatDateTime(until))")
                            .font(.caption.weight(.medium))
                    } else {
                        Text("当前处于禁言状态，暂时无法发言。")
                            .font(.caption.weight(.medium))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(WeShirtStatusColor.fault.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if let error = vm.error {
                WeShirtErrorBanner(
                    message: error.message,
                    statusCode: error.status,
                    eventId: error.eventId,
                    retryAction: { Task { await vm.refreshLatest(using: store, silent: false) } }
                )
            }

            if let notice = vm.noticeBanner, !notice.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(theme.accent)
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button {
                        vm.noticeBanner = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(theme.accentSoftSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, (vm.isMuted || vm.error != nil || vm.noticeBanner != nil) ? 8 : 0)
    }

    // MARK: - Message Stream

    private var messageStream: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if vm.hasMore {
                        Button {
                            Task { await vm.loadOlder(using: store) }
                        } label: {
                            HStack(spacing: 6) {
                                if vm.loadingOlder {
                                    ProgressView().controlSize(.small)
                                }
                                Text(vm.loadingOlder ? "正在加载更早消息……" : "加载更早消息")
                                    .font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.secondary.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.loadingOlder)
                        .padding(.top, 4)
                    }

                    if vm.loading && vm.messages.isEmpty {
                        ProgressView("正在加载消息……")
                            .padding(.vertical, 48)
                    } else if vm.messages.isEmpty {
                        ContentUnavailableView(
                            machineId == nil ? "暂无消息" : "暂无评论",
                            systemImage: "bubble.left.and.bubble.right",
                            description: Text("发一条消息，开始本频道交流。")
                        )
                        .padding(.vertical, 36)
                    } else {
                        ForEach(vm.messages) { message in
                            messageRow(message)
                                .id(message.id)
                                .onGeometryChange(for: CGRect.self) { geo in
                                    geo.frame(in: .named("channel-scroll"))
                                } action: { itemRect in
                                    let fraction = visibleFraction(itemRect: itemRect, viewport: viewportRect)
                                    vm.updateMessageVisibility(messageId: message.id, visibleFraction: fraction, using: store)
                                }
                        }
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("channel-bottom-anchor")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .coordinateSpace(name: "channel-scroll")
            .onGeometryChange(for: CGRect.self) { geo in
                CGRect(origin: .zero, size: geo.size)
            } action: { newRect in
                viewportRect = newRect
            }
            .refreshable {
                await vm.refreshLatest(using: store, silent: false)
            }
            .onChange(of: vm.messages.count) { oldCount, newCount in
                guard newCount > 0 else { return }
                if !didInitialScroll {
                    didInitialScroll = true
                    if let targetId = highlightMessageId, vm.messages.contains(where: { $0.id == targetId }) {
                        proxy.scrollTo(targetId, anchor: .center)
                    } else {
                        proxy.scrollTo("channel-bottom-anchor", anchor: .bottom)
                    }
                } else if newCount == oldCount + 1, vm.messages.last?.mine == true {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("channel-bottom-anchor", anchor: .bottom)
                    }
                }
            }
        }
    }

    private func messageRow(_ message: ChannelMessage) -> some View {
        let isHighlighted = message.mentionedMe || (highlightMessageId != nil && message.id == highlightMessageId)

        return HStack(alignment: .top, spacing: 10) {
            if message.mine {
                Spacer(minLength: 36)
            } else {
                avatarView(for: message)
                    .onLongPressGesture {
                        if !message.mentionRef.isEmpty {
                            vm.addMention(ref: message.mentionRef, nick: message.nick)
                        }
                    }
            }

            VStack(alignment: message.mine ? .trailing : .leading, spacing: 4) {
                headerMeta(for: message)

                VStack(alignment: .leading, spacing: 8) {
                    if let reply = message.reply {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("回复 \(reply.nick)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(message.mine ? .white.opacity(0.85) : theme.accent)
                            Text(reply.text.isEmpty ? "[附件消息]" : reply.text)
                                .font(.caption2)
                                .foregroundStyle(message.mine ? .white.opacity(0.78) : .secondary)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            (message.mine ? Color.white.opacity(0.16) : Color.secondary.opacity(0.10)),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    }

                    if !message.text.isEmpty {
                        Text(message.text)
                            .font(.subheadline)
                            .foregroundStyle(message.mine ? Color.white : Color.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let media = message.media {
                        PrivateAuthenticatedMediaView(store: store, media: media)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    bubbleBackground(for: message, isHighlighted: isHighlighted),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            isHighlighted
                                ? WeShirtStatusColor.mentionBadge.opacity(0.75)
                                : (message.mine ? Color.clear : WeShirtTheme.cardBorder(for: colorScheme)),
                            lineWidth: isHighlighted ? 1.5 : 1
                        )
                )
                .contextMenu {
                    Button {
                        vm.replyingTo = message
                    } label: {
                        Label("回复", systemImage: "arrowshape.turn.up.left")
                    }

                    if !message.mine, !message.mentionRef.isEmpty {
                        Button {
                            vm.addMention(ref: message.mentionRef, nick: message.nick)
                        } label: {
                            Label("提及 @\(message.nick)", systemImage: "at")
                        }
                    }

                    if message.permissions.canPin {
                        Button {
                            Task { await vm.togglePin(message, using: store) }
                        } label: {
                            Label(message.pinned ? "取消置顶" : "置顶消息", systemImage: message.pinned ? "pin.slash" : "pin")
                        }
                    }

                    if !message.mine {
                        Button {
                            reportReason = .spam
                            reportDetail = ""
                            reportingMessage = message
                        } label: {
                            Label("举报", systemImage: "exclamationmark.bubble")
                        }
                    }

                    if message.permissions.canDelete || message.mine {
                        Button(role: .destructive) {
                            deletingMessage = message
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }

            if message.mine {
                avatarView(for: message)
            } else {
                Spacer(minLength: 36)
            }
        }
    }

    private func headerMeta(for message: ChannelMessage) -> some View {
        HStack(spacing: 5) {
            if !message.mine {
                Text(message.nick.isEmpty ? "同学" : message.nick)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
            }

            if !message.identityLabel.isEmpty {
                metaPill(message.identityLabel, tint: roleTint(for: message.identityLabel))
            }

            if !message.authorBuildingName.isEmpty {
                metaPill(message.authorBuildingName, tint: .secondary)
            }

            if message.isAnnouncement {
                metaPill("公告", tint: theme.accent)
            }

            if message.pinned {
                metaPill("置顶", tint: WeShirtStatusColor.attention)
            }

            if message.mentionedMe {
                metaPill("@我", tint: WeShirtStatusColor.mentionBadge)
            }

            if let date = message.at {
                Text(formatMessageTime(date))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func metaPill(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private func roleTint(for label: String) -> Color {
        if label.contains("总管") { return WeShirtStatusColor.fault }
        if label.contains("管理") { return theme.accent }
        if label.contains("志愿") { return WeShirtStatusColor.idle }
        return .secondary
    }

    private func bubbleBackground(for message: ChannelMessage, isHighlighted: Bool) -> Color {
        if message.mine {
            return theme.accent
        }
        if isHighlighted {
            return WeShirtStatusColor.mentionBadge.opacity(colorScheme == .dark ? 0.18 : 0.10)
        }
        return WeShirtTheme.cardBackground(for: colorScheme)
    }

    private func avatarView(for message: ChannelMessage) -> some View {
        Group {
            if let url = URL(string: message.avatarUrl),
               let scheme = url.scheme?.lowercased(),
               scheme == "https" || scheme == "http" {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case let .success(image):
                        image.resizable().scaledToFill()
                    default:
                        fallbackAvatar(nick: message.nick)
                    }
                }
            } else {
                fallbackAvatar(nick: message.nick)
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 0.75))
    }

    private func fallbackAvatar(nick: String) -> some View {
        let initial = nick.trimmingCharacters(in: .whitespacesAndNewlines).first.map(String.init) ?? "友"
        return ZStack {
            Circle().fill(theme.accentSoftSurface)
            Text(initial)
                .font(.caption.weight(.bold))
                .foregroundStyle(theme.accent)
        }
    }

    // MARK: - Composer

    private var composerArea: some View {
        VStack(spacing: 8) {
            if let reply = vm.replyingTo {
                HStack(spacing: 8) {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.caption)
                        .foregroundStyle(theme.accent)
                    Text("回复 \(reply.nick)：\(reply.text.isEmpty ? "[附件]" : reply.text)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button {
                        vm.replyingTo = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if preparingMedia {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在处理媒体并校验规格（图片 <= 500 KB / H.264 视频 <= 4 MB）……")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(theme.accentSoftSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if let pending = vm.pendingMedia {
                HStack(spacing: 8) {
                    Image(systemName: pending.isVideo ? "video.fill" : "photo.fill")
                        .foregroundStyle(theme.accent)
                    Text(pending.summaryText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Button {
                        vm.pendingMedia = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(theme.accentSoftSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !vm.participants.isEmpty || permissions.canMentionAll || permissions.canAnnounce {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if !vm.participants.isEmpty {
                            Button {
                                showMentionSheet = true
                            } label: {
                                Label("@成员", systemImage: "at")
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.secondary.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        if permissions.canMentionAll {
                            toggleChip(title: "@全体成员", active: vm.mentionAll) {
                                vm.mentionAll.toggle()
                            }
                        }

                        if permissions.canAnnounce {
                            toggleChip(title: "发为公告", active: vm.asAnnouncement) {
                                vm.asAnnouncement.toggle()
                                if !vm.asAnnouncement { vm.pinAnnouncement = false }
                            }
                            if vm.asAnnouncement {
                                toggleChip(title: "同时置顶", active: vm.pinAnnouncement) {
                                    vm.pinAnnouncement.toggle()
                                }
                            }
                        }
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showAttachmentDrawer.toggle()
                    }
                } label: {
                    Image(systemName: showAttachmentDrawer ? "xmark.circle.fill" : "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
                .disabled(vm.isMuted || preparingMedia)
                .accessibilityLabel("展开媒体附件")

                TextField(vm.isMuted ? "禁言中无法发言" : "输入消息……", text: $vm.composerText, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...5)
                    .disabled(vm.isMuted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                    )

                Button {
                    showAttachmentDrawer = false
                    Task { await vm.sendMessage(using: store) }
                } label: {
                    if vm.sending || vm.uploadingMedia {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 34, height: 34)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(vm.canSend ? theme.accent : Color.secondary.opacity(0.45))
                    }
                }
                .buttonStyle(.plain)
                .disabled(!vm.canSend)
                .accessibilityLabel("发送消息")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
    }

    private func toggleChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(active ? .white : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? theme.accent : Color.secondary.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 4-Grid Attachment Drawer

    private var attachmentDrawer: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)
        let accent = theme.accent
        let soft = theme.accentSoftSurface
        return LazyVGrid(columns: columns, spacing: 12) {
            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                ChannelAttachmentTile(title: "相册选图", systemImage: "photo.on.rectangle", accent: accent, softSurface: soft)
            }
            .buttonStyle(.plain)

            Button {
                if CameraCaptureView.isCameraAvailable {
                    activeCameraKind = CameraKindWrapper(kind: .photo)
                } else {
                    vm.noticeBanner = "当前设备暂不支持相机拍照，请改用相册选图。"
                }
            } label: {
                ChannelAttachmentTile(title: "拍照", systemImage: "camera.fill", accent: accent, softSurface: soft)
            }
            .buttonStyle(.plain)

            PhotosPicker(selection: $selectedVideoItem, matching: .videos) {
                ChannelAttachmentTile(title: "相册视频", systemImage: "film", accent: accent, softSurface: soft)
            }
            .buttonStyle(.plain)

            Button {
                if CameraCaptureView.isCameraAvailable {
                    activeCameraKind = CameraKindWrapper(kind: .video(maxDurationSeconds: 30))
                } else {
                    vm.noticeBanner = "当前设备暂不支持相机录像，请改用相册视频。"
                }
            } label: {
                ChannelAttachmentTile(title: "拍视频", systemImage: "video.fill", accent: accent, softSurface: soft)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(WeShirtTheme.cardBackground(for: colorScheme))
    }

    // MARK: - Sheets

    private var mentionPickerSheet: some View {
        NavigationStack {
            List(vm.participants, id: \.ref) { participant in
                Button {
                    vm.addMention(ref: participant.ref, nick: participant.nick)
                    showMentionSheet = false
                } label: {
                    HStack(spacing: 10) {
                        fallbackAvatar(nick: participant.nick)
                            .frame(width: 30, height: 30)
                        Text(participant.nick)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "at")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("选择要提及的成员")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showMentionSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func reportMessageSheet(_ message: ChannelMessage) -> some View {
        NavigationStack {
            Form {
                Section("举报原因") {
                    Picker("原因分类", selection: $reportReason) {
                        ForEach(MessageReportReason.allCases) { reason in
                            Text(reason.label).tag(reason)
                        }
                    }
                    .pickerStyle(.inline)
                }

                Section(reportReason == .other ? "补充说明（必填，最多 300 字）" : "补充说明（选填，最多 300 字）") {
                    TextField("请说明具体违规情况……", text: $reportDetail, axis: .vertical)
                        .lineLimit(3...6)
                        .onChange(of: reportDetail) { _, newValue in
                            if newValue.count > 300 {
                                reportDetail = String(newValue.prefix(300))
                            }
                        }
                }
            }
            .navigationTitle("举报消息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { reportingMessage = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提交") {
                        submittingReport = true
                        Task {
                            let ok = await vm.reportMessage(message, reason: reportReason, detail: reportDetail, using: store)
                            submittingReport = false
                            if ok {
                                reportingMessage = nil
                            }
                        }
                    }
                    .disabled(submittingReport || (reportReason == .other && reportDetail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Media Preparation

    private func handlePickedPhoto(_ item: PhotosPickerItem) async {
        selectedPhotoItem = nil
        showAttachmentDrawer = false
        preparingMedia = true
        vm.noticeBanner = nil
        defer { preparingMedia = false }

        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                vm.noticeBanner = "未能读取所选图片，请重试。"
                return
            }
            vm.pendingMedia = try ChannelMediaTranscoder.prepareStaticImage(from: data)
        } catch {
            vm.noticeBanner = error.localizedDescription
        }
    }

    private func handleCapturedImage(_ image: UIImage) async {
        showAttachmentDrawer = false
        preparingMedia = true
        vm.noticeBanner = nil
        defer { preparingMedia = false }

        do {
            vm.pendingMedia = try ChannelMediaTranscoder.prepareStaticImage(from: image)
        } catch {
            vm.noticeBanner = error.localizedDescription
        }
    }

    private func handlePickedVideo(_ item: PhotosPickerItem) async {
        selectedVideoItem = nil
        showAttachmentDrawer = false
        preparingMedia = true
        vm.noticeBanner = nil
        defer { preparingMedia = false }

        do {
            guard let picked = try await item.loadTransferable(type: PickedChannelMovie.self) else {
                vm.noticeBanner = "未能读取所选视频，请重试。"
                return
            }
            await handleVideoURL(picked.url, cleanupSourceAfter: true)
        } catch {
            vm.noticeBanner = error.localizedDescription
        }
    }

    private func handleVideoURL(_ url: URL, cleanupSourceAfter: Bool) async {
        showAttachmentDrawer = false
        preparingMedia = true
        vm.noticeBanner = nil
        defer {
            preparingMedia = false
            if cleanupSourceAfter {
                try? FileManager.default.removeItem(at: url)
            }
        }

        do {
            vm.pendingMedia = try await ChannelMediaTranscoder.transcodeVideoToH264MP4(sourceURL: url)
        } catch {
            vm.noticeBanner = error.localizedDescription
        }
    }

    // MARK: - Helpers

    private func visibleFraction(itemRect: CGRect, viewport: CGRect) -> CGFloat {
        guard itemRect.height > 1, viewport.height > 1 else { return 0 }
        let visibleTop = max(itemRect.minY, viewport.minY)
        let visibleBottom = min(itemRect.maxY, viewport.maxY)
        let overlap = max(0, visibleBottom - visibleTop)
        return min(1, overlap / itemRect.height)
    }

    private func formatMessageTime(_ date: Date) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = calendar.isDateInToday(date) ? "HH:mm" : "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func formatDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

private struct ChannelAttachmentTile: View {
    let title: String
    let systemImage: String
    let accent: Color
    let softSurface: Color

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(accent)
                .frame(width: 48, height: 48)
                .background(softSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(title)
                .font(.caption)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity)
    }
}
