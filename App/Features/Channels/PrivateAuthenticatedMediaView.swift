import AVKit
import Foundation
import SwiftUI
import UIKit
import WeShirtCore

/// Manages ephemeral, backup-excluded local files for authenticated community media.
enum PrivateMediaTempStore {
    static var directoryURL: URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("weshirt-private-media", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var mutableDir = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableDir.setResourceValues(values)
        return dir
    }

    static func writeTempFile(data: Data, fileExtension: String) throws -> URL {
        let url = directoryURL.appendingPathComponent("media-\(UUID().uuidString.lowercased()).\(fileExtension)")
        try data.write(to: url, options: .atomic)
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
        return url
    }

    static func removeFile(at url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func purgeAll() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("weshirt-private-media", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }
}

/// Loads authenticated `/api/messages/media/:id` payloads with Bearer token,
/// renders inline image or video preview, and deletes temp files on disappear.
struct PrivateAuthenticatedMediaView: View {
    let store: AppStore
    let media: MessageMedia

    @State private var loadedImage: UIImage?
    @State private var tempVideoURL: URL?
    @State private var loading = false
    @State private var loadError: String?
    @State private var showFullscreenImage = false
    @State private var showFullscreenVideo = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private var isVideo: Bool {
        media.kind.lowercased() == "video" || (media.mime?.lowercased().hasPrefix("video/") == true)
    }

    var body: some View {
        Group {
            if isVideo {
                videoCard
            } else {
                imageCard
            }
        }
        .task(id: media.id) {
            if !isVideo, loadedImage == nil {
                await fetchMedia()
            }
        }
        .onDisappear {
            cleanupTempVideo()
        }
        .fullScreenCover(isPresented: $showFullscreenImage) {
            if let loadedImage {
                FullscreenImagePreview(image: loadedImage)
            }
        }
        .fullScreenCover(isPresented: $showFullscreenVideo, onDismiss: {
            cleanupTempVideo()
        }) {
            if let tempVideoURL {
                FullscreenVideoPreview(videoURL: tempVideoURL)
            }
        }
    }

    @ViewBuilder
    private var imageCard: some View {
        if let loadedImage {
            Button {
                showFullscreenImage = true
            } label: {
                Image(uiImage: loadedImage)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: 220, maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看原图")
        } else if loading {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.secondary.opacity(0.10))
                .frame(width: 180, height: 120)
                .overlay {
                    ProgressView()
                }
        } else if let loadError {
            mediaErrorBox(loadError)
        } else {
            Button {
                Task { await fetchMedia() }
            } label: {
                Label("加载图片", systemImage: "photo")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(theme.accentSoftSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private var videoCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Task {
                    if tempVideoURL == nil {
                        await fetchMedia()
                    }
                    if tempVideoURL != nil {
                        showFullscreenVideo = true
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.black.opacity(0.75))
                            .frame(width: 54, height: 42)
                        if loading {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.small)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.body)
                                .foregroundStyle(.white)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("视频附件")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let size = media.size, size > 0 {
                            Text(String(format: "%.2f MB · 点击播放", Double(size) / (1024.0 * 1024.0)))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("点击鉴权加载播放")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .frame(maxWidth: 230, alignment: .leading)
                .background(
                    WeShirtTheme.surfaceBackground(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(loading)

            if let loadError {
                mediaErrorBox(loadError)
            }
        }
    }

    private func mediaErrorBox(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(WeShirtStatusColor.fault)
            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Button("重试") {
                Task { await fetchMedia() }
            }
            .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(WeShirtStatusColor.fault.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func fetchMedia() async {
        guard !loading else { return }
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            let (data, _) = try await store.apiClient.downloadChannelMedia(mediaId: media.id)
            if isVideo {
                cleanupTempVideo()
                tempVideoURL = try PrivateMediaTempStore.writeTempFile(data: data, fileExtension: "mp4")
            } else if let image = UIImage(data: data) {
                loadedImage = image
            } else {
                loadError = "图片解码失败"
            }
        } catch let apiError as APIError {
            loadError = apiError.message
        } catch {
            loadError = "媒体加载失败"
        }
    }

    private func cleanupTempVideo() {
        PrivateMediaTempStore.removeFile(at: tempVideoURL)
        tempVideoURL = nil
    }
}

private struct FullscreenImagePreview: View {
    let image: UIImage
    @State private var scale: CGFloat = 1.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .gesture(
                    MagnifyGesture()
                        .onChanged { value in
                            scale = max(1.0, min(4.0, value.magnification))
                        }
                        .onEnded { _ in
                            if scale < 1.05 { scale = 1.0 }
                        }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(16)
            }
            .accessibilityLabel("关闭大图预览")
        }
    }
}

private struct FullscreenVideoPreview: View {
    let videoURL: URL
    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            }
            Button {
                player?.pause()
                player = nil
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(16)
            }
            .accessibilityLabel("关闭视频播放")
        }
        .onAppear {
            let avPlayer = AVPlayer(url: videoURL)
            player = avPlayer
            avPlayer.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}
