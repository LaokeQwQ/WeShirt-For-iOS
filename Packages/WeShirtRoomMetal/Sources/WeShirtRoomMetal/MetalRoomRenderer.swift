import Foundation
import Metal
import simd
import WeShirtRoomCore
import WeShirtRoomShaderTypes

public enum MetalRoomError: Error, LocalizedError, Sendable {
    case commandQueueUnavailable
    case textureCreationFailed(String)
    case bufferAllocationFailed(String)
    case commandBufferUnavailable
    case encoderUnavailable

    public var errorDescription: String? {
        switch self {
        case .commandQueueUnavailable: return "Failed to create Metal command queue"
        case .textureCreationFailed(let detail): return "Failed to create Metal texture: \(detail)"
        case .bufferAllocationFailed(let detail): return "Failed to allocate Metal buffer: \(detail)"
        case .commandBufferUnavailable: return "Failed to allocate Metal command buffer"
        case .encoderUnavailable: return "Failed to create Metal render command encoder"
        }
    }
}

public struct MetalMeshResource {
    public let vertexBuffer: MTLBuffer
    public let indexBuffer: MTLBuffer
    public let indexCount: Int
    public let vertexCount: Int
    public let material: RoomMaterialKind
    public var modelMatrix: simd_float4x4

    public init(
        vertexBuffer: MTLBuffer,
        indexBuffer: MTLBuffer,
        indexCount: Int,
        vertexCount: Int,
        material: RoomMaterialKind,
        modelMatrix: simd_float4x4 = matrix_identity_float4x4
    ) {
        self.vertexBuffer = vertexBuffer
        self.indexBuffer = indexBuffer
        self.indexCount = indexCount
        self.vertexCount = vertexCount
        self.material = material
        self.modelMatrix = modelMatrix
    }
}

private final class GpuTimingBox: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: TimeInterval?

    func store(_ duration: TimeInterval) {
        lock.lock()
        latest = duration
        lock.unlock()
    }

    func load() -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return latest
    }
}

/// Core Metal 3D laundry room renderer (macOS & iOS).
/// Two-pass forward pipeline: 1 directional shadow map pass + 1 MSAA PBR/PCF/SH-IBL/ACES color pass.
public final class MetalRoomRenderer {
    public static let openDoorAngle: Float = -1.72
    public static let animatedStates: Set<RoomMachineState> = [.running, .finishing]
    public static let contentStates: Set<RoomMachineState> = [.running, .finishing, .review, .awaitingPickup]

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public let shaderLibrary: MTLLibrary

    private let shadowPipeline: MTLRenderPipelineState
    private let surfacesPipeline: MTLRenderPipelineState
    private let drumPipeline: MTLRenderPipelineState
    private let glassPipeline: MTLRenderPipelineState
    private let lightsPipeline: MTLRenderPipelineState
    private let depthWriteState: MTLDepthStencilState
    private let depthReadOnlyState: MTLDepthStencilState
    private let shadowSampler: MTLSamplerState

    private let sampleCount: Int
    private let colorPixelFormat: MTLPixelFormat
    private let depthPixelFormat: MTLPixelFormat = .depth32Float

    private var shadowMapSize: Int = 1024
    private var shadowTexture: MTLTexture?

    // Scene state
    public private(set) var roomScene: RoomSceneKind = .guiyuan
    public private(set) var machines: [String: RoomMachine] = [:]
    public private(set) var positions: [RoomSlot] = []
    private var extraDepth: Float = 0

    private var environmentMeshes: [MetalMeshResource] = []
    private var bodyMeshes: [MetalMeshResource] = []
    private var statusMeshes: [String: MetalMeshResource] = [:]
    private var garmentMeshes: [String: MetalMeshResource] = [:]
    private var garmentAngles: [String: Float] = [:]
    private var doorMeshes: [String: MetalMeshResource] = [:]
    private var glassMeshes: [String: MetalMeshResource] = [:]
    private var doorAngles: [String: Float] = [:]
    private var waterMeshes: [String: MetalMeshResource] = [:]
    private var bucketMeshes: [String: MetalMeshResource] = [:]

    private var windows: [RoomWindow] = []
    private var windowMeshes: [MetalMeshResource] = []
    private var windowPanes: [MetalMeshResource] = []
    private var windowMotions: [FixtureMotion] = []
    public private(set) var windowTravel: [Float] = []

    private var faucetMotion = FixtureMotion(duration: 0.30)
    private var faucetHandleMesh: MetalMeshResource?
    private var faucetWaterMesh: MetalMeshResource?
    private var faucetSplashMesh: MetalMeshResource?

    // Camera & animation state
    public private(set) var yaw: Double = 0
    public private(set) var pitch: Double = RoomOverview.pitch
    public private(set) var zoom: Double = 1.0
    public private(set) var yawVelocity: Double = 0
    public private(set) var eye = SIMD3<Double>(0, 1.8, 5.5)
    public private(set) var target = SIMD3<Double>(0, 0.74, -1.3)
    public private(set) var fieldOfView: Double = 72.0
    private var focusTarget: SIMD3<Double>?
    private var focusDistance: Double = 1.0
    private var cameraGoal: RoomCameraPose?

    private var viewportWidth: Int = 0
    private var viewportHeight: Int = 0
    private var layoutVersion: UInt64 = 0
    private var overviewFit: RoomOverview?
    private var overviewFitWidth: Int = 0
    private var overviewFitHeight: Int = 0
    private var overviewFitLayout: UInt64 = .max

    // Stats & GPU timing
    private let gpuTimingBox = GpuTimingBox()
    public private(set) var renderedFrames: UInt64 = 0
    public private(set) var rejectedFrames: UInt64 = 0
    public private(set) var disposed: Bool = false

    public var latestGpuDurationSeconds: TimeInterval? {
        gpuTimingBox.load()
    }

    public var currentLayoutVersion: UInt64 { layoutVersion }

    public var isCameraMoving: Bool {
        cameraGoal != nil || abs(yawVelocity) > 0.015
    }

    public var areDoorsAnimating: Bool {
        positions.contains { slot in
            let desired: Float = machines[slot.slot]?.state == .idle ? Self.openDoorAngle : 0
            let current = doorAngles[slot.slot] ?? desired
            return abs(current - desired) > 0.001
        }
    }

