import PhotosUI
import SwiftUI
import WeShirtCore
#if canImport(UIKit)
import UIKit
#endif

public struct PresetAvatarItem: Identifiable, Hashable, Sendable {
    public let code: String
    public let label: String
    public let symbol: String
    public let colorHex: UInt32

    public var id: String { code }
    public var color: Color { Color(hex: colorHex) }
}

public enum PresetAvatarCatalog {
    public static let all: [PresetAvatarItem] = [
        PresetAvatarItem(code: "av1", label: "泡泡蓝", symbol: "bubbles.and.sparkles.fill", colorHex: 0x2965D9),
        PresetAvatarItem(code: "av2", label: "青草绿", symbol: "leaf.fill", colorHex: 0x28765D),
        PresetAvatarItem(code: "av3", label: "暮光紫", symbol: "moon.stars.fill", colorHex: 0x7452B0),
        PresetAvatarItem(code: "av4", label: "暖阳橙", symbol: "sun.max.fill", colorHex: 0xD97706),
        PresetAvatarItem(code: "av5", label: "水滴青", symbol: "drop.fill", colorHex: 0x0891B2),
        PresetAvatarItem(code: "av6", label: "衣架灰", symbol: "tshirt.fill", colorHex: 0x4B5563),
        PresetAvatarItem(code: "av7", label: "云朵蓝", symbol: "cloud.fill", colorHex: 0x3B82F6),
        PresetAvatarItem(code: "av8", label: "星光金", symbol: "sparkles", colorHex: 0xCA8A04),
        PresetAvatarItem(code: "av9", label: "山茶红", symbol: "heart.fill", colorHex: 0xDC2626),
        PresetAvatarItem(code: "av10", label: "极光青", symbol: "wind", colorHex: 0x0D9488),
        PresetAvatarItem(code: "av11", label: "纸飞机", symbol: "paperplane.fill", colorHex: 0x4F46E5),
        PresetAvatarItem(code: "av12", label: "小音符", symbol: "music.note", colorHex: 0x9333EA),
    ]

    public static func item(for code: String) -> PresetAvatarItem? {
        all.first { $0.code == code }
    }
}

/// Avatar editor supporting DingTalk avatar sync, `PhotosPicker` 128x128 JPEG <= 45 KB compression,
/// preset avatars `av1`–`av12`, avatar removal, and 409/422 moderation feedback.
public struct ProfileAvatarEditorSheet: View {
    private let store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isBusy = false
    @State private var statusBanner: String?
    @State private var moderationAlertMessage: String?
    @State private var errorState: APIError?

    public init(store: AppStore) {
        self.store = store
    }

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let profile = store.profile {
                        SettingsAvatarPreview(
                            avatarUrl: profile.avatarUrl,
                            avatarCode: profile.avatar,
                            nick: profile.nick
                        )
                        .frame(width: 88, height: 88)
                        .padding(.top, 8)
                    }

