import Foundation
import UserNotifications
import WeShirtCore

/// Schedules and cleans up local time-sensitive fallback notifications using the same slot IDs
/// (`task:<id>:end` / `task:<id>:lead`) as server APNs alerts so server confirmation seamlessly replaces them.
@MainActor
public final class LocalReminderScheduler {
    public static let laundryCategoryIdentifier = "weshirt.laundry"
    public static let hiddenPreviewsPlaceholder = "WeShirt · 解锁查看洗衣通知"

    private let center: UNUserNotificationCenter

    public init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    public func registerCategories() {
        let category = UNNotificationCategory(
            identifier: Self.laundryCategoryIdentifier,
            actions: [],
            intentIdentifiers: [],
            hiddenPreviewsBodyPlaceholder: Self.hiddenPreviewsPlaceholder,
            options: [.hiddenPreviewsShowTitle]
        )
        center.setNotificationCategories([category])
    }

    public func syncReminders(
        for activeTasks: [LaundryTask],
        notifyEnabled: Bool,
        leadMinutes: Int,
        now: Date = Date()
    ) async {
        guard notifyEnabled else {
            cancelAllTaskReminders()
            return
        }

        let settings = await center.notificationSettings()
        let allowed = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral
        guard allowed else { return }

        var desiredIds = Set<String>()

        for task in activeTasks {
            guard !task.done, !task.archived, !task.expired, !task.completionConfirmed,
                  let endAt = task.platformFinishAt ?? task.endAt else {
                continue
            }

            let endInterval = endAt.timeIntervalSince(now)
            if endInterval > 5 {
                let endSlotId = TaskNoticeCoalescing.slotIdentifier(taskId: task.id, kind: .estimatedEnd)
                desiredIds.insert(endSlotId)
                await scheduleNotification(
                    identifier: endSlotId,
                    title: "\(task.machineName) 预计已完成",
                    body: "计时已到，请确认现场机器状态后及时取衣。",
                    threadId: "laundry:\(task.id)",
                    triggerInterval: endInterval,
                    userInfo: [
                        "weshirt": [
                            "eventId": "local:\(endSlotId):\(Int(endAt.timeIntervalSince1970))",
                            "revision": "1",
                            "kind": "ESTIMATED_END",
                            "taskId": task.id,
                            "serverConfirmed": "false",
                        ]
                    ]
                )
            }

            if leadMinutes > 0 {
                let leadDate = endAt.addingTimeInterval(-TimeInterval(leadMinutes * 60))
                let leadInterval = leadDate.timeIntervalSince(now)
                if leadInterval > 5 {
                    let leadSlotId = TaskNoticeCoalescing.slotIdentifier(taskId: task.id, kind: .queueThreeMinutes)
                    desiredIds.insert(leadSlotId)
                    await scheduleNotification(
                        identifier: leadSlotId,
                        title: "\(task.machineName) 即将完成",
                        body: "预计还有约 \(leadMinutes) 分钟完成，可提前准备取衣。",
                        threadId: "laundry:\(task.id)",
                        triggerInterval: leadInterval,
                        userInfo: [
                            "weshirt": [
                                "eventId": "local:\(leadSlotId):\(Int(leadDate.timeIntervalSince1970))",
                                "revision": "1",
                                "kind": "TASK_ALMOST_DONE",
                                "taskId": task.id,
                                "serverConfirmed": "false",
                            ]
                        ]
                    )
                }
            }
        }

        // Remove stale pending task reminders that are no longer active.
        let pending = await center.pendingNotificationRequests()
        let staleIds = pending
            .map(\.identifier)
            .filter { $0.hasPrefix("task:") && !desiredIds.contains($0) }
        if !staleIds.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: staleIds)
        }
    }

    public func cancelReminders(forTaskId taskId: String) {
        let ids = [
            TaskNoticeCoalescing.slotIdentifier(taskId: taskId, kind: .estimatedEnd),
            TaskNoticeCoalescing.slotIdentifier(taskId: taskId, kind: .queueThreeMinutes),
        ]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    public func cancelAllTaskReminders() {
        Task { @MainActor in
            let pending = await center.pendingNotificationRequests()
            let pendingTaskIds = pending.map(\.identifier).filter { $0.hasPrefix("task:") }
            if !pendingTaskIds.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: pendingTaskIds)
            }
            let delivered = await center.deliveredNotifications()
            let deliveredTaskIds = delivered.map(\.request.identifier).filter { $0.hasPrefix("task:") }
            if !deliveredTaskIds.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: deliveredTaskIds)
            }
        }
    }

    private func scheduleNotification(
        identifier: String,
        title: String,
        body: String,
        threadId: String,
        triggerInterval: TimeInterval,
        userInfo: [AnyHashable: Any]
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = Self.laundryCategoryIdentifier
        content.threadIdentifier = threadId
        content.interruptionLevel = .timeSensitive
        content.userInfo = userInfo

        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(5, triggerInterval),
            repeats: false
        )
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        try? await center.add(request)
    }
}
