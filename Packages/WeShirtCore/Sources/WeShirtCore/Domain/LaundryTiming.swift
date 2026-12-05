import Foundation

public enum WashProgram: String, Codable, CaseIterable, Hashable, Sendable {
    case standard
    case quick
    case heavy
    case spin
    case selfClean = "self_clean"

    public var displayName: String {
        switch self {
        case .standard: return "标准洗"
        case .quick: return "快速洗"
        case .heavy: return "大物洗"
        case .spin: return "单脱水"
        case .selfClean: return "筒自洁"
        }
    }

    public var defaultMinutes: Int {
        switch self {
        case .standard: return 42
        case .quick: return 20
        case .heavy: return 52
        case .spin: return 8
        case .selfClean: return 6
        }
    }
}

public struct TaskRegistrationPayload: Codable, Equatable, Sendable {
    public let machineId: String
    public let kind: MachineKind
    public let mode: String
    public let minutes: Int?
    public let endAt: Date?
    public let program: WashProgram?
    public let note: String
    public let useDisinfectant: Bool
    public let selfCleaned: Bool

    public init(
        machineId: String,
        kind: MachineKind = .washer,
        mode: String = "duration",
        minutes: Int? = nil,
        endAt: Date? = nil,
        program: WashProgram? = nil,
        note: String = "",
        useDisinfectant: Bool = false,
        selfCleaned: Bool = false
    ) {
        self.machineId = machineId
        self.kind = kind
        self.mode = mode
        self.minutes = minutes
        self.endAt = endAt
        self.program = program
        self.note = note
        self.useDisinfectant = useDisinfectant
        self.selfCleaned = selfCleaned
    }
}

public enum TaskValidationError: Error, Equatable, LocalizedError, Sendable {
    case emptyMachineId
    case invalidDuration(min: Int, max: Int)
    case invalidEndAt
    case unsupportedProgramForDryer
    case noteTooLong(max: Int)

    public var errorDescription: String? {
        switch self {
        case .emptyMachineId:
            return "请先选择机器"
        case let .invalidDuration(min, max):
            return "时长需在 \(min) 到 \(max) 分钟之间"
        case .invalidEndAt:
            return "预计结束时间需晚于当前时间"
        case .unsupportedProgramForDryer:
            return "烘干机不支持筒自洁程序"
        case let .noteTooLong(max):
            return "备注不能超过 \(max) 个字"
        }
    }
}

public enum TaskRegistrationValidator {
    public static let washerMinMinutes = 1
    public static let dryerMinMinutes = 10
    public static let maxMinutes = 180
    public static let maxNoteLength = 200

    public static func validate(
        _ payload: TaskRegistrationPayload,
        now: Date = Date()
    ) throws -> TaskRegistrationPayload {
        let trimmedMachineId = payload.machineId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMachineId.isEmpty else {
            throw TaskValidationError.emptyMachineId
        }
        if payload.kind == .dryer && payload.program == .selfClean {
            throw TaskValidationError.unsupportedProgramForDryer
        }

        let trimmedNote = payload.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedNote.count > maxNoteLength {
            throw TaskValidationError.noteTooLong(max: maxNoteLength)
        }

        let minAllowed = payload.kind == .dryer ? dryerMinMinutes : washerMinMinutes

        if payload.mode == "end_at" {
            guard let endAt = payload.endAt else {
                throw TaskValidationError.invalidEndAt
            }
            let diffMinutes = Int(ceil(endAt.timeIntervalSince(now) / 60.0))
            if diffMinutes < minAllowed || diffMinutes > maxMinutes {
                throw TaskValidationError.invalidDuration(min: minAllowed, max: maxMinutes)
            }
        } else {
            let effectiveMinutes = payload.minutes ?? payload.program?.defaultMinutes
            guard let mins = effectiveMinutes, mins >= minAllowed, mins <= maxMinutes else {
                throw TaskValidationError.invalidDuration(min: minAllowed, max: maxMinutes)
            }
            return TaskRegistrationPayload(
                machineId: trimmedMachineId,
                kind: payload.kind,
                mode: payload.mode.isEmpty ? "duration" : payload.mode,
                minutes: mins,
                endAt: payload.endAt,
                program: payload.program,
                note: trimmedNote,
                useDisinfectant: payload.useDisinfectant,
                selfCleaned: payload.selfCleaned || payload.program == .selfClean
            )
        }

        return TaskRegistrationPayload(
            machineId: trimmedMachineId,
            kind: payload.kind,
            mode: payload.mode,
            minutes: payload.minutes,
            endAt: payload.endAt,
            program: payload.program,
            note: trimmedNote,
            useDisinfectant: payload.useDisinfectant,
            selfCleaned: payload.selfCleaned || payload.program == .selfClean
        )
    }

