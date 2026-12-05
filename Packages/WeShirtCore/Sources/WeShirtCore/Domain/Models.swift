import Foundation

// MARK: - Theme Preferences (Shared between App & Widgets via App Group)

public enum WeShirtAppearance: String, Codable, CaseIterable, Hashable, Sendable {
    case system
    case light
    case dark

    public static func normalize(_ raw: String?) -> WeShirtAppearance {
        raw.flatMap(WeShirtAppearance.init(rawValue:)) ?? .system
    }
}

public enum WeShirtPalette: String, Codable, CaseIterable, Hashable, Sendable {
    case blue
    case green
    case purple
    case system

    public static func normalize(_ raw: String?) -> WeShirtPalette {
        if raw == "dynamic" { return .system }
        return raw.flatMap(WeShirtPalette.init(rawValue:)) ?? .blue
    }
}

// MARK: - Site & Building

public struct BuildingOption: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let enabled: Bool

    public init(code: String, name: String, enabled: Bool = true) {
        self.code = code
        self.name = name
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case code, name, enabled
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

public struct SiteConfig: Codable, Equatable, Sendable {
    public let name: String
    public let iconUrl: String?
    public let schoolLabel: String?
    public let buildings: [BuildingOption]
    public let publicBoardReadUrl: String?
    public let dingTalkJoinUrl: String?

    public init(
        name: String = "WeShirt",
        iconUrl: String? = nil,
        schoolLabel: String? = nil,
        buildings: [BuildingOption] = [],
        publicBoardReadUrl: String? = nil,
        dingTalkJoinUrl: String? = nil
    ) {
        self.name = name
        self.iconUrl = iconUrl
        self.schoolLabel = schoolLabel
        self.buildings = buildings
        self.publicBoardReadUrl = publicBoardReadUrl
        self.dingTalkJoinUrl = dingTalkJoinUrl
    }

    public var enabledBuildings: [BuildingOption] {
        buildings.filter(\.enabled)
    }

    public var dingTalkOrganizationInvite: URL? {
        guard let value = dingTalkJoinUrl, value.count <= 2048,
              let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "h5.dingtalk.com",
              components.port == nil || components.port == 443,
              components.user == nil, components.password == nil, components.fragment == nil,
              components.path == "/invite-page/index.html",
              let fields = components.queryItems,
              fields.allSatisfy({ ["corpId", "inviteCode", "dtaction", "org_name"].contains($0.name) }) else { return nil }
        let corporateIds = fields.filter { $0.name == "corpId" }
        let inviteCodes = fields.filter { $0.name == "inviteCode" }
        guard corporateIds.count == 1, inviteCodes.count == 1,
              corporateIds.first?.value?.range(of: "^ding[A-Za-z0-9_-]{8,100}$", options: .regularExpression) != nil,
              inviteCodes.first?.value?.range(of: "^[A-Za-z0-9_-]{4,128}$", options: .regularExpression) != nil else { return nil }
        return components.url
    }

    private enum CodingKeys: String, CodingKey {
        case name, iconUrl, schoolLabel, buildings, publicBoardReadUrl, dingTalkJoinUrl
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "WeShirt"
        iconUrl = try c.decodeIfPresent(String.self, forKey: .iconUrl)
        schoolLabel = try c.decodeIfPresent(String.self, forKey: .schoolLabel)
        buildings = try c.decodeIfPresent([BuildingOption].self, forKey: .buildings) ?? []
        publicBoardReadUrl = try c.decodeIfPresent(String.self, forKey: .publicBoardReadUrl)
        dingTalkJoinUrl = try? c.decodeIfPresent(String.self, forKey: .dingTalkJoinUrl)
    }
}

// MARK: - Machine & Board Snapshot

public enum MachineKind: String, Codable, Hashable, Sendable {
    case washer
    case dryer
    case other

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.lowercased() ?? "washer"
        self = MachineKind(rawValue: raw) ?? .other
    }
}

public enum MachineState: String, Codable, Hashable, Sendable {
    case idle
    case occupied
    case abnormal
    case faulty
    case unknown
    case pendingPickup = "pending_pickup"
    case awaitingPickup = "awaiting_pickup"

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.lowercased() ?? "unknown"
        self = MachineState(rawValue: raw) ?? .unknown
    }
}

public enum TimingSource: String, Codable, Hashable, Sendable {
    case upstream
    case userReport = "user_report"
    case none

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.lowercased() ?? "none"
        self = TimingSource(rawValue: raw) ?? .none
    }
}

public struct MachineCalibration: Codable, Equatable, Hashable, Sendable {
    public let offsetMinutes: Int
    public let autoEnabled: Bool
    public let learnedOffsetMinutes: Int
    public let effectiveOffsetMinutes: Int
    public let sampleCount: Int
    public let lastCalibratedAt: Date?

    public init(
        offsetMinutes: Int = 0,
        autoEnabled: Bool = false,
        learnedOffsetMinutes: Int = 0,
        effectiveOffsetMinutes: Int = 0,
        sampleCount: Int = 0,
        lastCalibratedAt: Date? = nil
    ) {
        self.offsetMinutes = offsetMinutes
        self.autoEnabled = autoEnabled
        self.learnedOffsetMinutes = learnedOffsetMinutes
        self.effectiveOffsetMinutes = effectiveOffsetMinutes
        self.sampleCount = sampleCount
        self.lastCalibratedAt = lastCalibratedAt
    }

    private enum CodingKeys: String, CodingKey {
        case offsetMinutes, autoEnabled, learnedOffsetMinutes, effectiveOffsetMinutes, sampleCount, lastCalibratedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        offsetMinutes = try c.decodeIfPresent(Int.self, forKey: .offsetMinutes) ?? 0
        autoEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoEnabled) ?? false
        learnedOffsetMinutes = try c.decodeIfPresent(Int.self, forKey: .learnedOffsetMinutes) ?? 0
        effectiveOffsetMinutes = try c.decodeIfPresent(Int.self, forKey: .effectiveOffsetMinutes) ?? 0
        sampleCount = try c.decodeIfPresent(Int.self, forKey: .sampleCount) ?? 0
        lastCalibratedAt = c.decodeFlexibleDateIfPresent(forKey: .lastCalibratedAt)
    }
}

public struct MachineHealth: Codable, Equatable, Hashable, Sendable {
    public let confirmedFault: Bool
    public let suspectedFault: Bool
    public let recovering: Bool
    public let stale: Bool
    public let label: String

    public init(
        confirmedFault: Bool = false,
        suspectedFault: Bool = false,
        recovering: Bool = false,
        stale: Bool = false,
        label: String = ""
    ) {
        self.confirmedFault = confirmedFault
        self.suspectedFault = suspectedFault
        self.recovering = recovering
        self.stale = stale
        self.label = label
    }

    private enum CodingKeys: String, CodingKey {
        case confirmedFault, suspectedFault, recovering, stale, label
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        confirmedFault = try c.decodeIfPresent(Bool.self, forKey: .confirmedFault) ?? false
        suspectedFault = try c.decodeIfPresent(Bool.self, forKey: .suspectedFault) ?? false
        recovering = try c.decodeIfPresent(Bool.self, forKey: .recovering) ?? false
        stale = try c.decodeIfPresent(Bool.self, forKey: .stale) ?? false
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
    }
}

public struct PublicOccupancyCare: Codable, Equatable, Hashable, Sendable {
    public let note: String
    public let useDisinfectant: Bool
    public let selfCleaned: Bool
    public let program: String?
    public let source: String?

