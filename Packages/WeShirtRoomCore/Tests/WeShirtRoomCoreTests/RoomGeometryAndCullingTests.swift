import XCTest
import simd
@testable import WeShirtRoomCore

final class RoomGeometryAndCullingTests: XCTestCase {
    func testCabinetAllSixFacesVisibleWithBackFaceCulling() {
        for isDryer in [false, true] {
            let slot = RoomSlot(slot: isDryer ? "D1" : "1", x: 0, z: 0, isDryer: isDryer, yaw: 0)
            let cabinet = RoomGeometry.machineBodies(slots: [slot])[.enamel]!
            let height = slot.cabinetHeight
            let probes: [(origin: SIMD3<Float>, dir: SIMD3<Float>, expectedDist: Float, label: String)] = [
                (SIMD3(-1.0, 0.50, 0.0), SIMD3(1, 0, 0), 0.66, "left (-X)"),
                (SIMD3(1.0, 0.50, 0.0), SIMD3(-1, 0, 0), 0.66, "right (+X)"),
                (SIMD3(0.0, 0.50, -1.0), SIMD3(0, 0, 1), 0.675, "back (-Z)"),
                (SIMD3(0.29, 0.53, 1.0), SIMD3(0, 0, -1), 0.675, "front panel (+Z)"),
                (SIMD3(0.0, height + 1.0, 0.0), SIMD3(0, -1, 0), 0.9715, "top cap (+Y)"),
                (SIMD3(0.0, -1.0, 0.0), SIMD3(0, 1, 0), 1.0195, "bottom plinth (-Y)"),
            ]
            for probe in probes {
                let hit = cabinet.firstSurface(
                    ray: RoomRay(origin: probe.origin, direction: probe.dir),
                    cullBackFaces: true
                )
                XCTAssertNotNil(hit, "Missing \(probe.label) face under backface culling (isDryer=\(isDryer))")
                XCTAssertEqual(hit ?? -1, probe.expectedDist, accuracy: 0.015, "Unexpected hit distance on \(probe.label)")
            }
        }
    }

    func testBothCabinetSidePanelsVisibleAcrossFullDepthWithBackFaceCulling() {
        for isDryer in [false, true] {
            let slot = RoomSlot(slot: "machine", x: 0, z: 0, isDryer: isDryer, yaw: 0)
            let cabinet = RoomGeometry.machineBodies(slots: [slot])[.enamel]!
            for side in [-1.0, 1.0] {
                for depth in [-0.28, 0.0, 0.30] {
                    let ray = RoomRay(origin: SIMD3<Double>(side, 0.50, depth), direction: SIMD3<Double>(-side, 0, 0))
                    let hit = cabinet.firstSurface(ray: ray, cullBackFaces: true)
                    XCTAssertNotNil(hit, "Side \(side) culled at depth \(depth)")
                    XCTAssertEqual(Double(hit ?? -1), 0.66, accuracy: 0.002)
                }
            }
        }
    }

    func testClosedPrimitivesHavePositiveSignedVolume() {
        let white = RoomGeometry.rgb(0xF0F2F0)

        let boxBuilder = MeshBuilder()
        boxBuilder.box(0, 0, 0, 0.68, 0.90, 0.65, color: white)
        XCTAssertEqual(boxBuilder.build().signedVolume(), 0.68 * 0.90 * 0.65, accuracy: 1e-4)

        let beveled = MeshBuilder.beveledBox(width: 0.68, height: 0.90, depth: 0.65, bevel: 0.018, front: true, color: 0xF0F2F0)
        XCTAssertGreaterThan(beveled.signedVolume(), 0.35)

        let cylZ = MeshBuilder()
        cylZ.cylinder(0, 0, 0, radius: 0.2, depth: 0.5, color: white, axisZ: true, segments: 32)
        XCTAssertGreaterThan(cylZ.build().signedVolume(), 0.05)

        let cylY = MeshBuilder()
        cylY.cylinder(0, 0, 0, radius: 0.2, depth: 0.5, color: white, axisZ: false, segments: 32)
        XCTAssertGreaterThan(cylY.build().signedVolume(), 0.05)

        let torusBuilder = MeshBuilder()
        torusBuilder.torus(0, 0, 0, radius: 0.22, tube: 0.027, color: white)
        XCTAssertGreaterThan(torusBuilder.build().signedVolume(), 0.002)

        let paddleBuilder = MeshBuilder()
        paddleBuilder.drumPaddle(center: SIMD3(0.2, 0.53, 0.21), angle: 0.4, color: white)
        XCTAssertGreaterThan(paddleBuilder.build().signedVolume(), 0.00005)

        let ellipsoidBuilder = MeshBuilder()
        ellipsoidBuilder.ellipsoid(0, 0, 0, rx: 0.1, ry: 0.06, rz: 0.14, color: white, turns: 16, bands: 12)
        XCTAssertGreaterThan(ellipsoidBuilder.build().signedVolume(), 0.002)
    }

