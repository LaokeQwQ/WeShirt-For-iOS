import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

public enum LaundryActivityPhase: String, Codable, CaseIterable, Hashable, Sendable {
    case running
    case finishing
    case awaitingConfirmation = "awaiting_confirmation"
    case completed
    case fault

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.lowercased() ?? "running"
        self = LaundryActivityPhase(rawValue: raw) ?? .running
    }
}

/// Dynamic APNs + ActivityKit content state shared across WeShirtApp, Live Activity UI, and backend push updates.
/// Supports both snake_case (APNs wire format) and camelCase decoding; encodes snake_case.
public struct LaundryActivityContentState: Codable, Equatable, Hashable, Sendable {
    public let phase: LaundryActivityPhase
    public let startAtEpoch: TimeInterval
    public let endAtEpoch: TimeInterval
    public let completionConfirmed: Bool
    public let timingSource: TimingSource
    public let timeOffsetMinutes: Int
    public let updatedAtEpoch: TimeInterval

    public init(
        phase: LaundryActivityPhase,
        startAtEpoch: TimeInterval,
        endAtEpoch: TimeInterval,
        completionConfirmed: Bool = false,
        timingSource: TimingSource = .upstream,
        timeOffsetMinutes: Int = 0,
        updatedAtEpoch: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.phase = phase
        self.startAtEpoch = startAtEpoch
        self.endAtEpoch = endAtEpoch
        self.completionConfirmed = completionConfirmed
        self.timingSource = timingSource
        self.timeOffsetMinutes = timeOffsetMinutes
        self.updatedAtEpoch = updatedAtEpoch
    }

    private enum CodingKeys: String, CodingKey {
        case phase
        case startAtEpoch = "start_at_epoch"
        case endAtEpoch = "end_at_epoch"
        case completionConfirmed = "completion_confirmed"
        case timingSource = "timing_source"
        case timeOffsetMinutes = "time_offset_minutes"
        case updatedAtEpoch = "updated_at_epoch"
    }

    private enum CamelCodingKeys: String, CodingKey {
        case startAtEpoch, endAtEpoch, completionConfirmed, timingSource, timeOffsetMinutes, updatedAtEpoch
    }

