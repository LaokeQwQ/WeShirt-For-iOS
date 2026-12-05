import Foundation
import simd

public struct RoomCameraPose: Equatable, Sendable {
    public let eye: SIMD3<Double>
    public let target: SIMD3<Double>

    public init(eye: SIMD3<Double>, target: SIMD3<Double>) {
        self.eye = eye
        self.target = target
    }

    public func approach(goal: RoomCameraPose, seconds: Double) -> RoomCameraPose {
        let clamped = min(max(seconds, 0.0), 0.08)
        let amount = 1.0 - exp(-3.2 * clamped)
        return RoomCameraPose(
            eye: eye + (goal.eye - eye) * amount,
            target: target + (goal.target - target) * amount
        )
    }

    public func near(_ goal: RoomCameraPose) -> Bool {
        simd_length_squared(eye - goal.eye) < 0.0001 && simd_length_squared(target - goal.target) < 0.0001
    }

    public var distance: Double {
        simd_length(eye - target)
    }
}

public enum RoomFixture: Int, CaseIterable, Hashable, Sendable {
    case boiler
    case washerNotice
    case dryerNotice
    case faucet
    case window0
    case window1
    case window2
    case window3

    public var windowIndex: Int? {
        switch self {
        case .window0: return 0
        case .window1: return 1
        case .window2: return 2
        case .window3: return 3
        default: return nil
        }
    }

    public var facilityKind: RoomFacilityKind? {
        switch self {
        case .boiler: return .boiler
        case .washerNotice: return .washerNotice
        case .dryerNotice: return .dryerNotice
        default: return nil
        }
    }
}

public struct RoomWindow: Equatable, Sendable {
    public let hinge: SIMD3<Double>
    public let direction: Float
    public let width: Float
    public let height: Float

    public init(hinge: SIMD3<Double>, direction: Float, width: Float, height: Float) {
        self.hinge = hinge
        self.direction = direction
        self.width = width
        self.height = height
    }

    public var handleX: Float {
        direction * (width - 0.07)
    }

    public func angle(travel: Float) -> Float {
        -direction * travel
    }

    public func handle(travel: Float) -> SIMD3<Double> {
        let a = Double(angle(travel: travel))
        let hx = Double(handleX)
        return hinge + SIMD3<Double>(hx * cos(a) + 0.035 * sin(a), 0.0, -hx * sin(a) + 0.035 * cos(a))
    }
}

/// Finite smoothstep motion that can reverse cleanly from its current position.
public struct FixtureMotion: Equatable, Sendable {
    public let duration: Double
    public private(set) var position: Float = 0
    public private(set) var isOpen: Bool = false
    private var start: Float = 0
    private var elapsed: Double = 0

    public init(duration: Double) {
        self.duration = max(duration, 1e-6)
    }

    private var target: Float { isOpen ? 1 : 0 }
    public var isMoving: Bool { position != target }

    public mutating func toggle(animate: Bool) {
        isOpen.toggle()
        start = position
        elapsed = 0
        if !animate { position = target }
    }

    @discardableResult
    public mutating func step(seconds: Double, animate: Bool) -> Bool {
        guard isMoving else { return false }
        let previous = position
        if !animate {
            position = target
        } else {
            elapsed += max(seconds, 0)
            let progress = Float(min(max(elapsed / duration, 0), 1))
            let eased = progress * progress * (3 - 2 * progress)
            position = progress == 1 ? target : start + (target - start) * eased
        }
        return previous != position
    }
}

public enum RoomInteractions {
    public static let guiyuanFixtureBounds: [(RoomFixture, RoomBounds)] = [
        (.boiler, RoomBounds(minimum: SIMD3(-1.8, 0.0, 3.76), maximum: SIMD3(-1.25, 1.72, 4.27))),
        (.washerNotice, RoomBounds(minimum: SIMD3(-2.04, 1.73, 0.08), maximum: SIMD3(-1.91, 2.31, 0.56))),
        (.dryerNotice, RoomBounds(minimum: SIMD3(-2.04, 1.73, 0.60), maximum: SIMD3(-1.91, 2.31, 1.08))),
        (
            .faucet,
            RoomBounds(
                minimum: SIMD3(Double(RoomUtilityLayout.faucetWallX) - 0.025, 0.88, Double(RoomUtilityLayout.faucetZ) - 0.13),
                maximum: SIMD3(Double(RoomUtilityLayout.faucetWallX) + 0.285, 1.28, Double(RoomUtilityLayout.faucetZ) + 0.13)
            )
        ),
    ]