    public init(
        note: String = "",
        useDisinfectant: Bool = false,
        selfCleaned: Bool = false,
        program: String? = nil,
        source: String? = nil
    ) {
        self.note = note
        self.useDisinfectant = useDisinfectant
        self.selfCleaned = selfCleaned
        self.program = program
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case note, useDisinfectant, selfCleaned, program, source
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        useDisinfectant = try c.decodeIfPresent(Bool.self, forKey: .useDisinfectant) ?? false
        selfCleaned = try c.decodeIfPresent(Bool.self, forKey: .selfCleaned) ?? false
        program = try c.decodeIfPresent(String.self, forKey: .program)
        source = try c.decodeIfPresent(String.self, forKey: .source)
    }
}

public struct PublicOccupancy: Codable, Equatable, Hashable, Sendable {
    public let userId: String
    public let suspectedUncollected: Bool
    public let care: PublicOccupancyCare?
    public let nick: String?
    public let avatar: String?
    public let avatarUrl: String?
    public let startMin: Int?

    public init(
        userId: String = "",
        suspectedUncollected: Bool = false,
        care: PublicOccupancyCare? = nil,
        nick: String? = nil,
        avatar: String? = nil,
        avatarUrl: String? = nil,
        startMin: Int? = nil
    ) {
        self.userId = userId
        self.suspectedUncollected = suspectedUncollected
        self.care = care
        self.nick = nick
        self.avatar = avatar
        self.avatarUrl = avatarUrl
        self.startMin = startMin
    }

    private enum CodingKeys: String, CodingKey {
        case userId, suspectedUncollected, care, nick, avatar, avatarUrl, startMin
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        suspectedUncollected = try c.decodeIfPresent(Bool.self, forKey: .suspectedUncollected) ?? false
        care = try c.decodeIfPresent(PublicOccupancyCare.self, forKey: .care)
        nick = try c.decodeIfPresent(String.self, forKey: .nick)
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        startMin = try c.decodeIfPresent(Int.self, forKey: .startMin)
    }
}

public struct MachineSnapshot: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let originalName: String
    public let remarkName: String
    public let slot: String
    public let kind: MachineKind
    public let dormBuilding: String
    public let floorCode: String
    public let floorName: String
    public var state: MachineState
    public let upstreamState: MachineState
    public var finishAt: Date?
    public let platformFinishAt: Date?
    public let leftMin: Int?
    public let timeSource: TimingSource
    public let timeObservedAt: Date?
    public let timeOffsetMinutes: Int
    public var timeStale: Bool
    public var estimated: Bool
    public var suspectedUncollected: Bool
    public let availabilitySource: String?
    public let registrationPending: Bool
    public let availabilityLabel: String?
    public let calibration: MachineCalibration?
    public let health: MachineHealth
    public var occupantId: String
    public var note: String
    public var useDisinfectant: Bool
    public var selfCleaned: Bool

    public var confirmedFault: Bool { health.confirmedFault }
    public var suspectedFault: Bool { health.suspectedFault }

    public init(
        id: String,
        displayName: String,
        originalName: String = "",
        remarkName: String = "",
        slot: String = "",
        kind: MachineKind = .washer,
        dormBuilding: String = "",
        floorCode: String = "",
        floorName: String = "",
        state: MachineState = .unknown,
        upstreamState: MachineState = .unknown,
        finishAt: Date? = nil,
        platformFinishAt: Date? = nil,
        leftMin: Int? = nil,
        timeSource: TimingSource = .none,
        timeObservedAt: Date? = nil,
        timeOffsetMinutes: Int = 0,
        timeStale: Bool = false,
        estimated: Bool = false,
        suspectedUncollected: Bool = false,
        availabilitySource: String? = nil,
        registrationPending: Bool = false,
        availabilityLabel: String? = nil,
        calibration: MachineCalibration? = nil,
        health: MachineHealth = MachineHealth(),
        confirmedFault: Bool? = nil,
        suspectedFault: Bool? = nil,
        occupantId: String = "",
        note: String = "",
        useDisinfectant: Bool = false,
        selfCleaned: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.originalName = originalName.isEmpty ? displayName : originalName
        self.remarkName = remarkName
        self.slot = slot
        self.kind = kind
        self.dormBuilding = dormBuilding
        self.floorCode = floorCode
        self.floorName = floorName
        self.state = state
        self.upstreamState = upstreamState
        self.finishAt = finishAt
        self.platformFinishAt = platformFinishAt
        self.leftMin = leftMin
        self.timeSource = timeSource
        self.timeObservedAt = timeObservedAt
        self.timeOffsetMinutes = timeOffsetMinutes
        self.timeStale = timeStale
        self.estimated = estimated
        self.suspectedUncollected = suspectedUncollected
        self.availabilitySource = availabilitySource
        self.registrationPending = registrationPending
        self.availabilityLabel = availabilityLabel
        self.calibration = calibration
        if confirmedFault != nil || suspectedFault != nil {
            self.health = MachineHealth(
                confirmedFault: confirmedFault ?? health.confirmedFault,
                suspectedFault: suspectedFault ?? health.suspectedFault,
                recovering: health.recovering,
                stale: health.stale,
                label: health.label
            )
        } else {
            self.health = health
        }
        self.occupantId = occupantId
        self.note = note
        self.useDisinfectant = useDisinfectant
        self.selfCleaned = selfCleaned
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, displayName, originalName, remarkName, slot, kind, dormBuilding
        case floorCode, floorName, state, upstreamState, finishAt, platformFinishAt, leftMin
        case timeSource, timeObservedAt, timeOffsetMinutes, timeStale, estimated
        case suspectedUncollected, availabilitySource, registrationPending, availabilityLabel
        case calibration, health, occupancy, occupantId, note, useDisinfectant, selfCleaned
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeFlexibleStringIfPresent(forKey: .id) ?? ""
        let rawName = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        let rawDisplay = try c.decodeIfPresent(String.self, forKey: .displayName)
        displayName = (rawDisplay?.isEmpty == false ? rawDisplay! : rawName)
        let rawOrig = try c.decodeIfPresent(String.self, forKey: .originalName)
        originalName = (rawOrig?.isEmpty == false ? rawOrig! : rawName)
        remarkName = try c.decodeIfPresent(String.self, forKey: .remarkName) ?? ""
        slot = c.decodeFlexibleStringIfPresent(forKey: .slot) ?? ""
        kind = try c.decodeIfPresent(MachineKind.self, forKey: .kind) ?? .washer
        dormBuilding = try c.decodeIfPresent(String.self, forKey: .dormBuilding) ?? ""
        floorCode = c.decodeFlexibleStringIfPresent(forKey: .floorCode) ?? ""
        floorName = try c.decodeIfPresent(String.self, forKey: .floorName) ?? ""
        state = try c.decodeIfPresent(MachineState.self, forKey: .state) ?? .unknown
        upstreamState = try c.decodeIfPresent(MachineState.self, forKey: .upstreamState) ?? state
        finishAt = c.decodeFlexibleDateIfPresent(forKey: .finishAt)
        platformFinishAt = c.decodeFlexibleDateIfPresent(forKey: .platformFinishAt)
        leftMin = try c.decodeIfPresent(Int.self, forKey: .leftMin)
        timeSource = try c.decodeIfPresent(TimingSource.self, forKey: .timeSource) ?? .none
        timeObservedAt = c.decodeFlexibleDateIfPresent(forKey: .timeObservedAt)
        timeOffsetMinutes = try c.decodeIfPresent(Int.self, forKey: .timeOffsetMinutes) ?? 0
        let decodedHealth = try c.decodeIfPresent(MachineHealth.self, forKey: .health) ?? MachineHealth()
        health = decodedHealth
        let regPending = try c.decodeIfPresent(Bool.self, forKey: .registrationPending) ?? false
        registrationPending = regPending
        let rawStale = try c.decodeIfPresent(Bool.self, forKey: .timeStale) ?? false
        timeStale = rawStale || regPending || decodedHealth.stale
        estimated = try c.decodeIfPresent(Bool.self, forKey: .estimated) ?? false
        availabilitySource = try c.decodeIfPresent(String.self, forKey: .availabilitySource)
        availabilityLabel = try c.decodeIfPresent(String.self, forKey: .availabilityLabel)
        calibration = try c.decodeIfPresent(MachineCalibration.self, forKey: .calibration)

        let occ = try c.decodeIfPresent(PublicOccupancy.self, forKey: .occupancy)
        let directSuspected = try c.decodeIfPresent(Bool.self, forKey: .suspectedUncollected) ?? false
        suspectedUncollected = directSuspected || (occ?.suspectedUncollected == true)
        occupantId = try c.decodeIfPresent(String.self, forKey: .occupantId) ?? occ?.userId ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? occ?.care?.note ?? ""
        useDisinfectant = (try c.decodeIfPresent(Bool.self, forKey: .useDisinfectant) ?? false) || (occ?.care?.useDisinfectant == true)
        selfCleaned = (try c.decodeIfPresent(Bool.self, forKey: .selfCleaned) ?? false) || (occ?.care?.selfCleaned == true)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(originalName, forKey: .originalName)
        try c.encode(remarkName, forKey: .remarkName)
        try c.encode(slot, forKey: .slot)
        try c.encode(kind, forKey: .kind)
        try c.encode(dormBuilding, forKey: .dormBuilding)
        try c.encode(floorCode, forKey: .floorCode)
        try c.encode(floorName, forKey: .floorName)
        try c.encode(state, forKey: .state)
        try c.encode(upstreamState, forKey: .upstreamState)
        try c.encodeIfPresent(finishAt, forKey: .finishAt)
        try c.encodeIfPresent(platformFinishAt, forKey: .platformFinishAt)
        try c.encodeIfPresent(leftMin, forKey: .leftMin)
        try c.encode(timeSource, forKey: .timeSource)
        try c.encodeIfPresent(timeObservedAt, forKey: .timeObservedAt)
        try c.encode(timeOffsetMinutes, forKey: .timeOffsetMinutes)
        try c.encode(timeStale, forKey: .timeStale)
        try c.encode(estimated, forKey: .estimated)
        try c.encode(suspectedUncollected, forKey: .suspectedUncollected)
        try c.encodeIfPresent(availabilitySource, forKey: .availabilitySource)
        try c.encode(registrationPending, forKey: .registrationPending)
        try c.encodeIfPresent(availabilityLabel, forKey: .availabilityLabel)
        try c.encodeIfPresent(calibration, forKey: .calibration)
        try c.encode(health, forKey: .health)
        try c.encode(occupantId, forKey: .occupantId)
        try c.encode(note, forKey: .note)
        try c.encode(useDisinfectant, forKey: .useDisinfectant)
        try c.encode(selfCleaned, forKey: .selfCleaned)
    }

    /// Applies public `/api/occupancy` metadata onto this machine snapshot.
    public func withPublicOccupancy(_ row: PublicOccupancy?) -> MachineSnapshot {
        var copy = self
        copy.note = row?.care?.note ?? ""
        copy.useDisinfectant = row?.care?.useDisinfectant == true
        copy.selfCleaned = row?.care?.selfCleaned == true
        copy.occupantId = row?.userId ?? ""
        copy.suspectedUncollected = (state == .idle) && (row?.suspectedUncollected == true)
        return copy
    }

    /// Clears public occupancy fields immediately on optimistic pickup (`occupancyReleased == true`).
    public func clearingOccupancy() -> MachineSnapshot {
        withPublicOccupancy(nil)
    }

    /// Returns ceiling remaining minutes against platform `now`, or `nil` when not determinable.
    public func remainingMinutes(now: Date) -> Int? {
        guard let finishAt else { return nil }
        let remaining = finishAt.timeIntervalSince(now)
        if remaining <= 0 { return 0 }
        return Int(ceil(remaining / 60.0))
    }

    /// User-facing status badge; zero countdown shows "即将完成", never auto-promotes to idle.
    public func statusBadge(now: Date) -> String {
        if suspectedUncollected || state == .pendingPickup || state == .awaitingPickup {
            return "疑似未取"
        }
        switch state {
        case .idle:
            return "空闲"
        case .occupied:
            if let finishAt, finishAt <= now {
                return "即将完成"
            }
            return "使用中"
        case .abnormal:
            return "待复核"
        case .faulty:
            return "暂不可用"
        case .unknown, .pendingPickup, .awaitingPickup:
            return "状态待更新"
        }
    }

    public static func stub(
        id: String,
        displayName: String = "1 号洗衣机",
        slot: String = "1",
        kind: MachineKind = .washer,
        dormBuilding: String = "guiyuan",
        state: MachineState = .idle,
        finishAt: Date? = nil,
        suspectedUncollected: Bool = false,
        confirmedFault: Bool = false,
        suspectedFault: Bool = false
    ) -> MachineSnapshot {
        MachineSnapshot(
            id: id,
            displayName: displayName,
            originalName: displayName,
            slot: slot,
            kind: kind,
            dormBuilding: dormBuilding,
            floorCode: "1",
            floorName: "1 楼",
            state: state,
            upstreamState: state,
            finishAt: finishAt,
            timeSource: finishAt != nil ? .upstream : .none,
            timeStale: false,
            estimated: false,
            suspectedUncollected: suspectedUncollected,
            registrationPending: false,
            confirmedFault: confirmedFault,
            suspectedFault: suspectedFault
        )
    }
}