    public func hasActiveAnimations(motionEnabled: Bool) -> Bool {
        let runningGarments = motionEnabled && machines.values.contains { Self.animatedStates.contains($0.state) }
        return runningGarments
            || areDoorsAnimating
            || faucetMotion.isMoving
            || windowMotions.contains(where: \.isMoving)
            || isCameraMoving
    }

    public var totalMeshCount: Int {
        environmentMeshes.count + bodyMeshes.count + statusMeshes.count + garmentMeshes.count
            + doorMeshes.count + glassMeshes.count + waterMeshes.count + bucketMeshes.count
            + windowMeshes.count + windowPanes.count
            + (faucetHandleMesh != nil ? 1 : 0)
            + (faucetWaterMesh != nil ? 1 : 0)
            + (faucetSplashMesh != nil ? 1 : 0)
    }

    public func statistics(surfaceReady: Bool, failureEvent: String? = nil) -> RoomRenderStatistics {
        RoomRenderStatistics(
            renderedFrames: renderedFrames,
            rejectedFrames: rejectedFrames,
            engineReady: !disposed,
            surfaceReady: surfaceReady && !disposed,
            shaderCount: RoomShaderLibrary.shaderFileNames.count,
            meshCount: totalMeshCount,
            machineCount: machines.count,
            latestGpuDurationSeconds: latestGpuDurationSeconds,
            failureEvent: failureEvent,
            disposed: disposed,
            cameraMoving: isCameraMoving,
            doorsAnimating: areDoorsAnimating
        )
    }

    public init(
        device: MTLDevice,
        colorPixelFormat: MTLPixelFormat = .bgra8Unorm,
        preferredSampleCount: Int = 4,
        scene: RoomSceneKind = .guiyuan
    ) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else {
            throw MetalRoomError.commandQueueUnavailable
        }
        self.commandQueue = queue
        self.colorPixelFormat = colorPixelFormat
        let resolvedSampleCount: Int
        if device.supportsTextureSampleCount(preferredSampleCount) {
            resolvedSampleCount = preferredSampleCount
        } else if device.supportsTextureSampleCount(2) {
            resolvedSampleCount = 2
        } else {
            resolvedSampleCount = 1
        }
        self.sampleCount = resolvedSampleCount

        let library = try RoomShaderLibrary.loadLibrary(device: device)
        self.shaderLibrary = library

        guard let shadowVert = library.makeFunction(name: "room_shadow_vertex"),
              let mainVert = library.makeFunction(name: "room_main_vertex"),
              let surfacesFrag = library.makeFunction(name: "room_surfaces_fragment"),
              let drumFrag = library.makeFunction(name: "room_drum_fragment"),
              let glassFrag = library.makeFunction(name: "room_glass_fragment"),
              let lightsFrag = library.makeFunction(name: "room_lights_fragment") else {
            throw RoomShaderError.functionMissing("one or more room_* entry points")
        }

        let depthFormat: MTLPixelFormat = .depth32Float
        let shadowDesc = MTLRenderPipelineDescriptor()
        shadowDesc.label = "WeShirt.RoomShadow"
        shadowDesc.vertexFunction = shadowVert
        shadowDesc.fragmentFunction = nil
        shadowDesc.depthAttachmentPixelFormat = depthFormat
        self.shadowPipeline = try device.makeRenderPipelineState(descriptor: shadowDesc)

        func makeMainPipeline(label: String, fragment: MTLFunction, transparent: Bool = false) throws -> MTLRenderPipelineState {
            let desc = MTLRenderPipelineDescriptor()
            desc.label = label
            desc.vertexFunction = mainVert
            desc.fragmentFunction = fragment
            desc.rasterSampleCount = resolvedSampleCount
            desc.colorAttachments[0].pixelFormat = colorPixelFormat
            desc.depthAttachmentPixelFormat = depthFormat
            if transparent {
                desc.colorAttachments[0].isBlendingEnabled = true
                desc.colorAttachments[0].rgbBlendOperation = .add
                desc.colorAttachments[0].alphaBlendOperation = .add
                desc.colorAttachments[0].sourceRGBBlendFactor = .one
                desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                desc.colorAttachments[0].sourceAlphaBlendFactor = .one
                desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: desc)
        }

        self.surfacesPipeline = try makeMainPipeline(label: "WeShirt.RoomSurfaces", fragment: surfacesFrag)
        self.drumPipeline = try makeMainPipeline(label: "WeShirt.RoomDrum", fragment: drumFrag)
        self.glassPipeline = try makeMainPipeline(label: "WeShirt.RoomGlass", fragment: glassFrag, transparent: true)
        self.lightsPipeline = try makeMainPipeline(label: "WeShirt.RoomLights", fragment: lightsFrag)

        let depthWriteDesc = MTLDepthStencilDescriptor()
        depthWriteDesc.depthCompareFunction = .lessEqual
        depthWriteDesc.isDepthWriteEnabled = true
        self.depthWriteState = device.makeDepthStencilState(descriptor: depthWriteDesc)!

        let depthReadOnlyDesc = MTLDepthStencilDescriptor()
        depthReadOnlyDesc.depthCompareFunction = .lessEqual
        depthReadOnlyDesc.isDepthWriteEnabled = false
        self.depthReadOnlyState = device.makeDepthStencilState(descriptor: depthReadOnlyDesc)!

        let samplerDesc = MTLSamplerDescriptor()
        samplerDesc.minFilter = .linear
        samplerDesc.magFilter = .linear
        samplerDesc.compareFunction = .lessEqual
        samplerDesc.sAddressMode = .clampToEdge
        samplerDesc.tAddressMode = .clampToEdge
        self.shadowSampler = device.makeSamplerState(descriptor: samplerDesc)!

