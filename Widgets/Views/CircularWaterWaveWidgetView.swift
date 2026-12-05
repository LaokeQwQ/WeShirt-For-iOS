import SwiftUI
import WeShirtCore
import WidgetKit

/// Sinusoidal water-wave shape filling from bottom to `progress` (0.0...1.0).
struct WaterWaveFillShape: Shape {
    let progress: Double
    let phase: Double

    func path(in rect: CGRect) -> Path {
        let clamped = min(1.0, max(0.0, progress))
        var path = Path()
        guard clamped > 0.001 else { return path }

        let baseHeight = rect.height * (1.0 - clamped)
        let amplitude = min(rect.height * 0.075, clamped > 0.95 ? rect.height * 0.02 : rect.height * 0.075)
        let step = max(1.0, rect.width / 24.0)

        path.move(to: CGPoint(x: 0, y: rect.height))
        var x: CGFloat = 0
        while x <= rect.width + step {
            let normalizedX = Double(x / max(1, rect.width))
            let y = baseHeight + CGFloat(sin(normalizedX * .pi * 2.0 + phase)) * amplitude
            path.addLine(to: CGPoint(x: min(x, rect.width), y: y))
            x += step
        }
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.closeSubpath()
        return path
    }
}

/// Lock Screen circular water-wave widget (`accessoryCircular`, Android 2x1 water-wave parity).
/// Uses dual-clipped inverted text above and below the sinusoidal waterline.
public struct CircularWaterWaveWidgetView: View {
    public let entry: LaundryWidgetEntry

    public init(entry: LaundryWidgetEntry) {
        self.entry = entry
    }

    private var fillProgress: Double {
        switch entry.planned.mode {
        case .empty: return 0.0
        case .readyForPickup, .awaitingConfirmation: return 1.0
        case .running, .unverified: return max(0.12, entry.planned.progress)
        }
    }

    private var wavePhase: Double {
        entry.planned.progress * .pi * 1.5
    }

    public var body: some View {
        ZStack {
            Circle()
                .strokeBorder(.primary.opacity(0.32), lineWidth: 1.5)

            // Base layer: normal label above the waterline
            centerLabel
                .foregroundStyle(.primary)

            // Water fill + inverted label clipped strictly to the wave region
            WaterWaveFillShape(progress: fillProgress, phase: wavePhase)
                .fill(.primary.opacity(0.88))
                .clipShape(Circle())

            centerLabel
                .foregroundStyle(.background)
                .clipShape(
                    WaterWaveFillShape(progress: fillProgress, phase: wavePhase)
                )
                .clipShape(Circle())
        }
        .widgetAccentable()
        .widgetURL(URL(string: "https://weshirt.laoker.cc/#/my"))
    }

    @ViewBuilder
    private var centerLabel: some View {
        VStack(spacing: 1) {
            switch entry.planned.mode {
            case .empty:
                Image(systemName: "washer")
                    .font(.body.weight(.semibold))
                Text("空闲")
                    .font(.system(size: 10, weight: .semibold))
            case let .running(remaining):
                Text("\(remaining)")
                    .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.6)
                Text("分钟")
                    .font(.system(size: 9, weight: .semibold))
            case .awaitingConfirmation:
                Image(systemName: "clock.badge.checkmark")
                    .font(.subheadline.weight(.bold))
                Text("待确认")
                    .font(.system(size: 9, weight: .semibold))
            case .readyForPickup:
                Image(systemName: "checkmark.circle.fill")
                    .font(.subheadline.weight(.bold))
                Text("取衣")
                    .font(.system(size: 9, weight: .semibold))
            case .unverified:
                Image(systemName: "exclamationmark.circle")
                    .font(.subheadline.weight(.bold))
                Text("待同步")
                    .font(.system(size: 9, weight: .semibold))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
