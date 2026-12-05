import Foundation
import Observation
import WeShirtCore
#if canImport(UIKit)
import UIKit
#endif

/// Wire-compatible inspection reasons matching `work/publish/server/inspections.js`.
public enum ServerInspectionReason: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case offline
    case damaged
    case powerOff = "power_off"
    case abnormalOccupation = "abnormal_occupation"
    case other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .offline: "离线"
        case .damaged: "损坏"
        case .powerOff: "断电"
        case .abnormalOccupation: "异常占用"
        case .other: "其他异常"
        }
    }
}

public struct ServerInspectionMachine: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let slot: String
    public let kind: String

    private enum CodingKeys: String, CodingKey {
        case id, displayName, name, slot, kind
    }

    public init(id: String, displayName: String, slot: String = "", kind: String = "washer") {
        self.id = id
        self.displayName = displayName
        self.slot = slot
        self.kind = kind
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        let disp = try c.decodeIfPresent(String.self, forKey: .displayName)
        let name = try c.decodeIfPresent(String.self, forKey: .name)
        displayName = (disp?.isEmpty == false ? disp! : name) ?? id
        slot = try c.decodeIfPresent(String.self, forKey: .slot) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "washer"
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(slot, forKey: .slot)
        try c.encode(kind, forKey: .kind)
    }
}

public struct ServerInspectionHistoryIssue: Codable, Equatable, Sendable {
    public let machineId: String
    public let machineName: String
    public let reasons: [String]
    public let note: String

    private enum CodingKeys: String, CodingKey {
        case machineId, machineName, reasons, note
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        machineId = try c.decodeIfPresent(String.self, forKey: .machineId) ?? ""
        machineName = try c.decodeIfPresent(String.self, forKey: .machineName) ?? machineId
        reasons = try c.decodeIfPresent([String].self, forKey: .reasons) ?? []
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}

public struct ServerInspectionHistoryItem: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let dormBuilding: String
    public let buildingName: String
    public let status: String
    public let inspectorNick: String
    public let note: String
    public let hasPhoto: Bool
    public let issues: [ServerInspectionHistoryIssue]
    public let at: Date?

    private enum CodingKeys: String, CodingKey {
        case id, dormBuilding, buildingName, status, inspectorNick, nick, note, hasPhoto, issues, at, createdAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        dormBuilding = try c.decodeIfPresent(String.self, forKey: .dormBuilding) ?? ""
        buildingName = try c.decodeIfPresent(String.self, forKey: .buildingName) ?? dormBuilding
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "normal"
        let nick1 = try c.decodeIfPresent(String.self, forKey: .inspectorNick)
        let nick2 = try c.decodeIfPresent(String.self, forKey: .nick)
        inspectorNick = (nick1?.isEmpty == false ? nick1! : nick2) ?? "志愿管理员"
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        hasPhoto = try c.decodeIfPresent(Bool.self, forKey: .hasPhoto) ?? false
        issues = try c.decodeIfPresent([ServerInspectionHistoryIssue].self, forKey: .issues) ?? []
        let primaryAt = try c.decodeIfPresent(Date.self, forKey: .at)
        let createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        at = primaryAt ?? createdAt
    }
}

public struct InspectionIssueDraft: Equatable, Sendable {
    public var reasons: Set<ServerInspectionReason> = []
    public var note: String = ""
}

@Observable
@MainActor
public final class InspectionViewModel {
    public static let maxPhotoBytes = 420 * 1024
    public static let maxPhotoDimension: CGFloat = 2000
    public static let maxTotalBodyBytes = 700 * 1024
    public static let maxNoteChars = 500

    public var buildings: [BuildingOption] = []
    public var selectedBuilding: String = ""
    public var machines: [ServerInspectionMachine] = []
    public var drafts: [String: InspectionIssueDraft] = [:]
    public var roundNote: String = ""
    public var panoramaDataURL: String?
    public var panoramaPreviewData: Data?
    public var history: [ServerInspectionHistoryItem] = []
    public var loadedHistoryPhoto: Data?
    public var loading = false
    public var submitting = false
    public var feedbackMessage: String?
    public var errorState: APIError?

