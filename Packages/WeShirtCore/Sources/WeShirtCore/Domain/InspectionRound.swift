import Foundation

public enum InspectionReason: String, Codable, CaseIterable, Hashable, Sendable {
    case offline
    case fault
    case uncollected
    case occupiedMismatch = "occupied_mismatch"
    case other

    public var displayName: String {
        switch self {
        case .offline: return "设备离线"
        case .fault: return "机器故障"
        case .uncollected: return "长时间未取衣"
        case .occupiedMismatch: return "状态与现场不符"
        case .other: return "其他问题"
        }
    }
}

public struct InspectionIssue: Codable, Equatable, Hashable, Sendable {
    public let machineId: String
    public let reason: InspectionReason
    public let detail: String

    public init(machineId: String, reason: InspectionReason, detail: String = "") {
        self.machineId = machineId
        self.reason = reason
        self.detail = detail
    }
}

public struct InspectionRoundPayload: Codable, Equatable, Sendable {
    public let dormBuilding: String
    public let checkedMachineIds: [String]
    public let issues: [InspectionIssue]
    public let notes: String
    public let photoDataUrl: String?

    public init(
        dormBuilding: String,
        checkedMachineIds: [String] = [],
        issues: [InspectionIssue] = [],
        notes: String = "",
        photoDataUrl: String? = nil
    ) {
        self.dormBuilding = dormBuilding
        self.checkedMachineIds = checkedMachineIds
        self.issues = issues
        self.notes = notes
        self.photoDataUrl = photoDataUrl
    }
}

public struct InspectionRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let dormBuilding: String
    public let inspectorNick: String?
    public let checkedCount: Int
    public let issues: [InspectionIssue]
    public let notes: String
    public let createdAt: Date?

    private enum CodingKeys: String, CodingKey {
        case id, dormBuilding, inspectorNick, checkedCount, issues, notes, createdAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        dormBuilding = try c.decodeIfPresent(String.self, forKey: .dormBuilding) ?? ""
        inspectorNick = try c.decodeIfPresent(String.self, forKey: .inspectorNick)
        checkedCount = try c.decodeIfPresent(Int.self, forKey: .checkedCount) ?? 0
        issues = try c.decodeIfPresent([InspectionIssue].self, forKey: .issues) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
    }
}

public struct InspectionsResponse: Codable, Equatable, Sendable {
    public let records: [InspectionRecord]
}

public enum InspectionValidationError: Error, Equatable, LocalizedError, Sendable {
    case emptyBuilding
    case notesTooLong(max: Int)
    case issueDetailTooLong(max: Int)
    case emptyIssueMachineId
    case payloadTooLarge(maxBytes: Int)

    public var errorDescription: String? {
        switch self {
        case .emptyBuilding:
            return "请先选择巡检楼栋"
        case let .notesTooLong(max):
            return "巡检备注不能超过 \(max) 字"
        case let .issueDetailTooLong(max):
            return "单条问题描述不能超过 \(max) 字"
        case .emptyIssueMachineId:
            return "问题记录缺少机器编号"
        case let .payloadTooLarge(maxBytes):
            return "提交内容超过 \(maxBytes / 1000) KB 上限，请精简文字或图片"
        }
    }
}

public enum InspectionValidator {
    public static let maxNotesLength = 500
    public static let maxPayloadBytes = 700_000

    public static func validate(_ payload: InspectionRoundPayload) throws -> InspectionRoundPayload {
        let building = payload.dormBuilding.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !building.isEmpty else {
            throw InspectionValidationError.emptyBuilding
        }

        let trimmedNotes = payload.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedNotes.count <= maxNotesLength else {
            throw InspectionValidationError.notesTooLong(max: maxNotesLength)
        }

        var normalizedIssues: [InspectionIssue] = []
        for issue in payload.issues {
            let machineId = issue.machineId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !machineId.isEmpty else {
                throw InspectionValidationError.emptyIssueMachineId
            }
            let detail = issue.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            guard detail.count <= maxNotesLength else {
                throw InspectionValidationError.issueDetailTooLong(max: maxNotesLength)
            }
            normalizedIssues.append(InspectionIssue(machineId: machineId, reason: issue.reason, detail: detail))
        }

        let normalized = InspectionRoundPayload(
            dormBuilding: building,
            checkedMachineIds: Array(Set(payload.checkedMachineIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }).filter { !$0.isEmpty }).sorted(),
            issues: normalizedIssues,
            notes: trimmedNotes,
            photoDataUrl: payload.photoDataUrl
        )

        let encoded = try WeShirtDateCoding.makeEncoder().encode(normalized)
        guard encoded.count <= maxPayloadBytes else {
            throw InspectionValidationError.payloadTooLarge(maxBytes: maxPayloadBytes)
        }
        return normalized
    }
}
