import Foundation

public enum PushEventKind: String, Codable, CaseIterable, Hashable, Sendable {
    case taskFinished = "task_finished"
    case estimatedEnd = "estimated_end"
    case taskRegistered = "task_registered"
    case taskAlmostDone = "task_almost_done"
    case taskOverdue = "task_overdue"
    case queueThreeMinutes = "queue_three_minutes"
    case channelMention = "channel_mention"
    case announcement = "announcement"
    case pickupRequest = "pickup_request"
    case clothingContact = "clothing_contact"
    case testPush = "test_push"

    public static func parse(_ raw: String?) -> PushEventKind? {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return nil
        }
        switch normalized {
        case "task_finished": return .taskFinished
        case "estimated_end": return .estimatedEnd
        case "task_registered": return .taskRegistered
        case "task_almost_done": return .taskAlmostDone
        case "task_overdue": return .taskOverdue
        case "queue_three_minutes", "queue_turn_soon": return .queueThreeMinutes
        case "channel_mention", "chat_mention": return .channelMention
        case "announcement", "channel_announcement": return .announcement
        case "pickup_request": return .pickupRequest
        case "clothing_contact": return .clothingContact
        case "test_push": return .testPush
        default: return nil
        }
    }
}

/// Strictly allowlisted in-app notification destinations. Arbitrary external URLs are never routed.
public enum NotificationDestination: Equatable, Hashable, Sendable {
    case room(building: String?)
    case myLaundry(taskId: String?)
    case channels(channel: String?, messageId: String?)
    case settings

    public static func resolve(
        kind: PushEventKind,
        building: String? = nil,
        taskId: String? = nil,
        channel: String? = nil,
        messageId: String? = nil
    ) -> NotificationDestination {
        switch kind {
        case .taskFinished, .estimatedEnd, .taskRegistered, .taskAlmostDone, .taskOverdue, .pickupRequest, .clothingContact:
            return .myLaundry(taskId: sanitizeIdentifier(taskId))
        case .queueThreeMinutes:
            return .room(building: sanitizeIdentifier(building))
        case .channelMention:
            return .channels(channel: sanitizeIdentifier(channel), messageId: sanitizeIdentifier(messageId))
        case .announcement:
            return channel != nil ? .channels(channel: sanitizeIdentifier(channel), messageId: sanitizeIdentifier(messageId)) : .room(building: sanitizeIdentifier(building))
        case .testPush:
            return .settings
        }
    }

    /// Resolves a raw server event kind string strictly against the known allowlist.
    public static func resolve(
        rawKind: String?,
        building: String? = nil,
        taskId: String? = nil,
        channel: String? = nil,
        messageId: String? = nil
    ) -> NotificationDestination? {
        guard let kind = PushEventKind.parse(rawKind) else {
            return nil
        }
        return resolve(
            kind: kind,
            building: building,
            taskId: taskId,
            channel: channel,
            messageId: messageId
        )
    }

    private static func sanitizeIdentifier(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.count <= 128,
              !trimmed.contains("://") else {
            return nil
        }
        return trimmed
    }
}

public struct NotificationPayload: Equatable, Sendable {
    public let eventId: String?
    public let kind: PushEventKind
    public let revision: Int64
    public let taskId: String?
    public let machineId: String?
    public let building: String?
    public let channel: String?
    public let messageId: String?
    public let destination: NotificationDestination

    public init(
        eventId: String?,
        kind: PushEventKind,
        revision: Int64,
        taskId: String?,
        machineId: String?,
        building: String?,
        channel: String?,
        messageId: String?,
        destination: NotificationDestination
    ) {
        self.eventId = eventId
        self.kind = kind
        self.revision = revision
        self.taskId = taskId
        self.machineId = machineId
        self.building = building
        self.channel = channel
        self.messageId = messageId
        self.destination = destination
    }

    /// Parses APNs `userInfo` (supporting nested `weshirt` dict and top-level fields) strictly via allowlisted `kind`.
    public static func parse(userInfo: [AnyHashable: Any]) -> NotificationPayload? {
        let source: [AnyHashable: Any]
        if let nested = userInfo["weshirt"] as? [AnyHashable: Any] {
            source = nested
        } else {
            source = userInfo
        }
        let rawKind = stringValue(source["kind"]) ?? stringValue(source["type"])
        guard let kind = PushEventKind.parse(rawKind) else {
            return nil
        }
        let taskId = stringValue(source["taskId"]) ?? stringValue(source["task_id"])
        let machineId = stringValue(source["machineId"]) ?? stringValue(source["machine_id"])
        let building = stringValue(source["building"]) ?? stringValue(source["dormBuilding"]) ?? stringValue(source["dorm"])
        let channel = stringValue(source["channel"])
        let messageId = stringValue(source["messageId"]) ?? stringValue(source["message_id"])
        let eventId = stringValue(source["eventId"]) ?? stringValue(source["event_id"])
        let revision = int64Value(source["revision"]) ?? int64Value(source["rev"]) ?? 0

        let destination = NotificationDestination.resolve(
            kind: kind,
            building: building,
            taskId: taskId,
            channel: channel,
            messageId: messageId
        )

        return NotificationPayload(
            eventId: eventId,
            kind: kind,
            revision: revision,
            taskId: taskId,
            machineId: machineId,
            building: building,
            channel: channel,
            messageId: messageId,
            destination: destination
        )
    }

    public static func apnsCollapseId(
        for kind: PushEventKind,
        taskId: String? = nil,
        channel: String? = nil,
        messageId: String? = nil
    ) -> String {
        switch kind {
        case .taskFinished, .estimatedEnd, .taskOverdue:
            return "task:\(taskId ?? "unknown"):end"
        case .taskAlmostDone, .queueThreeMinutes:
            return "task:\(taskId ?? "unknown"):lead"
        case .taskRegistered:
            return "laundry_widget_registered"
        case .channelMention, .announcement:
            return "channel:\(channel ?? "general"):\(messageId ?? "latest")"
        case .pickupRequest:
            return "pickup:\(taskId ?? "latest")"
        case .clothingContact:
            return "contact:\(taskId ?? "latest")"
        case .testPush:
            return "test:current"
        }
    }

    private static func stringValue(_ raw: Any?) -> String? {
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    private static func int64Value(_ raw: Any?) -> Int64? {
        if let v = raw as? Int64 { return v }
        if let v = raw as? Int { return Int64(v) }
        if let v = raw as? NSNumber { return v.int64Value }
        if let str = raw as? String { return Int64(str) }
        return nil
    }
}
