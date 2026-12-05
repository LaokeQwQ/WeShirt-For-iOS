import SwiftUI
import WeShirtCore
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Previews all 4 iOS WidgetKit styles (systemSmall, systemMedium, accessoryCircular, accessoryRectangular),
/// reports currently installed widgets via `WidgetCenter`, and explains native iOS add/remove steps.
/// Intentionally omits any fake "pin to home screen" button, refresh button, or timestamp label.
public struct WidgetManagementView: View {
    private let store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var installedCount: Int?
    @State private var installedSummary: String = "正在读取当前已添加的小组件……"

    public init(store: AppStore) {
        self.store = store
    }

    private var previewTaskName: String {
        store.partitionedTasks.current.first?.machineName ?? "1 号洗衣机"
    }

    private var previewRemainingMinutes: Int {
        if let first = store.partitionedTasks.current.first,
           let endAt = first.platformFinishAt ?? first.endAt {
            let secs = endAt.timeIntervalSince(store.currentTime)
            return max(0, Int(ceil(secs / 60.0)))
        }
        return 18
    }

    private var previewProgress: Double {
        if let first = store.partitionedTasks.current.first {
            let total = Double(max(first.minutes ?? 42, 1))
            let left = Double(previewRemainingMinutes)
            return min(max(1.0 - left / total, 0.08), 0.95)
        }
        return 0.62
    }