    func testInwardSingleSidedWallsCeilingAndDrumFaceInterior() {
        let env = RoomGeometry.environment()[.paint]!
        // From inside room looking left/right/up, walls and ceiling must hit with cullBackFaces = true.
        let hitLeftInside = env.firstSurface(ray: RoomRay(origin: SIMD3<Double>(0, 1.3, 1.0), direction: SIMD3<Double>(-1, 0, 0)), cullBackFaces: true)
        let hitRightInside = env.firstSurface(ray: RoomRay(origin: SIMD3<Double>(0, 1.3, 1.0), direction: SIMD3<Double>(1, 0, 0)), cullBackFaces: true)
        let hitCeilingInside = env.firstSurface(ray: RoomRay(origin: SIMD3<Double>(0, 1.3, 1.0), direction: SIMD3<Double>(0, 1, 0)), cullBackFaces: true)
        XCTAssertNotNil(hitLeftInside)
        XCTAssertNotNil(hitRightInside)
        XCTAssertNotNil(hitCeilingInside)
        XCTAssertEqual(Double(hitLeftInside ?? 0), 2.05, accuracy: 0.06)
        XCTAssertEqual(Double(hitRightInside ?? 0), 2.05, accuracy: 0.06)
        XCTAssertEqual(Double(hitCeilingInside ?? 0), 1.40, accuracy: 0.02)

        // Drum wall must face inward toward drum center.
        let drum = RoomGeometry.machineBodies(slots: [RoomSlot(slot: "1", x: 0, z: 0, isDryer: false, yaw: 0)])[.drum]!
        let hitDrumWall = drum.firstSurface(ray: RoomRay(origin: SIMD3<Double>(0, 0.53, 0.22), direction: SIMD3<Double>(1, 0, 0)), cullBackFaces: true)
        XCTAssertNotNil(hitDrumWall)
        XCTAssertEqual(Double(hitDrumWall ?? 0), 0.199, accuracy: 0.005)
    }

    func testStatusRingOnlyChangesColorNoTopStripOrFaultCross() {
        for isDryer in [false, true] {
            let slot = RoomSlot(slot: "machine", x: 0, z: 0, isDryer: isDryer, yaw: 0)
            let radius = Double(slot.portholeRadius)
            let idle = RoomGeometry.statusRing(for: slot, state: .idle)
            for state in RoomMachineState.allCases {
                let ring = RoomGeometry.statusRing(for: slot, state: state)
                XCTAssertEqual(ring.positions, idle.positions)
                XCTAssertEqual(ring.indices, idle.indices)
                for i in stride(from: 0, to: ring.positions.count, by: 3) {
                    let x = Double(ring.positions[i])
                    let y = Double(ring.positions[i + 1])
                    let z = Double(ring.positions[i + 2])
                    let r = hypot(x - radius * 0.95, y)
                    XCTAssertTrue((radius + 0.007...radius + 0.023).contains(r))
                    XCTAssertEqual(z, 0.028, accuracy: 0.0001)
                }
            }
            let ray = RoomRay(origin: SIMD3<Double>(radius * 0.95, radius + 0.015, 1.0), direction: SIMD3<Double>(0, 0, -1))
            let ringHit = idle.firstSurface(ray: ray, cullBackFaces: true)
            let doorHit = RoomGeometry.door(for: slot).firstSurface(ray: ray, cullBackFaces: false)
            XCTAssertNotNil(ringHit)
            XCTAssertNotNil(doorHit)
            XCTAssertLessThan(ringHit!, doorHit!)
        }

        let slot = RoomLayout.guiyuanSlots[0]
        let review = RoomGeometry.statusRing(for: slot, state: .review)
        let orange = RoomGeometry.rgb(0xF97316)
        for i in stride(from: 0, to: review.colors.count, by: 4) {
            XCTAssertEqual(review.colors[i], orange.x, accuracy: 1e-5)
            XCTAssertEqual(review.colors[i + 1], orange.y, accuracy: 1e-5)
            XCTAssertEqual(review.colors[i + 2], orange.z, accuracy: 1e-5)
        }
        let fault = RoomGeometry.statusRing(for: slot, state: .fault)
        let red = RoomGeometry.rgb(0xEF4444)
        for i in stride(from: 0, to: fault.colors.count, by: 4) {
            XCTAssertEqual(fault.colors[i], red.x, accuracy: 1e-5)
            XCTAssertEqual(fault.colors[i + 1], red.y, accuracy: 1e-5)
            XCTAssertEqual(fault.colors[i + 2], red.z, accuracy: 1e-5)
        }
    }

