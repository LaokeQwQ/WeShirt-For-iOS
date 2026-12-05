import Foundation
import simd

/// Fits the actual door rims and handles across closed, half-open, and full-open poses to the viewport.
public struct RoomOverview: Equatable, Sendable {
    public static let pitch: Double = 0.17325
    public static let liuyuanYaw: Double = 0.11
    private static let safeExtent: Double = 0.86

    public let target: SIMD3<Double>
    public let distance: Double

    public init(target: SIMD3<Double>, distance: Double) {
        self.target = target
        self.distance = distance
    }

    public static func fit(
        slots: [RoomSlot],
        aspect: Double,
        fovDegrees: Double,
        scene: RoomSceneKind = .guiyuan
    ) -> RoomOverview {
        let portrait = aspect < 0.85
        let preview = scene == .liuyuan
        let targetZ = preview ? -0.62 : (portrait ? -1.3 : -0.8)
        let targetX = preview ? -0.30 : 0.0
        let minimumDistance = preview ? 4.3 : (portrait ? 5.685 : 5.12)
        if slots.isEmpty {
            return RoomOverview(target: SIMD3<Double>(0, 0.53, targetZ), distance: minimumDistance)
        }

        var corners: [SIMD3<Double>] = []
        corners.reserveCapacity(slots.count * 24)
        for slot in slots {
            let radius = Double(slot.portholeRadius)
            let hinge = slot.point(Float(-radius * 0.95), 0.53, slot.isDryer ? 0.36 : 0.38)
            for angle in [0.0, -.pi / 2.0, -1.72] {
                let yaw = Double(slot.yaw) + angle
                let cy = cos(yaw)
                let sy = sin(yaw)
                for lx in [-0.05, radius * 1.95 + 0.05] {
                    for ly in [-radius - 0.04, radius + 0.04] {
                        for lz in [-0.04, 0.05] {
                            corners.append(hinge + SIMD3<Double>(lx * cy + lz * sy, ly, -lx * sy + lz * cy))
                        }
                    }
                }
            }
        }

        let vertical = tan(fovDegrees * .pi / 360.0)
        let horizontal = vertical * max(aspect, 0.01)
        let heading = preview ? liuyuanYaw : 0.0
        let right = SIMD3<Double>(cos(heading), 0, -sin(heading))
        let back = SIMD3<Double>(sin(heading) * cos(pitch), sin(pitch), cos(heading) * cos(pitch))
        let up = simd_cross(back, right)

        func fitAt(height: Double) -> (RoomOverview, Double) {
            let target = SIMD3<Double>(targetX, height, targetZ)
            var distance = minimumDistance
            for point in corners {
                let relative = point - target
                let along = simd_dot(relative, back)
                distance = max(distance, along + abs(simd_dot(relative, right)) / (horizontal * safeExtent))
                distance = max(distance, along + abs(simd_dot(relative, up)) / (vertical * safeExtent))
            }
            var low = Double.infinity
            var high = -Double.infinity
            for point in corners {
                let relative = point - target
                let y = simd_dot(relative, up) / (vertical * (distance - simd_dot(relative, back)))
                low = min(low, y)
                high = max(high, y)
            }
            return (RoomOverview(target: target, distance: distance), (low + high) / 2.0)
        }

        // 24-step binary search centers machine rows vertically for any viewport aspect ratio.
        var low = -1.0
        var high = 2.0
        for _ in 0..<24 {
            let middle = (low + high) / 2.0
            if fitAt(height: middle).1 > 0 {
                low = middle
            } else {
                high = middle
            }
        }
        return fitAt(height: (low + high) / 2.0).0
    }
}
