import SwiftUI
import WeShirtCore
import WidgetKit

/// 2x2 Home Screen widget (`systemSmall`) showing static 2D washer glyph, machine name,
/// current status / remaining time, and progress bar. No manual refresh button or update timestamp.
public struct SmallLaundryWidgetView: View {
    public let entry: LaundryWidgetEntry
    @Environment(\.colorScheme) private var colorScheme

    public init(entry: LaundryWidgetEntry) {
        self.entry = entry
    }

    private var accent: Color {
        WidgetVisualStyle.statusColor(for: entry.planned.mode, palette: entry.theme.palette)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                StaticWasherGlyphView(
                    kind: entry.planned.primaryTask?.kind ?? .washer,
                    ringColor: accent,
                    progress: entry.planned.progress,
                    isIdle: entry.planned.mode == .empty
                )
                .frame(width: 44, height: 44)

                Spacer(minLength: 0)

                if entry.planned.additionalTaskCount > 0 {
                    Text("+\(entry.planned.additionalTaskCount)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.14), in: Capsule())
                }
            }

            Spacer(minLength: 2)

            if let task = entry.planned.primaryTask {
                Text(task.machineName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(WidgetVisualStyle.shortHeadline(for: entry.planned))
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(entry.planned.statusText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(accent.opacity(0.16))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(6, geo.size.width * entry.planned.progress))
                    }
                }
                .frame(height: 6)
            } else {
                Text("WeShirt")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("暂无进行中任务")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(2)
        .widgetURL(URL(string: "https://weshirt.laoker.cc/#/my"))
        .preferredColorScheme(WidgetVisualStyle.preferredColorScheme(for: entry.theme.appearance))
    }
}