    func testOpenDoorRevealsRecessedDrumAndFrontEdgeIsClosed() {
        for isDryer in [false, true] {
            let slot = RoomSlot(slot: "machine", x: 0, z: 0, isDryer: isDryer, yaw: 0)
            let bodies = RoomGeometry.machineBodies(slots: [slot])
            let cavity = MeshData.firstSurface(in: bodies.values, ray: RoomRay(origin: SIMD3<Double>(0, 0.53, 1.2), direction: SIMD3<Double>(0, 0, -1)))!
            let frontPanel = MeshData.firstSurface(in: bodies.values, ray: RoomRay(origin: SIMD3<Double>(0.29, 0.53, 1.2), direction: SIMD3<Double>(0, 0, -1)))!
            XCTAssertGreaterThan(cavity - frontPanel, 0.15)
            XCTAssertEqual(Double(cavity), 1.089, accuracy: 0.005)

            let enamel = bodies[.enamel]!
            for x in [-0.33, 0.33] {
                for y in [0.12, 0.53, 0.76] {
                    let dist = enamel.firstSurface(ray: RoomRay(origin: SIMD3<Double>(x, y, 1.2), direction: SIMD3<Double>(0, 0, -1)), cullBackFaces: true)
                    XCTAssertNotNil(dist)
                    XCTAssertEqual(Double(dist!), 0.875, accuracy: 0.004)
                }
            }

            let radius = Double(slot.portholeRadius)
            let edge = MeshData.firstSurface(in: bodies.values, ray: RoomRay(origin: SIMD3<Double>(radius - 0.007, 0.53, 0.28), direction: SIMD3<Double>(0, 0, -1)))!
            XCTAssertEqual(Double(edge), 0.169, accuracy: 0.005)
        }
    }

    func testDosingBottlesNoticeClearanceAndLiuyuanDosing() {
        func countColorVertices(in meshes: some Collection<MeshData>, hex: UInt32) -> [(Float, Float, Float)] {
            let target = RoomGeometry.rgb(hex)
            var pts: [(Float, Float, Float)] = []
            for mesh in meshes {
                for v in 0..<mesh.vertexCount {
                    let c = v * 4
                    if abs(mesh.colors[c] - target.x) < 1e-5
                        && abs(mesh.colors[c + 1] - target.y) < 1e-5
                        && abs(mesh.colors[c + 2] - target.z) < 1e-5 {
                        pts.append((mesh.positions[v * 3], mesh.positions[v * 3 + 1], mesh.positions[v * 3 + 2]))
                    }
                }
            }
            return pts
        }

        let washer = RoomGeometry.machineBodies(slots: [RoomSlot(slot: "washer", x: 0, z: 0, isDryer: false)]).values
        let dryer = RoomGeometry.machineBodies(slots: [RoomSlot(slot: "dryer", x: 0, z: 0, isDryer: true)]).values
        for hex: UInt32 in [0x3F8FD2, 0x3FAE86, 0x14181F] {
            let pts = countColorVertices(in: washer, hex: hex)
            XCTAssertFalse(pts.isEmpty)
            XCTAssertTrue(pts.allSatisfy { $0.2 < -0.43 })
            XCTAssertTrue(countColorVertices(in: dryer, hex: hex).isEmpty)
        }

        XCTAssertGreaterThanOrEqual(RoomUtilityLayout.noticeBottomY - RoomUtilityLayout.dosingTopY, 0.13)
        XCTAssertLessThan(RoomUtilityLayout.noticeCenterY + RoomUtilityLayout.noticeHeight / 2, 2.6)

        // Liuyuan: 5 washers have dosing bottles, 2 dryers do not.
        let liuEnv = RoomGeometry.liuyuanEnvironment()
        let liuGlow = liuEnv[.glow]!
        let rearWindowVerts = (0..<liuGlow.vertexCount).filter { liuGlow.positions[$0 * 3 + 2] < -2.30 && liuGlow.positions[$0 * 3 + 1] < 2.4 }.count
        XCTAssertGreaterThan(rearWindowVerts, 20)

        let liuEnamel = RoomGeometry.machineBodies(slots: RoomLayout.liuyuanSlots)[.enamel]!
        let bluePts = countColorVertices(in: [liuEnamel], hex: 0x3F8FD2)
        let washSlots = RoomLayout.liuyuanSlots.filter { !$0.isDryer }
        XCTAssertEqual(washSlots.count, 5)
        XCTAssertEqual(washSlots.filter { slot in bluePts.contains { abs($0.2 - slot.z) < 0.20 } }.count, 5)
        for slot in RoomLayout.liuyuanSlots where slot.isDryer {
            XCTAssertFalse(bluePts.contains { abs($0.2 - slot.z) < 0.05 })
        }
    }