public struct BoardFloor: Codable, Equatable, Sendable {
    public let code: String
    public let name: String
    public let machines: [MachineSnapshot]

    public init(code: String, name: String = "", machines: [MachineSnapshot]) {
        self.code = code
        self.name = name
        self.machines = machines
    }

    private enum CodingKeys: String, CodingKey {
        case code, name, machines
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = c.decodeFlexibleStringIfPresent(forKey: .code) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        machines = try c.decodeIfPresent([MachineSnapshot].self, forKey: .machines) ?? []
    }
}

public struct BoardFreshness: Codable, Equatable, Sendable {
    public let serverNow: Date?
    public let updatedAt: Date?
    public let ageSeconds: Double?
    public let stale: Bool
    public let syncFailed: Bool
    public let eventId: String?

    public init(
        serverNow: Date? = nil,
        updatedAt: Date? = nil,
        ageSeconds: Double? = nil,
        stale: Bool = false,
        syncFailed: Bool = false,
        eventId: String? = nil
    ) {
        self.serverNow = serverNow
        self.updatedAt = updatedAt
        self.ageSeconds = ageSeconds
        self.stale = stale
        self.syncFailed = syncFailed
        self.eventId = eventId
    }

    private enum CodingKeys: String, CodingKey {
        case serverNow, updatedAt, ageSeconds, stale, syncFailed, eventId
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverNow = c.decodeFlexibleDateIfPresent(forKey: .serverNow)
        updatedAt = c.decodeFlexibleDateIfPresent(forKey: .updatedAt)
        ageSeconds = try c.decodeIfPresent(Double.self, forKey: .ageSeconds)
        stale = try c.decodeIfPresent(Bool.self, forKey: .stale) ?? false
        syncFailed = try c.decodeIfPresent(Bool.self, forKey: .syncFailed) ?? false
        eventId = try c.decodeIfPresent(String.self, forKey: .eventId)
    }
}

public struct BoardSnapshot: Equatable, Sendable {
    public let dormBuilding: String
    public let buildingName: String
    public let machines: [MachineSnapshot]
    public let updatedAt: Date?
    public let serverNow: Date?
    public let clock: PlatformClock?
    public let freshness: BoardFreshness
    public let mapping: [String: String]
    public let warning: String?

