import Foundation

public struct LaundryRecords: Equatable, Sendable {
    public let current: [LaundryTask]
    public let history: [LaundryTask]

    public init(current: [LaundryTask], history: [LaundryTask]) {
        self.current = current
        self.history = history
    }
}

public enum TaskLifecycle {
    public static let defaultArchiveHours = 72
    public static let defaultDeleteHours = 336
    public static let overdueMinMinutes = 1
    public static let overdueMaxMinutes = 180

    public static func referenceTimestamp(for task: LaundryTask) -> Date? {
        task.createdAt ?? task.startAt ?? task.endAt
    }

    public static func isExpired(
        _ task: LaundryTask,
        now: Date,
        retention: TaskRetentionPolicy = TaskRetentionPolicy()
    ) -> Bool {
        if task.expired {
            return true
        }
        if let expiresAt = task.expiresAt, expiresAt <= now {
            return true
        }
        if let ref = referenceTimestamp(for: task) {
            let deleteAge = TimeInterval(max(retention.deleteHours, defaultArchiveHours)) * 3600.0
            return now.timeIntervalSince(ref) >= deleteAge
        }
        return false
    }

    public static func isArchived(
        _ task: LaundryTask,
        now: Date,
        retention: TaskRetentionPolicy = TaskRetentionPolicy()
    ) -> Bool {
        if task.archived || task.done || task.takeState == "taken" {
            return true
        }
        if let archivedAt = task.archivedAt, archivedAt <= now {
            return true
        }
        if let ref = referenceTimestamp(for: task) {
            let archiveAge = TimeInterval(max(1, retention.archiveHours)) * 3600.0
            return now.timeIntervalSince(ref) >= archiveAge
        }
        return false
    }

    /// Splits tasks into current (active/uncollected < 72h) and history (archived/taken < 336h),
    /// dropping tasks expired past the retention window.
    public static func partition(
        _ tasks: [LaundryTask],
        now: Date,
        retention: TaskRetentionPolicy = TaskRetentionPolicy()
    ) -> LaundryRecords {
        var current: [LaundryTask] = []
        var history: [LaundryTask] = []

        for task in tasks {
            if isExpired(task, now: now, retention: retention) {
                continue
            }
            if isArchived(task, now: now, retention: retention) {
                history.append(task)
            } else {
                current.append(task)
            }
        }

        current.sort { lhs, rhs in
            let lTime = lhs.endAt ?? lhs.createdAt ?? .distantFuture
            let rTime = rhs.endAt ?? rhs.createdAt ?? .distantFuture
            if lTime != rTime { return lTime < rTime }
            return lhs.id < rhs.id
        }

        history.sort { lhs, rhs in
            let lTime = lhs.takenAt ?? lhs.archivedAt ?? lhs.endAt ?? lhs.createdAt ?? .distantPast
            let rTime = rhs.takenAt ?? rhs.archivedAt ?? rhs.endAt ?? rhs.createdAt ?? .distantPast
            if lTime != rTime { return lTime > rTime }
            return lhs.id < rhs.id
        }

        return LaundryRecords(current: current, history: history)
    }

    /// Returns the most urgent uncollected task within the 1..180 minute overdue prompt window.
    public static func overdueCollectionCandidate(
        from tasks: [LaundryTask],
        machinesById: [String: MachineSnapshot] = [:],
        now: Date,
        retention: TaskRetentionPolicy = TaskRetentionPolicy()
    ) -> LaundryTask? {
        var best: (task: LaundryTask, overdueMinutes: Int)?

        for task in tasks {
            if task.done || task.takeState == "taken" || isArchived(task, now: now, retention: retention) || isExpired(task, now: now, retention: retention) {
                continue
            }
            let machine = machinesById[task.machineId]
            let overdueMinutes: Int?
            if let explicit = task.overdueMin, explicit > 0 {
                overdueMinutes = explicit
            } else if let endAt = task.platformFinishAt ?? task.endAt {
                let elapsed = now.timeIntervalSince(endAt)
                if elapsed >= 60 {
                    let isReady = task.completionConfirmed
                        || machine?.state == .idle
                        || LaundryTiming.newerRunningMachine(task: task, machine: machine, now: now)
                        || !LaundryTiming.deviceStillRunning(task: task, machine: machine, now: now)
                    overdueMinutes = isReady ? Int(floor(elapsed / 60.0)) : nil
                } else {
                    overdueMinutes = nil
                }
            } else {
                overdueMinutes = nil
            }

            guard let minutes = overdueMinutes,
                  minutes >= overdueMinMinutes,
                  minutes <= overdueMaxMinutes else {
                continue
            }

            if let existing = best {
                if minutes > existing.overdueMinutes {
                    best = (task, minutes)
                }
            } else {
                best = (task, minutes)
            }
        }

        return best?.task
    }
}
