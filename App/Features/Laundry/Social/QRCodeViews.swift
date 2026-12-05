@preconcurrency import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit
import WeShirtCore

enum SocialLinkHelper {
    /// Accepts both short URL-safe tickets and HMAC-signed `<base64url>.<hex>` tickets from `packages/core/auth.js`.
    static func isValidSignedTicket(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8, trimmed.count <= 512 else { return false }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 48 && v <= 57) // 0-9
                || (v >= 65 && v <= 90) // A-Z
                || (v >= 97 && v <= 122) // a-z
                || v == 45 // -
                || v == 46 // .
                || v == 95 // _
        }
    }

    static func buildShareURL(ticket: String, serverURL: String?, origin: URL) -> URL? {
        if let serverURL,
           let parsed = URL(string: serverURL),
           UniversalLinkRouter.isSameOrigin(parsed, expectedOrigin: origin) {
            return parsed
        }
        if let shortURL = ShareLinks.socialURL(ticket: ticket, origin: origin) {
            return shortURL
        }
        guard isValidSignedTicket(ticket) else { return nil }
        let base = origin.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encoded = ticket.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ticket
        return URL(string: "\(base)/#/social?ticket=\(encoded)")
    }

    static func extractSameOriginTicket(from rawText: String, expectedOrigin: URL) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              UniversalLinkRouter.isSameOrigin(url, expectedOrigin: expectedOrigin) else {
            return nil
        }
        if let standard = ShareLinks.extractTicket(from: url) {
            return standard
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        if components.path.hasPrefix("/invite/") {
            let candidate = String(components.path.dropFirst("/invite/".count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if isValidSignedTicket(candidate) {
                return candidate
            }
        }
        if let qTicket = components.queryItems?.first(where: { $0.name == "ticket" })?.value,
           isValidSignedTicket(qTicket) {
            return qTicket
        }
        if let fragment = components.fragment, let qIdx = fragment.firstIndex(of: "?") {
            var fragComps = URLComponents()
            fragComps.percentEncodedQuery = String(fragment[fragment.index(after: qIdx)...])
            if let fTicket = fragComps.queryItems?.first(where: { $0.name == "ticket" })?.value,
               isValidSignedTicket(fTicket) {
                return fTicket
            }
        }
        return nil
    }
}

struct QRCodeImageView: View {
    let content: String
    var size: CGFloat = 210

    private static let context = CIContext()

    var body: some View {
        Group {
            if let uiImage = generateQRCode(from: content) {
                Image(uiImage: uiImage)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .padding(14)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
                    .frame(width: size, height: size)
                    .overlay {
                        Text("二维码生成失败")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .accessibilityLabel("分享二维码")
    }

    private func generateQRCode(from text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = Self.context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

struct MyAndBoardQRSheet: View {
    let store: AppStore
    @State private var selectedKind: String
    @State private var ticketResponse: InviteTicketResponse?
    @State private var loading = false
    @State private var error: APIError?
    @State private var copied = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    init(store: AppStore, initialKind: String = "friend") {
        self.store = store
        self._selectedKind = State(initialValue: initialKind == "share" ? "share" : "friend")
    }

    private var originURL: URL {
        URL(string: store.apiClient.endpoint.originString) ?? ShareLinks.defaultOrigin
    }

    private var shareURL: URL? {
        guard let ticketResponse else { return nil }
        return SocialLinkHelper.buildShareURL(
            ticket: ticketResponse.ticket,
            serverURL: ticketResponse.url,
            origin: originURL
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("二维码类型", selection: $selectedKind) {
                        Text("加我为好友").tag("friend")
                        Text("分享看板链接").tag("share")
                    }
                    .pickerStyle(.segmented)

                    if let error {
                        WeShirtErrorBanner(
                            message: error.message,
                            statusCode: error.status,
                            eventId: error.eventId,
                            retryAction: { Task { await generateTicket() } }
                        )
                    }

                    VStack(spacing: 14) {
                        if loading {
                            ProgressView("正在生成安全邀请码……")
                                .frame(height: 238)
                        } else if let shareURL {
                            QRCodeImageView(content: shareURL.absoluteString, size: 210)
                            Text(selectedKind == "friend"
                                ? "让同校同学使用等衣扫码或打开链接，确认后即可互加好友。"
                                : "扫码或打开链接可直接进入本看板，不包含你的登录凭据。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)

                            if let expires = ticketResponse?.expiresAt {
                                Text("有效期至 \(formatExpiry(expires))（24 小时内有效）")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                    )

                    if let shareURL {
                        HStack(spacing: 12) {
                            Button {
                                UIPasteboard.general.string = shareURL.absoluteString
                                copied = true
                            } label: {
                                Label(copied ? "已复制链接" : "复制链接", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            ShareLink(item: shareURL) {
                                Label("系统分享", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }

                    Button {
                        Task { await generateTicket() }
                    } label: {
                        Label("重新生成二维码", systemImage: "arrow.clockwise")
                            .font(.footnote.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.accent)
                    .disabled(loading)
                }
                .padding(16)
            }
            .background(WeShirtTheme.surfaceBackground(for: colorScheme))
            .navigationTitle(selectedKind == "friend" ? "我的好友二维码" : "分享看板二维码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: selectedKind) {
                copied = false
                await generateTicket()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func generateTicket() async {
        loading = true
        error = nil
        copied = false
        defer { loading = false }
        do {
            ticketResponse = try await store.apiClient.createInviteTicket(kind: selectedKind)
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "invite_create_failed", message: "生成邀请二维码失败，请稍后重试")
        }
    }

    private func formatExpiry(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

struct QRScannerSheet: View {
    let expectedOrigin: URL
    let onTicketFound: (String) -> Void

    @State private var cameraPermission: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var manualLinkText = ""
    @State private var scanError: String?
    @State private var hasDeliveredResult = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private var hasCameraHardware: Bool {
        AVCaptureDevice.default(for: .video) != nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                cameraSection
                manualLinkSection
            }
            .padding(16)
            .background(WeShirtTheme.surfaceBackground(for: colorScheme))
            .navigationTitle("扫描好友或分享码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                if cameraPermission == .notDetermined && hasCameraHardware {
                    let granted = await AVCaptureDevice.requestAccess(for: .video)
                    cameraPermission = granted ? .authorized : .denied
                }
            }
        }
    }

    @ViewBuilder
    private var cameraSection: some View {
        if hasCameraHardware && cameraPermission == .authorized {
            ZStack {
                QRCameraCaptureView { payload in
                    handleScannedPayload(payload)
                }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(theme.accent, lineWidth: 2.5)
                    .frame(width: 210, height: 210)
            }
            .frame(height: 290)
            .overlay(alignment: .bottom) {
                Text("仅识别来自 \(expectedOrigin.host ?? "当前站点") 的安全 HTTPS 二维码")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.60), in: Capsule())
                    .padding(.bottom, 12)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 40))
                    .foregroundStyle(theme.accent)
                Text(hasCameraHardware ? "未开启相机权限" : "当前设备无可用相机")
                    .font(.headline)
                Text("你仍可在下方粘贴同源 HTTPS 分享链接来识别邀请。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var manualLinkSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("粘贴分享链接")
                .font(.subheadline.weight(.semibold))
            TextField("https://weshirt.laoker.cc/#/social?ticket=...", text: $manualLinkText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.footnote)
                .padding(12)
                .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                )

            if let scanError {
                Text(scanError)
                    .font(.caption)
                    .foregroundStyle(WeShirtStatusColor.fault)
            }

            HStack(spacing: 10) {
                Button {
                    if let pasted = UIPasteboard.general.string {
                        manualLinkText = pasted
                        scanError = nil
                    }
                } label: {
                    Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                        .font(.footnote)
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("识别链接") {
                    handleScannedPayload(manualLinkText)
                }
                .buttonStyle(.borderedProminent)
                .disabled(manualLinkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func handleScannedPayload(_ payload: String) {
        guard !hasDeliveredResult else { return }
        if let ticket = SocialLinkHelper.extractSameOriginTicket(from: payload, expectedOrigin: expectedOrigin) {
            hasDeliveredResult = true
            scanError = nil
            dismiss()
            onTicketFound(ticket)
        } else {
            scanError = "链接无效或不是来自当前安全域名（仅接受同源 HTTPS 分享链接）。"
        }
    }
}

private struct QRCameraCaptureView: UIViewControllerRepresentable {
    let onDetect: (String) -> Void

    func makeUIViewController(context: Context) -> QRCameraViewController {
        let controller = QRCameraViewController()
        controller.onDetect = onDetect
        return controller
    }

    func updateUIViewController(_ uiViewController: QRCameraViewController, context: Context) {
        uiViewController.onDetect = onDetect
    }
}

@MainActor
private final class QRCameraViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onDetect: ((String) -> Void)?

    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var configured = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard configured, !session.isRunning else { return }
        let captureSession = session
        DispatchQueue.global(qos: .userInitiated).async {
            captureSession.startRunning()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard session.isRunning else { return }
        let captureSession = session
        DispatchQueue.global(qos: .userInitiated).async {
            captureSession.stopRunning()
        }
    }

    private func configureSession() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return
        }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        if output.availableMetadataObjectTypes.contains(.qr) {
            output.metadataObjectTypes = [.qr]
        }

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        configured = true
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = readable.stringValue,
              !value.isEmpty else {
            return
        }
        Task { @MainActor [weak self] in
            self?.onDetect?(value)
        }
    }
}

struct InvitePreviewSheet: View {
    let store: AppStore
    let ticket: String
    let onAccepted: () -> Void

    @State private var preview: InvitePreviewResponse?
    @State private var loading = false
    @State private var accepting = false
    @State private var error: APIError?
    @State private var successMessage: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if loading {
                    ProgressView("正在核验邀请票据……")
                        .padding(.vertical, 36)
                } else if let error {
                    WeShirtErrorBanner(
                        message: error.message,
                        statusCode: error.status,
                        eventId: error.eventId,
                        retryAction: { Task { await loadPreview() } }
                    )
                } else if let preview {
                    VStack(spacing: 12) {
                        Image(systemName: preview.kind == "friend" ? "person.badge.plus" : "square.and.arrow.down")
                            .font(.system(size: 40))
                            .foregroundStyle(theme.accent)
                            .padding(16)
                            .background(theme.accentSoftSurface, in: Circle())

                        Text(preview.kind == "friend" ? "好友邀请" : "看板分享")
                            .font(.title3.weight(.semibold))

                        Text("来自：\(preview.nick)")
                            .font(.headline)

                        if let expires = preview.expiresAt {
                            Text("有效期至 \(formatExpiry(expires))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        if let successMessage {
                            Text(successMessage)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(WeShirtStatusColor.idle)
                                .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                    if successMessage != nil {
                        Button("完成") {
                            onAccepted()
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                    } else if !store.isLoggedIn {
                        Button("请先登录钉钉以接受邀请") {
                            Task { await store.startDingTalkLogin() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isLoggingIn)
                    } else {
                        Button {
                            Task { await confirmAccept() }
                        } label: {
                            HStack(spacing: 8) {
                                if accepting {
                                    ProgressView().tint(.white).controlSize(.small)
                                }
                                Text(preview.kind == "friend" ? "确认互加好友" : "确认打开分享")
                                    .font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(accepting)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(WeShirtTheme.surfaceBackground(for: colorScheme))
            .navigationTitle("核验邀请")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: ticket) {
                await loadPreview()
            }
        }
        .presentationDetents([.medium])
    }

    private func loadPreview() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            preview = try await store.apiClient.previewInvite(ticket: ticket)
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "invite_preview_failed", message: "邀请无效或已过期，请让对方重新分享")
        }
    }

    private func confirmAccept() async {
        accepting = true
        error = nil
        defer { accepting = false }
        do {
            _ = try await store.apiClient.acceptInvite(ticket: ticket)
            successMessage = preview?.kind == "friend" ? "已互加为好友，现在可以协作代取衣物。" : "已确认分享链接。"
            onAccepted()
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "invite_accept_failed", message: "接受邀请失败，请稍后重试")
        }
    }

    private func formatExpiry(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