    public init(
        dormBuilding: String,
        buildingName: String = "",
        machines: [MachineSnapshot],
        updatedAt: Date?,
        serverNow: Date? = nil,
        clock: PlatformClock? = nil,
        freshness: BoardFreshness = BoardFreshness(),
        mapping: [String: String] = [:],
        warning: String? = nil
    ) {
        self.dormBuilding = dormBuilding
        self.buildingName = buildingName
        self.machines = machines
        self.updatedAt = updatedAt
        self.serverNow = serverNow
        self.clock = clock
        self.freshness = freshness
        self.mapping = mapping
        self.warning = warning
    }

    /// Never rewinds the current building to an older snapshot.
    public static func preferLatest(
        incoming: BoardSnapshot,
        current: BoardSnapshot?
    ) -> BoardSnapshot {
        guard let current,
              current.dormBuilding == incoming.dormBuilding,
              let currentUpdated = current.updatedAt else {
            return incoming
        }
        if let incomingUpdated = incoming.updatedAt, incomingUpdated >= currentUpdated {
            return incoming
        }
        return BoardSnapshot(
            dormBuilding: current.dormBuilding,
            buildingName: current.buildingName.isEmpty ? incoming.buildingName : current.buildingName,
            machines: current.machines,
            updatedAt: current.updatedAt,
            serverNow: incoming.serverNow ?? current.serverNow,
            clock: incoming.clock ?? current.clock,
            freshness: incoming.freshness,
            mapping: current.mapping.isEmpty ? incoming.mapping : current.mapping,
            warning: incoming.warning ?? "暂时收到较旧快照，已保留本楼较新的状态；稍后自动刷新。"
        )
    }

    public func applyingOccupancy(_ occupancyMap: [String: PublicOccupancy]) -> BoardSnapshot {
        let updatedMachines = machines.map { machine in
            machine.withPublicOccupancy(occupancyMap[machine.id])
        }
        return BoardSnapshot(
            dormBuilding: dormBuilding,
            buildingName: buildingName,
            machines: updatedMachines,
            updatedAt: updatedAt,
            serverNow: serverNow,
            clock: clock,
            freshness: freshness,
            mapping: mapping,
            warning: warning
        )
    }
}

/// Wire envelope for `GET /api/machines?dorm=...`.
public struct MachinesAPIResponse: Codable, Sendable {
    public struct BoardPayload: Codable, Sendable {
        public let buildingId: String?
        public let buildingName: String?
        public let dormBuilding: String?
        public let updatedAt: Date?
        public let floors: [BoardFloor]?

        private enum CodingKeys: String, CodingKey {
            case buildingId, buildingName, dormBuilding, updatedAt, floors
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            buildingId = c.decodeFlexibleStringIfPresent(forKey: .buildingId)
            buildingName = try c.decodeIfPresent(String.self, forKey: .buildingName)
            dormBuilding = try c.decodeIfPresent(String.self, forKey: .dormBuilding)
            updatedAt = c.decodeFlexibleDateIfPresent(forKey: .updatedAt)
            floors = try c.decodeIfPresent([BoardFloor].self, forKey: .floors)
        }
    }

    public let board: BoardPayload?
    public let mapping: [String: String]?
    public let freshness: BoardFreshness?

    public func toBoardSnapshot(
        expectedBuilding: String,
        receivedUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) throws -> BoardSnapshot {
        guard let board,
              board.dormBuilding == expectedBuilding,
              let floors = board.floors else {
            throw APIError.local(code: "invalid_board", message: "楼栋数据不匹配，请重试", status: 502)
        }
        let fresh = freshness ?? BoardFreshness()
        let isStale = fresh.stale || fresh.syncFailed
        let updatedAt = board.updatedAt ?? fresh.updatedAt
        var flat: [MachineSnapshot] = []
        var seenIds = Set<String>()
        for floor in floors {
            for raw in floor.machines {
                if raw.id.isEmpty || !seenIds.insert(raw.id).inserted {
                    throw APIError.local(code: "invalid_board", message: "机器数据异常，请重试", status: 502)
                }
                let normalized = MachineSnapshot(
                    id: raw.id,
                    displayName: raw.displayName,
                    originalName: raw.originalName,
                    remarkName: raw.remarkName,
                    slot: raw.slot,
                    kind: raw.kind,
                    dormBuilding: raw.dormBuilding.isEmpty ? expectedBuilding : raw.dormBuilding,
                    floorCode: raw.floorCode.isEmpty ? floor.code : raw.floorCode,
                    floorName: raw.floorName.isEmpty ? (floor.name.isEmpty ? floor.code : floor.name) : raw.floorName,
                    state: raw.state,
                    upstreamState: raw.upstreamState,
                    finishAt: raw.finishAt,
                    platformFinishAt: raw.platformFinishAt,
                    leftMin: raw.leftMin,
                    timeSource: raw.timeSource,
                    timeObservedAt: raw.timeObservedAt ?? updatedAt,
                    timeOffsetMinutes: raw.timeOffsetMinutes,
                    timeStale: isStale || raw.timeStale,
                    estimated: raw.estimated,
                    suspectedUncollected: raw.suspectedUncollected,
                    availabilitySource: raw.availabilitySource,
                    registrationPending: raw.registrationPending,
                    availabilityLabel: raw.availabilityLabel,
                    calibration: raw.calibration,
                    health: raw.health,
                    occupantId: raw.occupantId,
                    note: raw.note,
                    useDisinfectant: raw.useDisinfectant,
                    selfCleaned: raw.selfCleaned
                )
                flat.append(normalized)
            }
        }
        let warning: String?
        if fresh.syncFailed {
            let eid = (fresh.eventId?.isEmpty == false) ? fresh.eventId! : APIError.generateClientEventId()
            warning = "最近一次设备数据同步未成功，当前显示上次成功的数据。\n状态码 503 · 事件 \(eid)"
        } else if fresh.stale {
            warning = "设备数据更新有延迟，请以机器现场为准。"
        } else {
            warning = nil
        }
        let clock = fresh.serverNow.map { PlatformClock(serverNow: $0, receivedUptime: receivedUptime) }
        return BoardSnapshot(
            dormBuilding: expectedBuilding,
            buildingName: board.buildingName ?? "",
            machines: flat,
            updatedAt: updatedAt,
            serverNow: fresh.serverNow,
            clock: clock,
            freshness: fresh,
            mapping: mapping ?? [:],
            warning: warning
        )
    }
}

// MARK: - Laundry Tasks