    public static func machineTimingAvailable(_ machine: MachineSnapshot) -> Bool {
        machine.state == .occupied
            && machine.timeSource == .upstream
            && !machine.timeStale
            && machine.finishAt != nil
    }

    public static func sameTarget(_ lhs: LaundryTask, _ rhs: LaundryTask) -> Bool {
        if !lhs.machineId.isEmpty && !rhs.machineId.isEmpty {
            return lhs.machineId == rhs.machineId
        }
        return !lhs.machineName.isEmpty && lhs.machineName == rhs.machineName
    }
}

public struct DisplayTaskState: Equatable, Sendable {
    public let task: LaundryTask
    public let effectiveEndAt: Date?
    public let remainingMinutes: Int?
    public let completionConfirmed: Bool
    public let awaitingConfirmation: Bool
    public let deviceStillRunning: Bool
    public let newerRunningMachine: Bool
    public let canShowTake: Bool
    public let timeLabel: String

    public init(
        task: LaundryTask,
        effectiveEndAt: Date?,
        remainingMinutes: Int?,
        completionConfirmed: Bool,
        awaitingConfirmation: Bool,
        deviceStillRunning: Bool,
        newerRunningMachine: Bool,
        canShowTake: Bool,
        timeLabel: String
    ) {
        self.task = task
        self.effectiveEndAt = effectiveEndAt
        self.remainingMinutes = remainingMinutes
        self.completionConfirmed = completionConfirmed
        self.awaitingConfirmation = awaitingConfirmation
        self.deviceStillRunning = deviceStillRunning
        self.newerRunningMachine = newerRunningMachine
        self.canShowTake = canShowTake
        self.timeLabel = timeLabel
    }
}

public enum LaundryTiming {
    /// Detects when the physical machine has already started a newer cycle after this task ended.
    public static func newerRunningMachine(
        task: LaundryTask,
        machine: MachineSnapshot?,
        now: Date
    ) -> Bool {
        guard let machine, machine.state == .occupied else {
            return false
        }
        if task.currentTask == false {
            return true
        }
        if !machine.occupantId.isEmpty,
           let taskUserId = task.userId,
           !taskUserId.isEmpty,
           machine.occupantId != taskUserId {
            return true
        }
        if let taskEnd = task.endAt,
           let machineFinish = machine.finishAt,
           taskEnd <= now,
           machineFinish.timeIntervalSince(taskEnd) > 15 * 60,
           machineFinish > now.addingTimeInterval(3 * 60) {
            return true
        }
        return false
    }

    /// Returns the most recent timing observation across the task record and live machine snapshot.
    public static func catchUpObservationTime(
        task: LaundryTask,
        machine: MachineSnapshot?
    ) -> Date? {
        switch (task.timingObservedAt, machine?.timeObservedAt) {
        case let (a?, b?):
            return max(a, b)
        case let (a?, nil):
            return a
        case let (nil, b?):
            return b
        case (nil, nil):
            return nil
        }
    }

