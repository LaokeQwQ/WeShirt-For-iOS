import SwiftUI
import WeShirtCore
import WidgetKit

/// 4x2 Home Screen widget (`systemMedium`) with static 2D washer on the LEFT and
/// machine status, countdown / awaiting-confirmation label, and progress bar on the RIGHT.
/// Contains zero manual refresh buttons and zero update timestamps.
public struct MediumLaundryWidgetView: View {
    public let entry: LaundryWidgetEntry
    @Environment(\.colorScheme) private var colorScheme

    public init(entry: LaundryWidgetEntry) {
        self.entry = entry
    }

    private var accent: Color {
        WidgetVisualStyle.statusColor(for: entry.planned.mode, palette: entry.theme.palette)
    }

    public var body: some View {
        HStack(spacing: 16) {
            StaticWasherGlyphView(
                kind: entry.planned.primaryTask?.kind ?? .washer,
                ringColor: accent,
                progress: entry.planned.progress,
                isIdle: entry.planned.mode == .empty
            )
            .frame(width: 82, height: 82)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(entry.planned.primaryTask?.machineName ?? "WeShirt 洗衣")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if entry.planned.additionalTaskCount > 0 {
                        Text("另有 \(entry.planned.additionalTaskCount) 台")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(accent.opacity(0.14), in: Capsule())
                    } else if !entry.dormBuildingName.isEmpty {
                        Text(entry.dormBuildingName)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if entry.planned.primaryTask != nil {
                    Text(WidgetVisualStyle.shortHeadline(for: entry.planned))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(entry.planned.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(accent.opacity(0.16))
                            Capsule()
                                .fill(accent)
                                .frame(width: max(8, geo.size.width * entry.planned.progress))
                        }
                    }
                    .frame(height: 8)
                    .padding(.top, 2)
                } else {
                    Text("暂无进行中的洗衣任务")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("登记洗衣后将自动在此显示剩余进度")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 4)
        .widgetURL(URL(string: "https://weshirt.laoker.cc/#/my"))
        .preferredColorScheme(WidgetVisualStyle.preferredColorScheme(for: entry.theme.appearance))
    }
}