public struct LaundryTask: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let machineId: String
    public let machineName: String
    public let kind: MachineKind
    public let mode: String
    public let minutes: Int?
    public let program: String?
    public let note: String
    public let useDisinfectant: Bool
    public let selfCleaned: Bool
    public let timingSource: TimingSource
    public let estimated: Bool
    public let currentTask: Bool?
    public let machineState: MachineState
    public let timingObservedAt: Date?
    public let timeStale: Bool
    public let completionConfirmed: Bool
    public let platformFinishAt: Date?
    public let timeOffsetMinutes: Int
    public let registrationEndAt: Date?
    public let startAt: Date?
    public let createdAt: Date?
    public let archived: Bool
    public let archivedAt: Date?
    public let expiresAt: Date?
    public let expired: Bool
    public let endAt: Date?
    public let leftMin: Int?
    public let overdueMin: Int?
    public var done: Bool
    public let takenAt: Date?
    public var takeState: String
    public let userId: String?

    public init(
        id: String,
        machineId: String,
        machineName: String,
        kind: MachineKind = .washer,
        mode: String = "duration",
        minutes: Int? = nil,
        program: String? = nil,
        note: String = "",
        useDisinfectant: Bool = false,
        selfCleaned: Bool = false,
        timingSource: TimingSource = .userReport,
        estimated: Bool = false,
        currentTask: Bool? = nil,
        machineState: MachineState = .unknown,
        timingObservedAt: Date? = nil,
        timeStale: Bool = false,
        completionConfirmed: Bool = false,
        platformFinishAt: Date? = nil,
        timeOffsetMinutes: Int = 0,
        registrationEndAt: Date? = nil,
        startAt: Date? = nil,
        createdAt: Date? = nil,
        archived: Bool = false,
        archivedAt: Date? = nil,
        expiresAt: Date? = nil,
        expired: Bool = false,
        endAt: Date? = nil,
        leftMin: Int? = nil,
        overdueMin: Int? = nil,
        done: Bool = false,
        takenAt: Date? = nil,
        takeState: String = "waiting",
        userId: String? = nil
    ) {
        self.id = id
        self.machineId = machineId
        self.machineName = machineName
        self.kind = kind
        self.mode = mode
        self.minutes = minutes
        self.program = program
        self.note = note
        self.useDisinfectant = useDisinfectant
        self.selfCleaned = selfCleaned
        self.timingSource = timingSource
        self.estimated = estimated
        self.currentTask = currentTask
        self.machineState = machineState
        self.timingObservedAt = timingObservedAt
        self.timeStale = timeStale
        self.completionConfirmed = completionConfirmed
        self.platformFinishAt = platformFinishAt
        self.timeOffsetMinutes = timeOffsetMinutes
        self.registrationEndAt = registrationEndAt
        self.startAt = startAt
        self.createdAt = createdAt
        self.archived = archived
        self.archivedAt = archivedAt
        self.expiresAt = expiresAt
        self.expired = expired
        self.endAt = endAt
        self.leftMin = leftMin
        self.overdueMin = overdueMin
        self.done = done
        self.takenAt = takenAt
        self.takeState = takeState
        self.userId = userId
    }

    private enum CodingKeys: String, CodingKey {
        case id, machineId, machineName, kind, mode, minutes, program, note
        case useDisinfectant, selfCleaned, timingSource, estimated, currentTask
        case machineState, timingObservedAt, timeStale, completionConfirmed
        case platformFinishAt, timeOffsetMinutes, registrationEndAt, startAt
        case createdAt, archived, archivedAt, expiresAt, expired, endAt
        case leftMin, overdueMin, done, takenAt, takeState, userId
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        machineId = try c.decodeIfPresent(String.self, forKey: .machineId) ?? ""
        machineName = try c.decodeIfPresent(String.self, forKey: .machineName) ?? ""
        kind = try c.decodeIfPresent(MachineKind.self, forKey: .kind) ?? .washer
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? ""
        minutes = try c.decodeIfPresent(Int.self, forKey: .minutes)
        program = try c.decodeIfPresent(String.self, forKey: .program)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        useDisinfectant = try c.decodeIfPresent(Bool.self, forKey: .useDisinfectant) ?? false
        selfCleaned = try c.decodeIfPresent(Bool.self, forKey: .selfCleaned) ?? false
        timingSource = try c.decodeIfPresent(TimingSource.self, forKey: .timingSource) ?? .userReport
        estimated = try c.decodeIfPresent(Bool.self, forKey: .estimated) ?? false
        currentTask = try c.decodeIfPresent(Bool.self, forKey: .currentTask)
        machineState = try c.decodeIfPresent(MachineState.self, forKey: .machineState) ?? .unknown
        timingObservedAt = try c.decodeIfPresent(Date.self, forKey: .timingObservedAt)
        timeStale = try c.decodeIfPresent(Bool.self, forKey: .timeStale) ?? false
        completionConfirmed = try c.decodeIfPresent(Bool.self, forKey: .completionConfirmed) ?? false
        platformFinishAt = try c.decodeIfPresent(Date.self, forKey: .platformFinishAt)
        timeOffsetMinutes = try c.decodeIfPresent(Int.self, forKey: .timeOffsetMinutes) ?? 0
        registrationEndAt = try c.decodeIfPresent(Date.self, forKey: .registrationEndAt)
        startAt = try c.decodeIfPresent(Date.self, forKey: .startAt)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        archivedAt = try c.decodeIfPresent(Date.self, forKey: .archivedAt)
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        expired = try c.decodeIfPresent(Bool.self, forKey: .expired) ?? false
        endAt = try c.decodeIfPresent(Date.self, forKey: .endAt)
        leftMin = try c.decodeIfPresent(Int.self, forKey: .leftMin)
        overdueMin = try c.decodeIfPresent(Int.self, forKey: .overdueMin)
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        takenAt = try c.decodeIfPresent(Date.self, forKey: .takenAt)
        takeState = try c.decodeIfPresent(String.self, forKey: .takeState) ?? ""
        userId = try c.decodeIfPresent(String.self, forKey: .userId)
    }
}

public struct TaskRetentionPolicy: Codable, Equatable, Sendable {
    public let archiveHours: Int
    public let deleteHours: Int
    public let basis: String

    public init(archiveHours: Int = 72, deleteHours: Int = 336, basis: String = "createdAt") {
        self.archiveHours = archiveHours
        self.deleteHours = deleteHours
        self.basis = basis
    }
}

public struct TasksResponse: Codable, Equatable, Sendable {
    public let serverNow: Date?
    public let tasks: [LaundryTask]
    public let activeTasks: [LaundryTask]?
    public let history: [LaundryTask]?
    public let retention: TaskRetentionPolicy?

    private enum CodingKeys: String, CodingKey {
        case serverNow, tasks, activeTasks, history, retention
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverNow = c.decodeFlexibleDateIfPresent(forKey: .serverNow)
        tasks = try c.decodeIfPresent([LaundryTask].self, forKey: .tasks) ?? []
        activeTasks = try c.decodeIfPresent([LaundryTask].self, forKey: .activeTasks)
        history = try c.decodeIfPresent([LaundryTask].self, forKey: .history)
        retention = try c.decodeIfPresent(TaskRetentionPolicy.self, forKey: .retention)
    }
}

public struct TakeTaskResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let task: LaundryTask?
    public let occupancyReleased: Bool

    private enum CodingKeys: String, CodingKey {
        case ok, task, occupancyReleased
    }

    public init(ok: Bool, task: LaundryTask?, occupancyReleased: Bool) {
        self.ok = ok
        self.task = task
        self.occupancyReleased = occupancyReleased
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        task = try c.decodeIfPresent(LaundryTask.self, forKey: .task)
        occupancyReleased = try c.decodeIfPresent(Bool.self, forKey: .occupancyReleased) ?? false
    }
}

public struct DeleteTaskResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let occupancyReleased: Bool

    private enum CodingKeys: String, CodingKey {
        case ok, occupancyReleased
    }

    public init(ok: Bool, occupancyReleased: Bool = false) {
        self.ok = ok
        self.occupancyReleased = occupancyReleased
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        occupancyReleased = try c.decodeIfPresent(Bool.self, forKey: .occupancyReleased) ?? false
    }
}

// MARK: - User Profile, Queue, Favorites & Announcements

