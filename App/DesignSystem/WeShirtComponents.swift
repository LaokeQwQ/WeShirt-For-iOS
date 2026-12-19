import SwiftUI
import WeShirtCore
#if canImport(UIKit)
import UIKit
#endif

/// Warm-yellow historical snapshot banner shown while cached board data is displayed
/// during cold start or background refresh.
public struct HistoricalBoardBanner: View {
    public static let message = "正在显示历史数据，正在加载新数据中……"
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.subheadline.weight(.semibold))
            Text(Self.message)
                .font(.footnote.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(WeShirtTheme.staleBannerForeground(for: colorScheme))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            WeShirtTheme.staleBannerBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .accessibilityIdentifier("historical-board-banner")
    }
}

/// Error banner presenting human-readable message alongside status code and event ID
/// with one-tap copy support for audit log lookup.
public struct WeShirtErrorBanner: View {
    public let message: String
    public let statusCode: Int
    public let eventId: String
    public let retryAction: (() -> Void)?

    @State private var copied = false

    public init(message: String, statusCode: Int, eventId: String, retryAction: (() -> Void)? = nil) {
        self.message = message
        self.statusCode = statusCode
        self.eventId = eventId
        self.retryAction = retryAction
    }

    private var traceLabel: String {
        let statusPrefix = statusCode == 0 ? "连接错误" : "状态码 \(statusCode)"
        return "\(statusPrefix) · 事件 \(eventId)"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(WeShirtStatusColor.fault)
                    .font(.subheadline)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(message)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(traceLabel)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = "\(message) (\(traceLabel))"
                    #endif
                    copied = true
                } label: {
                    Label(copied ? "已复制编号" : "复制事件编号", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if let retryAction {
                    Button("重试", action: retryAction)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
        }
        .padding(14)
        .background(
            WeShirtStatusColor.fault.opacity(0.10),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(WeShirtStatusColor.fault.opacity(0.24), lineWidth: 0.75)
        )
        .accessibilityIdentifier("weshirt-error-banner")
    }
}

/// Adaptive half-sheet presentation keeping the 3D machine close-up visible above `.medium`.
public struct WeShirtHalfSheetModifier: ViewModifier {
    @Binding var selectedDetent: PresentationDetent
    let allowBackgroundInteraction: Bool

    public init(
        selectedDetent: Binding<PresentationDetent>,
        allowBackgroundInteraction: Bool = true
    ) {
        self._selectedDetent = selectedDetent
        self.allowBackgroundInteraction = allowBackgroundInteraction
    }

    public func body(content: Content) -> some View {
        content
            .presentationDetents([.medium, .large], selection: $selectedDetent)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(24)
            .presentationBackgroundInteraction(
                allowBackgroundInteraction ? .enabled(upThrough: .medium) : .disabled
            )
    }
}

public extension View {
    func weShirtHalfSheet(
        selectedDetent: Binding<PresentationDetent>,
        allowBackgroundInteraction: Bool = true
    ) -> some View {
        modifier(WeShirtHalfSheetModifier(
            selectedDetent: selectedDetent,
            allowBackgroundInteraction: allowBackgroundInteraction
        ))
    }
}

/// Refined native iOS Settings-style collapsible card with tinted icon badge, hairline divider, and soft light elevation.
public struct CollapsibleSettingsSection<Content: View>: View {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let systemImage: String
    @Binding public var isExpanded: Bool
    private let content: Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self._isExpanded = isExpanded
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if reduceMotion {
                    isExpanded.toggle()
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isExpanded.toggle()
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: 30, height: 30)
                        .background(
                            theme.accentSoftSurface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings-section-header-\(id)")

            if isExpanded {
                Divider()
                    .opacity(0.6)
                    .padding(.horizontal, 14)
                VStack(alignment: .leading, spacing: 12) {
                    content
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }
        }
        .background(
            WeShirtTheme.cardBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 0.75)
        )
        .shadow(color: WeShirtTheme.cardShadow(for: colorScheme), radius: 8, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings-section-\(id)")
    }
}

/// Custom 2D vector robot avatar used in the AI Assistant navigation header and welcome hero.
public struct AssistantRobotAvatar: View {
    public var size: CGFloat
    @Environment(\.weShirtTheme) private var theme