    private var accentColor: Color {
        store.themeStore.palette.color
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    installedStatusCard

                    VStack(alignment: .leading, spacing: 12) {
                        Text("桌面小组件样式")
                            .font(.headline)

                        HStack(alignment: .top, spacing: 14) {
                            VStack(spacing: 6) {
                                smallHomeWidgetPreview
                                Text("桌面小号（2×2）")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            VStack(spacing: 6) {
                                mediumHomeWidgetPreview
                                Text("桌面中号（4×2）")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("锁屏小组件样式")
                            .font(.headline)

                        HStack(spacing: 18) {
                            VStack(spacing: 6) {
                                circularLockScreenPreview
                                Text("锁屏圆形水波纹")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            VStack(spacing: 6) {
                                rectangularLockScreenPreview
                                Text("锁屏矩形进度条")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    instructionsCard
                }
                .padding(16)
            }
            .navigationTitle("桌面与锁屏小组件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await loadInstalledWidgets()
            }
        }
    }

    private var installedStatusCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.grid.2x2.fill")
                .font(.title2)
                .foregroundStyle(accentColor)
            VStack(alignment: .leading, spacing: 3) {
                Text(installedCount.map { "已添加 \($0) 个 WeShirt 小组件" } ?? "小组件状态")
                    .font(.subheadline.weight(.semibold))
                Text(installedSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    private var smallHomeWidgetPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                StaticWasherGlyph(accent: accentColor, fillProgress: previewProgress)
                    .frame(width: 44, height: 48)
                Spacer()
                Text("\(previewRemainingMinutes)分")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(accentColor)
            }
            Spacer(minLength: 0)
            Text(previewTaskName)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            ProgressView(value: previewProgress)
                .tint(accentColor)
        }
        .padding(12)
        .frame(width: 132, height: 132)
        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    private var mediumHomeWidgetPreview: some View {
        HStack(spacing: 12) {
            StaticWasherGlyph(accent: accentColor, fillProgress: previewProgress)
                .frame(width: 60, height: 68)
            VStack(alignment: .leading, spacing: 6) {
                Text(previewTaskName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("剩余约 \(previewRemainingMinutes) 分钟")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                ProgressView(value: previewProgress)
                    .tint(accentColor)
                Text("进行中")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(accentColor)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .frame(height: 132)
        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    private var circularLockScreenPreview: some View {
        let waveLevel = previewProgress
        return ZStack {
            Circle()
                .fill(Color.primary.opacity(0.08))

            Text("\(previewRemainingMinutes)")
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)

            PreviewWaterWaveShape(level: waveLevel)
                .fill(accentColor)
                .clipShape(Circle())

            Text("\(previewRemainingMinutes)")
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .mask(
                    PreviewWaterWaveShape(level: waveLevel)
                        .clipShape(Circle())
                )

            Circle()
                .strokeBorder(accentColor.opacity(0.55), lineWidth: 1.5)
        }
        .frame(width: 66, height: 66)
    }

    private var rectangularLockScreenPreview: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(previewTaskName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(previewRemainingMinutes) 分钟")
                    .font(.caption.monospacedDigit().weight(.bold))
            }
            ProgressView(value: previewProgress)
                .tint(accentColor)
            Text(store.currentBuildingName)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(width: 170, height: 66)
        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    private var instructionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("如何添加与移除小组件")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                Text("1. 桌面小组件：长按主屏幕空白处进入抖动编辑模式，轻点左上角“编辑 → 添加小组件”，搜索“WeShirt”并选择小号（2×2）或中号（4×2）。")
                Text("2. 锁屏小组件：长按锁定屏幕后轻点“自定 → 锁定屏幕”，点击时间下方的小组件区域，搜索“WeShirt”选择圆形水波纹或矩形进度条。")
                Text("3. 省电与隐私说明：小组件仅读取本机脱敏任务进度，无活动洗衣任务时自动停止后台刷新，退出登录后立即清空。")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(WeShirtTheme.cardBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    private func loadInstalledWidgets() async {
        #if canImport(WidgetKit)
        let infos: [WidgetInfo] = await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                switch result {
                case .success(let list):
                    continuation.resume(returning: list)
                case .failure:
                    continuation.resume(returning: [])
                }
            }
        }
        installedCount = infos.count
        if infos.isEmpty {
            installedSummary = "尚未在桌面或锁屏添加 WeShirt 小组件，可按下方说明添加。"
        } else {
            let names = infos.map { familyDisplayName($0.family) }
            installedSummary = "当前包含：\(names.joined(separator: "、"))"
        }
        #else
        installedCount = 0
        installedSummary = "当前环境不支持读取小组件列表。"
        #endif
    }

    #if canImport(WidgetKit)
    private func familyDisplayName(_ family: WidgetFamily) -> String {
        switch family {
        case .systemSmall: return "桌面小号"
        case .systemMedium: return "桌面中号"
        case .accessoryCircular: return "锁屏圆形"
        case .accessoryRectangular: return "锁屏矩形"
        default: return "其他样式"
        }
    }
    #endif
}

private struct StaticWasherGlyph: View {
    let accent: Color
    let fillProgress: Double

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(accent.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(accent.opacity(0.45), lineWidth: 1.5)
                )

            VStack(spacing: 4) {
                HStack(spacing: 3) {
                    Capsule().fill(accent.opacity(0.5)).frame(width: 12, height: 3)
                    Spacer()
                    Circle().fill(accent).frame(width: 4, height: 4)
                }
                .padding(.horizontal, 6)
                .padding(.top, 5)

                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.06))
                    PreviewWaterWaveShape(level: fillProgress)
                        .fill(accent.opacity(0.75))
                        .clipShape(Circle())
                    Circle()
                        .strokeBorder(accent, lineWidth: 2)
                }
                .padding(.horizontal, 7)
                .padding(.bottom, 6)
            }
        }
    }
}

private struct PreviewWaterWaveShape: Shape {
    let level: Double

    func path(in rect: CGRect) -> Path {
        let clamped = min(max(level, 0.05), 0.95)
        let baseY = rect.height * (1.0 - clamped)
        let amp: CGFloat = max(2.0, rect.height * 0.045)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.height))
        path.addLine(to: CGPoint(x: 0, y: baseY))
        let steps = 24
        for step in 0...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            let x = progress * rect.width
            let y = baseY + sin(progress * .pi * 2.0 + 0.6) * amp
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.closeSubpath()
        return path
    }
}
