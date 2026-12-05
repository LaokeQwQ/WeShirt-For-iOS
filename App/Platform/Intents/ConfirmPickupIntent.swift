import AppIntents
import Foundation
import WeShirtCore
#if canImport(WidgetKit)
import WidgetKit
#endif
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

/// Siri / Shortcuts intent for confirming laundry pickup with mandatory confirmation prompt,
/// `Idempotency-Key`, App Group widget reload, Live Activity dismissal, and foreground `AppStore` sync.
public struct ConfirmPickupIntent: AppIntent {
    public static let title: LocalizedStringResource = "确认取衣"
    public static let description = IntentDescription("确认已取走衣物，立即释放机器占用并更新桌面小组件与灵动岛。")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let (client, sessionStore) = await WeShirtIntentRuntime.makeAuthenticatedAPIClient()
        guard sessionStore.readSession() != nil else {
            let prompt = "你还没有登录 WeShirt，请先打开应用使用钉钉登录后再确认取衣。"
            return .result(value: prompt, dialog: IntentDialog(stringLiteral: prompt))
        }

        let tasksResponse = try await client.fetchTasks()
        let clock = PlatformClock(serverNow: tasksResponse.serverNow ?? Date())
        let now = clock.now()
        let records = TaskLifecycle.partition(
            tasksResponse.tasks,
            now: now,
            retention: tasksResponse.retention ?? TaskRetentionPolicy()
        )

        guard let target = selectPickupCandidate(from: records.current) else {
            let empty = "当前没有待取衣的洗衣或烘干任务。"
            return .result(value: empty, dialog: IntentDialog(stringLiteral: empty))
        }

        let machineName = target.machineName.isEmpty ? target.machineId : target.machineName
        let confirmDialog = IntentDialog(stringLiteral: "确认已从 \(machineName) 取走衣物吗？")
        try await requestConfirmation(dialog: confirmDialog)

        let idempotencyKey = UUID().uuidString.lowercased()
        let takeResult = try await client.takeTask(taskId: target.id, idempotencyKey: idempotencyKey)

        // Update shared App Group snapshot & refresh all WidgetKit timelines.
        let groupStore = AppGroupSnapshotStore(suiteName: WeShirtIntentRuntime.resolveAppGroupIdentifier())
        if let existing = groupStore.load() {
            let remaining = existing.tasks.filter { $0.id != target.id }
            if remaining.isEmpty {
                groupStore.clear()
            } else {
                let updated = WidgetRedactedSnapshot(
                    generatedAt: Date(),
                    serverNow: now,
                    dormBuildingName: existing.dormBuildingName,
                    theme: existing.theme,
                    tasks: remaining
                )
                try? groupStore.save(updated)
            }
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif

        // End any active Live Activity matching this task and unregister push token.
        #if canImport(ActivityKit) && os(iOS)
        for activity in Activity<LaundryActivityAttributes>.activities where activity.attributes.taskId == target.id {
            let finalState = LaundryActivityContentState(
                phase: .completed,
                startAtEpoch: activity.content.state.startAtEpoch,
                endAtEpoch: now.timeIntervalSince1970,
                completionConfirmed: true,
                timingSource: activity.content.state.timingSource,
                timeOffsetMinutes: activity.content.state.timeOffsetMinutes,
                updatedAtEpoch: now.timeIntervalSince1970
            )
            await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
        }
        #endif

        try? await client.unregisterLiveActivity(
            taskId: target.id,
            installationId: sessionStore.installationId()
        )

        await MainActor.run {
            WeShirtIntentNavigationBridge.shared.notifyTasksDidChange(takenTaskId: target.id)
        }

        let reply = takeResult.occupancyReleased
            ? "已确认从 \(machineName) 取衣，机器占用已立即释放。"
            : "已确认从 \(machineName) 取衣，状态已更新。"
        return .result(value: reply, dialog: IntentDialog(stringLiteral: reply))
    }

    private func selectPickupCandidate(from current: [LaundryTask]) -> LaundryTask? {
        let active = current.filter { !$0.done && $0.takeState != "taken" }
        guard !active.isEmpty else { return nil }
        return active.sorted { lhs, rhs in
            let lReady = lhs.completionConfirmed || lhs.takeState == "ready"
            let rReady = rhs.completionConfirmed || rhs.takeState == "ready"
            if lReady != rReady { return lReady }
            let lEnd = lhs.platformFinishAt ?? lhs.endAt ?? .distantFuture
            let rEnd = rhs.platformFinishAt ?? rhs.endAt ?? .distantFuture
            if lEnd != rEnd { return lEnd < rEnd }
            return lhs.id < rhs.id
        }.first
    }
}