    public init(size: CGFloat = 32) {
        self.size = size
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let accent = theme.accent

            // Soft circular backing
            let circleRect = CGRect(x: 0, y: 0, width: w, height: h)
            context.fill(Path(ellipseIn: circleRect), with: .color(accent.opacity(0.16)))

            // Antenna stem and tip
            var stem = Path()
            stem.move(to: CGPoint(x: w * 0.50, y: h * 0.25))
            stem.addLine(to: CGPoint(x: w * 0.50, y: h * 0.14))
            context.stroke(stem, with: .color(accent), lineWidth: max(1.5, w * 0.06))

            let tipDiameter = w * 0.14
            let tipRect = CGRect(
                x: w * 0.50 - tipDiameter / 2,
                y: h * 0.08,
                width: tipDiameter,
                height: tipDiameter
            )
            context.fill(Path(ellipseIn: tipRect), with: .color(accent))

            // Side ears
            let earW = w * 0.09
            let earH = h * 0.22
            let leftEar = CGRect(x: w * 0.12, y: h * 0.44, width: earW, height: earH)
            let rightEar = CGRect(x: w * 0.79, y: h * 0.44, width: earW, height: earH)
            context.fill(Path(roundedRect: leftEar, cornerRadius: earW * 0.45), with: .color(accent.opacity(0.8)))
            context.fill(Path(roundedRect: rightEar, cornerRadius: earW * 0.45), with: .color(accent.opacity(0.8)))

            // Rounded head shell
            let headRect = CGRect(x: w * 0.20, y: h * 0.26, width: w * 0.60, height: h * 0.54)
            let headPath = Path(roundedRect: headRect, cornerRadius: w * 0.16)
            context.fill(headPath, with: .color(accent))

            // Inner dark visor
            let visorRect = CGRect(x: w * 0.27, y: h * 0.36, width: w * 0.46, height: h * 0.26)
            let visorPath = Path(roundedRect: visorRect, cornerRadius: w * 0.10)
            context.fill(visorPath, with: .color(Color(hex: 0x132230)))

            // Glowing eyes
            let eyeSize = w * 0.095
            let leftEye = CGRect(x: w * 0.35, y: h * 0.44, width: eyeSize, height: eyeSize)
            let rightEye = CGRect(x: w * 0.555, y: h * 0.44, width: eyeSize, height: eyeSize)
            context.fill(Path(ellipseIn: leftEye), with: .color(Color(hex: 0x7CE3FF)))
            context.fill(Path(ellipseIn: rightEye), with: .color(Color(hex: 0x7CE3FF)))

            // Subtle smile line
            var smile = Path()
            smile.move(to: CGPoint(x: w * 0.42, y: h * 0.69))
            smile.addQuadCurve(
                to: CGPoint(x: w * 0.58, y: h * 0.69),
                control: CGPoint(x: w * 0.50, y: h * 0.75)
            )
            context.stroke(
                smile,
                with: .color(.white.opacity(0.92)),
                style: StrokeStyle(lineWidth: max(1.4, w * 0.05), lineCap: .round)
            )
        }
        .frame(width: size, height: size)
        .accessibilityLabel("洗衣助手")
    }
}

struct DingTalkLoginPrompt: View {
    let store: AppStore
    var buttonWidth: CGFloat = 220
    var defaultTitle = "使用钉钉登录"
    var showEventBanner = false

    var body: some View {
        VStack(spacing: 10) {
            if showEventBanner, let error = store.authAPIError {
                WeShirtErrorBanner(message: error.message, statusCode: error.status, eventId: error.eventId)
            } else if let message = store.authError, !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(WeShirtStatusColor.fault)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if store.showDingTalkOrganizationGuide {
                VStack(alignment: .leading, spacing: 8) {
                    Text("请用刚才授权的钉钉账号加入组织，加入后回到这里重新登录。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let invite = store.site?.dingTalkOrganizationInvite {
                        Link(destination: invite) {
                            Label("打开钉钉组织邀请", systemImage: "person.badge.plus")
                        }
                        .buttonStyle(.bordered)
                    } else if store.isLoadingDingTalkInvite {
                        ProgressView("正在读取组织邀请")
                            .controlSize(.small)
                    } else {
                        Text("请向管理员获取组织邀请。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                Task { await store.startDingTalkLogin() }
            } label: {
                HStack(spacing: 8) {
                    if store.isLoggingIn {
                        ProgressView().controlSize(.small)
                    }
                    Text(store.dingTalkLoginButtonTitle(defaultTitle: defaultTitle))
                        .font(.headline)
                }
                .frame(maxWidth: buttonWidth)
                .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isLoggingIn)
        }
    }
}
