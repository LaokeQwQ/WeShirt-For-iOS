@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum ChannelMediaError: Error, LocalizedError, Sendable {
    case animatedImageNotSupported
    case imageInvalid
    case imageTooLarge
    case videoTooLong(seconds: Double)
    case videoExportUnavailable
    case videoExportFailed(String)
    case videoTooLargeAfterCompression(bytes: Int)
    case videoNotH264

    var errorDescription: String? {
        switch self {
        case .animatedImageNotSupported:
            return "暂不支持动图，请选择静态图片"
        case .imageInvalid:
            return "无法读取所选图片，请重试"
        case .imageTooLarge:
            return "图片压缩后仍超过 500 KB 上限，请换一张图片"
        case let .videoTooLong(seconds):
            return String(format: "视频时长 %.1f 秒，超过 30 秒限制", seconds)
        case .videoExportUnavailable:
            return "当前设备无法将此视频转码为 H.264 MP4"
        case let .videoExportFailed(reason):
            return "视频转码失败：\(reason)"
        case let .videoTooLargeAfterCompression(bytes):
            let mb = Double(bytes) / (1024.0 * 1024.0)
            return String(format: "视频压缩后仍为 %.2f MB，超过 4 MB 上限，请剪短后重试", mb)
        case .videoNotH264:
            return "转码产物未通过 H.264 编码校验，请换一段视频重试"
        }
    }
}

struct PreparedChannelMedia: Sendable {
    let data: Data
    let mimeType: String
    let isVideo: Bool
    let summaryText: String
}