    public init() {}

    public func canOperateSelectedBuilding(store: AppStore) -> Bool {
        if let rawPerm = store.rawPermissionsJSON?["permissions"]?["inspections"],
           rawPerm["operate"]?.boolValue == true {
            if let operateBuildings = rawPerm["operateBuildings"]?.arrayValue?.compactMap(\.stringValue),
               !operateBuildings.isEmpty,
               !selectedBuilding.isEmpty {
                return operateBuildings.contains(selectedBuilding)
            }
            return true
        }
        guard let access = store.access else { return false }
        guard access.canOperate(.inspection) else { return false }
        return selectedBuilding.isEmpty || access.canAccessBuilding(selectedBuilding)
    }

    public var abnormalMachineIds: [String] {
        machines.map(\.id).filter { !(drafts[$0]?.reasons.isEmpty ?? true) }
    }

    public func load(store: AppStore, building: String? = nil) async {
        loading = true
        errorState = nil
        defer { loading = false }

        let target = building ?? (selectedBuilding.isEmpty ? (store.selectedDorm ?? store.profile?.dormBuilding ?? "") : selectedBuilding)
        var queryItems: [URLQueryItem] = []
        if !target.isEmpty {
            queryItems.append(URLQueryItem(name: "dorm", value: target))
        }

        struct Response: Decodable, Sendable {
            let buildings: [BuildingOption]?
            let machines: [ServerInspectionMachine]?
            let inspections: [ServerInspectionHistoryItem]?
        }

        do {
            let resp: Response = try await store.apiClient.sendJSON(
                method: .get,
                path: "/api/inspections",
                queryItems: queryItems,
                options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
            )
            let allowedBuildings = (resp.buildings ?? store.site?.enabledBuildings ?? []).filter { option in
                store.access?.canAccessBuilding(option.code) ?? true
            }
            buildings = allowedBuildings
            if !target.isEmpty && allowedBuildings.contains(where: { $0.code == target }) {
                selectedBuilding = target
            } else if let first = allowedBuildings.first?.code {
                selectedBuilding = first
            }
            machines = resp.machines ?? (store.board?.machines.map {
                ServerInspectionMachine(id: $0.id, displayName: $0.displayName, slot: $0.slot, kind: $0.kind.rawValue)
            } ?? [])
            history = resp.inspections ?? []
        } catch let apiError as APIError {
            errorState = apiError
        } catch {
            errorState = APIError.local(code: "inspection_load_failed", message: error.localizedDescription)
        }
    }

