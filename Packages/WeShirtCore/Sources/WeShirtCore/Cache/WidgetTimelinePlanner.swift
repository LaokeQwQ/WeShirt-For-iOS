import Foundation

public enum WidgetEntryMode: Equatable, Hashable, Sendable {
    case empty
    case running(remainingMinutes: Int)
    case awaitingConfirmation
    case readyForPickup
    case unverified
}

public struct WidgetPlannedEntry: Equatable, Sendable {
    public let date: Date
    public let mode: WidgetEntryMode
    public let primaryTask: WidgetRedactedTask?
    public let additionalTaskCount: Int
    public let statusText: String
    public let progress: Double

    public init(
        date: Date,
        mode: WidgetEntryMode,
        primaryTask: WidgetRedactedTask?,
        additionalTaskCount: Int,
        statusText: String,
        progress: Double
    ) {
        self.date = date
        self.mode = mode
        self.primaryTask = primaryTask
        self.additionalTaskCount = additionalTaskCount
        self.statusText = statusText
        self.progress = min(1.0, max(0.0, progress))
    }
}

public enum WidgetReloadPolicy: Equatable, Sendable {
    case never
    case after(Date)
}

public struct WidgetTimelinePlan: Equatable, Sendable {
    public let entries: [WidgetPlannedEntry]
    public let reloadPolicy: WidgetReloadPolicy

    public init(entries: [WidgetPlannedEntry], reloadPolicy: WidgetReloadPolicy) {
        self.entries = entries
        self.reloadPolicy = reloadPolicy
    }
}

/// Pure WidgetKit timeline planner.
/// - Idle or confirmed-complete -> `.never` (zero background polling).
/// - Stale snapshot (> 25 min) -> `.unverified` + `.after(now + 15 min)`.
/// - Active task -> discrete entries every 1–3 min PLUS exact entry at `finishAt` with `.awaitingConfirmation`
///   so widgets never count upward after 00:00.
public enum WidgetTimelinePlanner {
    public static let staleThresholdSeconds: TimeInterval = 25 * 60
    public static let unverifiedRefreshSeconds: TimeInterval = 15 * 60
    public static let nearEndWindowSeconds: TimeInterval = 10 * 60
    public static let nearEndStepSeconds: TimeInterval = 60
    public static let midRangeStepSeconds: TimeInterval = 180
    public static let maxDiscreteEntries = 24

    public static func plan(
        snapshot: WidgetRedactedSnapshot?,
        now: Date = Date()
    ) -> WidgetTimelinePlan {
        guard let snapshot else {
            return emptyPlan(at: now)
        }
        let activeTasks = snapshot.tasks.filter(\.isActiveForWidget)
        guard let primary = activeTasks.first else {
            return emptyPlan(at: now)
        }
        let extraCount = max(0, activeTasks.count - 1)

        if primary.completionConfirmed {
            let entry = WidgetPlannedEntry(
                date: now,
                mode: .readyForPickup,
                primaryTask: primary,
                additionalTaskCount: extraCount,
                statusText: "已完成，请取衣",
                progress: 1.0
            )
            return WidgetTimelinePlan(entries: [entry], reloadPolicy: .never)
        }

        let snapshotAge = now.timeIntervalSince(snapshot.generatedAt)
        if snapshotAge > staleThresholdSeconds {
            let entry = WidgetPlannedEntry(
                date: now,
                mode: .unverified,
                primaryTask: primary,
                additionalTaskCount: extraCount,
                statusText: "状态待同步，点击刷新",
                progress: computeProgress(task: primary, at: now)
            )
            return WidgetTimelinePlan(
                entries: [entry],
                reloadPolicy: .after(now.addingTimeInterval(unverifiedRefreshSeconds))
            )
        }

        guard let finishAt = primary.finishAt else {
            let entry = WidgetPlannedEntry(
                date: now,
                mode: .unverified,
                primaryTask: primary,
                additionalTaskCount: extraCount,
                statusText: "剩余时间待同步",
                progress: 0.0
            )
            return WidgetTimelinePlan(
                entries: [entry],
                reloadPolicy: .after(now.addingTimeInterval(unverifiedRefreshSeconds))
            )
        }

        if finishAt <= now {
            let entry = WidgetPlannedEntry(
                date: now,
                mode: .awaitingConfirmation,
                primaryTask: primary,
                additionalTaskCount: extraCount,
                statusText: "即将完成 · 等待设备确认",
                progress: 1.0
            )
            return WidgetTimelinePlan(
                entries: [entry],
                reloadPolicy: .after(now.addingTimeInterval(unverifiedRefreshSeconds))
            )
        }

        var entries: [WidgetPlannedEntry] = []
        var cursor = now
        let maxRunningEntries = maxDiscreteEntries - 1

        while cursor < finishAt && entries.count < maxRunningEntries {
            let remainingSec = finishAt.timeIntervalSince(cursor)
            let remainingMin = max(1, Int(ceil(remainingSec / 60.0)))
            entries.append(
                WidgetPlannedEntry(
                    date: cursor,
                    mode: .running(remainingMinutes: remainingMin),
                    primaryTask: primary,
                    additionalTaskCount: extraCount,
                    statusText: "预计剩余 \(remainingMin) 分钟",
                    progress: computeProgress(task: primary, at: cursor)
                )
            )
            let step = remainingSec <= nearEndWindowSeconds ? nearEndStepSeconds : midRangeStepSeconds
            let nextCursor = cursor.addingTimeInterval(step)
            if nextCursor >= finishAt {
                break
            }
            cursor = nextCursor
        }

        // Always append an exact transition entry at `finishAt` so the widget freezes on awaitingConfirmation.
        entries.append(
            WidgetPlannedEntry(
                date: finishAt,
                mode: .awaitingConfirmation,
                primaryTask: primary,
                additionalTaskCount: extraCount,
                statusText: "即将完成 · 等待设备确认",
                progress: 1.0
            )
        )

        let reloadDate = min(
            finishAt.addingTimeInterval(60),
            now.addingTimeInterval(unverifiedRefreshSeconds)
        )
        return WidgetTimelinePlan(
            entries: entries,
            reloadPolicy: .after(max(now.addingTimeInterval(60), reloadDate))
        )
    }

    private static func emptyPlan(at now: Date) -> WidgetTimelinePlan {
        let entry = WidgetPlannedEntry(
            date: now,
            mode: .empty,
            primaryTask: nil,
            additionalTaskCount: 0,
            statusText: "暂无进行中的洗衣任务",
            progress: 0.0
        )
        return WidgetTimelinePlan(entries: [entry], reloadPolicy: .never)
    }

    private static func computeProgress(task: WidgetRedactedTask, at date: Date) -> Double {
        guard let finishAt = task.finishAt else { return 0.0 }
        let startAt = task.startAt ?? finishAt.addingTimeInterval(-40 * 60)
        let total = finishAt.timeIntervalSince(startAt)
        guard total > 0 else { return 1.0 }
        let elapsed = date.timeIntervalSince(startAt)
        return min(1.0, max(0.0, elapsed / total))
    }
}
