import Foundation
import Observation
import WeShirtCore
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

/// Manages local ActivityKit Live Activity lifecycle, push-to-start token observation,
/// per-activity push token registration (`PUT /api/mobile/live-activities/:taskId`),
/// and immediate dismissal (`DELETE`) on pickup, delete, or logout.
///
/// All non-`Sendable` `Activity<LaundryActivityAttributes>` instances are confined strictly
/// inside `nonisolated` static helpers so Swift 6.4 Region-Based Isolation never sees an
/// `Activity` cross `@MainActor` boundaries.
@Observable
@MainActor
public final class LaundryLiveActivityManager {
    public var areActivitiesEnabled: Bool = false
    public var activeTaskIds: Set<String> = []
    public var pushToStartTokenHex: String?

    @ObservationIgnored public var onPushToStartTokenUpdated: ((String?) -> Void)?

    @ObservationIgnored private var pushToStartObserverTask: Task<Void, Never>?
    @ObservationIgnored private var perTaskTokenObserverTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var lastRegisteredTokenByTask: [String: String] = [:]

    public init() {
        #if canImport(ActivityKit) && os(iOS)
        self.areActivitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        #endif
    }

    public func startObservingPushToStartToken() {
        #if canImport(ActivityKit) && os(iOS)
        guard pushToStartObserverTask == nil else { return }
        self.areActivitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled

        let onToken: @Sendable (String) async -> Void = { [weak self] hex in
            await self?.handlePushToStartToken(hex)
        }
        pushToStartObserverTask = Task {
            await Self.observePushToStartTokens(onToken: onToken)
        }
        #endif
    }

    public func reconcile(
        activeTasks: [LaundryTask],
        board: BoardSnapshot?,
        dormBuilding: String,
        now: Date,
        apiClient: APIClient,
        installationId: String,
        pushEnvironment: String
    ) async {
        #if canImport(ActivityKit) && os(iOS)
        self.areActivitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        let machinesById = Dictionary(
            uniqueKeysWithValues: (board?.machines ?? []).map { ($0.id, $0) }
        )

        let desiredTasks = Array(activeTasks.filter { !$0.done && !$0.archived && !$0.expired }.prefix(2))
        let desiredIds = Set(desiredTasks.map(\.id))

        let existingIds = Self.currentActiveTaskIds()
        for taskId in existingIds where !desiredIds.contains(taskId) {
            await endActivity(
                taskId: taskId,
                confirmed: true,
                apiClient: apiClient,
                installationId: installationId
            )
        }

        guard areActivitiesEnabled else {
            activeTaskIds = Self.currentActiveTaskIds()
            return
        }

        for task in desiredTasks {
            await startOrUpdate(
                for: task,
                machine: machinesById[task.machineId],
                dormBuilding: dormBuilding,
                now: now,
                apiClient: apiClient,
                installationId: installationId,
                pushEnvironment: pushEnvironment
            )
        }

        activeTaskIds = Self.currentActiveTaskIds()
        #endif
    }

    public func startOrUpdate(
        for task: LaundryTask,
        machine: MachineSnapshot?,
        dormBuilding: String,
        now: Date,
        apiClient: APIClient,
        installationId: String,
        pushEnvironment: String
    ) async {
        #if canImport(ActivityKit) && os(iOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let state = buildContentState(for: task, machine: machine, now: now)
        let staleDate: Date? = state.completionConfirmed
            ? nil
            : Date(timeIntervalSince1970: max(state.startAtEpoch, state.endAtEpoch))

        let attributes = LaundryActivityAttributes(
            taskId: task.id,
            machineId: task.machineId,
            machineName: machine?.displayName.isEmpty == false ? machine!.displayName : task.machineName,
            kind: task.kind,
            dormBuilding: dormBuilding
        )

        let active = await Self.requestOrUpdateActivity(
            attributes: attributes,
            state: state,
            staleDate: staleDate
        )
        if active {
            activeTaskIds.insert(task.id)
            observeActivityPushTokenIfNeeded(
                taskId: task.id,
                apiClient: apiClient,
                installationId: installationId,
                pushEnvironment: pushEnvironment
            )
        }
        #endif
    }

    public func endActivity(
        taskId: String,
        confirmed: Bool,
        apiClient: APIClient?,
        installationId: String?
    ) async {
        perTaskTokenObserverTasks[taskId]?.cancel()
        perTaskTokenObserverTasks.removeValue(forKey: taskId)
        lastRegisteredTokenByTask.removeValue(forKey: taskId)
        activeTaskIds.remove(taskId)

        #if canImport(ActivityKit) && os(iOS)
        let nowEpoch = Date().timeIntervalSince1970
        let finalState = LaundryActivityContentState(
            phase: .completed,
            startAtEpoch: nowEpoch,
            endAtEpoch: nowEpoch,
            completionConfirmed: confirmed,
            timingSource: .upstream,
            timeOffsetMinutes: 0,
            updatedAtEpoch: nowEpoch
        )
        await Self.endMatchingActivities(taskId: taskId, state: finalState)
        #endif

        if let apiClient, let installationId, !installationId.isEmpty {
            try? await apiClient.unregisterLiveActivity(taskId: taskId, installationId: installationId)
        }
    }