    public func toggleReason(_ reason: ServerInspectionReason, for machineId: String) {
        var draft = drafts[machineId] ?? InspectionIssueDraft()
        if draft.reasons.contains(reason) {
            draft.reasons.remove(reason)
        } else {
            draft.reasons.insert(reason)
        }
        if draft.reasons.isEmpty && draft.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drafts.removeValue(forKey: machineId)
        } else {
            drafts[machineId] = draft
        }
    }

    public func setMachineNote(_ note: String, for machineId: String) {
        var draft = drafts[machineId] ?? InspectionIssueDraft()
        draft.note = String(note.prefix(Self.maxNoteChars))
        drafts[machineId] = draft
    }

    public func setPanoramaPhoto(rawImageData: Data) {
        #if canImport(UIKit)
        guard let compressed = Self.compressStaticJPEG(rawImageData, maxBytes: Self.maxPhotoBytes, maxDimension: Self.maxPhotoDimension) else {
            errorState = APIError.local(code: "photo_compress_failed", message: "全景照片无法压缩到 420 KB 以内，请换一张静态照片。")
            return
        }
        panoramaPreviewData = compressed
        panoramaDataURL = "data:image/jpeg;base64,\(compressed.base64EncodedString())"
        errorState = nil
        #endif
    }

    public func clearPanoramaPhoto() {
        panoramaPreviewData = nil
        panoramaDataURL = nil
    }

    public func submitRound(store: AppStore) async {
        guard !selectedBuilding.isEmpty else {
            errorState = APIError.local(code: "building_required", message: "请先选择要巡检的宿舍楼。")
            return
        }
        guard canOperateSelectedBuilding(store: store) else {
            errorState = APIError.local(code: "forbidden", message: "当前账号仅可查看此楼栋巡检记录，无上报权限。", status: 403)
            return
        }
        let trimmedRoundNote = roundNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedRoundNote.count <= Self.maxNoteChars else {
            errorState = APIError.local(code: "note_too_long", message: "总备注不能超过 \(Self.maxNoteChars) 字。")
            return
        }

        struct ServerIssuePayload: Encodable, Sendable {
            let machineId: String
            let reasons: [String]
            let note: String
        }
        struct ServerRoundPayload: Encodable, Sendable {
            let dormBuilding: String
            let issues: [ServerIssuePayload]
            let note: String
            let photoData: String?
        }

        let issuePayloads: [ServerIssuePayload] = machines.compactMap { machine in
            guard let draft = drafts[machine.id], !draft.reasons.isEmpty else { return nil }
            return ServerIssuePayload(
                machineId: machine.id,
                reasons: draft.reasons.map(\.rawValue).sorted(),
                note: draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        let payload = ServerRoundPayload(
            dormBuilding: selectedBuilding,
            issues: issuePayloads,
            note: trimmedRoundNote,
            photoData: panoramaDataURL
        )

        do {
            let encoded = try WeShirtDateCoding.makeEncoder().encode(payload)
            guard encoded.count <= Self.maxTotalBodyBytes else {
                errorState = APIError.local(code: "too_large", message: "本次巡检提交超过 700 KB 上限，请精简备注或移除照片。")
                return
            }
        } catch {
            errorState = APIError.local(code: "encode_failed", message: error.localizedDescription)
            return
        }

        submitting = true
        errorState = nil
        feedbackMessage = nil
        defer { submitting = false }

        do {
            let _: GenericOKResponse = try await store.apiClient.sendJSON(
                method: .post,
                path: "/api/inspections",
                body: payload,
                options: RequestOptions(authMode: .bearer)
            )
            drafts.removeAll()
            roundNote = ""
            clearPanoramaPhoto()
            feedbackMessage = issuePayloads.isEmpty ? "已提交本轮巡检：全部机器正常。" : "已提交本轮巡检：登记 \(issuePayloads.count) 台异常机器。"
            await load(store: store, building: selectedBuilding)
        } catch let apiError as APIError {
            errorState = apiError
        } catch {
            errorState = APIError.local(code: "inspection_submit_failed", message: error.localizedDescription)
        }
    }

    public func fetchHistoryPhoto(store: AppStore, inspectionId: String) async {
        struct PhotoResponse: Decodable, Sendable { let photoData: String? }
        do {
            let resp: PhotoResponse = try await store.apiClient.sendJSON(
                method: .get,
                path: "/api/inspections/\(inspectionId)/photo",
                options: RequestOptions(authMode: .bearer, allow401RefreshRetry: true)
            )
            if let dataUrl = resp.photoData,
               let comma = dataUrl.firstIndex(of: ","),
               let decoded = Data(base64Encoded: String(dataUrl[dataUrl.index(after: comma)...])) {
                loadedHistoryPhoto = decoded
            }
        } catch let apiError as APIError {
            errorState = apiError
        } catch {
            errorState = APIError.local(code: "photo_fetch_failed", message: error.localizedDescription)
        }
    }

    #if canImport(UIKit)
    public static func compressStaticJPEG(_ rawData: Data, maxBytes: Int, maxDimension: CGFloat) -> Data? {
        guard let image = UIImage(data: rawData) else { return nil }
        let longest = max(image.size.width, image.size.height)
        let targetImage: UIImage
        if longest > maxDimension && longest > 0 {
            let scale = maxDimension / longest
            let newSize = CGSize(width: floor(image.size.width * scale), height: floor(image.size.height * scale))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            targetImage = UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        } else {
            targetImage = image
        }
        for quality in stride(from: 0.86, through: 0.30, by: -0.08) {
            if let jpeg = targetImage.jpegData(compressionQuality: quality), jpeg.count <= maxBytes {
                return jpeg
            }
        }
        return nil
    }
    #endif
}
