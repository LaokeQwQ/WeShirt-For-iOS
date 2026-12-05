import Foundation

/// Tracks local optimistic mutations (taken, deleted, newly registered) across polling intervals.
public struct TaskTombstoneStore: Equatable, Sendable {
    public static let maxTakenEntries = 100
    public static let maxDeletedEntries = 150
    public static let deletedTTLSeconds: TimeInterval = 10 * 60
    public static let registeredVisibilitySeconds: TimeInterval = 90

    private struct RegisteredEntry: Equatable, Sendable {
        let task: LaundryTask
        let recordedAt: Date
    }

    private var takenOrder: [String] = []
    private var takenSet: Set<String> = []
    private var deletedAtById: [String: Date] = [:]
    private var registeredTasks: [String: RegisteredEntry] = [:]

    public init() {}

    public var takenCount: Int { takenSet.count }
    public var deletedCount: Int { deletedAtById.count }
    public var registeredCount: Int { registeredTasks.count }

    public mutating func recordTaken(taskId: String, now: Date = Date()) {
        guard !taskId.isEmpty else { return }
        prune(now: now)
        registeredTasks.removeValue(forKey: taskId)
        if takenSet.insert(taskId).inserted {
            takenOrder.append(taskId)
        } else {
            takenOrder.removeAll { $0 == taskId }
            takenOrder.append(taskId)
        }
        while takenOrder.count > Self.maxTakenEntries {
            let evicted = takenOrder.removeFirst()
            takenSet.remove(evicted)
        }
    }

    public mutating func recordDeleted(taskId: String, now: Date = Date()) {
        guard !taskId.isEmpty else { return }
        prune(now: now)
        registeredTasks.removeValue(forKey: taskId)
        takenSet.remove(taskId)
        takenOrder.removeAll { $0 == taskId }
        deletedAtById[taskId] = now
        if deletedAtById.count > Self.maxDeletedEntries {
            let sorted = deletedAtById.sorted { $0.value < $1.value }
            let overflow = deletedAtById.count - Self.maxDeletedEntries
            for entry in sorted.prefix(overflow) {
                deletedAtById.removeValue(forKey: entry.key)
            }
        }
    }

    public mutating func recordRegistered(_ task: LaundryTask, now: Date = Date()) {
        guard !task.id.isEmpty else { return }
        prune(now: now)
        deletedAtById.removeValue(forKey: task.id)
        takenSet.remove(task.id)
        takenOrder.removeAll { $0 == task.id }
        registeredTasks[task.id] = RegisteredEntry(task: task, recordedAt: now)
    }

    public mutating func prune(now: Date = Date()) {
        deletedAtById = deletedAtById.filter { _, recordedAt in
            now.timeIntervalSince(recordedAt) < Self.deletedTTLSeconds
        }
        registeredTasks = registeredTasks.filter { _, entry in
            now.timeIntervalSince(entry.recordedAt) < Self.registeredVisibilitySeconds
        }
    }

    public func isTaken(_ taskId: String) -> Bool {
        takenSet.contains(taskId)
    }

    public func isDeleted(_ taskId: String, now: Date = Date()) -> Bool {
        guard let deletedAt = deletedAtById[taskId] else { return false }
        return now.timeIntervalSince(deletedAt) < Self.deletedTTLSeconds
    }

    /// Reconciles server tasks with local tombstones and short-lived newly registered tasks.
    public mutating func reconcile(
        incomingTasks: [LaundryTask],
        now: Date = Date()
    ) -> [LaundryTask] {
        prune(now: now)
        var result: [LaundryTask] = []
        var seenIds = Set<String>()

        for var task in incomingTasks {
            if isDeleted(task.id, now: now) {
                continue
            }
            seenIds.insert(task.id)
            registeredTasks.removeValue(forKey: task.id)
            if takenSet.contains(task.id) {
                task.done = true
                task.takeState = "taken"
            }
            result.append(task)
        }

        for (taskId, entry) in registeredTasks {
            guard !seenIds.contains(taskId), !isDeleted(taskId, now: now) else { continue }
            var pending = entry.task
            if takenSet.contains(taskId) {
                pending.done = true
                pending.takeState = "taken"
            }
            result.append(pending)
        }

        return result
    }

    /// Applies `/api/tasks/:id/take` response immediately, releasing public machine occupancy when `occupancyReleased == true`.
    public mutating func applyTakeResult(
        taskId: String,
        machineId: String,
        result: TakeTaskResponse,
        tasks: [LaundryTask],
        board: BoardSnapshot?,
        now: Date = Date()
    ) -> (tasks: [LaundryTask], board: BoardSnapshot?) {
        recordTaken(taskId: taskId, now: now)

        var updatedTasks = tasks
        if let index = updatedTasks.firstIndex(where: { $0.id == taskId }) {
            if var serverTask = result.task {
                serverTask.done = true
                serverTask.takeState = "taken"
                updatedTasks[index] = serverTask
            } else {
                updatedTasks[index].done = true
                updatedTasks[index].takeState = "taken"
            }
        } else if var serverTask = result.task {
            serverTask.done = true
            serverTask.takeState = "taken"
            updatedTasks.append(serverTask)
        }

        guard result.occupancyReleased, let board else {
            return (updatedTasks, board)
        }

        let targetMachineId = result.task?.machineId.isEmpty == false ? result.task!.machineId : machineId
        let updatedMachines = board.machines.map { machine in
            machine.id == targetMachineId ? machine.clearingOccupancy() : machine
        }
        let updatedBoard = BoardSnapshot(
            dormBuilding: board.dormBuilding,
            buildingName: board.buildingName,
            machines: updatedMachines,
            updatedAt: board.updatedAt,
            serverNow: board.serverNow,
            clock: board.clock,
            freshness: board.freshness,
            mapping: board.mapping,
            warning: board.warning
        )
        return (updatedTasks, updatedBoard)
    }

    public mutating func clearAll() {
        takenOrder.removeAll()
        takenSet.removeAll()
        deletedAtById.removeAll()
        registeredTasks.removeAll()
    }
}
