import Foundation
import SwiftUI
import UIKit

enum AssistantMediaError: Error, LocalizedError, Sendable {
    case imageInvalid
    case imageTooLarge
    case microphoneDenied
    case audioEngineFailed(String)
    case speechStreamUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .imageInvalid:
            return "无法读取所选照片，请换一张图片重试"
        case .imageTooLarge:
            return "照片压缩后仍超过 1.3 MB 上限，请换一张更清晰的小图"
        case .microphoneDenied:
            return "未获得麦克风权限，请在系统设置中允许 WeShirt 使用麦克风"
        case let .audioEngineFailed(reason):
            return "录音启动失败：\(reason)"
        case let .speechStreamUnavailable(reason):
            return reason
        }
    }
}

struct PreparedAssistantPhoto: Sendable {
    let dataUrl: String
    let jpegData: Data
    let pixelWidth: Int
    let pixelHeight: Int
}

enum AssistantPhotoProcessor {
    static let maxEdgePixels: CGFloat = 1600
    /// Keep base64 data URL strictly below the 1.3 MB backend limit.
    static let maxDataUrlUTF8Bytes = 1_300_000

    static func preparePhoto(from rawData: Data) throws -> PreparedAssistantPhoto {
        guard let image = UIImage(data: rawData) else {
            throw AssistantMediaError.imageInvalid
        }
        return try preparePhoto(from: image)
    }

    static func preparePhoto(from image: UIImage) throws -> PreparedAssistantPhoto {
        let normalized = renderNormalizedImage(image, maxEdge: maxEdgePixels)
        let qualities: [CGFloat] = [0.82, 0.72, 0.62, 0.50, 0.38]

        for quality in qualities {
            if let jpeg = normalized.jpegData(compressionQuality: quality) {
                let dataUrl = "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
                if dataUrl.utf8.count <= maxDataUrlUTF8Bytes {
                    return PreparedAssistantPhoto(
                        dataUrl: dataUrl,
                        jpegData: jpeg,
                        pixelWidth: Int(normalized.size.width),
                        pixelHeight: Int(normalized.size.height)
                    )
                }
            }
        }

        // Secondary resize fallback for ultra-dense screenshots
        let smaller = renderNormalizedImage(normalized, maxEdge: 1200)
        for quality in [CGFloat(0.68), 0.52, 0.36] {
            if let jpeg = smaller.jpegData(compressionQuality: quality) {
                let dataUrl = "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
                if dataUrl.utf8.count <= maxDataUrlUTF8Bytes {
                    return PreparedAssistantPhoto(
                        dataUrl: dataUrl,
                        jpegData: jpeg,
                        pixelWidth: Int(smaller.size.width),
                        pixelHeight: Int(smaller.size.height)
                    )
                }
            }
        }
        throw AssistantMediaError.imageTooLarge
    }

    private static func renderNormalizedImage(_ image: UIImage, maxEdge: CGFloat) -> UIImage {
        let sourceSize = image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return image }
        let longest = max(sourceSize.width, sourceSize.height)
        let scale = longest > maxEdge ? maxEdge / longest : 1.0
        let targetSize = CGSize(
            width: max(1, floor(sourceSize.width * scale)),
            height: max(1, floor(sourceSize.height * scale))
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }
}

/// On-demand UIImagePickerController wrapper for camera capture (photo or video).
struct CameraCaptureView: UIViewControllerRepresentable {
    enum CaptureKind {
        case photo
        case video(maxDurationSeconds: TimeInterval)
    }

    let kind: CaptureKind
    let onPhoto: ((UIImage) -> Void)?
    let onVideoURL: ((URL) -> Void)?
    @Environment(\.dismiss) private var dismiss

    init(
        kind: CaptureKind = .photo,
        onPhoto: ((UIImage) -> Void)? = nil,
        onVideoURL: ((URL) -> Void)? = nil
    ) {
        self.kind = kind
        self.onPhoto = onPhoto
        self.onVideoURL = onVideoURL
    }

    static var isCameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        switch kind {
        case .photo:
            picker.mediaTypes = ["public.image"]
        case let .video(maxDuration):
            picker.mediaTypes = ["public.movie"]
            picker.videoMaximumDuration = maxDuration
            picker.videoQuality = .typeMedium
        }
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraCaptureView

        init(parent: CameraCaptureView) {
            self.parent = parent
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                parent.onPhoto?(image)
            } else if let mediaURL = info[.mediaURL] as? URL {
                parent.onVideoURL?(mediaURL)
            }
            parent.dismiss()
        }
    }
}