    func testGarmentsClearanceConcaveTriangulationAndFolds() {
        let mesh = RoomGeometry.garments(slotIndex: 0)
        for radius: Float in [0.205, 0.23] {
            let scale = radius * 0.70
            for i in stride(from: 0, to: mesh.positions.count, by: 3) {
                let swept = hypot(mesh.positions[i], mesh.positions[i + 1]) * scale + radius * 0.07
                XCTAssertLessThan(swept, radius - 0.025)
                let depth = 0.247 + mesh.positions[i + 2] * scale
                XCTAssertTrue((0.205...0.31).contains(depth))
            }
        }
        let distinctZ = Set(stride(from: 0, to: mesh.positions.count, by: 3).map { mesh.positions[$0 + 2] })
        XCTAssertGreaterThan(distinctZ.count, 40)

        // Concave U-shape triangulation must preserve central gap (area = 7, not 9).
        let builder = MeshBuilder()
        let uShape: [(Float, Float)] = [(0, 0), (3, 0), (3, 3), (2, 3), (2, 1), (1, 1), (1, 3), (0, 3)]
        builder.polygon(uShape, z: 0, color: SIMD4(1, 1, 1, 1))
        let uMesh = builder.build()
        var area = 0.0
        for i in stride(from: 0, to: uMesh.indices.count, by: 3) {
            let a = Int(uMesh.indices[i]) * 3
            let b = Int(uMesh.indices[i + 1]) * 3
            let c = Int(uMesh.indices[i + 2]) * 3
            area += abs(Double(uMesh.positions[b] - uMesh.positions[a]) * Double(uMesh.positions[c + 1] - uMesh.positions[a + 1])
                - Double(uMesh.positions[b + 1] - uMesh.positions[a + 1]) * Double(uMesh.positions[c] - uMesh.positions[a])) / 2.0
        }
        XCTAssertEqual(area, 7.0, accuracy: 1e-5)
    }