    /// True if the physical device still appears to be running this user's laundry cycle.
    public static func deviceStillRunning(
        task: LaundryTask,
        machine: MachineSnapshot?,
        now: Date
    ) -> Bool {
        if task.done || task.takeState == "taken" || task.completionConfirmed {
            return false
        }
        if newerRunningMachine(task: task, machine: machine, now: now) {
            return false
        }
        if let machine {
            if machine.state == .occupied {
                if let finishAt = machine.finishAt {
                    return finishAt > now || !task.completionConfirmed
                }
                return true
            }
            return false
        }
        return task.machineState == .occupied
    }

    public static func canShowTake(
        task: LaundryTask,
        machine: MachineSnapshot?,
        now: Date
    ) -> Bool {
        if task.done || task.takeState == "taken" || task.archived || task.expired {
            return false
        }
        if task.completionConfirmed || task.takeState == "ready" {
            return true
        }
        if newerRunningMachine(task: task, machine: machine, now: now) {
            return true
        }
        if let machine, machine.state == .idle {
            return true
        }
        if let endAt = effectiveEndDate(task: task, machine: machine, now: now), endAt <= now {
            return !deviceStillRunning(task: task, machine: machine, now: now)
        }
        return false
    }

    public static func timeLabel(
        remainingMinutes: Int?,
        completionConfirmed: Bool,
        awaitingConfirmation: Bool,
        isTaken: Bool
    ) -> String {
        if isTaken {
            return "已取走"
        }
        if completionConfirmed {
            return "已完成，请取衣"
        }
        if awaitingConfirmation {
            return "即将完成"
        }
        guard let remainingMinutes else {
            return "剩余时间待同步"
        }
        if remainingMinutes <= 0 {
            return "即将完成"
        }
        return "预计剩余 \(remainingMinutes) 分钟"
    }

    public static func displayTask(
        _ task: LaundryTask,
        machine: MachineSnapshot?,
        now: Date
    ) -> DisplayTaskState {
        let isTaken = task.done || task.takeState == "taken"
        let isNewerRun = newerRunningMachine(task: task, machine: machine, now: now)
        let effectiveEnd = effectiveEndDate(task: task, machine: machine, now: now)
        let stillRunning = deviceStillRunning(task: task, machine: machine, now: now)

        let confirmed = task.completionConfirmed || (!isNewerRun && machine?.state == .idle && (effectiveEnd ?? .distantPast) <= now)

        let remaining: Int?
        if isTaken || confirmed {
            remaining = nil
        } else if let effectiveEnd {
            let delta = effectiveEnd.timeIntervalSince(now)
            remaining = delta <= 0 ? 0 : Int(ceil(delta / 60.0))
        } else {
            remaining = task.leftMin.map { max(0, $0) }
        }

        let awaitingConfirmation = !isTaken && !confirmed && (remaining == 0)
        let showTake = canShowTake(task: task, machine: machine, now: now)
        let label = timeLabel(
            remainingMinutes: remaining,
            completionConfirmed: confirmed,
            awaitingConfirmation: awaitingConfirmation,
            isTaken: isTaken
        )

        return DisplayTaskState(
            task: task,
            effectiveEndAt: effectiveEnd,
            remainingMinutes: remaining,
            completionConfirmed: confirmed,
            awaitingConfirmation: awaitingConfirmation,
            deviceStillRunning: stillRunning,
            newerRunningMachine: isNewerRun,
            canShowTake: showTake,
            timeLabel: label
        )
    }

    private static func effectiveEndDate(
        task: LaundryTask,
        machine: MachineSnapshot?,
        now: Date
    ) -> Date? {
        if let machine,
           !newerRunningMachine(task: task, machine: machine, now: now),
           machine.state == .occupied,
           machine.timeSource == .upstream,
           !machine.timeStale,
           let machineFinish = machine.finishAt {
            return machineFinish
        }
        return task.platformFinishAt ?? task.endAt ?? task.registrationEndAt
    }
}
