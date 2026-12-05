import Foundation
import simd

public struct RoomRay: Equatable, Sendable {
    public let origin: SIMD3<Double>
    public let direction: SIMD3<Double>

    public init(origin: SIMD3<Double>, direction: SIMD3<Double>) {
        self.origin = origin
        self.direction = direction
    }

    public init(origin: SIMD3<Float>, direction: SIMD3<Float>) {
        self.origin = SIMD3<Double>(Double(origin.x), Double(origin.y), Double(origin.z))
        self.direction = SIMD3<Double>(Double(direction.x), Double(direction.y), Double(direction.z))
    }
}

public struct RoomBounds: Equatable, Sendable {
    public let minimum: SIMD3<Double>
    public let maximum: SIMD3<Double>

    public init(minimum: SIMD3<Double>, maximum: SIMD3<Double>) {
        self.minimum = minimum
        self.maximum = maximum
    }

    public func intersection(ray: RoomRay) -> Double? {
        var near = 0.0
        var far = Double.infinity
        let origins = [ray.origin.x, ray.origin.y, ray.origin.z]
        let directions = [ray.direction.x, ray.direction.y, ray.direction.z]
        let mins = [minimum.x, minimum.y, minimum.z]
        let maxs = [maximum.x, maximum.y, maximum.z]
        for axis in 0..<3 {
            if abs(directions[axis]) < 1e-9 {
                if origins[axis] < mins[axis] || origins[axis] > maxs[axis] { return nil }
            } else {
                let a = (mins[axis] - origins[axis]) / directions[axis]
                let b = (maxs[axis] - origins[axis]) / directions[axis]
                near = max(near, min(a, b))
                far = min(far, max(a, b))
                if near > far { return nil }
            }
        }
        return far >= 0 ? near : nil
    }
}

public func roomNormalized(_ v: SIMD3<Double>) -> SIMD3<Double> {
    let len = simd_length(v)
    return len > 1e-9 ? v / len : SIMD3<Double>(0, 0, -1)
}

public struct RoomSlot: Equatable, Hashable, Sendable {
    public let slot: String
    public let x: Float
    public let z: Float
    public let label: String
    public let isDryer: Bool
    public let yaw: Float

    public init(
        slot: String,
        x: Float,
        z: Float = -1.0,
        label: String? = nil,
        isDryer: Bool? = nil,
        yaw: Float = 0
    ) {
        let resolvedLabel = label ?? slot
        self.slot = slot
        self.x = x
        self.z = z
        self.label = resolvedLabel
        self.isDryer = isDryer ?? resolvedLabel.hasPrefix("D")
        self.yaw = yaw
    }

    public var portholeRadius: Float { isDryer ? 0.23 : 0.205 }
    public var cabinetHeight: Float { isDryer ? 1.02 : 0.95 }

    public func point(_ localX: Float, _ localY: Float, _ localZ: Float) -> SIMD3<Double> {
        let c = Double(cos(yaw))
        let s = Double(sin(yaw))
        let lx = Double(localX)
        let lz = Double(localZ)
        return SIMD3<Double>(
            Double(x) + lx * c + lz * s,
            Double(localY),
            Double(z) - lx * s + lz * c
        )
    }

    public var doorCenter: SIMD3<Double> {
        point(0, 0.53, 0.39)
    }