public struct UserProfile: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let nick: String
    public let avatar: String
    public let avatarUrl: String
    public let createdAt: Date?
    public let dingBound: Bool
    public let dingUserId: String
    public let dingNick: String
    public let mobile: String
    public let notifyOn: Bool
    public let notifyLeadMin: Int
    public let dormBuilding: String
    public let dormChangesRemaining: Int
    public let role: String

    public init(
        id: String,
        nick: String = "未设置昵称",
        avatar: String = "",
        avatarUrl: String = "",
        createdAt: Date? = nil,
        dingBound: Bool = false,
        dingUserId: String = "",
        dingNick: String = "",
        mobile: String = "",
        notifyOn: Bool = true,
        notifyLeadMin: Int = 0,
        dormBuilding: String = "",
        dormChangesRemaining: Int = 1,
        role: String = "user"
    ) {
        self.id = id
        self.nick = nick
        self.avatar = avatar
        self.avatarUrl = avatarUrl
        self.createdAt = createdAt
        self.dingBound = dingBound
        self.dingUserId = dingUserId
        self.dingNick = dingNick
        self.mobile = mobile
        self.notifyOn = notifyOn
        self.notifyLeadMin = notifyLeadMin
        self.dormBuilding = dormBuilding
        self.dormChangesRemaining = dormChangesRemaining
        self.role = role
    }

    private enum CodingKeys: String, CodingKey {
        case id, nick, avatar, avatarUrl, createdAt, dingBound, dingUserId
        case dingNick, mobile, notifyOn, notifyLeadMin, dormBuilding, dormChangesRemaining, role
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        nick = try c.decodeIfPresent(String.self, forKey: .nick) ?? "未设置昵称"
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar) ?? ""
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        dingBound = try c.decodeIfPresent(Bool.self, forKey: .dingBound) ?? false
        dingUserId = try c.decodeIfPresent(String.self, forKey: .dingUserId) ?? ""
        dingNick = try c.decodeIfPresent(String.self, forKey: .dingNick) ?? ""
        mobile = try c.decodeIfPresent(String.self, forKey: .mobile) ?? ""
        notifyOn = try c.decodeIfPresent(Bool.self, forKey: .notifyOn) ?? true
        notifyLeadMin = try c.decodeIfPresent(Int.self, forKey: .notifyLeadMin) ?? 0
        dormBuilding = try c.decodeIfPresent(String.self, forKey: .dormBuilding) ?? ""
        dormChangesRemaining = try c.decodeIfPresent(Int.self, forKey: .dormChangesRemaining) ?? 1
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? "user"
    }
}

public struct QueueEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let machineId: String
    public let nick: String
    public let avatar: String
    public let at: Date?
    public let position: Int
    public let mine: Bool
    public let durationMin: Int
    public let startAt: Date?
    public let eta: Date?
    public let endAt: Date?
    public let waitMin: Int
    public let estimated: Bool
    public let uncertain: Bool

    private enum CodingKeys: String, CodingKey {
        case id, machineId, nick, avatar, at, position, mine
        case durationMin, startAt, eta, endAt, waitMin, estimated, uncertain
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        machineId = try c.decodeIfPresent(String.self, forKey: .machineId) ?? ""
        nick = try c.decodeIfPresent(String.self, forKey: .nick) ?? ""
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar) ?? ""
        at = try c.decodeIfPresent(Date.self, forKey: .at)
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
        mine = try c.decodeIfPresent(Bool.self, forKey: .mine) ?? false
        durationMin = try c.decodeIfPresent(Int.self, forKey: .durationMin) ?? 30
        startAt = try c.decodeIfPresent(Date.self, forKey: .startAt)
        eta = try c.decodeIfPresent(Date.self, forKey: .eta)
        endAt = try c.decodeIfPresent(Date.self, forKey: .endAt)
        waitMin = try c.decodeIfPresent(Int.self, forKey: .waitMin) ?? 0
        estimated = try c.decodeIfPresent(Bool.self, forKey: .estimated) ?? false
        uncertain = try c.decodeIfPresent(Bool.self, forKey: .uncertain) ?? false
    }
}

public struct QueueNotice: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let text: String
    public let machineName: String
    public let active: Bool
    public let readAt: Date?
    public let at: Date?

    private enum CodingKeys: String, CodingKey {
        case id, title, text, machineName, active, readAt, at
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "预约提醒"
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        machineName = try c.decodeIfPresent(String.self, forKey: .machineName) ?? ""
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
        readAt = try c.decodeIfPresent(Date.self, forKey: .readAt)
        at = try c.decodeIfPresent(Date.self, forKey: .at)
    }
}

public struct FavoriteTimeWindow: Codable, Equatable, Hashable, Sendable {
    public var start: String
    public var end: String
    public var days: [Int]

    public init(start: String = "19:00", end: String = "22:00", days: [Int] = [1, 2, 3, 4, 5, 6, 7]) {
        self.start = start
        self.end = end
        self.days = days
    }
}

public struct LaundryPreferences: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var favorites: [String]
    public var timeWindows: [FavoriteTimeWindow]

    public init(enabled: Bool = false, favorites: [String] = [], timeWindows: [FavoriteTimeWindow] = []) {
        self.enabled = enabled
        self.favorites = favorites
        self.timeWindows = timeWindows
    }
}

public struct AnnouncementItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let version: String
    public let title: String
    public let markdown: String
    public let updatedAt: Date?

    public init(id: String, version: String, title: String, markdown: String, updatedAt: Date? = nil) {
        self.id = id
        self.version = version
        self.title = title
        self.markdown = markdown
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, version, title, markdown, content, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        if let vStr = try? c.decode(String.self, forKey: .version) {
            version = vStr
        } else if let vInt = try? c.decode(Int.self, forKey: .version) {
            version = String(vInt)
        } else {
            version = "1"
        }
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "公告"
        let md = try c.decodeIfPresent(String.self, forKey: .markdown)
        let content = try c.decodeIfPresent(String.self, forKey: .content)
        markdown = (md?.isEmpty == false ? md! : content) ?? ""
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(version, forKey: .version)
        try c.encode(title, forKey: .title)
        try c.encode(markdown, forKey: .markdown)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
}

public struct UserAnnouncementSettings: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let dismissed: [String: String]

    public init(enabled: Bool = true, dismissed: [String: String] = [:]) {
        self.enabled = enabled
        self.dismissed = dismissed
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, dismissed
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        if let rawDict = try? c.decodeIfPresent([String: JSONValue].self, forKey: .dismissed) {
            var mapped: [String: String] = [:]
            for (k, v) in rawDict {
                if let s = v.stringValue { mapped[k] = s }
                else if let i = v.intValue { mapped[k] = String(i) }
            }
            dismissed = mapped
        } else {
            dismissed = [:]
        }
    }
}

// MARK: - Channels & Community Messages

public struct ChannelSummary: Codable, Equatable, Hashable, Sendable {
    public let messageId: String
    public let nick: String
    public let text: String
    public let kind: String
    public let at: String

    public var preview: String {
        let body: String
        switch kind {
        case "image": body = "[图片]"
        case "video": body = "[视频]"
        default: body = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nick.isEmpty ? body : "\(nick):\(body)"
    }
}

public struct ChannelPermissions: Codable, Equatable, Hashable, Sendable {
    public let canMentionAll: Bool
    public let canAnnounce: Bool
    public let canManageAvatar: Bool

    public init(canMentionAll: Bool = false, canAnnounce: Bool = false, canManageAvatar: Bool = false) {
        self.canMentionAll = canMentionAll
        self.canAnnounce = canAnnounce
        self.canManageAvatar = canManageAvatar
    }
}

public struct ChannelInfo: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let avatarData: String
    public let permissions: ChannelPermissions
    public let summary: ChannelSummary?
    public let unreadCount: Int

    private enum CodingKeys: String, CodingKey {
        case code, name, avatarData, permissions, summary, unreadCount
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        avatarData = try c.decodeIfPresent(String.self, forKey: .avatarData) ?? ""
        permissions = try c.decodeIfPresent(ChannelPermissions.self, forKey: .permissions) ?? ChannelPermissions()
        summary = try c.decodeIfPresent(ChannelSummary.self, forKey: .summary)
        unreadCount = max(0, try c.decodeIfPresent(Int.self, forKey: .unreadCount) ?? 0)
    }
}

