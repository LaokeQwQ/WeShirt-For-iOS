import XCTest
import simd
@testable import WeShirtRoomCore

final class RoomOverviewAndInteractionsTests: XCTestCase {
    func testGuiyuanOpposingRowsLeftShiftAndRayPicking() {
        XCTAssertEqual(RoomLayout.guiyuanSlots.map(\.slot), ["D1", "1", "2", "3", "4", "D2", "7", "6", "5"])
        let right = RoomLayout.guiyuanSlots.filter { $0.x > 0 }
        let left = RoomLayout.guiyuanSlots.filter { $0.x < 0 }
        XCTAssertEqual(right.map(\.z), [2.70, 1.65, 0.60, -0.45, -1.50])
        XCTAssertEqual(left.map(\.z), [2.40, 1.35, 0.30, -0.75])
        for slot in RoomLayout.guiyuanSlots {
            XCTAssertEqual(abs(slot.x), 1.42, accuracy: 1e-5)
            XCTAssertLessThan(abs(slot.doorCenter.x), Double(abs(slot.x)))
            let origin = slot.point(0, 0.53, 1.2)
            let ray = RoomRay(origin: origin, direction: roomNormalized(slot.doorCenter - origin))
            XCTAssertEqual(RoomLayout.pick(ray: ray), slot.slot)
            XCTAssertNil(RoomLayout.pick(ray: ray, availableSlots: []))
        }
        XCTAssertTrue(RoomLayout.isSurveyedLayout(RoomLayout.guiyuanSlots))
    }

    func testGuiyuanOverviewFramesAllDoorsAndNumberPlatesAcrossAspects() {
        for aspect in [0.35, 0.45, 0.6, 0.84, 1.0, 2.2] {
            let fov = aspect < 0.85 ? 72.0 : 58.0
            let overview = RoomOverview.fit(slots: RoomLayout.guiyuanSlots, aspect: aspect, fovDegrees: fov, scene: .guiyuan)
            let back = SIMD3<Double>(0, sin(RoomOverview.pitch), cos(RoomOverview.pitch))
            let eye = overview.target + back * overview.distance
            let up = SIMD3<Double>(0, cos(RoomOverview.pitch), -sin(RoomOverview.pitch))
            let halfHeight = tan(fov * .pi / 360.0)

            for slot in RoomLayout.guiyuanSlots {
                let radius = slot.portholeRadius
                let hinge = slot.point(-radius * 0.95, 0.53, slot.isDryer ? 0.36 : 0.38)
                let mesh = RoomGeometry.door(for: slot)
                for step in 0...4 {
                    let angle = Double(slot.yaw) - 1.72 * Double(step) / 4.0
                    let ca = cos(angle)
                    let sa = sin(angle)
                    for i in stride(from: 0, to: mesh.positions.count, by: 3) {
                        let px = Double(mesh.positions[i])
                        let py = Double(mesh.positions[i + 1])
                        let pz = Double(mesh.positions[i + 2])
                        let world = hinge + SIMD3<Double>(px * ca + pz * sa, py, -px * sa + pz * ca)
                        let rel = world - eye
                        let depth = -simd_dot(rel, back)
                        XCTAssertGreaterThan(depth, 0.1)
                        XCTAssertLessThan(abs(rel.x / (depth * halfHeight * aspect)), 0.90)
                        XCTAssertLessThan(abs(simd_dot(rel, up) / (depth * halfHeight)), 0.90)
                    }
                }
                let ray = RoomRay(origin: eye, direction: roomNormalized(slot.doorCenter - eye))
                XCTAssertEqual(RoomLayout.pick(ray: ray, positions: RoomLayout.guiyuanSlots), slot.slot)
            }
        }
    }

    func testLiuyuanLayoutOverviewAndNoGuiyuanFacilities() {
        let slots = RoomLayout.liuyuanSlots
        XCTAssertEqual(slots.map(\.label), ["D1", "1", "2", "3", "4", "5", "D2"])
        XCTAssertTrue(slots.allSatisfy { $0.slot.hasPrefix("unbound:") })
        XCTAssertEqual(RoomSceneKind.forBuilding("liuyuan"), .liuyuan)
        XCTAssertEqual(RoomSceneKind.forBuilding("guiyuan"), .guiyuan)
        XCTAssertNil(RoomSceneKind.forBuilding("meiyuan"))

        let yaw = RoomOverview.liuyuanYaw
        let pitch = RoomOverview.pitch
        let back = SIMD3<Double>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
        let right = SIMD3<Double>(cos(yaw), 0, -sin(yaw))
        let up = simd_cross(back, right)

        for aspect in [0.35, 0.5, 0.84, 1.0, 2.2] {
            let fov = aspect < 0.85 ? 72.0 : 58.0
            let overview = RoomOverview.fit(slots: slots, aspect: aspect, fovDegrees: fov, scene: .liuyuan)
            let eye = overview.target + back * overview.distance
            let halfHeight = tan(fov * .pi / 360.0)
            for slot in slots {
                let rel = slot.doorCenter - eye
                let depth = -simd_dot(rel, back)
                XCTAssertLessThan(abs(simd_dot(rel, right) / (depth * halfHeight * aspect)), 0.90)
                XCTAssertLessThan(abs(simd_dot(rel, up) / (depth * halfHeight)), 0.90)
                XCTAssertEqual(RoomLayout.pick(ray: RoomRay(origin: eye, direction: roomNormalized(rel)), positions: slots), slot.slot)
            }
        }

        // Liuyuan window handle moves hitbox; Guiyuan tap does not exist in Liuyuan.
        let win = RoomInteractions.windows(for: .liuyuan)[0]
        let moved = win.handle(travel: 0.6)
        let ray = RoomRay(origin: moved + SIMD3<Double>(0, 0, 1), direction: SIMD3<Double>(0, 0, -1))
        XCTAssertEqual(RoomInteractions.pick(ray: ray, windowTravel: [0.6, 0], scene: .liuyuan)?.0, .window0)
        XCTAssertNil(RoomInteractions.pick(ray: RoomRay(origin: SIMD3<Double>(-1.5, 1.03, 3.15), direction: SIMD3<Double>(-1, 0, 0)), scene: .liuyuan))
    }

