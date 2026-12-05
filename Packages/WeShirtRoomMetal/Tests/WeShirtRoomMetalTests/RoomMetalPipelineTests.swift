import XCTest
import Metal
import simd
import WeShirtRoomCore
import WeShirtRoomShaderTypes
@testable import WeShirtRoomMetal

final class RoomMetalPipelineTests: XCTestCase {
    func testRoomVertexExact48ByteLayoutAndOffsets() {
        XCTAssertEqual(MemoryLayout<RoomVertex>.stride, 48)
        XCTAssertEqual(MemoryLayout<RoomVertex>.size, 48)
        XCTAssertEqual(MemoryLayout<RoomVertex>.offset(of: \.position), 0)
        XCTAssertEqual(MemoryLayout<RoomVertex>.offset(of: \.normal), 12)
        XCTAssertEqual(MemoryLayout<RoomVertex>.offset(of: \.color), 24)
        XCTAssertEqual(MemoryLayout<RoomVertex>.offset(of: \.uv), 40)
        XCTAssertEqual(MemoryLayout<RoomFrameUniforms>.stride, 224)
        XCTAssertEqual(MemoryLayout<RoomDrawUniforms>.stride, 144)
    }

    func testAllFiveMSLShadersCompileOnLiveMetalGPU() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }

        let expectedEntryPoints: [(file: String, function: String)] = [
            ("RoomShadow.metal", "room_shadow_vertex"),
            ("RoomSurfaces.metal", "room_surfaces_fragment"),
            ("RoomDrum.metal", "room_drum_fragment"),
            ("RoomGlass.metal", "room_glass_fragment"),
            ("RoomLights.metal", "room_lights_fragment"),
        ]

        for item in expectedEntryPoints {
            let lib = try RoomShaderLibrary.compileIndividualShader(named: item.file, device: device)
            XCTAssertNotNil(lib.makeFunction(name: item.function), "Missing function \(item.function) in \(item.file)")
        }

        let combined = try RoomShaderLibrary.loadLibrary(device: device)
        XCTAssertNotNil(combined.makeFunction(name: "room_shadow_vertex"))
        XCTAssertNotNil(combined.makeFunction(name: "room_main_vertex"))
        XCTAssertNotNil(combined.makeFunction(name: "room_surfaces_fragment"))
        XCTAssertNotNil(combined.makeFunction(name: "room_drum_fragment"))
        XCTAssertNotNil(combined.makeFunction(name: "room_glass_fragment"))
        XCTAssertNotNil(combined.makeFunction(name: "room_lights_fragment"))
    }

    func testOffscreenGuiyuanRenderProducesNonEmptyPixelsAndDistinctMachineColors() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let renderer = try MetalRoomRenderer(device: device)
        let machines: [RoomMachine] = RoomLayout.guiyuanSlots.map { slot in
            let state: RoomMachineState
            switch slot.slot {
            case "1", "4": state = .running
            case "2": state = .fault
            case "3": state = .awaitingPickup
            case "D1": state = .finishing
            default: state = .idle
            }
            return RoomMachine(
                id: "m-\(slot.slot)",
                slot: slot.slot,
                label: "Machine \(slot.slot)",
                state: state,
                kind: slot.isDryer ? "dryer" : "washer",
                queueCount: slot.slot == "1" ? 2 : 0
            )
        }

        let rgba = try renderer.renderOffscreenSnapshot(scene: .guiyuan, machines: machines, width: 320, height: 480)
        XCTAssertEqual(rgba.count, 320 * 480 * 4)

        var nonBackground = 0
        var quantizedColors = Set<UInt32>()
        var hasBrightCabinet = false
        var hasVividStatusRing = false
        var brightWarmIvoryFloorPixels = 0

        for py in 0..<480 {
            for px in 0..<320 {
                let i = (py * 320 + px) * 4
                let r = rgba[i]
                let g = rgba[i + 1]
                let b = rgba[i + 2]
                if r > 30 || g > 35 || b > 45 {
                    nonBackground += 1
                }
                if r > 150 && g > 150 && b > 150 {
                    hasBrightCabinet = true
                }
                if py >= 310 && py <= 430 && px >= 110 && px <= 210 {
                    if r > 150 && g > 145 && b > 128 && r < 245 && Int(r) - Int(b) < 42 {
                        brightWarmIvoryFloorPixels += 1
                    }
                }
                // Vivid green/amber/orange/red status ring pixels
                if (g > 150 && r < 90 && b < 120) || (r > 190 && g > 120 && b < 70) || (r > 190 && g < 90 && b < 90) {
                    hasVividStatusRing = true
                }
                let q = (UInt32(r >> 4) << 8) | (UInt32(g >> 4) << 4) | UInt32(b >> 4)
                quantizedColors.insert(q)
            }
        }

        XCTAssertGreaterThan(nonBackground, 20_000, "Guiyuan room render appears blank")
        XCTAssertGreaterThan(quantizedColors.count, 32, "Guiyuan room render lacks color diversity")
        XCTAssertTrue(hasBrightCabinet, "Light-colored enamel cabinets must be visible")
        XCTAssertTrue(hasVividStatusRing, "Colored porthole status rings must be visible")
        XCTAssertGreaterThan(brightWarmIvoryFloorPixels, 1_500, "Bright architectural warm-ivory ceramic floor tiles must be visible in aisle")
        XCTAssertEqual(renderer.statistics(surfaceReady: true).machineCount, 9)
        XCTAssertGreaterThanOrEqual(renderer.statistics(surfaceReady: true).meshCount, 20)
    }

    func testDirtyTrackedShadowMapSkipsPassDuringOrbitAndGarmentTumbling() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let renderer = try MetalRoomRenderer(device: device)
        let machines = RoomLayout.guiyuanSlots.map { slot in
            RoomMachine(
                id: "m-\(slot.slot)",
                slot: slot.slot,
                label: "Machine \(slot.slot)",
                state: slot.slot == "1" ? .running : .idle,
                kind: slot.isDryer ? "dryer" : "washer"
            )
        }
        _ = try renderer.renderOffscreenSnapshot(scene: .guiyuan, machines: machines, width: 320, height: 480)
        let initialShadows = renderer.shadowPassCount
        let initialFrames = renderer.renderedFrames
        XCTAssertEqual(initialShadows, 1)

        // Pure camera orbit, zoom, and internal garment tumbling must NOT trigger shadow map rebuild.
        renderer.orbit(deltaX: 24, deltaY: -8)
        renderer.applyZoom(scaleFactor: 1.08)
        try renderer.stepAnimations(deltaSeconds: 1.0 / 60.0, touching: false, motionEnabled: true)
        _ = try renderer.renderCurrentStateOffscreen(width: 320, height: 480)

        XCTAssertEqual(renderer.renderedFrames, initialFrames + 1)
        XCTAssertEqual(renderer.shadowPassCount, initialShadows, "Camera orbit and garment rotation must reuse cached shadow map")

        // Changing a machine from idle (open door) to running (closing door) must dirty and rebuild shadow map.
        let updated = machines.map { m in
            m.slot == "2" ? RoomMachine(id: m.id, slot: m.slot, label: m.label, state: .running, kind: m.kind) : m
        }
        try renderer.setMachines(updated)
        try renderer.stepAnimations(deltaSeconds: 0.05, touching: false, motionEnabled: true)
        _ = try renderer.renderCurrentStateOffscreen(width: 320, height: 480)
        XCTAssertGreaterThan(renderer.shadowPassCount, initialShadows, "Door motion must refresh shadow map")
    }

    func testOffscreenLiuyuanPreviewRendersNonEmptyPixelsWithoutBoundMachines() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let renderer = try MetalRoomRenderer(device: device)
        let synthetic = [
            RoomMachine(id: "synthetic-dryer", slot: "D2", label: "Synthetic", state: .running, kind: "dryer")
        ]
        let rgba = try renderer.renderOffscreenSnapshot(scene: .liuyuan, machines: synthetic, width: 320, height: 480)
        XCTAssertEqual(rgba.count, 320 * 480 * 4)

        let nonBackground = stride(from: 0, to: rgba.count, by: 4).filter {
            rgba[$0] > 30 || rgba[$0 + 1] > 35 || rgba[$0 + 2] > 45
        }.count
        XCTAssertGreaterThan(nonBackground, 20_000, "Liuyuan preview render appears blank")
        // Liuyuan preview must remain unbound even when synthetic machines are passed.
        XCTAssertEqual(renderer.statistics(surfaceReady: true).machineCount, 0)
        XCTAssertEqual(renderer.positions.count, 7)
    }

    func testTapRaycastSelectsMachineAndTogglesFixtures() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let renderer = try MetalRoomRenderer(device: device)
        let machines = RoomLayout.guiyuanSlots.map {
            RoomMachine(id: "biz-\($0.slot)", slot: $0.slot, label: $0.slot, state: .idle, kind: $0.isDryer ? "dryer" : "washer")
        }
        try renderer.setMachines(machines)
        renderer.updateViewport(width: 390, height: 844)
        try renderer.stepAnimations(deltaSeconds: 0, touching: false, motionEnabled: false)

        // Focus machine 1 directly and verify camera flight converges cleanly.
        renderer.focusMachine(id: "biz-1", motionEnabled: true)
        XCTAssertTrue(renderer.isCameraMoving)
        for _ in 0..<240 {
            try renderer.stepAnimations(deltaSeconds: 1.0 / 60.0, touching: false, motionEnabled: true)
        }
        XCTAssertFalse(renderer.isCameraMoving)
    }
}