public struct MessageReply: Codable, Equatable, Hashable, Sendable {
    public let id: String?
    public let nick: String
    public let text: String
}

public struct MessageMedia: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let kind: String
    public let mime: String?
    public let size: Int?
}

public struct MessagePermissions: Codable, Equatable, Hashable, Sendable {
    public let canDelete: Bool
    public let canPin: Bool
    public let canMute: Bool

    public init(canDelete: Bool = false, canPin: Bool = false, canMute: Bool = false) {
        self.canDelete = canDelete
        self.canPin = canPin
        self.canMute = canMute
    }
}

public struct ChannelMessage: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let nick: String
    public let text: String
    public let avatarUrl: String
    public let authorBuildingName: String
    public let identityLabel: String
    public let mentionRef: String
    public let mine: Bool
    public let pinned: Bool
    public let mentionedMe: Bool
    public let reply: MessageReply?
    public let media: MessageMedia?
    public let permissions: MessagePermissions
    public let type: String
    public let at: Date?

    public var isAnnouncement: Bool { type == "announcement" }

    private enum CodingKeys: String, CodingKey {
        case id, nick, text, avatarUrl, authorBuildingName, identity
        case mentionRef, mine, pinned, mentionedMe, reply, media, permissions, type, at
    }

    private struct IdentityObj: Codable { let label: String? }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        nick = try c.decodeIfPresent(String.self, forKey: .nick) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl) ?? ""
        authorBuildingName = try c.decodeIfPresent(String.self, forKey: .authorBuildingName) ?? ""
        identityLabel = (try c.decodeIfPresent(IdentityObj.self, forKey: .identity))?.label ?? ""
        mentionRef = try c.decodeIfPresent(String.self, forKey: .mentionRef) ?? ""
        mine = try c.decodeIfPresent(Bool.self, forKey: .mine) ?? false
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        mentionedMe = try c.decodeIfPresent(Bool.self, forKey: .mentionedMe) ?? false
        reply = try c.decodeIfPresent(MessageReply.self, forKey: .reply)
        media = try c.decodeIfPresent(MessageMedia.self, forKey: .media)
        permissions = try c.decodeIfPresent(MessagePermissions.self, forKey: .permissions) ?? MessagePermissions()
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "message"
        at = try c.decodeIfPresent(Date.self, forKey: .at)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(nick, forKey: .nick)
        try c.encode(text, forKey: .text)
        try c.encode(avatarUrl, forKey: .avatarUrl)
        try c.encode(authorBuildingName, forKey: .authorBuildingName)
        try c.encode(IdentityObj(label: identityLabel), forKey: .identity)
        try c.encode(mentionRef, forKey: .mentionRef)
        try c.encode(mine, forKey: .mine)
        try c.encode(pinned, forKey: .pinned)
        try c.encode(mentionedMe, forKey: .mentionedMe)
        try c.encodeIfPresent(reply, forKey: .reply)
        try c.encodeIfPresent(media, forKey: .media)
        try c.encode(permissions, forKey: .permissions)
        try c.encode(type, forKey: .type)
        try c.encodeIfPresent(at, forKey: .at)
    }
}

public struct MessagePagination: Codable, Equatable, Sendable {
    public let page: Int
    public let limit: Int
    public let hasMore: Bool
    public let total: Int?
}

public struct MessagesPageResponse: Codable, Equatable, Sendable {
    public struct MuteState: Codable, Equatable, Sendable {
        public let active: Bool
        public let until: Date?
    }
    public let messages: [ChannelMessage]
    public let pagination: MessagePagination?
    public let mute: MuteState?
}

public struct ChannelNotice: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let channel: String
    public let machineId: String?
    public let messageId: String?
    public let url: String?
    public let readAt: Date?
    public let text: String?
}

public struct ChannelParticipant: Codable, Equatable, Hashable, Sendable {
    public let ref: String
    public let nick: String
    public let avatarUrl: String?
}

// MARK: - Social, Friends & Pickup

public struct PeerSummary: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let nick: String
    public let avatarUrl: String?
}

public struct FriendItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let nick: String
    public let avatarUrl: String?
    public let blocked: Bool

    private enum CodingKeys: String, CodingKey {
        case id, nick, avatarUrl, blocked
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        nick = try c.decodeIfPresent(String.self, forKey: .nick) ?? "朋友"
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        blocked = try c.decodeIfPresent(Bool.self, forKey: .blocked) ?? false
    }
}

public struct PrivateChatMessage: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let sender: String
    public let text: String
    public let at: Date?
}

public struct ClothingThread: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let state: String
    public let incoming: Bool
    public let requestText: String
    public let lastMessage: String?
    public let peer: PeerSummary?
    public let messages: [PrivateChatMessage]?
}

public struct PickupTaskSummary: Codable, Equatable, Hashable, Sendable {
    public let id: String?
    public let machineId: String?
    public let machineName: String
    public let done: Bool
    public let unavailable: Bool
    public let completionConfirmed: Bool
    public let endAt: Date?

    private enum CodingKeys: String, CodingKey {
        case id, machineId, machineName, done, unavailable, completionConfirmed, endAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        machineId = try c.decodeIfPresent(String.self, forKey: .machineId)
        machineName = try c.decodeIfPresent(String.self, forKey: .machineName) ?? "朋友的洗衣任务"
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        unavailable = try c.decodeIfPresent(Bool.self, forKey: .unavailable) ?? false
        completionConfirmed = try c.decodeIfPresent(Bool.self, forKey: .completionConfirmed) ?? false
        endAt = try c.decodeIfPresent(Date.self, forKey: .endAt)
    }
}

public struct PickupRequest: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let state: String
    public let peer: PeerSummary?
    public let task: PickupTaskSummary?
    public let createdAt: Date?
}

public struct SocialDashboard: Codable, Equatable, Sendable {
    public let friends: [FriendItem]
    public let threads: [ClothingThread]
}

public struct PickupsResponse: Codable, Equatable, Sendable {
    public let serverNow: Date?
    public let received: [PickupRequest]
    public let sent: [PickupRequest]
}

public struct InviteTicketResponse: Codable, Equatable, Sendable {
    public let ticket: String
    public let kind: String?
    public let expiresAt: Date?
    public let url: String?
}

public struct InvitePreviewResponse: Codable, Equatable, Sendable {
    public let kind: String
    public let nick: String
    public let expiresAt: Date?
}

// MARK: - AI Assistant & MCP

public struct AssistantUsage: Codable, Equatable, Sendable {
    public let day: String?
    public let used: Int?
    public let dailyLimit: Int?
    public let minuteLimit: Int?
}

public struct AssistantLimits: Codable, Equatable, Sendable {
    public let input: Int?
    public let history: Int?
    public let retentionDays: Int?
    public let context: Int?
    public let minuteHardLimit: Int?
}