    public init(from decoder: any Decoder) throws {
        let snake = try decoder.container(keyedBy: CodingKeys.self)
        let camel = try decoder.container(keyedBy: CamelCodingKeys.self)

        phase = try snake.decodeIfPresent(LaundryActivityPhase.self, forKey: .phase) ?? .running
        startAtEpoch = try snake.decodeIfPresent(TimeInterval.self, forKey: .startAtEpoch)
            ?? camel.decodeIfPresent(TimeInterval.self, forKey: .startAtEpoch)
            ?? 0
        endAtEpoch = try snake.decodeIfPresent(TimeInterval.self, forKey: .endAtEpoch)
            ?? camel.decodeIfPresent(TimeInterval.self, forKey: .endAtEpoch)
            ?? startAtEpoch
        completionConfirmed = try snake.decodeIfPresent(Bool.self, forKey: .completionConfirmed)
            ?? camel.decodeIfPresent(Bool.self, forKey: .completionConfirmed)
            ?? false
        timingSource = try snake.decodeIfPresent(TimingSource.self, forKey: .timingSource)
            ?? camel.decodeIfPresent(TimingSource.self, forKey: .timingSource)
            ?? .none
        timeOffsetMinutes = try snake.decodeIfPresent(Int.self, forKey: .timeOffsetMinutes)
            ?? camel.decodeIfPresent(Int.self, forKey: .timeOffsetMinutes)
            ?? 0
        updatedAtEpoch = try snake.decodeIfPresent(TimeInterval.self, forKey: .updatedAtEpoch)
            ?? camel.decodeIfPresent(TimeInterval.self, forKey: .updatedAtEpoch)
            ?? startAtEpoch
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CamelCodingKeys.self)
        var phaseContainer = encoder.container(keyedBy: CodingKeys.self)
        try phaseContainer.encode(phase, forKey: .phase)
        try c.encode(startAtEpoch, forKey: .startAtEpoch)
        try c.encode(endAtEpoch, forKey: .endAtEpoch)
        try c.encode(completionConfirmed, forKey: .completionConfirmed)
        try c.encode(timingSource, forKey: .timingSource)
        try c.encode(timeOffsetMinutes, forKey: .timeOffsetMinutes)
        try c.encode(updatedAtEpoch, forKey: .updatedAtEpoch)
    }

    /// Always returns a valid non-inverted closed range so SwiftUI `Text(timerInterval:)` never traps.
    public func safeTimerRange() -> ClosedRange<Date> {
        let start = Date(timeIntervalSince1970: startAtEpoch)
        let safeEndEpoch = max(startAtEpoch, endAtEpoch)
        let end = Date(timeIntervalSince1970: safeEndEpoch)
        return start...end
    }

    /// True when the timer reached zero or staleDate expired before server confirmation arrived.
    public func shouldShowAwaitingConfirmation(
        now: Date = Date(),
        isStale: Bool = false
    ) -> Bool {
        if completionConfirmed || phase == .completed || phase == .fault {
            return false
        }
        return isStale
            || phase == .awaitingConfirmation
            || now.timeIntervalSince1970 >= endAtEpoch
    }

    public func displayStatusText(
        now: Date = Date(),
        isStale: Bool = false
    ) -> String {
        if phase == .fault {
            return "机器状态异常，请现场查看"
        }
        if completionConfirmed || phase == .completed {
            return "已完成，请取衣"
        }
        if shouldShowAwaitingConfirmation(now: now, isStale: isStale) {
            return "即将完成 · 等待设备确认"
        }
        if phase == .finishing {
            return "即将完成"
        }
        return "洗衣进行中"
    }

    public func progressFraction(now: Date = Date()) -> Double {
        if completionConfirmed || phase == .completed {
            return 1.0
        }
        let duration = endAtEpoch - startAtEpoch
        guard duration > 0 else {
            return now.timeIntervalSince1970 >= endAtEpoch ? 1.0 : 0.0
        }
        let elapsed = now.timeIntervalSince1970 - startAtEpoch
        return min(1.0, max(0.0, elapsed / duration))
    }
}

/// Static metadata for a laundry Live Activity matching backend push-to-start `attributes`.
public struct LaundryActivityStaticInfo: Codable, Equatable, Hashable, Sendable {
    public let taskId: String
    public let machineId: String
    public let machineName: String
    public let kind: MachineKind
    public let dormBuilding: String

    public init(
        taskId: String,
        machineId: String,
        machineName: String,
        kind: MachineKind = .washer,
        dormBuilding: String = ""
    ) {
        self.taskId = taskId
        self.machineId = machineId
        self.machineName = machineName
        self.kind = kind
        self.dormBuilding = dormBuilding
    }
}

#if canImport(ActivityKit) && os(iOS)
public struct LaundryActivityAttributes: ActivityAttributes, Sendable {
    public typealias ContentState = LaundryActivityContentState

    public let taskId: String
    public let machineId: String
    public let machineName: String
    public let kind: MachineKind
    public let dormBuilding: String

    public init(
        taskId: String,
        machineId: String,
        machineName: String,
        kind: MachineKind = .washer,
        dormBuilding: String = ""
    ) {
        self.taskId = taskId
        self.machineId = machineId
        self.machineName = machineName
        self.kind = kind
        self.dormBuilding = dormBuilding
    }

    public init(staticInfo: LaundryActivityStaticInfo) {
        self.taskId = staticInfo.taskId
        self.machineId = staticInfo.machineId
        self.machineName = staticInfo.machineName
        self.kind = staticInfo.kind
        self.dormBuilding = staticInfo.dormBuilding
    }
}
#endif