    public func intersection(ray: RoomRay) -> Double? {
        let relative = ray.origin - SIMD3<Double>(Double(x), 0, Double(z))
        let c = Double(cos(yaw))
        let s = Double(sin(yaw))
        func local(_ v: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3<Double>(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
        }
        return RoomBounds(
            minimum: SIMD3<Double>(-0.35, 0.0, -0.33),
            maximum: SIMD3<Double>(0.35, 1.11, 0.43)
        ).intersection(ray: RoomRay(origin: local(relative), direction: local(ray.direction)))
    }
}

public enum RoomUtilityLayout {
    public static let noticeCenterY: Float = 2.02
    public static let noticeHeight: Float = 0.56
    public static var noticeBottomY: Float { noticeCenterY - noticeHeight / 2 }
    public static let dosingCenterY: Float = 1.52
    public static let dosingHeight: Float = 0.17
    public static var dosingTopY: Float { dosingCenterY + dosingHeight / 2 }
    public static let faucetWallX: Float = -2.015
    public static let faucetZ: Float = 3.15
    public static let faucetLever = SIMD3<Double>(Double(faucetWallX) + 0.074, 1.112, Double(faucetZ))
    public static let faucetSpout = SIMD3<Double>(Double(faucetWallX) + 0.125, 1.035, Double(faucetZ))
    public static let liuyuanWindowCenter: Float = 0.58
    public static let liuyuanRearWall: Float = -2.33
    public static let liuyuanWindowWidth: Float = 1.24
    public static let liuyuanWindowSill: Float = 1.03
    public static let liuyuanWindowTop: Float = 2.22
}

public enum RoomLayout {
    /// Surveyed Guiyuan layout with the left bank translated 0.30 m toward the rear window.
    /// Looking inward from the entrance (+Z -> -Z): right bank D1, 1–4; left bank boiler, D2, 7, 6, 5.
    public static let guiyuanSlots: [RoomSlot] = [
        RoomSlot(slot: "D1", x: 1.42, z: 2.70, yaw: -.pi / 2),
        RoomSlot(slot: "1", x: 1.42, z: 1.65, yaw: -.pi / 2),
        RoomSlot(slot: "2", x: 1.42, z: 0.60, yaw: -.pi / 2),
        RoomSlot(slot: "3", x: 1.42, z: -0.45, yaw: -.pi / 2),
        RoomSlot(slot: "4", x: 1.42, z: -1.50, yaw: -.pi / 2),
        RoomSlot(slot: "D2", x: -1.42, z: 2.40, yaw: .pi / 2),
        RoomSlot(slot: "7", x: -1.42, z: 1.35, yaw: .pi / 2),
        RoomSlot(slot: "6", x: -1.42, z: 0.30, yaw: .pi / 2),
        RoomSlot(slot: "5", x: -1.42, z: -0.75, yaw: .pi / 2),
    ]

    /// Alias matching Android RoomLayout.slots.
    public static var slots: [RoomSlot] { guiyuanSlots }

    /// Surveyed Liuyuan preview layout: left row D1, 1–5 facing +X, plus back-right corner D2 facing +Z.
    public static let liuyuanSlots: [RoomSlot] = [
        RoomSlot(slot: "unbound:D1", x: -1.08, z: 2.57, label: "D1", isDryer: true, yaw: .pi / 2),
        RoomSlot(slot: "unbound:1", x: -1.08, z: 1.68, label: "1", isDryer: false, yaw: .pi / 2),
        RoomSlot(slot: "unbound:2", x: -1.08, z: 0.89, label: "2", isDryer: false, yaw: .pi / 2),
        RoomSlot(slot: "unbound:3", x: -1.08, z: 0.10, label: "3", isDryer: false, yaw: .pi / 2),
        RoomSlot(slot: "unbound:4", x: -1.08, z: -0.69, label: "4", isDryer: false, yaw: .pi / 2),
        RoomSlot(slot: "unbound:5", x: -1.08, z: -1.48, label: "5", isDryer: false, yaw: .pi / 2),
        RoomSlot(slot: "unbound:D2", x: 0.90, z: -1.71, label: "D2", isDryer: true, yaw: 0),
    ]

    public static func isSurveyedLayout(_ positions: [RoomSlot]) -> Bool {
        positions.allSatisfy { position in
            guiyuanSlots.contains {
                $0.label == position.label && $0.x == position.x && $0.z == position.z && $0.yaw == position.yaw
            }
        }
    }

    public static func normalizeSlot(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if result.hasPrefix("#") { result.removeFirst() }
        result = result.replacingOccurrences(of: "号机", with: "")
        result = result.replacingOccurrences(of: "号", with: "")
        if result.hasPrefix("W") { result.removeFirst() }
        return result
    }

