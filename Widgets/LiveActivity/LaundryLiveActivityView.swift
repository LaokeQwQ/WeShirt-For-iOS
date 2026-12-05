import ActivityKit
import SwiftUI
import WeShirtCore
import WidgetKit

/// ActivityKit Live Activity presentation for Dynamic Island and Lock Screen.
/// Strictly guards `Text(timerInterval:)` against `context.isStale`, expired timestamps,
/// and inverted ranges so it never crashes or counts upward past 00:00.
public struct LaundryLiveActivityWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: LaundryActivityAttributes.self) { context in
            LockScreenLiveActivityView(context: context)
                .activityBackgroundTint(Color(red: 0x16 / 255.0, green: 0x1B / 255.0, blue: 0x22 / 255.0).opacity(0.92))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: iconName(for: context.attributes.kind))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(phaseTint(for: context))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.attributes.machineName)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if !context.attributes.dormBuilding.isEmpty {
                                Text(context.attributes.dormBuilding)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    safeTrailingBadge(for: context)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(statusText(for: context))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text(sourceTag(for: context.state))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        ProgressView(value: progressValue(for: context))
                            .tint(phaseTint(for: context))
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: iconName(for: context.attributes.kind))
                    .foregroundStyle(phaseTint(for: context))
            } compactTrailing: {
                safeCompactTrailing(for: context)
            } minimal: {
                Image(systemName: iconName(for: context.attributes.kind))
                    .foregroundStyle(phaseTint(for: context))
            }
            .widgetURL(URL(string: "https://weshirt.laoker.cc/#/my"))
        }
    }

    private func iconName(for kind: MachineKind) -> String {
        kind == .dryer ? "dryer.fill" : "washer.fill"
    }

    private func canShowLiveCountdown(for context: ActivityViewContext<LaundryActivityAttributes>) -> Bool {
        let now = Date()
        let state = context.state
        if context.isStale
            || state.completionConfirmed
            || state.phase == .completed
            || state.phase == .fault
            || state.shouldShowAwaitingConfirmation(now: now, isStale: context.isStale) {
            return false
        }
        let endDate = Date(timeIntervalSince1970: state.endAtEpoch)
        return now < endDate && state.endAtEpoch > state.startAtEpoch
    }

    private func phaseTint(for context: ActivityViewContext<LaundryActivityAttributes>) -> Color {
        let state = context.state
        if state.phase == .fault {
            return Color(red: 0xEF / 255.0, green: 0x44 / 255.0, blue: 0x44 / 255.0)
        }
        if state.completionConfirmed || state.phase == .completed {
            return Color(red: 0x22 / 255.0, green: 0xC5 / 255.0, blue: 0x5E / 255.0)
        }
        if context.isStale || state.shouldShowAwaitingConfirmation(now: Date(), isStale: context.isStale) {
            return Color(red: 0xE2 / 255.0, green: 0xBD / 255.0, blue: 0x68 / 255.0)
        }
        return Color(red: 0x29 / 255.0, green: 0x65 / 255.0, blue: 0xD9 / 255.0)
    }

    private func statusText(for context: ActivityViewContext<LaundryActivityAttributes>) -> String {
        context.state.displayStatusText(now: Date(), isStale: context.isStale)
    }

    private func progressValue(for context: ActivityViewContext<LaundryActivityAttributes>) -> Double {
        if context.isStale || context.state.completionConfirmed || context.state.phase == .completed {
            return 1.0
        }
        return context.state.progressFraction(now: Date())
    }

    private func sourceTag(for state: LaundryActivityContentState) -> String {
        switch state.timingSource {
        case .upstream:
            return state.timeOffsetMinutes != 0 ? "设备同步 · 已校准" : "设备同步"
        case .userReport:
            return "登记计时"
        case .none:
            return "状态同步中"
        }
    }

    @ViewBuilder
    private func safeCompactTrailing(for context: ActivityViewContext<LaundryActivityAttributes>) -> some View {
        if canShowLiveCountdown(for: context) {
            Text(timerInterval: context.state.safeTimerRange(), countsDown: true)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(phaseTint(for: context))
                .frame(maxWidth: 46)
        } else if context.state.completionConfirmed || context.state.phase == .completed {
            Text("取衣")
                .font(.caption2.weight(.bold))
                .foregroundStyle(phaseTint(for: context))
        } else if context.state.phase == .fault {
            Text("异常")
                .font(.caption2.weight(.bold))
                .foregroundStyle(phaseTint(for: context))
        } else {
            Text("待确认")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(phaseTint(for: context))
        }
    }

    @ViewBuilder
    private func safeTrailingBadge(for context: ActivityViewContext<LaundryActivityAttributes>) -> some View {
        if canShowLiveCountdown(for: context) {
            Text(timerInterval: context.state.safeTimerRange(), countsDown: true)
                .font(.headline.weight(.bold).monospacedDigit())
                .foregroundStyle(phaseTint(for: context))
                .multilineTextAlignment(.trailing)
        } else if context.state.completionConfirmed || context.state.phase == .completed {
            Text("请取衣")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(phaseTint(for: context))
        } else if context.state.phase == .fault {
            Text("状态异常")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(phaseTint(for: context))
        } else {
            Text("待确认")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(phaseTint(for: context))
        }
    }
}

private struct LockScreenLiveActivityView: View {
    let context: ActivityViewContext<LaundryActivityAttributes>

    private var canCountdown: Bool {
        let now = Date()
        let state = context.state
        if context.isStale
            || state.completionConfirmed
            || state.phase == .completed
            || state.phase == .fault
            || state.shouldShowAwaitingConfirmation(now: now, isStale: context.isStale) {
            return false
        }
        return now < Date(timeIntervalSince1970: state.endAtEpoch)
            && state.endAtEpoch > state.startAtEpoch
    }

    private var tint: Color {
        if context.state.phase == .fault {
            return Color(red: 0xEF / 255.0, green: 0x44 / 255.0, blue: 0x44 / 255.0)
        }
        if context.state.completionConfirmed || context.state.phase == .completed {
            return Color(red: 0x22 / 255.0, green: 0xC5 / 255.0, blue: 0x5E / 255.0)
        }
        if context.isStale || context.state.shouldShowAwaitingConfirmation(now: Date(), isStale: context.isStale) {
            return Color(red: 0xE2 / 255.0, green: 0xBD / 255.0, blue: 0x68 / 255.0)
        }
        return Color(red: 0x59 / 255.0, green: 0x93 / 255.0, blue: 0xFF / 255.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: context.attributes.kind == .dryer ? "dryer.fill" : "washer.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(0.18), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.machineName)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(context.state.displayStatusText(now: Date(), isStale: context.isStale))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if canCountdown {
                    Text(timerInterval: context.state.safeTimerRange(), countsDown: true)
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(tint)
                        .multilineTextAlignment(.trailing)
                } else if context.state.completionConfirmed || context.state.phase == .completed {
                    Text("已完成")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(tint)
                } else if context.state.phase == .fault {
                    Text("异常")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(tint)
                } else {
                    Text("等待确认")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(tint)
                }
            }

            ProgressView(
                value: (context.isStale || context.state.completionConfirmed || context.state.phase == .completed)
                    ? 1.0
                    : context.state.progressFraction(now: Date())
            )
            .tint(tint)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .widgetURL(URL(string: "https://weshirt.laoker.cc/#/my"))
    }
}
