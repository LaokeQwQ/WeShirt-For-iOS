import SwiftUI
import WeShirtCore
import WidgetKit

public struct LaundryStatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    public let entry: LaundryWidgetEntry

    public init(entry: LaundryWidgetEntry) {
        self.entry = entry
    }

    public var body: some View {
        Group {
            switch family {
            case .systemSmall:
                SmallLaundryWidgetView(entry: entry)
            case .systemMedium:
                MediumLaundryWidgetView(entry: entry)
            case .accessoryCircular:
                CircularWaterWaveWidgetView(entry: entry)
            case .accessoryRectangular:
                RectangularLaundryWidgetView(entry: entry)
            default:
                SmallLaundryWidgetView(entry: entry)
            }
        }
        .containerBackground(for: .widget) {
            switch family {
            case .accessoryCircular, .accessoryRectangular:
                Color.clear
            default:
                WidgetVisualStyle.widgetBackground(for: effectiveScheme)
            }
        }
    }

    private var effectiveScheme: ColorScheme {
        switch entry.theme.appearance {
        case .light: return .light
        case .dark: return .dark
        case .system: return colorScheme
        }
    }
}

public struct LaundryStatusWidget: Widget {
    public static let kind = "WeShirtLaundryStatusWidget"

    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LaundryWidgetProvider()) { entry in
            LaundryStatusWidgetView(entry: entry)
        }
        .configurationDisplayName("WeShirt 洗衣进度")
        .description("在主屏幕或锁屏查看当前进行中的洗衣或烘干进度。")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
        ])
    }
}

@main
public struct WeShirtWidgetsBundle: WidgetBundle {
    public init() {}

    public var body: some Widget {
        LaundryStatusWidget()
        LaundryLiveActivityWidget()
    }
}