    func testDynamicWindowHandleNoticePlacementAndFixtureMotion() {
        XCTAssertEqual(RoomInteractions.pick(ray: RoomRay(origin: SIMD3<Double>(-1.5, 1.03, 3.15), direction: SIMD3<Double>(-1, 0, 0)))?.0, .faucet)
        XCTAssertNil(RoomInteractions.pick(ray: RoomRay(origin: SIMD3<Double>(0, 1.5, 0), direction: SIMD3<Double>(0, 0, 1))))

        let closedRay = RoomRay(origin: SIMD3<Double>(-0.915, 1.5, -1.0), direction: SIMD3<Double>(0, 0, -1))
        XCTAssertEqual(RoomInteractions.pick(ray: closedRay)?.0, .window0)
        XCTAssertNil(RoomInteractions.pick(ray: closedRay, windowTravel: [1, 0, 0, 0]))
        let movedRay = RoomRay(origin: SIMD3<Double>(-1.202, 1.5, -1.0), direction: SIMD3<Double>(0, 0, -1))
        XCTAssertEqual(RoomInteractions.pick(ray: movedRay, windowTravel: [1, 0, 0, 0])?.0, .window0)

        for (z, expected): (Double, RoomFixture) in [(0.32, .washerNotice), (0.84, .dryerNotice)] {
            XCTAssertEqual(RoomInteractions.pick(ray: RoomRay(origin: SIMD3<Double>(-1.3, 2.02, z), direction: SIMD3<Double>(-1, 0, 0)))?.0, expected)
            XCTAssertNil(RoomInteractions.pick(ray: RoomRay(origin: SIMD3<Double>(-1.3, 1.50, z), direction: SIMD3<Double>(-1, 0, 0))))
        }

        var motion = FixtureMotion(duration: 0.30)
        motion.toggle(animate: true)
        XCTAssertTrue(motion.isMoving)
        XCTAssertTrue(motion.step(seconds: 0.075, animate: true))
        XCTAssertEqual(motion.position, 0.15625, accuracy: 0.0001)
        motion.toggle(animate: true)
        XCTAssertEqual(motion.position, 0.15625, accuracy: 0.0001)
        XCTAssertTrue(motion.step(seconds: 0.15, animate: true))
        XCTAssertEqual(motion.position, 0.078125, accuracy: 0.0001)
        XCTAssertTrue(motion.step(seconds: 0.15, animate: true))
        XCTAssertEqual(motion.position, 0, accuracy: 1e-6)
        XCTAssertFalse(motion.isMoving)
        motion.toggle(animate: false)
        XCTAssertEqual(motion.position, 1, accuracy: 1e-6)
        XCTAssertFalse(motion.isMoving)
    }

    func testCameraFlightApproachesSmoothlyAndScreenRayMatchesCamera() {
        var pose = RoomCameraPose(eye: SIMD3(0, 1.7, 5.6), target: SIMD3(0, 0.74, -1.3))
        let goal = RoomInteractions.focusPose(for: RoomLayout.guiyuanSlots[0])
        for _ in 0..<240 {
            let prev = simd_length_squared(pose.eye - goal.eye)
            pose = pose.approach(goal: goal, seconds: 1.0 / 60.0)
            XCTAssertLessThanOrEqual(simd_length_squared(pose.eye - goal.eye), prev + 1e-12)
            XCTAssertGreaterThan(pose.distance, 0.25)
        }
        XCTAssertTrue(pose.near(goal))

        let eye = SIMD3<Double>(4, 5, 12)
        let target = SIMD3<Double>(0, 0.8, -1)
        let expected = roomNormalized(target - eye)
        for (w, h) in [(400, 800), (1600, 800)] {
            let ray = RoomLayout.screenRay(x: Float(w) / 2, y: Float(h) / 2, width: w, height: h, eye: eye, target: target, fovDegrees: 45)
            XCTAssertEqual(simd_dot(ray.direction, expected), 1.0, accuracy: 1e-9)
        }
    }
}