public struct AssistantStatus: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let ready: Bool
    public let imageInputReady: Bool
    public let voiceRecognitionReady: Bool
    public let deepThinkingAvailable: Bool
    public let blockedUntil: Date?
    public let dormBuilding: String
    public let buildingName: String?
    public let usage: AssistantUsage?
    public let limits: AssistantLimits?
    public let mcpEnabled: Bool
    public let memoryEnabled: Bool

    private enum CodingKeys: String, CodingKey {
        case enabled, ready, imageInputReady, voiceRecognitionReady, deepThinkingAvailable
        case blockedUntil, dormBuilding, buildingName, usage, limits, mcpEnabled, memoryEnabled
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        ready = try c.decodeIfPresent(Bool.self, forKey: .ready) ?? false
        imageInputReady = try c.decodeIfPresent(Bool.self, forKey: .imageInputReady) ?? false
        voiceRecognitionReady = try c.decodeIfPresent(Bool.self, forKey: .voiceRecognitionReady) ?? false
        deepThinkingAvailable = try c.decodeIfPresent(Bool.self, forKey: .deepThinkingAvailable) ?? false
        blockedUntil = try c.decodeIfPresent(Date.self, forKey: .blockedUntil)
        dormBuilding = try c.decodeIfPresent(String.self, forKey: .dormBuilding) ?? ""
        buildingName = try c.decodeIfPresent(String.self, forKey: .buildingName)
        usage = try c.decodeIfPresent(AssistantUsage.self, forKey: .usage)
        limits = try c.decodeIfPresent(AssistantLimits.self, forKey: .limits)
        mcpEnabled = try c.decodeIfPresent(Bool.self, forKey: .mcpEnabled) ?? false
        memoryEnabled = try c.decodeIfPresent(Bool.self, forKey: .memoryEnabled) ?? false
    }
}

public struct AssistantChatMessage: Codable, Equatable, Hashable, Sendable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct AssistantContextInfo: Codable, Equatable, Sendable {
    public let compressed: Bool
    public let removed: Int?
    public let estimatedTokensUpperBound: Int?
    public let contextLimit: Int?
}

public struct AssistantChatResult: Codable, Equatable, Sendable {
    public let reply: String
    public let messages: [AssistantChatMessage]
    public let context: AssistantContextInfo?
}

public struct AssistantHabits: Codable, Equatable, Sendable {
    public let count: Int
    public let commonHours: [Int]
}

public struct AssistantMemory: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let note: String
    public let since: Date?
    public let habits: AssistantHabits?
}

public struct MCPTokenStatus: Codable, Equatable, Sendable {
    public let issued: Bool
    public let resetsRemaining: Int
}

public struct MCPTokenIssued: Codable, Equatable, Sendable {
    public let token: String
    public let issued: Bool
    public let resetsRemaining: Int
}

// MARK: - Mobile Config, Widget Snapshot & iOS Update Manifest

public struct MobileAuthConfig: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let provider: String
    public let authCodeType: String?
    public let reason: String?
    public let accessTokenTtlSeconds: Int
    public let refreshTokenTtlSeconds: Int

    private enum CodingKeys: String, CodingKey {
        case enabled, provider, authCodeType, reason, accessTokenTtlSeconds, refreshTokenTtlSeconds
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? "dingtalk"
        authCodeType = try c.decodeIfPresent(String.self, forKey: .authCodeType)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        accessTokenTtlSeconds = try c.decodeIfPresent(Int.self, forKey: .accessTokenTtlSeconds) ?? 900
        refreshTokenTtlSeconds = try c.decodeIfPresent(Int.self, forKey: .refreshTokenTtlSeconds) ?? 2_592_000
    }
}

public struct MobilePushConfig: Codable, Equatable, Sendable {
    public let registrationEnabled: Bool
    public let providers: [String]

    private enum CodingKeys: String, CodingKey {
        case registrationEnabled, providers
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        registrationEnabled = try c.decodeIfPresent(Bool.self, forKey: .registrationEnabled) ?? false
        providers = try c.decodeIfPresent([String].self, forKey: .providers) ?? []
    }
}

public struct MobileRealtimeConfig: Codable, Equatable, Sendable {
    public let transport: String
    public let minRefreshIntervalSeconds: Int

    private enum CodingKeys: String, CodingKey {
        case transport, minRefreshIntervalSeconds
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        transport = try c.decodeIfPresent(String.self, forKey: .transport) ?? "http"
        minRefreshIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .minRefreshIntervalSeconds) ?? 30
    }
}

public struct MobileWidgetConfig: Codable, Equatable, Sendable {
    public let enabled: Bool

    private enum CodingKeys: String, CodingKey { case enabled }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

public struct MobileIOSPlatformConfig: Codable, Equatable, Sendable {
    public let bundleId: String
    public let authEnabled: Bool
    public let pushProviders: [String]
    public let liveActivityEnabled: Bool

    private enum CodingKeys: String, CodingKey {
        case bundleId, authEnabled, pushProviders, liveActivityEnabled
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleId = try c.decodeIfPresent(String.self, forKey: .bundleId) ?? "com.laoke.weshirt"
        authEnabled = try c.decodeIfPresent(Bool.self, forKey: .authEnabled) ?? false
        pushProviders = try c.decodeIfPresent([String].self, forKey: .pushProviders) ?? []
        liveActivityEnabled = try c.decodeIfPresent(Bool.self, forKey: .liveActivityEnabled) ?? false
    }
}

public struct MobileConfig: Codable, Equatable, Sendable {
    public struct Platforms: Codable, Equatable, Sendable {
        public let ios: MobileIOSPlatformConfig?
    }
    public let protocolVersion: Int
    public let packageName: String
    public let auth: MobileAuthConfig
    public let push: MobilePushConfig
    public let realtime: MobileRealtimeConfig
    public let widget: MobileWidgetConfig
    public let platforms: Platforms?
}

public struct MobileWidgetSnapshotTask: Codable, Equatable, Sendable {
    public let id: String
    public let machineId: String
    public let machineName: String?
    public let kind: MachineKind
    public let status: String
    public let startAt: Date?
    public let finishAt: Date?
    public let completionConfirmed: Bool?
    public let timingSource: TimingSource?
    public let timeOffsetMinutes: Int?
    public let takeState: String?
}

public struct MobileWidgetSnapshotResponse: Codable, Equatable, Sendable {
    public let generatedAt: Date?
    public let serverNow: Date?
    public let dormBuilding: String?
    public let tasks: [MobileWidgetSnapshotTask]
    public let nextRefreshAfterSeconds: Int?
}

public struct IOSUpdateManifest: Codable, Equatable, Sendable {
    public let version: String
    public let build: Int
    public let minOs: String?
    public let testflightUrl: String?
    public let notes: String?
    public let publishedAt: Date?

    public func isNewer(thanBuild currentBuild: Int) -> Bool {
        build > currentBuild
    }
}

public struct TestNotificationResponse: Codable, Equatable, Sendable {
    public let accepted: Bool
    public let provider: String?
    public let message: String?
    public let hint: String?

    public var userDisplayMessage: String {
        if accepted {
            let label: String
            switch provider {
            case "apns": label = "APNs"
            case "fcm": label = "FCM"
            case "upush": label = "U-Push"
            default: label = "推送服务商"
            }
            return "\(label) 已接受本机测试请求，请检查系统通知；这不代表手机已送达。"
        }
        return message ?? hint ?? "本机推送尚未接受，请检查通知权限和设备注册状态后重试。"
    }
}

// MARK: - Admin Access & Feedback

public enum MachineFeedbackType: String, Codable, CaseIterable, Sendable {
    case name
    case location
    case state
    case other

    public var label: String {
        switch self {
        case .name: return "名称"
        case .location: return "机位"
        case .state: return "状态"
        case .other: return "其他"
        }
    }
}

public struct AdminSessionResponse: Codable, Equatable, Sendable {
    public let ok: Bool?
    public let session: String?
    public let expAt: Date?
    public let ttlMs: Int?
    public let kind: String?
    public let role: String?
}

public struct AdminAccessCode: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let note: String?
    public let preview: String?
    public let createdAt: Date?
    public let expiresAt: Date?
    public let revoked: Bool?
}

public struct AdminAccessCodeCreated: Codable, Equatable, Sendable {
    public let ok: Bool
    public let code: String
    public let record: AdminAccessCode?
}
