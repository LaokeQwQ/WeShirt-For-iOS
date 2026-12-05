import SwiftUI
import UIKit
import WeShirtCore

struct ChannelsTabView: View {
    let store: AppStore

    @State private var vm = ChannelDirectoryViewModel()
    @State private var path: [ChannelRoute] = []

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private struct ChannelRoute: Hashable {
        let code: String
        let title: String
        let permissions: ChannelPermissions
        let machineId: String?
        let highlightMessageId: String?
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if !store.isLoggedIn {
                    loggedOutView
                } else {
                    directoryContent
                }
            }
            .navigationTitle("交流频道")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: ChannelRoute.self) { route in
                ChannelDetailView(
                    store: store,
                    channelCode: route.code,
                    channelTitle: route.title,
                    permissions: route.permissions,
                    machineId: route.machineId,
                    highlightMessageId: route.highlightMessageId
                )
            }
        }
        .task(id: store.isLoggedIn) {
            if store.isLoggedIn {
                await vm.refresh(using: store)
                handlePendingDeepLinkIfNeeded()
            }
        }
        .onChange(of: store.pendingChannelCode) { _, _ in
            handlePendingDeepLinkIfNeeded()
        }
    }

    // MARK: - Logged Out

    private var loggedOutView: some View {
        VStack(spacing: 18) {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 46))
                .foregroundStyle(theme.accent)
                .padding(20)
                .background(theme.accentSoftSurface, in: Circle())

            VStack(spacing: 6) {
                Text("登录后参与楼栋与公共频道")
                    .font(.title3.weight(.semibold))
                Text("支持楼栋消息互通、机器评论提醒、图片与短视频交流。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button {
                Task { await store.startDingTalkLogin() }
            } label: {
                HStack(spacing: 8) {
                    if store.isLoggingIn {
                        ProgressView().tint(.white).controlSize(.small)
                    }
                    Text(store.isLoggingIn ? "正在前往钉钉登录……" : "使用钉钉登录")
                        .font(.headline)
                }
                .frame(maxWidth: 260)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isLoggingIn)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
    }

    // MARK: - Directory Content

    private var directoryContent: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if let error = vm.error {
                    WeShirtErrorBanner(
                        message: error.message,
                        statusCode: error.status,
                        eventId: error.eventId,
                        retryAction: { Task { await vm.refresh(using: store) } }
                    )
                }

                if !vm.unreadMachineCommentNotices.isEmpty {
                    machineCommentNoticesCard
                }

                if vm.loading && vm.channels.isEmpty {
                    ProgressView("正在加载频道列表……")
                        .padding(.vertical, 48)
                } else if vm.channels.isEmpty {
                    ContentUnavailableView(
                        "暂无可用频道",
                        systemImage: "tray",
                        description: Text("下拉刷新重新获取楼栋与公共频道。")
                    )
                    .padding(.vertical, 36)
                } else {
                    VStack(spacing: 10) {
                        ForEach(vm.sortedChannels(currentDorm: store.selectedDorm)) { channel in
                            channelRow(channel)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
        .refreshable {
            await vm.refresh(using: store)
        }
    }

    // MARK: - Machine Comment @ Notices

    private var machineCommentNoticesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Text("@")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(WeShirtStatusColor.mentionBadge, in: Capsule())
                    Text("机器评论新提醒")
                        .font(.subheadline.weight(.semibold))
                }
                Spacer()
                Text("\(vm.unreadMachineCommentNotices.count) 条")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ForEach(vm.unreadMachineCommentNotices) { notice in
                Button {
                    let route = ChannelRoute(
                        code: notice.channel,
                        title: "机器评论",
                        permissions: ChannelPermissions(),
                        machineId: notice.machineId,
                        highlightMessageId: notice.messageId
                    )
                    path.append(route)
                    Task {
                        await vm.markNoticesRead(channel: notice.channel, machineId: notice.machineId, using: store)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "washer.fill")
                            .foregroundStyle(WeShirtStatusColor.mentionBadge)
                            .frame(width: 28, height: 28)
                            .background(WeShirtStatusColor.mentionBadge.opacity(0.14), in: Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text(notice.text?.isEmpty == false ? notice.text! : "有人在机器评论中提到了你")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text("点击定位到该条评论")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(10)
                    .background(WeShirtTheme.surfaceBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(WeShirtStatusColor.mentionBadge.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Channel Row

    private func channelRow(_ channel: ChannelInfo) -> some View {
        let mentionCount = vm.unreadMentionCount(for: channel.code)
        let unreadText = ChannelDirectoryViewModel.unreadBadgeText(channel.unreadCount)
        let isPublic = channel.code == "public"
        let isCurrentDorm = !isPublic && channel.code == store.selectedDorm

        return Button {
            path.append(
                ChannelRoute(
                    code: channel.code,
                    title: channel.name,
                    permissions: channel.permissions,
                    machineId: nil,
                    highlightMessageId: nil
                )
            )
        } label: {
            HStack(spacing: 12) {
                channelAvatar(channel)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(channel.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if isPublic {
                            tagBadge("全校", tint: theme.accent)
                        } else if isCurrentDorm {
                            tagBadge("本楼", tint: WeShirtStatusColor.idle)
                        }

                        Spacer(minLength: 4)

                        if let atText = channel.summary?.at, !atText.isEmpty {
                            Text(shortTimestamp(atText))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(channel.summary?.preview.isEmpty == false ? channel.summary!.preview : "暂无最新消息")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if mentionCount > 0 {
                            Text("@\(mentionCount > 99 ? "99+" : String(mentionCount))")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(WeShirtStatusColor.mentionBadge, in: Capsule())
                        }

                        if let unreadText {
                            Text(unreadText)
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(theme.accent, in: Capsule())
                        }
                    }
                }
            }
            .padding(14)
            .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func channelAvatar(_ channel: ChannelInfo) -> some View {
        if let image = decodeDataURLImage(channel.avatarData) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.accentSoftSurface)
                Image(systemName: channel.code == "public" ? "megaphone.fill" : "building.2.fill")
                    .font(.title3)
                    .foregroundStyle(theme.accent)
            }
            .frame(width: 46, height: 46)
        }
    }

    private func tagBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }

    // MARK: - Deep Link & Helpers

    private func handlePendingDeepLinkIfNeeded() {
        guard store.isLoggedIn, let code = store.pendingChannelCode, !code.isEmpty else { return }
        let matched = vm.channels.first(where: { $0.code == code })
        let route = ChannelRoute(
            code: code,
            title: matched?.name ?? (code == "public" ? "公共频道" : code),
            permissions: matched?.permissions ?? ChannelPermissions(),
            machineId: nil,
            highlightMessageId: store.pendingChannelMessageId
        )
        if path.last != route {
            path.append(route)
        }
        store.pendingChannelCode = nil
        store.pendingChannelMessageId = nil
    }

    private func decodeDataURLImage(_ dataUrl: String) -> UIImage? {
        guard dataUrl.hasPrefix("data:image/"),
              let comma = dataUrl.firstIndex(of: ",") else {
            return nil
        }
        let base64 = String(dataUrl[dataUrl.index(after: comma)...])
        guard let raw = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return UIImage(data: raw)
    }

    private func shortTimestamp(_ isoString: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: isoString) ?? ISO8601DateFormatter().date(from: isoString)
        guard let date else { return "" }
        let out = DateFormatter()
        out.locale = Locale(identifier: "zh_CN")
        out.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM-dd"
        return out.string(from: date)
    }
}