        try rebuildShadowTexture(size: shadowMapSize)
        try loadScene(scene)
    }

    public func setShadowMapSize(_ size: Int) throws {
        let clamped = size <= 512 ? 512 : 1024
        guard clamped != shadowMapSize || shadowTexture == nil else { return }
        shadowMapSize = clamped
        try rebuildShadowTexture(size: clamped)
    }

    private func rebuildShadowTexture(size: Int) throws {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: depthPixelFormat,
            width: size,
            height: size,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw MetalRoomError.textureCreationFailed("shadow map \(size)x\(size)")
        }
        tex.label = "WeShirt.RoomShadowMap"
        shadowTexture = tex
    }

    public func loadScene(_ scene: RoomSceneKind) throws {
        guard !disposed else { return }
        roomScene = scene
        machines.removeAll()
        positions.removeAll()
        extraDepth = 0
        clearMachineMeshes()
        environmentMeshes.removeAll()
        windowMeshes.removeAll()
        windowPanes.removeAll()
        faucetHandleMesh = nil
        faucetWaterMesh = nil
        faucetSplashMesh = nil
        faucetMotion = FixtureMotion(duration: 0.30)

        let env = scene == .liuyuan ? RoomGeometry.liuyuanEnvironment() : RoomGeometry.environment(extraDepth: 0)
        for (kind, data) in env {
            if let mesh = try uploadMesh(data, material: kind) {
                environmentMeshes.append(mesh)
            }
        }

        windows = RoomInteractions.windows(for: scene)
        windowMotions = Array(repeating: FixtureMotion(duration: 0.34), count: windows.count)
        windowTravel = Array(repeating: 0, count: windows.count)
        for (index, win) in windows.enumerated() {
            if var sash = try uploadMesh(RoomGeometry.windowSash(for: win), material: .metal) {
                sash.modelMatrix = Self.poseMatrix(center: win.hinge, yaw: win.angle(travel: 0))
                windowMeshes.append(sash)
            }
            if var pane = try uploadMesh(RoomGeometry.windowPane(for: win), material: .glass) {
                pane.modelMatrix = Self.poseMatrix(center: win.hinge, yaw: win.angle(travel: 0))
                windowPanes.append(pane)
            }
            _ = index
        }

        if scene == .guiyuan {
            if var handle = try uploadMesh(RoomGeometry.faucetHandle(), material: .metal) {
                handle.modelMatrix = Self.poseMatrix(center: RoomUtilityLayout.faucetLever, yaw: 0)
                faucetHandleMesh = handle
            }
        }

        resetOverviewCamera()
        if scene == .liuyuan {
            try setMachines([])
        }
    }

    public func setMachines(_ value: [RoomMachine]) throws {
        guard !disposed else { return }
        let preview = roomScene == .liuyuan
        var next: [String: RoomMachine] = [:]
        if !preview {
            for m in value where !m.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if next[m.id] == nil { next[m.id] = m }
            }
        }
        let nextPositions = preview ? RoomLayout.liuyuanSlots : RoomLayout.forMachines(Array(next.values))
        if next == machines && positions == nextPositions { return }

        let previous = machines
        let layoutChanged = positions != nextPositions
        machines = next

        if layoutChanged {
            layoutVersion &+= 1
            clearMachineMeshes()
            positions = nextPositions
            resetOverviewCamera()

            let maxZ = positions.map(\.z).max() ?? 2.7
            let depth = max(0, maxZ - 2.7)
            if roomScene == .guiyuan && depth != extraDepth {
                extraDepth = depth
                environmentMeshes.removeAll()
                for (kind, data) in RoomGeometry.environment(extraDepth: depth) {
                    if let mesh = try uploadMesh(data, material: kind) {
                        environmentMeshes.append(mesh)
                    }
                }
            }
            if !positions.isEmpty {
                for (kind, data) in RoomGeometry.machineBodies(slots: positions) {
                    if let mesh = try uploadMesh(data, material: kind) {
                        bodyMeshes.append(mesh)
                    }
                }
            }
        }

        for (index, slot) in positions.enumerated() {
            let machine = next[slot.slot]
            if doorMeshes[slot.slot] == nil {
                let initialAngle: Float = machine?.state == .idle ? Self.openDoorAngle : 0
                doorAngles[slot.slot] = initialAngle
                if let door = try uploadMesh(RoomGeometry.door(for: slot), material: .steel) {
                    doorMeshes[slot.slot] = door
                }
                if let glass = try uploadMesh(RoomGeometry.doorGlass(for: slot), material: .glass) {
                    glassMeshes[slot.slot] = glass
                }
                updateDoorTransforms(slot: slot, angle: initialAngle)
            }

            if !preview && (previous[slot.slot]?.state != machine?.state || statusMeshes[slot.slot] == nil) {
                let state = machine?.state ?? .unknown
                statusMeshes[slot.slot] = try uploadMesh(RoomGeometry.statusRing(for: slot, state: state), material: .glow)
                updateDoorTransforms(slot: slot, angle: doorAngles[slot.slot] ?? 0)
            }

            if let state = machine?.state, Self.contentStates.contains(state) {
                if garmentMeshes[slot.slot] == nil {
                    garmentMeshes[slot.slot] = try uploadMesh(RoomGeometry.garments(slotIndex: index), material: .cloth)
                    garmentAngles[slot.slot] = 0
                    updateGarmentTransform(slot: slot, angle: 0)
                }
            } else {
                garmentMeshes.removeValue(forKey: slot.slot)
                garmentAngles.removeValue(forKey: slot.slot)
            }

            if !slot.isDryer, let state = machine?.state, Self.animatedStates.contains(state) {
                if waterMeshes[slot.slot] == nil {
                    waterMeshes[slot.slot] = try uploadMesh(RoomGeometry.water(for: slot), material: .paint)
                }
            } else {
                waterMeshes.removeValue(forKey: slot.slot)
            }

            if previous[slot.slot]?.queueCount != machine?.queueCount || layoutChanged {
                bucketMeshes.removeValue(forKey: slot.slot)
                let count = machine?.queueCount ?? 0
                if count > 0 {
                    bucketMeshes[slot.slot] = try uploadMesh(RoomGeometry.queueBuckets(for: slot, count: count), material: .paint)
                }
            }
        }
    }

    public func resetOverviewCamera() {
        cameraGoal = nil
        focusTarget = nil
        yaw = roomScene == .liuyuan ? RoomOverview.liuyuanYaw : 0.0
        pitch = RoomOverview.pitch
        zoom = 1.0
        yawVelocity = 0.0
    }

    public func focusMachine(id: String?, motionEnabled: Bool = true) {
        guard let id else {
            resetOverviewCamera()
            return
        }
        guard roomScene != .liuyuan else { return }
        guard let slot = positions.first(where: { $0.slot == id }) else { return }
        yawVelocity = 0
        let pose = RoomInteractions.focusPose(for: slot)
        if motionEnabled {
            cameraGoal = pose
        } else {
            adoptCameraPose(pose)
        }
    }

    public func focusFacility(_ facility: RoomFacilityKind, motionEnabled: Bool = true) {
        guard roomScene == .guiyuan && RoomLayout.isSurveyedLayout(positions) else { return }
        yawVelocity = 0
        let pose = RoomInteractions.focusPose(for: facility)
        if motionEnabled {
            cameraGoal = pose
        } else {
            adoptCameraPose(pose)
        }
    }

    public func interruptCameraFlight() {
        if cameraGoal != nil {
            adoptCameraPose(RoomCameraPose(eye: eye, target: target))
        }
    }

    public func orbit(deltaX: Double, deltaY: Double) {
        interruptCameraFlight()
        yawVelocity = 0
        yaw = min(max(yaw + deltaX * 0.0035, -.pi), .pi)
        pitch = min(max(pitch + deltaY * 0.0030, 0.16), 1.04)
    }

    public func applyFling(velocityX: Double, motionEnabled: Bool) {
        guard motionEnabled else { return }
        yawVelocity = min(max(-velocityX * 0.0017, -2.0), 2.0)
    }

    public func applyZoom(scaleFactor: Double) {
        guard scaleFactor.isFinite && scaleFactor > 0.01 else { return }
        zoom = min(max(zoom / scaleFactor, 0.46), 1.70)
        yawVelocity = 0
    }

    public enum TapResult: Equatable, Sendable {
        case none
        case machine(String)
        case facility(RoomFacilityKind)
        case toggledWindow(Int)
        case toggledFaucet(Bool)
    }

    public func handleTap(x: Float, y: Float, viewWidth: Int, viewHeight: Int, motionEnabled: Bool) throws -> TapResult {
        guard viewWidth > 0 && viewHeight > 0 else { return .none }
        let ray = RoomLayout.screenRay(
            x: x, y: y, width: viewWidth, height: viewHeight,
            eye: eye, target: target, fovDegrees: fieldOfView
        )
        var bestMachine: (RoomSlot, Double)?
        for slot in positions {
            if let d = slot.intersection(ray: ray), d < (bestMachine?.1 ?? .infinity) {
                bestMachine = (slot, d)
            }
        }
        let surveyed = roomScene == .liuyuan || RoomLayout.isSurveyedLayout(positions)
        let fixture = surveyed ? RoomInteractions.pick(ray: ray, windowTravel: windowTravel, scene: roomScene) : nil

        if let fixture, bestMachine == nil || fixture.1 < bestMachine!.1 {
            if fixture.0 == .faucet {
                faucetMotion.toggle(animate: motionEnabled)
                try updateFaucetMeshes()
                return .toggledFaucet(faucetMotion.isOpen)
            } else if let idx = fixture.0.windowIndex, idx < windowMotions.count {
                windowMotions[idx].toggle(animate: motionEnabled)
                updateWindowTransform(index: idx)
                return .toggledWindow(idx)
            } else if let facility = fixture.0.facilityKind {
                focusFacility(facility, motionEnabled: motionEnabled)
                return .facility(facility)
            }
        } else if let hitSlot = bestMachine?.0, let machine = machines[hitSlot.slot] {
            focusMachine(id: machine.id, motionEnabled: motionEnabled)
            return .machine(machine.id)
        }
        return .none
    }

    public func stepAnimations(deltaSeconds: Double, touching: Bool, motionEnabled: Bool) throws {
        let dt = min(max(deltaSeconds, 0), 0.08)
        if !touching && motionEnabled && abs(yawVelocity) > 0.015 {
            yaw = min(max(yaw + yawVelocity * dt, -.pi), .pi)
            yawVelocity *= exp(-6.0 * dt)
            if abs(yaw) >= .pi { yawVelocity = 0 }
        }
        updateCamera(elapsed: dt, motionEnabled: motionEnabled)

        for idx in 0..<windowMotions.count {
            if windowMotions[idx].step(seconds: dt, animate: motionEnabled) {
                updateWindowTransform(index: idx)
            }
        }
        if faucetMotion.step(seconds: dt, animate: motionEnabled) {
            try updateFaucetMeshes()
        }

        for (index, slot) in positions.enumerated() {
            let desired: Float = machines[slot.slot]?.state == .idle ? Self.openDoorAngle : 0
            let current = doorAngles[slot.slot] ?? desired
            let angle: Float
            if !motionEnabled || abs(current - desired) < 0.004 {
                angle = desired
            } else {
                angle = current + (desired - current) * Float(1.0 - exp(-8.0 * dt))
            }
            if angle != current {
                doorAngles[slot.slot] = angle
                updateDoorTransforms(slot: slot, angle: angle)
            }

            if motionEnabled, let state = machines[slot.slot]?.state, Self.animatedStates.contains(state) {
                let speed = 0.85 + Double(index % 3) * 0.18
                let nextAngle = Float((Double(garmentAngles[slot.slot] ?? 0) + dt * speed).truncatingRemainder(dividingBy: .pi * 2))
                garmentAngles[slot.slot] = nextAngle
                updateGarmentTransform(slot: slot, angle: nextAngle)
            }
        }
    }

    public func updateViewport(width: Int, height: Int) {
        guard width > 0 && height > 0 else { return }
        viewportWidth = width
        viewportHeight = height
        updateCamera(elapsed: 0, motionEnabled: false)
    }

    public func encodeAndCommit(
        renderPassDescriptor: MTLRenderPassDescriptor,
        drawable: MTLDrawable?,
        viewportSize: (width: Int, height: Int),
        onGPUComplete: (@Sendable (TimeInterval) -> Void)? = nil
    ) throws {
        guard !disposed else { return }
        if viewportSize.width != viewportWidth || viewportSize.height != viewportHeight {
            updateViewport(width: viewportSize.width, height: viewportSize.height)
        }
        guard let shadowTex = shadowTexture else {
            throw MetalRoomError.textureCreationFailed("shadow map missing")
        }
        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            rejectedFrames &+= 1
            throw MetalRoomError.commandBufferUnavailable
        }
        commandBuffer.label = "WeShirt.RoomFrame"

        let frameUniforms = makeFrameUniforms()

        // Pass 1: Directional shadow depth pass
        let shadowPass = MTLRenderPassDescriptor()
        shadowPass.depthAttachment.texture = shadowTex
        shadowPass.depthAttachment.loadAction = .clear
        shadowPass.depthAttachment.storeAction = .store
        shadowPass.depthAttachment.clearDepth = 1.0

        guard let shadowEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: shadowPass) else {
            throw MetalRoomError.encoderUnavailable
        }
        shadowEncoder.label = "WeShirt.ShadowPass"
        shadowEncoder.setRenderPipelineState(shadowPipeline)
        shadowEncoder.setDepthStencilState(depthWriteState)
        shadowEncoder.setFrontFacing(.counterClockwise)
        shadowEncoder.setCullMode(.back)
        shadowEncoder.setDepthBias(1.5, slopeScale: 2.0, clamp: 0.01)

        var frameCopy = frameUniforms
        shadowEncoder.setVertexBytes(&frameCopy, length: MemoryLayout<RoomFrameUniforms>.stride, index: 1)

        let opaqueBatches = allOpaqueMeshes()
        for mesh in opaqueBatches where mesh.material.castsShadow {
            var draw = makeDrawUniforms(for: mesh)
            shadowEncoder.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
            shadowEncoder.setVertexBytes(&draw, length: MemoryLayout<RoomDrawUniforms>.stride, index: 2)
            shadowEncoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: mesh.indexCount,
                indexType: .uint32,
                indexBuffer: mesh.indexBuffer,
                indexBufferOffset: 0
            )
        }
        shadowEncoder.endEncoding()

        // Pass 2: Main color pass (opaque PBR + drum + unlit glow, then transparent double-sided glass last)
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0.039, green: 0.067, blue: 0.098, alpha: 1.0)
        renderPassDescriptor.colorAttachments[0].loadAction = .clear
        renderPassDescriptor.depthAttachment.clearDepth = 1.0
        renderPassDescriptor.depthAttachment.loadAction = .clear

        guard let mainEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            throw MetalRoomError.encoderUnavailable
        }
        mainEncoder.label = "WeShirt.MainPass"
        mainEncoder.setFrontFacing(.counterClockwise)
        mainEncoder.setVertexBytes(&frameCopy, length: MemoryLayout<RoomFrameUniforms>.stride, index: 1)
        mainEncoder.setFragmentBytes(&frameCopy, length: MemoryLayout<RoomFrameUniforms>.stride, index: 0)
        mainEncoder.setFragmentTexture(shadowTex, index: 0)
        mainEncoder.setFragmentSamplerState(shadowSampler, index: 0)

        // Opaque meshes with backface culling & depth write
        mainEncoder.setDepthStencilState(depthWriteState)
        mainEncoder.setCullMode(.back)
        for mesh in opaqueBatches {
            switch mesh.material {
            case .drum:
                mainEncoder.setRenderPipelineState(drumPipeline)
            case .glow:
                mainEncoder.setRenderPipelineState(lightsPipeline)
            default:
                mainEncoder.setRenderPipelineState(surfacesPipeline)
            }
            var draw = makeDrawUniforms(for: mesh)
            mainEncoder.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
            mainEncoder.setVertexBytes(&draw, length: MemoryLayout<RoomDrawUniforms>.stride, index: 2)
            mainEncoder.setFragmentBytes(&draw, length: MemoryLayout<RoomDrawUniforms>.stride, index: 1)
            mainEncoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: mesh.indexCount,
                indexType: .uint32,
                indexBuffer: mesh.indexBuffer,
                indexBufferOffset: 0
            )
        }

        // Transparent porthole & window glass last: depthWrite = false, double-sided (MTLCullMode.none)
        let glassBatches = allGlassMeshes()
        if !glassBatches.isEmpty {
            mainEncoder.setRenderPipelineState(glassPipeline)
            mainEncoder.setDepthStencilState(depthReadOnlyState)
            mainEncoder.setCullMode(.none)
            for mesh in glassBatches {
                var draw = makeDrawUniforms(for: mesh)
                mainEncoder.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
                mainEncoder.setVertexBytes(&draw, length: MemoryLayout<RoomDrawUniforms>.stride, index: 2)
                mainEncoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: mesh.indexCount,
                    indexType: .uint32,
                    indexBuffer: mesh.indexBuffer,
                    indexBufferOffset: 0
                )
            }
        }
        mainEncoder.endEncoding()

        if let drawable {
            commandBuffer.present(drawable)
        }

        let timingBox = self.gpuTimingBox
        commandBuffer.addCompletedHandler { cb in
            let gpuDuration = cb.gpuEndTime - cb.gpuStartTime
            if gpuDuration > 0 {
                timingBox.store(gpuDuration)
                onGPUComplete?(gpuDuration)
            }
        }
        commandBuffer.commit()
        renderedFrames &+= 1
    }

    /// Renders an offscreen BGRA8 snapshot synchronously on the real Metal GPU (used in tests & visual checks).
    public func renderOffscreenSnapshot(
        scene: RoomSceneKind,
        machines list: [RoomMachine] = [],
        width: Int = 320,
        height: Int = 480
    ) throws -> [UInt8] {
        try loadScene(scene)
        if !list.isEmpty {
            try setMachines(list)
        } else if scene == .guiyuan {
            let defaults = RoomLayout.guiyuanSlots.map { slot in
                let st: RoomMachineState = slot.slot == "1" ? .running : (slot.slot == "2" ? .fault : .idle)
                return RoomMachine(
                    id: "preview-\(slot.slot)",
                    slot: slot.slot,
                    label: "Machine \(slot.slot)",
                    state: st,
                    kind: slot.isDryer ? "dryer" : "washer"
                )
            }
            try setMachines(defaults)
        }
        updateViewport(width: width, height: height)
        try stepAnimations(deltaSeconds: 0, touching: false, motionEnabled: false)

        let resolveDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: colorPixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        resolveDesc.usage = [.renderTarget, .shaderRead]
        resolveDesc.storageMode = .shared
        guard let resolveTex = device.makeTexture(descriptor: resolveDesc) else {
            throw MetalRoomError.textureCreationFailed("offscreen resolve color")
        }

        let msaaColorTex: MTLTexture?
        if sampleCount > 1 {
            let msaaDesc = MTLTextureDescriptor()
            msaaDesc.textureType = .type2DMultisample
            msaaDesc.pixelFormat = colorPixelFormat
            msaaDesc.width = width
            msaaDesc.height = height
            msaaDesc.sampleCount = sampleCount
            msaaDesc.usage = [.renderTarget]
            msaaDesc.storageMode = .private
            guard let t = device.makeTexture(descriptor: msaaDesc) else {
                throw MetalRoomError.textureCreationFailed("offscreen MSAA color")
            }
            msaaColorTex = t
        } else {
            msaaColorTex = nil
        }

        let depthDesc = MTLTextureDescriptor()
        depthDesc.textureType = sampleCount > 1 ? .type2DMultisample : .type2D
        depthDesc.pixelFormat = depthPixelFormat
        depthDesc.width = width
        depthDesc.height = height
        depthDesc.sampleCount = sampleCount
        depthDesc.usage = [.renderTarget]
        depthDesc.storageMode = .private
        guard let depthTex = device.makeTexture(descriptor: depthDesc) else {
            throw MetalRoomError.textureCreationFailed("offscreen depth")
        }

        let pass = MTLRenderPassDescriptor()
        if let msaa = msaaColorTex {
            pass.colorAttachments[0].texture = msaa
            pass.colorAttachments[0].resolveTexture = resolveTex
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].texture = resolveTex
            pass.colorAttachments[0].storeAction = .store
        }
        pass.depthAttachment.texture = depthTex
        pass.depthAttachment.storeAction = .dontCare

        // Encode synchronously via a dedicated command buffer wait.
        guard let shadowTex = shadowTexture,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            throw MetalRoomError.commandBufferUnavailable
        }
        let frameUniforms = makeFrameUniforms()
        var frameCopy = frameUniforms

        let shadowPass = MTLRenderPassDescriptor()
        shadowPass.depthAttachment.texture = shadowTex
        shadowPass.depthAttachment.loadAction = .clear
        shadowPass.depthAttachment.storeAction = .store
        shadowPass.depthAttachment.clearDepth = 1.0
        guard let sEnc = commandBuffer.makeRenderCommandEncoder(descriptor: shadowPass) else {
            throw MetalRoomError.encoderUnavailable
        }
        sEnc.setRenderPipelineState(shadowPipeline)
        sEnc.setDepthStencilState(depthWriteState)
        sEnc.setFrontFacing(.counterClockwise)
        sEnc.setCullMode(.back)
        sEnc.setDepthBias(1.5, slopeScale: 2.0, clamp: 0.01)
        sEnc.setVertexBytes(&frameCopy, length: MemoryLayout<RoomFrameUniforms>.stride, index: 1)
        let opaqueBatches = allOpaqueMeshes()
        for mesh in opaqueBatches where mesh.material.castsShadow {
            var draw = makeDrawUniforms(for: mesh)
            sEnc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
            sEnc.setVertexBytes(&draw, length: MemoryLayout<RoomDrawUniforms>.stride, index: 2)
            sEnc.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: .uint32, indexBuffer: mesh.indexBuffer, indexBufferOffset: 0)
        }
        sEnc.endEncoding()

        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.039, green: 0.067, blue: 0.098, alpha: 1.0)
        pass.colorAttachments[0].loadAction = .clear
        pass.depthAttachment.clearDepth = 1.0
        pass.depthAttachment.loadAction = .clear
        guard let mEnc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw MetalRoomError.encoderUnavailable
        }
        mEnc.setFrontFacing(.counterClockwise)
        mEnc.setVertexBytes(&frameCopy, length: MemoryLayout<RoomFrameUniforms>.stride, index: 1)
        mEnc.setFragmentBytes(&frameCopy, length: MemoryLayout<RoomFrameUniforms>.stride, index: 0)
        mEnc.setFragmentTexture(shadowTex, index: 0)
        mEnc.setFragmentSamplerState(shadowSampler, index: 0)
        mEnc.setDepthStencilState(depthWriteState)
        mEnc.setCullMode(.back)
        for mesh in opaqueBatches {
            switch mesh.material {
            case .drum: mEnc.setRenderPipelineState(drumPipeline)
            case .glow: mEnc.setRenderPipelineState(lightsPipeline)
            default: mEnc.setRenderPipelineState(surfacesPipeline)
            }
            var draw = makeDrawUniforms(for: mesh)
            mEnc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
            mEnc.setVertexBytes(&draw, length: MemoryLayout<RoomDrawUniforms>.stride, index: 2)
            mEnc.setFragmentBytes(&draw, length: MemoryLayout<RoomDrawUniforms>.stride, index: 1)
            mEnc.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: .uint32, indexBuffer: mesh.indexBuffer, indexBufferOffset: 0)
        }
        let glassBatches = allGlassMeshes()
        if !glassBatches.isEmpty {
            mEnc.setRenderPipelineState(glassPipeline)
            mEnc.setDepthStencilState(depthReadOnlyState)
            mEnc.setCullMode(.none)
            for mesh in glassBatches {
                var draw = makeDrawUniforms(for: mesh)
                mEnc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
                mEnc.setVertexBytes(&draw, length: MemoryLayout<RoomDrawUniforms>.stride, index: 2)
                mEnc.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: .uint32, indexBuffer: mesh.indexBuffer, indexBufferOffset: 0)
            }
        }
        mEnc.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        renderedFrames &+= 1

        var bgra = [UInt8](repeating: 0, count: width * height * 4)
        resolveTex.getBytes(&bgra, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        // Convert BGRA -> RGBA for consistent inspection
        for i in stride(from: 0, to: bgra.count, by: 4) {
            bgra.swapAt(i, i + 2)
        }
        return bgra
    }

    public func dispose() {
        guard !disposed else { return }
        disposed = true
        clearMachineMeshes()
        environmentMeshes.removeAll()
        windowMeshes.removeAll()
        windowPanes.removeAll()
        faucetHandleMesh = nil
        faucetWaterMesh = nil
        faucetSplashMesh = nil
        shadowTexture = nil
    }

    // MARK: - Private helpers

    private func clearMachineMeshes() {
        bodyMeshes.removeAll()
        statusMeshes.removeAll()
        garmentMeshes.removeAll()
        garmentAngles.removeAll()
        doorMeshes.removeAll()
        glassMeshes.removeAll()
        doorAngles.removeAll()
        waterMeshes.removeAll()
        bucketMeshes.removeAll()
    }

    private func allOpaqueMeshes() -> [MetalMeshResource] {
        var list: [MetalMeshResource] = []
        list.reserveCapacity(totalMeshCount)
        list.append(contentsOf: environmentMeshes)
        list.append(contentsOf: bodyMeshes)
        list.append(contentsOf: doorMeshes.values)
        list.append(contentsOf: garmentMeshes.values)
        list.append(contentsOf: waterMeshes.values)
        list.append(contentsOf: bucketMeshes.values)
        list.append(contentsOf: windowMeshes)
        if let h = faucetHandleMesh { list.append(h) }
        if let w = faucetWaterMesh { list.append(w) }
        if let s = faucetSplashMesh { list.append(s) }
        list.append(contentsOf: statusMeshes.values)
        return list
    }

    private func allGlassMeshes() -> [MetalMeshResource] {
        var list = Array(glassMeshes.values)
        list.append(contentsOf: windowPanes)
        return list
    }

    private func uploadMesh(_ data: MeshData, material: RoomMaterialKind) throws -> MetalMeshResource? {
        guard data.vertexCount > 0 && !data.indices.isEmpty else { return nil }
        var vertices: [RoomVertex] = []
        vertices.reserveCapacity(data.vertexCount)
        for i in 0..<data.vertexCount {
            let p = i * 3
            let c = i * 4
            let u = i * 2
            vertices.append(roomVertexMake(
                data.positions[p], data.positions[p + 1], data.positions[p + 2],
                data.normals[p], data.normals[p + 1], data.normals[p + 2],
                data.colors[c], data.colors[c + 1], data.colors[c + 2], data.colors[c + 3],
                data.uvs[u], data.uvs[u + 1]
            ))
        }
        let vbSize = vertices.count * MemoryLayout<RoomVertex>.stride
        let ibSize = data.indices.count * MemoryLayout<UInt32>.stride
        guard let vb = device.makeBuffer(bytes: vertices, length: vbSize, options: .storageModeShared),
              let ib = device.makeBuffer(bytes: data.indices, length: ibSize, options: .storageModeShared) else {
            throw MetalRoomError.bufferAllocationFailed("material=\(material.rawValue)")
        }
        return MetalMeshResource(
            vertexBuffer: vb,
            indexBuffer: ib,
            indexCount: data.indices.count,
            vertexCount: data.vertexCount,
            material: material
        )
    }

    private func updateDoorTransforms(slot: RoomSlot, angle: Float) {
        let radius = slot.portholeRadius
        let hinge = slot.point(-radius * 0.95, 0.53, 0.365)
        let matrix = Self.poseMatrix(center: hinge, yaw: slot.yaw + angle)
        doorMeshes[slot.slot]?.modelMatrix = matrix
        glassMeshes[slot.slot]?.modelMatrix = matrix
        statusMeshes[slot.slot]?.modelMatrix = matrix
    }

    private func updateGarmentTransform(slot: RoomSlot, angle: Float) {
        let cy = cos(slot.yaw)
        let sy = sin(slot.yaw)
        let ca = cos(angle)
        let sa = sin(angle)
        let radius = slot.portholeRadius
        let scale = radius * 0.70
        let center = slot.point(0, 0.53 - radius * 0.07, 0.247)
        let col0 = SIMD4<Float>(cy * ca * scale, sa * scale, -sy * ca * scale, 0)
        let col1 = SIMD4<Float>(-cy * sa * scale, ca * scale, sy * sa * scale, 0)
        let col2 = SIMD4<Float>(sy * scale, 0, cy * scale, 0)
        let col3 = SIMD4<Float>(Float(center.x), Float(center.y), Float(center.z), 1)
        garmentMeshes[slot.slot]?.modelMatrix = simd_float4x4(col0, col1, col2, col3)
    }

    private func updateWindowTransform(index: Int) {
        guard index < windows.count else { return }
        let travel = windowMotions[index].position
        windowTravel[index] = travel
        let win = windows[index]
        let matrix = Self.poseMatrix(center: win.hinge, yaw: win.angle(travel: travel))
        if index < windowMeshes.count { windowMeshes[index].modelMatrix = matrix }
        if index < windowPanes.count { windowPanes[index].modelMatrix = matrix }
    }

    private func updateFaucetMeshes() throws {
        let opening = faucetMotion.position
        faucetHandleMesh?.modelMatrix = Self.poseMatrix(center: RoomUtilityLayout.faucetLever, yaw: opening * -1.28)
        let flow = min(max((opening - 0.12) / 0.88, 0), 1)
        if flow > 0.005 {
            if faucetWaterMesh == nil {
                faucetWaterMesh = try uploadMesh(RoomGeometry.faucetWater(), material: .paint)
            }
            faucetWaterMesh?.modelMatrix = Self.poseMatrix(
                center: RoomUtilityLayout.faucetSpout, yaw: 0,
                verticalScale: flow, horizontalScale: 0.16 + 0.84 * flow
            )
        } else {
            faucetWaterMesh = nil
        }
        let splash = min(max((flow - 0.92) / 0.08, 0), 1)
        if splash > 0.005 {
            if faucetSplashMesh == nil {
                faucetSplashMesh = try uploadMesh(RoomGeometry.faucetSplash(), material: .paint)
            }
            let floor = SIMD3<Double>(RoomUtilityLayout.faucetSpout.x, 0, RoomUtilityLayout.faucetSpout.z)
            faucetSplashMesh?.modelMatrix = Self.poseMatrix(center: floor, yaw: 0, verticalScale: 1, horizontalScale: splash)
        } else {
            faucetSplashMesh = nil
        }
    }

    private func adoptCameraPose(_ pose: RoomCameraPose) {
        cameraGoal = nil
        eye = pose.eye
        target = pose.target
        focusTarget = pose.target
        focusDistance = max(pose.distance, 0.25)
        let offset = pose.eye - pose.target
        yaw = atan2(offset.x, offset.z)
        pitch = asin(min(max(offset.y / focusDistance, -1.0), 1.0))
        zoom = 1.0
    }

    private func updateCamera(elapsed: Double, motionEnabled: Bool) {
        guard viewportWidth > 0 && viewportHeight > 0 else { return }
        let aspect = Double(viewportWidth) / Double(viewportHeight)
        let surveyed = roomScene == .liuyuan || RoomLayout.isSurveyedLayout(positions)
        fieldOfView = surveyed ? (aspect < 0.85 ? 72.0 : 58.0) : 45.0

        if surveyed && (overviewFit == nil || overviewFitWidth != viewportWidth || overviewFitHeight != viewportHeight || overviewFitLayout != layoutVersion) {
            overviewFit = RoomOverview.fit(slots: positions, aspect: aspect, fovDegrees: fieldOfView, scene: roomScene)
            overviewFitWidth = viewportWidth
            overviewFitHeight = viewportHeight
            overviewFitLayout = layoutVersion
        }
        let overviewTarget = surveyed ? (overviewFit?.target ?? SIMD3(0, 0.74, -1.0)) : SIMD3<Double>(0, 0.8, -0.15 + Double(extraDepth) / 2.0)
        let orbitTarget = focusTarget ?? overviewTarget
        let rawDist: Double
        if focusTarget != nil {
            rawDist = focusDistance * zoom
        } else if surveyed {
            rawDist = (overviewFit?.distance ?? 5.4) * zoom
        } else {
            let halfW = positions.map { Double(abs($0.x) + 0.7) }.max() ?? 6.2
            let hFit = halfW / (tan(fieldOfView * .pi / 360.0) * aspect) * 1.12
            rawDist = max(max(10.2, hFit), (6.7 + Double(extraDepth)) * 1.25) * zoom
        }
        let minDist = focusTarget != nil ? 0.45 : (surveyed ? 1.9 : 5.0)
        let distance = min(max(rawDist, minDist), 120.0)

        if let goal = cameraGoal {
            let next = RoomCameraPose(eye: eye, target: target).approach(goal: goal, seconds: elapsed)
            eye = next.eye
            target = next.target
            if next.near(goal) || !motionEnabled {
                adoptCameraPose(goal)
            }
        } else {
            target = orbitTarget
            eye = target + SIMD3<Double>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
        }
    }

    private func makeFrameUniforms() -> RoomFrameUniforms {
        let aspect = Float(max(viewportWidth, 1)) / Float(max(viewportHeight, 1))
        let proj = Self.perspectiveMatrix(fovRadians: Float(fieldOfView * .pi / 180.0), aspect: aspect, near: 0.1, far: 120.0)
        let view = Self.lookAtMatrix(
            eye: SIMD3<Float>(Float(eye.x), Float(eye.y), Float(eye.z)),
            target: SIMD3<Float>(Float(target.x), Float(target.y), Float(target.z)),
            up: SIMD3<Float>(0, 1, 0)
        )
        let lightDir = simd_normalize(SIMD3<Float>(-0.35, -1.0, -0.4))
        let lightCenter = SIMD3<Float>(0, 0.9, 1.0)
        let lightEye = lightCenter - lightDir * 7.5
        let lightView = Self.lookAtMatrix(eye: lightEye, target: lightCenter, up: SIMD3<Float>(0, 1, 0))
        let lightProj = Self.orthographicMatrix(left: -4.2, right: 4.2, bottom: -4.5, top: 4.5, near: 0.5, far: 16.0)

        var u = RoomFrameUniforms()
        u.viewProjection = proj * view
        u.lightViewProjection = lightProj * lightView
        u.cameraPosition = SIMD3<Float>(Float(eye.x), Float(eye.y), Float(eye.z))
        u.exposure = 1.15
        u.lightDirection = lightDir
        u.shadowBias = 0.0025
        u.lightColor = SIMD3<Float>(2.4, 2.30, 2.11)
        u.ambientStrength = 0.58
        return u
    }

    private func makeDrawUniforms(for mesh: MetalMeshResource) -> RoomDrawUniforms {
        var u = RoomDrawUniforms()
        u.modelMatrix = mesh.modelMatrix
        let upper = simd_float3x3(
            SIMD3(mesh.modelMatrix.columns.0.x, mesh.modelMatrix.columns.0.y, mesh.modelMatrix.columns.0.z),
            SIMD3(mesh.modelMatrix.columns.1.x, mesh.modelMatrix.columns.1.y, mesh.modelMatrix.columns.1.z),
            SIMD3(mesh.modelMatrix.columns.2.x, mesh.modelMatrix.columns.2.y, mesh.modelMatrix.columns.2.z)
        )
        let invT = upper.inverse.transpose
        u.normalMatrix = simd_float4x4(
            SIMD4(invT.columns.0, 0),
            SIMD4(invT.columns.1, 0),
            SIMD4(invT.columns.2, 0),
            SIMD4(0, 0, 0, 1)
        )
        u.roughness = mesh.material.roughness
        u.metallic = mesh.material.metallic
        u.padding0 = 0
        u.padding1 = 0
        return u
    }

    public static func poseMatrix(
        center: SIMD3<Double>,
        yaw: Float,
        verticalScale: Float = 1,
        horizontalScale: Float = 1
    ) -> simd_float4x4 {
        let c = cos(yaw)
        let s = sin(yaw)
        return simd_float4x4(
            SIMD4<Float>(c * horizontalScale, 0, -s * horizontalScale, 0),
            SIMD4<Float>(0, verticalScale, 0, 0),
            SIMD4<Float>(s * horizontalScale, 0, c * horizontalScale, 0),
            SIMD4<Float>(Float(center.x), Float(center.y), Float(center.z), 1)
        )
    }

    /// Right-handed perspective matrix targeting Metal clip-space Z in [0, 1].
    public static func perspectiveMatrix(fovRadians: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let ys = 1.0 / tan(fovRadians * 0.5)
        let xs = ys / max(aspect, 0.01)
        let zs = far / (near - far)
        return simd_float4x4(
            SIMD4<Float>(xs, 0, 0, 0),
            SIMD4<Float>(0, ys, 0, 0),
            SIMD4<Float>(0, 0, zs, -1),
            SIMD4<Float>(0, 0, near * zs, 0)
        )
    }

    /// Right-handed orthographic matrix targeting Metal clip-space Z in [0, 1].
    public static func orthographicMatrix(
        left: Float, right: Float, bottom: Float, top: Float, near: Float, far: Float
    ) -> simd_float4x4 {
        let rl = right - left
        let tb = top - bottom
        let nf = near - far
        return simd_float4x4(
            SIMD4<Float>(2.0 / rl, 0, 0, 0),
            SIMD4<Float>(0, 2.0 / tb, 0, 0),
            SIMD4<Float>(0, 0, 1.0 / nf, 0),
            SIMD4<Float>(-(right + left) / rl, -(top + bottom) / tb, near / nf, 1)
        )
    }

    public static func lookAtMatrix(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let zAxis = simd_normalize(eye - target)
        let xAxis = simd_normalize(simd_cross(up, zAxis))
        let yAxis = simd_cross(zAxis, xAxis)
        return simd_float4x4(
            SIMD4<Float>(xAxis.x, yAxis.x, zAxis.x, 0),
            SIMD4<Float>(xAxis.y, yAxis.y, zAxis.y, 0),
            SIMD4<Float>(xAxis.z, yAxis.z, zAxis.z, 0),
            SIMD4<Float>(-simd_dot(xAxis, eye), -simd_dot(yAxis, eye), -simd_dot(zAxis, eye), 1)
        )
    }
}