    private static func windowPair(center: Double, height: Double, z: Double, width: Float, sashHeight: Float) -> [RoomWindow] {
        [Float(1), Float(-1)].map { direction in
            RoomWindow(hinge: SIMD3(center - Double(direction * width), height, z), direction: direction, width: width, height: sashHeight)
        }
    }

    private static let guiyuanWindows: [RoomWindow] =
        windowPair(center: -0.845, height: 1.5, z: -2.03, width: 0.63, sashHeight: 1.22) +
        windowPair(center: 0.845, height: 1.5, z: -2.03, width: 0.63, sashHeight: 1.22)

    private static let liuyuanWindows: [RoomWindow] = windowPair(
        center: Double(RoomUtilityLayout.liuyuanWindowCenter),
        height: Double(RoomUtilityLayout.liuyuanWindowSill + RoomUtilityLayout.liuyuanWindowTop) / 2.0,
        z: Double(RoomUtilityLayout.liuyuanRearWall) + 0.055,
        width: RoomUtilityLayout.liuyuanWindowWidth / 2.0 - 0.017,
        sashHeight: RoomUtilityLayout.liuyuanWindowTop - RoomUtilityLayout.liuyuanWindowSill - 0.065
    )

    public static func windows(for scene: RoomSceneKind) -> [RoomWindow] {
        scene == .liuyuan ? liuyuanWindows : guiyuanWindows
    }

    public static func pick(
        ray: RoomRay,
        windowTravel: [Float] = [0, 0, 0, 0],
        scene: RoomSceneKind = .guiyuan
    ) -> (RoomFixture, Double)? {
        let windowFixtures: [RoomFixture] = [.window0, .window1, .window2, .window3]
        let movable: [(RoomFixture, RoomBounds)] = windows(for: scene).enumerated().map { index, window in
            let travel = index < windowTravel.count ? windowTravel[index] : 0
            let handle = window.handle(travel: travel)
            let margin = SIMD3<Double>(0.08, 0.18, 0.08)
            return (windowFixtures[index], RoomBounds(minimum: handle - margin, maximum: handle + margin))
        }
        let candidates = scene == .guiyuan ? guiyuanFixtureBounds + movable : movable
        var best: (RoomFixture, Double)?
        for (fixture, box) in candidates {
            if let dist = box.intersection(ray: ray), dist < (best?.1 ?? .infinity) {
                best = (fixture, dist)
            }
        }
        return best
    }

    public static func focusPose(for slot: RoomSlot) -> RoomCameraPose {
        RoomCameraPose(eye: slot.point(0, 0.95, 1.55), target: slot.point(0, 0.53, 0.45))
    }

    public static func focusPose(for facility: RoomFacilityKind) -> RoomCameraPose {
        if facility == .boiler {
            return RoomCameraPose(eye: SIMD3(-0.55, 1.35, 3.15), target: SIMD3(-1.2, 0.9, 4.02))
        }
        return RoomCameraPose(
            eye: SIMD3(-0.85, 2.0, 0.58),
            target: SIMD3(-2.0, Double(RoomUtilityLayout.noticeCenterY), 0.58)
        )
    }

    public static func facilityRules(for facility: RoomFacilityKind) -> [String] {
        switch facility {
        case .boiler:
            return [
                "先把水杯放稳，再刷卡接水。",
                "水温很高，接水时小心蒸汽和飞溅。",
                "接好后记得关水，给下一位留个方便。",
            ]
        case .washerNotice:
            return [
                "先在这台机器上登记，再按启动",
                "洗完及时取衣，疑似未取状态需要现场确认",
                "故障先看现场，再在机器上留言",
                "地面有水先拖干，再开始下一筒",
            ]
        case .dryerNotice:
            return [
                "衣物先脱水，再放进烘干机",
                "到时及时取出，避免回潮",
                "滤网有毛絮就清掉",
                "烘干中途开门，先等滚筒停稳",
            ]
        }
    }
}