                    if let moderationAlertMessage, !moderationAlertMessage.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .foregroundStyle(WeShirtStatusColor.attention)
                            Text(moderationAlertMessage)
                                .font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(WeShirtStatusColor.attention.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if let errorState {
                        WeShirtErrorBanner(
                            message: errorState.message,
                            statusCode: errorState.status,
                            eventId: errorState.eventId
                        )
                    }

                    if let statusBanner, !statusBanner.isEmpty {
                        Text(statusBanner)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(WeShirtStatusColor.idle)
                    }

                    VStack(spacing: 10) {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images, photoLibrary: .shared()) {
                            Label("从相册选择照片（自动裁剪压缩至 128×128）", systemImage: "photo.on.rectangle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isBusy)

                        Button {
                            Task { await syncDingTalkAvatar() }
                        } label: {
                            Label("同步钉钉头像", systemImage: "arrow.triangle.2.circlepath")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isBusy)

                        Button(role: .destructive) {
                            Task { await removeAvatar() }
                        } label: {
                            Label("恢复默认头像", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isBusy)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("预设头像（av1 – av12）")
                            .font(.headline)

                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            ForEach(PresetAvatarCatalog.all) { item in
                                let isSelected = store.profile?.avatar == item.code && (store.profile?.avatarUrl.isEmpty ?? true)
                                Button {
                                    Task { await applyPresetAvatar(item.code) }
                                } label: {
                                    VStack(spacing: 6) {
                                        ZStack {
                                            Circle()
                                                .fill(item.color.gradient)
                                                .frame(width: 52, height: 52)
                                            Image(systemName: item.symbol)
                                                .font(.title3.weight(.semibold))
                                                .foregroundStyle(.white)
                                        }
                                        .overlay(
                                            Circle()
                                                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 3)
                                                .padding(-3)
                                        )
                                        Text(item.label)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(isBusy)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
            }
            .navigationTitle("更换头像")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task { await uploadSelectedPhoto(newItem) }
            }
        }
    }

    private func syncDingTalkAvatar() async {
        resetMessages()
        isBusy = true
        defer { isBusy = false }
        do {
            let response = try await store.apiClient.fetchDingTalkAvatar()
            if let updatedUser = response.user {
                store.profile = updatedUser
            } else if let url = response.url, !url.isEmpty {
                _ = try await store.updateProfile(avatarUrl: url)
            } else {
                await store.refreshAccountAndTasks()
            }
            statusBanner = "已同步钉钉头像"
        } catch {
            handleError(error)
        }
    }

    private func applyPresetAvatar(_ code: String) async {
        resetMessages()
        isBusy = true
        defer { isBusy = false }
        do {
            _ = try await store.updateProfile(avatar: code, avatarUrl: "")
            statusBanner = "预设头像已更新"
        } catch {
            handleError(error)
        }
    }

    private func removeAvatar() async {
        resetMessages()
        isBusy = true
        defer { isBusy = false }
        do {
            _ = try await store.updateProfile(avatar: "", avatarUrl: "")
            statusBanner = "已恢复默认头像"
        } catch {
            handleError(error)
        }
    }

    private func uploadSelectedPhoto(_ item: PhotosPickerItem) async {
        resetMessages()
        isBusy = true
        defer {
            isBusy = false
            selectedPhotoItem = nil
        }

        do {
            guard let rawData = try await item.loadTransferable(type: Data.self),
                  let dataURL = compressAvatarTo128JPEGDataURL(rawData) else {
                errorState = APIError.local(
                    code: "avatar_encode_failed",
                    message: "无法处理所选图片，请更换为常见格式照片后重试。",
                    status: 400
                )
                return
            }
            _ = try await store.updateProfile(avatarUrl: dataURL)
            statusBanner = "自定义头像已上传"
        } catch {
            handleError(error)
        }
    }

    /// Center-crops any image to a square 128×128 JPEG strictly under 45 KB.
    private func compressAvatarTo128JPEGDataURL(_ rawData: Data) -> String? {
        #if canImport(UIKit)
        guard let image = UIImage(data: rawData) else { return nil }
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return nil }

        let targetSize = CGSize(width: 128, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let scaleFactor = 128.0 / side
        let drawWidth = image.size.width * scaleFactor
        let drawHeight = image.size.height * scaleFactor
        let origin = CGPoint(
            x: (128.0 - drawWidth) / 2.0,
            y: (128.0 - drawHeight) / 2.0
        )

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: origin, size: CGSize(width: drawWidth, height: drawHeight)))
        }

        let maxBytes = 45_000
        for quality in stride(from: 0.86, through: 0.26, by: -0.08) {
            if let jpegData = rendered.jpegData(compressionQuality: quality), jpegData.count <= maxBytes {
                return "data:image/jpeg;base64,\(jpegData.base64EncodedString())"
            }
        }
        return nil
        #else
        return nil
        #endif
    }

    private func resetMessages() {
        statusBanner = nil
        moderationAlertMessage = nil
        errorState = nil
    }

    private func handleError(_ error: any Error) {
        if let apiError = error as? APIError {
            if apiError.status == 409 && apiError.code == "moderation_pending" {
                moderationAlertMessage = "头像正在安全审核中，通过后将自动展示，请稍候。"
                return
            }
            if apiError.status == 422 && apiError.code == "moderation_rejected" {
                moderationAlertMessage = "所选头像未通过内容安全审核，请更换其他照片后重试。"
                return
            }
            errorState = apiError
        } else {
            errorState = APIError.local(
                code: "avatar_error",
                message: error.localizedDescription,
                status: 0
            )
        }
    }
}
