import SwiftUI
import WeShirtCore
import WidgetKit

/// Lock Screen rectangular widget (`accessoryRectangular`) showing machine name,
/// status / remaining time, and compact horizontal progress bar.
public struct RectangularLaundryWidgetView: View {
    public let entry: LaundryWidgetEntry

    public init(entry: LaundryWidgetEntry) {
        self.entry = entry
    }

    private var iconName: String {
        switch entry.planned.primaryTask?.kind {
        case .dryer: return "dryer.fill"
        default: return "washer.fill"
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: iconName)
                    .font(.caption.weight(.semibold))
                Text(entry.planned.primaryTask?.machineName ?? "WeShirt")
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(WidgetVisualStyle.shortHeadline(for: entry.planned))
                    .font(.caption.weight(.bold).monospacedDigit())
                    .lineLimit(1)
            }

            Text(entry.planned.statusText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if entry.planned.primaryTask != nil {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.primary.opacity(0.22))
                        Capsule()
                            .fill(.primary)
                            .frame(width: max(4, geo.size.width * entry.planned.progress))
                    }
                }
                .frame(height: 5)
            }
        }
        .widgetAccentable()
        .widgetURL(URL(string: "https://weshirt.laoker.cc/#/my"))
    }
}