/// Transferable movie wrapper for `PhotosPicker` so selected videos copy cleanly without full photo library permission.
struct PickedChannelMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("weshirt-picked-movies", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = dir.appendingPathComponent("pick-\(UUID().uuidString.lowercased()).\(ext)")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

/// Prepares static JPEG images (<= 500 KB, <= 4096 px, <= 4M px) and
/// non-fragmented H.264 (avc1) + AAC MP4 videos (<= 4 MB, <= 30 s) for `/api/messages/media`.
enum ChannelMediaTranscoder {
    static let maxImageBytes = 500 * 1024
    static let maxImageEdge: CGFloat = 4096
    static let maxImageTotalPixels: CGFloat = 4_000_000
    static let maxVideoBytes = 4 * 1024 * 1024
    static let maxVideoSeconds: Double = 30.0

    static func prepareStaticImage(from rawData: Data) throws -> PreparedChannelMedia {
        if let source = CGImageSourceCreateWithData(rawData as CFData, nil) {
            let frameCount = CGImageSourceGetCount(source)
            if frameCount > 1 {
                throw ChannelMediaError.animatedImageNotSupported
            }
        }
        guard let image = UIImage(data: rawData) else {
            throw ChannelMediaError.imageInvalid
        }
        return try prepareStaticImage(from: image)
    }

    static func prepareStaticImage(from image: UIImage) throws -> PreparedChannelMedia {
        var current = scaleToLimits(image, maxEdge: maxImageEdge, maxPixels: maxImageTotalPixels)
        let passes: [(CGFloat, [CGFloat])] = [
            (1.0, [0.82, 0.72, 0.62, 0.50, 0.38]),
            (0.75, [0.70, 0.55, 0.40]),
            (0.55, [0.60, 0.42, 0.30]),
        ]

        for (scaleFactor, qualities) in passes {
            let candidate = scaleFactor < 1.0 ? resize(current, scaleFactor: scaleFactor) : current
            for quality in qualities {
                if let jpeg = candidate.jpegData(compressionQuality: quality), jpeg.count <= maxImageBytes {
                    let kb = max(1, jpeg.count / 1024)
                    return PreparedChannelMedia(
                        data: jpeg,
                        mimeType: "image/jpeg",
                        isVideo: false,
                        summaryText: "静态图片 · \(kb) KB"
                    )
                }
            }
            current = candidate
        }
        throw ChannelMediaError.imageTooLarge
    }

    static func transcodeVideoToH264MP4(sourceURL: URL) async throws -> PreparedChannelMedia {
        let asset = AVURLAsset(url: sourceURL)
        let durationTime = try await asset.load(.duration)
        let durationSeconds = CMTimeGetSeconds(durationTime)
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            throw ChannelMediaError.videoExportFailed("无法读取视频时长")
        }
        if durationSeconds > maxVideoSeconds + 0.25 {
            throw ChannelMediaError.videoTooLong(seconds: durationSeconds)
        }

        // H.264 + AAC non-fragmented presets ordered from sharper to smaller bitrate.
        let presets = [
            AVAssetExportPresetMediumQuality,
            AVAssetExportPreset640x480,
            AVAssetExportPresetLowQuality,
        ]

        var smallestByteCount = Int.max
        var lastError: (any Error)?

        for preset in presets {
            let tempOut = FileManager.default.temporaryDirectory
                .appendingPathComponent("weshirt-h264-\(UUID().uuidString.lowercased()).mp4")
            try? FileManager.default.removeItem(at: tempOut)
            defer { try? FileManager.default.removeItem(at: tempOut) }

            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
                continue
            }
            guard session.supportedFileTypes.contains(.mp4) else {
                continue
            }
            session.shouldOptimizeForNetworkUse = true

            do {
                try await session.export(to: tempOut, as: .mp4)
            } catch {
                lastError = error
                continue
            }

            let data = try Data(contentsOf: tempOut)
            smallestByteCount = min(smallestByteCount, data.count)

            if data.count <= maxVideoBytes {
                let verifiedH264 = try await verifyH264MP4(url: tempOut, data: data)
                guard verifiedH264 else {
                    lastError = ChannelMediaError.videoNotH264
                    continue
                }
                let mb = Double(data.count) / (1024.0 * 1024.0)
                return PreparedChannelMedia(
                    data: data,
                    mimeType: "video/mp4",
                    isVideo: true,
                    summaryText: String(format: "H.264 视频 · %.1f 秒 · %.2f MB", min(durationSeconds, maxVideoSeconds), mb)
                )
            }
        }

        if smallestByteCount < Int.max {
            throw ChannelMediaError.videoTooLargeAfterCompression(bytes: smallestByteCount)
        }
        if let lastError {
            throw ChannelMediaError.videoExportFailed(lastError.localizedDescription)
        }
        throw ChannelMediaError.videoExportUnavailable
    }

    private static func verifyH264MP4(url: URL, data: Data) async throws -> Bool {
        // Reject fragmented MP4s (moof boxes) as required by server/community-media.js.
        if data.range(of: Data("moof".utf8)) != nil {
            return false
        }
        let exported = AVURLAsset(url: url)
        let videoTracks = try await exported.loadTracks(withMediaType: .video)
        guard let track = videoTracks.first else { return false }
        let descriptions = try await track.load(.formatDescriptions)
        for desc in descriptions {
            let subType = CMFormatDescriptionGetMediaSubType(desc)
            if subType == kCMVideoCodecType_H264 {
                return true
            }
        }
        return false
    }

    private static func scaleToLimits(_ image: UIImage, maxEdge: CGFloat, maxPixels: CGFloat) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let edgeScale = max(size.width, size.height) > maxEdge ? maxEdge / max(size.width, size.height) : 1.0
        let area = size.width * size.height
        let areaScale = area > maxPixels ? sqrt(maxPixels / area) : 1.0
        let finalScale = min(edgeScale, areaScale)
        return resize(image, scaleFactor: finalScale)
    }

    private static func resize(_ image: UIImage, scaleFactor: CGFloat) -> UIImage {
        let width = max(1, floor(image.size.width * scaleFactor))
        let height = max(1, floor(image.size.height * scaleFactor))
        let target = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