    func testPerforationsDoorGlassNumberPlatesQueueAndVertexBudget() {
        let bodies = RoomGeometry.machineBodies(slots: [RoomSlot(slot: "washer", x: 0, z: 0, isDryer: false)])
        let drum = bodies[.drum]!
        XCTAssertTrue(drum.hasTextureCoords)
        XCTAssertLessThan(drum.vertexCount, 500)
        let maxU = stride(from: 0, to: drum.uvs.count, by: 2).map { drum.uvs[$0] }.max() ?? 0
        XCTAssertGreaterThanOrEqual(maxU, 90)

        let glass = RoomGeometry.doorGlass(for: RoomSlot(slot: "washer", x: 0, z: 0, isDryer: false))
        let glassHit = glass.firstSurface(ray: RoomRay(origin: SIMD3<Double>(0.205 * 0.95, 0, 1.0), direction: SIMD3<Double>(0, 0, -1)))
        XCTAssertEqual(Double(glassHit ?? 0), 1.016, accuracy: 0.002)
        XCTAssertLessThan(glass.vertexCount, 200)

        let plateVerts = RoomLayout.guiyuanSlots.reduce(0) { $0 + RoomNumberPlate.mesh(for: $1).vertexCount }
        XCTAssertGreaterThan(plateVerts, 100)
        XCTAssertLessThan(plateVerts, 1500)
        XCTAssertEqual(RoomNumberPlate.mesh(for: RoomSlot(slot: "unknown", x: 0, label: "arbitrary")).vertexCount, 0)

        let slot0 = RoomLayout.guiyuanSlots[0]
        XCTAssertEqual(RoomGeometry.queueBuckets(for: slot0, count: 0).vertexCount, 0)
        XCTAssertEqual(RoomGeometry.queueBuckets(for: slot0, count: 3).vertexCount, RoomGeometry.queueBuckets(for: slot0, count: 99).vertexCount)

        // Complete Guiyuan scene vertex budget < 120,000.
        var allMeshes: [MeshData] = []
        allMeshes.append(contentsOf: RoomGeometry.environment().values)
        allMeshes.append(contentsOf: RoomGeometry.machineBodies().values)
        allMeshes.append(contentsOf: RoomLayout.guiyuanSlots.map { RoomGeometry.statusRing(for: $0, state: .unknown) })
        allMeshes.append(contentsOf: RoomLayout.guiyuanSlots.indices.map { RoomGeometry.garments(slotIndex: $0) })
        allMeshes.append(contentsOf: RoomLayout.guiyuanSlots.map(RoomGeometry.door(for:)))
        allMeshes.append(contentsOf: RoomLayout.guiyuanSlots.map(RoomGeometry.doorGlass(for:)))
        allMeshes.append(contentsOf: RoomLayout.guiyuanSlots.map { RoomGeometry.queueBuckets(for: $0, count: 3) })
        allMeshes.append(contentsOf: RoomLayout.guiyuanSlots.filter { !$0.isDryer }.map(RoomGeometry.water(for:)))
        allMeshes.append(contentsOf: RoomInteractions.windows(for: .guiyuan).map(RoomGeometry.windowSash(for:)))
        allMeshes.append(RoomGeometry.faucetWater())

        let totalVerts = allMeshes.reduce(0) { $0 + $1.vertexCount }
        XCTAssertLessThan(totalVerts, 120_000)
        for mesh in allMeshes {
            XCTAssertGreaterThan(mesh.vertexCount, 0)
            XCTAssertEqual(mesh.normals.count, mesh.vertexCount * 3)
            XCTAssertEqual(mesh.colors.count, mesh.vertexCount * 4)
            XCTAssertEqual(mesh.uvs.count, mesh.vertexCount * 2)
            XCTAssertEqual(mesh.indices.count % 3, 0)
            XCTAssertTrue(mesh.positions.allSatisfy(\.isFinite))
            XCTAssertTrue(mesh.normals.allSatisfy(\.isFinite))
            XCTAssertTrue(mesh.indices.allSatisfy { Int($0) < mesh.vertexCount })
        }
    }

    func testFlushArchitecturalFloorTilesAndCenterDrainGrate() {
        let env = RoomGeometry.environment()
        let paint = env[.paint]!
        let metal = env[.metal]!

        // Center aisle outside the drain grate must hit the flush floor slab at y == 0 (no raised grout boxes).
        let aisleRay = RoomRay(origin: SIMD3<Double>(0.50, 1.0, 1.40), direction: SIMD3<Double>(0, -1, 0))
        let aisleHit = paint.firstSurface(ray: aisleRay, cullBackFaces: true)
        XCTAssertNotNil(aisleHit)
        XCTAssertEqual(Double(aisleHit ?? -1), 1.0, accuracy: 0.001)

        // Center floor drain grate sits flush at (0, ~0.0024, 0.50).
        let drainRay = RoomRay(origin: SIMD3<Double>(0.02, 1.0, 0.50), direction: SIMD3<Double>(0, -1, 0))
        let drainHit = metal.firstSurface(ray: drainRay, cullBackFaces: true)
        XCTAssertNotNil(drainHit)
        XCTAssertEqual(Double(drainHit ?? -1), 0.9976, accuracy: 0.002)
    }
}