    public func endAllActivities(apiClient: APIClient?, installationId: String?) async {
        for (_, task) in perTaskTokenObserverTasks {
            task.cancel()
        }
        perTaskTokenObserverTasks.removeAll()
        lastRegisteredTokenByTask.removeAll()

        #if canImport(ActivityKit) && os(iOS)
        let ids = Array(Self.currentActiveTaskIds())
        for id in ids {
            await endActivity(
                taskId: id,
                confirmed: true,
                apiClient: apiClient,
                installationId: installationId
            )
        }
        #endif
        activeTaskIds.removeAll()
    }

    #if canImport(ActivityKit) && os(iOS)
    private func observeActivityPushTokenIfNeeded(
        taskId: String,
        apiClient: APIClient,
        installationId: String,
        pushEnvironment: String
    ) {
        guard perTaskTokenObserverTasks[taskId] == nil else { return }

        let onToken: @Sendable (String) async -> Void = { [weak self] hex in
            await self?.handleActivityPushToken(
                taskId: taskId,
                hex: hex,
                apiClient: apiClient,
                installationId: installationId,
                pushEnvironment: pushEnvironment
            )
        }
        perTaskTokenObserverTasks[taskId] = Task {
            await Self.observePushToken(forTaskId: taskId, onToken: onToken)
        }
    }

    private func handlePushToStartToken(_ hex: String) {
        pushToStartTokenHex = hex
        onPushToStartTokenUpdated?(hex)
    }

    private func handleActivityPushToken(
        taskId: String,
        hex: String,
        apiClient: APIClient,
        installationId: String,
        pushEnvironment: String
    ) async {
        guard !hex.isEmpty, lastRegisteredTokenByTask[taskId] != hex else {
            return
        }
        let request = LiveActivityRegistrationRequest(
            installationId: installationId,
            activityToken: hex,
            pushEnvironment: pushEnvironment
        )
        if (try? await apiClient.registerLiveActivity(taskId: taskId, request)) != nil {
            lastRegisteredTokenByTask[taskId] = hex
        }
    }

    // MARK: - Nonisolated ActivityKit Helpers (Swift 6.4 RBI Safe)

    nonisolated private static func currentActiveTaskIds() -> Set<String> {
        Set(Activity<LaundryActivityAttributes>.activities.map(\.attributes.taskId))
    }

    nonisolated private static func requestOrUpdateActivity(
        attributes: LaundryActivityAttributes,
        state: LaundryActivityContentState,
        staleDate: Date?
    ) async -> Bool {
        let content = ActivityContent(state: state, staleDate: staleDate)
        if let existing = Activity<LaundryActivityAttributes>.activities.first(where: { $0.attributes.taskId == attributes.taskId }) {
            await existing.update(content)
            return true
        }
        do {
            _ = try Activity.request(
                attributes: attributes,
                content: content,
                pushType: .token
            )
            return true
        } catch {
            return false
        }
    }

    nonisolated private static func endMatchingActivities(
        taskId: String,
        state: LaundryActivityContentState
    ) async {
        let finalContent = ActivityContent(state: state, staleDate: nil)
        let matching = Activity<LaundryActivityAttributes>.activities.filter { $0.attributes.taskId == taskId }
        for activity in matching {
            await activity.end(finalContent, dismissalPolicy: .immediate)
        }
    }

    nonisolated private static func observePushToStartTokens(
        onToken: @escaping @Sendable (String) async -> Void
    ) async {
        for await tokenData in Activity<LaundryActivityAttributes>.pushToStartTokenUpdates {
            if Task.isCancelled { break }
            let hex = tokenData.map { String(format: "%02x", $0) }.joined()
            await onToken(hex)
        }
    }

    nonisolated private static func observePushToken(
        forTaskId taskId: String,
        onToken: @escaping @Sendable (String) async -> Void
    ) async {
        guard let activity = Activity<LaundryActivityAttributes>.activities.first(where: { $0.attributes.taskId == taskId }) else {
            return
        }
        for await tokenData in activity.pushTokenUpdates {
            if Task.isCancelled { break }
            let hex = tokenData.map { String(format: "%02x", $0) }.joined()
            await onToken(hex)
        }
    }
    #endif

    private func buildContentState(
        for task: LaundryTask,
        machine: MachineSnapshot?,
        now: Date
    ) -> LaundryActivityContentState {
        let display = LaundryTiming.displayTask(task, machine: machine, now: now)
        let startDate = task.startAt ?? task.createdAt ?? now
        let rawEndDate = display.effectiveEndAt ?? startDate.addingTimeInterval(TimeInterval((task.minutes ?? 30) * 60))
        let startEpoch = startDate.timeIntervalSince1970
        let safeEndEpoch = max(startEpoch, rawEndDate.timeIntervalSince1970)

        let phase: LaundryActivityPhase
        if machine?.state == .faulty || machine?.confirmedFault == true {
            phase = .fault
        } else if display.completionConfirmed {
            phase = .completed
        } else if display.awaitingConfirmation {
            phase = .awaitingConfirmation
        } else if let rem = display.remainingMinutes, rem <= 3 {
            phase = .finishing
        } else {
            phase = .running
        }

        return LaundryActivityContentState(
            phase: phase,
            startAtEpoch: startEpoch,
            endAtEpoch: safeEndEpoch,
            completionConfirmed: display.completionConfirmed,
            timingSource: machine?.timeSource == .upstream ? .upstream : task.timingSource,
            timeOffsetMinutes: machine?.timeOffsetMinutes ?? task.timeOffsetMinutes,
            updatedAtEpoch: now.timeIntervalSince1970
        )
    }
}