    /// Maps business machine records to surveyed Guiyuan slots when all labels match uniquely,
    /// or to a deterministic grid fallback for unmapped multi-floor sets.
    public static func forMachines(_ machines: [RoomMachine]) -> [RoomSlot] {
        var seen = Set<String>()
        var unique: [RoomMachine] = []
        for m in machines where seen.insert(m.id).inserted {
            unique.append(m)
        }
        let namedSlots = unique.map { normalizeSlot($0.slot) }
        let known = Set(namedSlots).count == unique.count
            && namedSlots.allSatisfy { name in guiyuanSlots.contains { $0.slot == name } }

        if known {
            let orderIndex = Dictionary(uniqueKeysWithValues: guiyuanSlots.enumerated().map { ($1.slot, $0) })
            return unique.map { machine in
                let normalized = normalizeSlot(machine.slot)
                let base = guiyuanSlots.first { $0.slot == normalized }!
                return RoomSlot(
                    slot: machine.id,
                    x: base.x,
                    z: base.z,
                    label: base.slot,
                    isDryer: machine.isDryer || base.isDryer,
                    yaw: base.yaw
                )
            }.sorted { (orderIndex[$0.label] ?? 99) < (orderIndex[$1.label] ?? 99) }
        }

        let sorted = unique.sorted { lhs, rhs in
            let lNorm = normalizeSlot(lhs.slot)
            let rNorm = normalizeSlot(rhs.slot)
            let lInt = Int(lNorm) ?? Int.max
            let rInt = Int(rNorm) ?? Int.max
            if lInt != rInt { return lInt < rInt }
            if lNorm != rNorm { return lNorm < rNorm }
            return lhs.id < rhs.id
        }
        let columns = min(7, max(1, Int(ceil(sqrt(Double(sorted.count) * 1.8)))))
        return sorted.enumerated().map { index, machine in
            let normalized = normalizeSlot(machine.slot)
            return RoomSlot(
                slot: machine.id,
                x: (Float(index % columns) - Float(columns - 1) / 2.0) * 1.28,
                z: -1.0 + Float(index / columns) * 1.85,
                label: normalized.isEmpty ? "\(index + 1)" : normalized,
                isDryer: machine.isDryer,
                yaw: 0
            )
        }
    }

    public static func pick(ray: RoomRay, availableSlots: Set<String>? = nil) -> String? {
        let filtered: [RoomSlot]
        if let availableSlots {
            filtered = guiyuanSlots.filter { availableSlots.contains($0.slot) }
        } else {
            filtered = guiyuanSlots
        }
        return pick(ray: ray, positions: filtered)
    }

    public static func pick(ray: RoomRay, positions: [RoomSlot]) -> String? {
        var bestSlot: String?
        var bestDistance = Double.infinity
        for slot in positions {
            if let dist = slot.intersection(ray: ray), dist < bestDistance {
                bestDistance = dist
                bestSlot = slot.slot
            }
        }
        return bestSlot
    }

    public static func screenRay(
        x: Float,
        y: Float,
        width: Int,
        height: Int,
        eye: SIMD3<Double>,
        target: SIMD3<Double>,
        fovDegrees: Double
    ) -> RoomRay {
        let forward = roomNormalized(target - eye)
        let right = roomNormalized(simd_cross(forward, SIMD3<Double>(0, 1, 0)))
        let up = roomNormalized(simd_cross(right, forward))
        let halfHeight = tan(fovDegrees * .pi / 360.0)
        let safeW = Double(max(width, 1))
        let safeH = Double(max(height, 1))
        let aspect = safeW / safeH
        let nx = (2.0 * Double(x) / safeW - 1.0) * halfHeight * aspect
        let ny = (1.0 - 2.0 * Double(y) / safeH) * halfHeight
        return RoomRay(origin: eye, direction: roomNormalized(forward + right * nx + up * ny))
    }
}
