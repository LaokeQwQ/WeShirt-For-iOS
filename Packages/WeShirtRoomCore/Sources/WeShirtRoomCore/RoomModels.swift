import Foundation

/// Public, credential-free projection of a machine into the native 3D room.
public struct RoomMachine: Equatable, Hashable, Codable, Sendable {
    public let id: String
    public let slot: String
    public let label: String
    public let state: RoomMachineState
    public let finishAtMs: Int64?
    public let kind: String
    public let queueCount: Int

    public init(
        id: String,
        slot: String,
        label: String,
        state: RoomMachineState,
        finishAtMs: Int64? = nil,
        kind: String = "washer",
        queueCount: Int = 0
    ) {
        self.id = id
        self.slot = slot
        self.label = label
        self.state = state
        self.finishAtMs = finishAtMs
        self.kind = kind
        self.queueCount = queueCount
    }

    public var isDryer: Bool {
        kind.lowercased() == "dryer"
    }
}

public enum RoomFacilityKind: String, CaseIterable, Hashable, Codable, Sendable {
    case boiler
    case washerNotice
    case dryerNotice
}

public enum RoomSceneKind: String, CaseIterable, Hashable, Codable, Sendable {
    case guiyuan
    case liuyuan

    public static func forBuilding(_ code: String) -> RoomSceneKind? {
        switch code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "guiyuan": return .guiyuan
        case "liuyuan": return .liuyuan
        default: return nil
        }
    }

    public var isPreviewOnly: Bool {
        self == .liuyuan
    }
}

public enum RoomMachineState: String, CaseIterable, Hashable, Codable, Sendable {
    case idle
    case running
    case finishing
    case review
    case awaitingPickup
    case fault
    case unknown
}

public enum RoomPerformanceMode: String, CaseIterable, Hashable, Codable, Sendable {
    case auto
    case battery
    case smooth
    case high
}

public enum RoomThermalLevel: Int, CaseIterable, Hashable, Codable, Sendable, Comparable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    public static func < (lhs: RoomThermalLevel, rhs: RoomThermalLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum QualityReason: String, CaseIterable, Hashable, Codable, Sendable {
    case device
    case performance
    case powerSaver
    case thermal
    case idle
    case background
}

public struct QualityState: Equatable, Hashable, Codable, Sendable {
    public let targetFps: Int
    public let resolutionScale: Float
    public let reason: QualityReason
    public let adaptiveLevel: Int
    public let showDowngradeNotice: Bool

    public init(
        targetFps: Int,
        resolutionScale: Float,
        reason: QualityReason,
        adaptiveLevel: Int,
        showDowngradeNotice: Bool = false
    ) {
        self.targetFps = targetFps
        self.resolutionScale = resolutionScale
        self.reason = reason
        self.adaptiveLevel = adaptiveLevel
        self.showDowngradeNotice = showDowngradeNotice
    }

    public var isReduced: Bool {
        adaptiveLevel > 0 || reason == .thermal
    }

    public var downgradeToastMessage: String? {
        showDowngradeNotice ? "为保持流畅，已自动调整画质 · \(targetFps) 帧" : nil
    }
}

public enum RoomMaterialKind: String, CaseIterable, Hashable, Codable, Sendable {
    case paint
    case enamel
    case metal
    case steel
    case drum
    case cloth
    case glass
    case glow

    public var roughness: Float {
        switch self {
        case .paint: return 0.78
        case .enamel: return 0.36
        case .metal: return 0.39
        case .steel: return 0.54
        case .cloth: return 0.96
        case .drum: return 0.52
        case .glass: return 0.08
        case .glow: return 1.0
        }
    }

    public var metallic: Float {
        switch self {
        case .metal: return 0.65
        case .steel: return 0.50
        case .drum: return 0.52
        case .paint, .enamel, .cloth, .glass, .glow: return 0.0
        }
    }

    public var isOpaque: Bool {
        self != .glass
    }

    public var castsShadow: Bool {
        self != .glass && self != .glow
    }
}

/// Counts completed renderer submissions; never an estimated or timer-derived FPS value.
public struct RoomRenderStatistics: Equatable, Hashable, Sendable {
    public let renderedFrames: UInt64
    public let rejectedFrames: UInt64
    public let engineReady: Bool
    public let surfaceReady: Bool
    public let shaderCount: Int
    public let meshCount: Int
    public let machineCount: Int
    public let latestGpuDurationSeconds: TimeInterval?
    public let failureEvent: String?
    public let disposed: Bool
    public let cameraMoving: Bool
    public let doorsAnimating: Bool

    public init(
        renderedFrames: UInt64 = 0,
        rejectedFrames: UInt64 = 0,
        engineReady: Bool = false,
        surfaceReady: Bool = false,
        shaderCount: Int = 0,
        meshCount: Int = 0,
        machineCount: Int = 0,
        latestGpuDurationSeconds: TimeInterval? = nil,
        failureEvent: String? = nil,
        disposed: Bool = false,
        cameraMoving: Bool = false,
        doorsAnimating: Bool = false
    ) {
        self.renderedFrames = renderedFrames
        self.rejectedFrames = rejectedFrames
        self.engineReady = engineReady
        self.surfaceReady = surfaceReady
        self.shaderCount = shaderCount
        self.meshCount = meshCount
        self.machineCount = machineCount
        self.latestGpuDurationSeconds = latestGpuDurationSeconds
        self.failureEvent = failureEvent
        self.disposed = disposed
        self.cameraMoving = cameraMoving
        self.doorsAnimating = doorsAnimating
    }
}
