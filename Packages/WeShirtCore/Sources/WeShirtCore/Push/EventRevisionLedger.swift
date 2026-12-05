import Foundation

/// Bounded monotonic revision ledger preventing duplicate or out-of-order push/live-activity updates.
public struct EventRevisionLedger: Equatable, Sendable {
    public static let defaultMaxEntries = 256

    public let maxEntries: Int
    private var revisionByKey: [String: Int64] = [:]
    private var insertionOrder: [String] = []

    public init(maxEntries: Int = EventRevisionLedger.defaultMaxEntries) {
        self.maxEntries = max(1, maxEntries)
    }

    public var count: Int { revisionByKey.count }

    public mutating func shouldAccept(eventKey: String, revision: Int64) -> Bool {
        guard !eventKey.isEmpty else { return false }
        if let existing = revisionByKey[eventKey] {
            if revision <= existing {
                return false
            }
            revisionByKey[eventKey] = revision
            insertionOrder.removeAll { $0 == eventKey }
            insertionOrder.append(eventKey)
            return true
        }
        revisionByKey[eventKey] = revision
        insertionOrder.append(eventKey)
        while insertionOrder.count > maxEntries {
            let evicted = insertionOrder.removeFirst()
            revisionByKey.removeValue(forKey: evicted)
        }
        return true
    }

    public func lastRevision(for eventKey: String) -> Int64? {
        revisionByKey[eventKey]
    }

    public mutating func clear() {
        revisionByKey.removeAll()
        insertionOrder.removeAll()
    }
}

public enum TaskNoticeKind: String, Codable, Hashable, Sendable {
    case queueThreeMinutes = "QUEUE_THREE_MINUTES"
    case estimatedEnd = "ESTIMATED_END"
    case taskFinished = "TASK_FINISHED"
}

public enum NoticeCoalescingDecision: Equatable, Sendable {
    case deliver(slotId: String, replacesExisting: Bool)
    case suppressDuplicate(slotId: String)
}

/// Coalesces local estimated notifications and server-confirmed APNs notifications onto shared slots.
/// `ESTIMATED_END` and `TASK_FINISHED` share `task:<id>:end`; server confirmation supersedes local estimate.
public struct TaskNoticeCoalescing: Equatable, Sendable {
    public static let defaultToleranceSeconds: TimeInterval = 120
    public static let defaultMaxEntries = 256

    private struct SlotRecord: Equatable, Sendable {
        let kind: TaskNoticeKind
        let deliveredAt: Date
    }

    public let toleranceSeconds: TimeInterval
    public let maxEntries: Int
    private var slots: [String: SlotRecord] = [:]
    private var order: [String] = []

    public init(
        toleranceSeconds: TimeInterval = TaskNoticeCoalescing.defaultToleranceSeconds,
        maxEntries: Int = TaskNoticeCoalescing.defaultMaxEntries
    ) {
        self.toleranceSeconds = toleranceSeconds
        self.maxEntries = max(1, maxEntries)
    }

    public static func slotIdentifier(taskId: String, kind: TaskNoticeKind) -> String {
        switch kind {
        case .queueThreeMinutes:
            return "task:\(taskId):lead"
        case .estimatedEnd, .taskFinished:
            return "task:\(taskId):end"
        }
    }

    public mutating func evaluate(
        taskId: String,
        kind: TaskNoticeKind,
        occurredAt: Date = Date()
    ) -> NoticeCoalescingDecision {
        let slotId = Self.slotIdentifier(taskId: taskId, kind: kind)
        guard let existing = slots[slotId] else {
            record(slotId: slotId, kind: kind, at: occurredAt)
            return .deliver(slotId: slotId, replacesExisting: false)
        }

        // Server-confirmed completion always supersedes a prior local estimate.
        if existing.kind == .estimatedEnd && kind == .taskFinished {
            record(slotId: slotId, kind: kind, at: occurredAt)
            return .deliver(slotId: slotId, replacesExisting: true)
        }

        // Local estimate never downgrades an already confirmed server completion.
        if existing.kind == .taskFinished && kind == .estimatedEnd {
            return .suppressDuplicate(slotId: slotId)
        }

        let delta = abs(occurredAt.timeIntervalSince(existing.deliveredAt))
        if delta <= toleranceSeconds {
            return .suppressDuplicate(slotId: slotId)
        }

        record(slotId: slotId, kind: kind, at: occurredAt)
        return .deliver(slotId: slotId, replacesExisting: true)
    }

    private mutating func record(slotId: String, kind: TaskNoticeKind, at date: Date) {
        slots[slotId] = SlotRecord(kind: kind, deliveredAt: date)
        order.removeAll { $0 == slotId }
        order.append(slotId)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            slots.removeValue(forKey: evicted)
        }
    }
}
