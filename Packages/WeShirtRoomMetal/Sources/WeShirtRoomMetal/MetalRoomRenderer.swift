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
    public var modelMatrix: simd_float4x4 {
        didSet { normalMatrix = Self.computeNormalMatrix(modelMatrix) }
    }
    public private(set) var normalMatrix: simd_float4x4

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
        self.normalMatrix = Self.computeNormalMatrix(modelMatrix)
    }

    public static func computeNormalMatrix(_ model: simd_float4x4) -> simd_float4x4 {
        let upper = simd_float3x3(
            SIMD3(model.columns.0.x, model.columns.0.y, model.columns.0.z),
            SIMD3(model.columns.1.x, model.columns.1.y, model.columns.1.z),
            SIMD3(model.columns.2.x, model.columns.2.y, model.columns.2.z)
        )
        let invT = upper.inverse.transpose
        return simd_float4x4(
            SIMD4(invT.columns.0, 0),
            SIMD4(invT.columns.1, 0),
            SIMD4(invT.columns.2, 0),
            SIMD4(0, 0, 0, 1)
        )
    }
}

/// Internal reference-type draw node keeping precomputed `RoomDrawUniforms` (including cached `normalMatrix`)
/// so animated transforms update in-place with zero per-frame heap allocations or matrix inversions.
private final class DrawNode {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int
    let vertexCount: Int
    let material: RoomMaterialKind
    var drawUniforms: RoomDrawUniforms

    init(
        vertexBuffer: MTLBuffer,
        indexBuffer: MTLBuffer,
        indexCount: Int,
        vertexCount: Int,
        material: RoomMaterialKind,
        roomHalfWidth: Float,
        roomRearZ: Float,
        modelMatrix: simd_float4x4 = matrix_identity_float4x4
    ) {
        self.vertexBuffer = vertexBuffer
        self.indexBuffer = indexBuffer
        self.indexCount = indexCount
        self.vertexCount = vertexCount
        self.material = material
        var u = RoomDrawUniforms()
        u.modelMatrix = modelMatrix
        u.normalMatrix = MetalMeshResource.computeNormalMatrix(modelMatrix)
        u.roughness = material.roughness
        u.metallic = material.metallic
        u.padding0 = roomHalfWidth
        u.padding1 = roomRearZ
        self.drawUniforms = u
    }

    func setModelMatrix(_ matrix: simd_float4x4) {
        drawUniforms.modelMatrix = matrix
        drawUniforms.normalMatrix = MetalMeshResource.computeNormalMatrix(matrix)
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
/// Two-pass forward pipeline with dirty-tracked directional shadow caching, pipeline-grouped draw buckets,
/// cached normal matrices (zero per-frame heap allocations/inversions), and non-blocking 3-frame semaphore.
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
    private var shadowMapDirty: Bool = true

    /// Non-blocking 3-frame in-flight limiter preventing GPU queue pile-up without stalling the main thread.
    private let inFlightSemaphore = DispatchSemaphore(value: 3)

    // Scene state
    public private(set) var roomScene: RoomSceneKind = .guiyuan
    public private(set) var machines: [String: RoomMachine] = [:]
    public private(set) var positions: [RoomSlot] = []
    private var extraDepth: Float = 0

    private var environmentNodes: [DrawNode] = []
    private var bodyNodes: [DrawNode] = []
    private var statusNodes: [String: DrawNode] = [:]
    private var garmentNodes: [String: DrawNode] = [:]
    private var garmentAngles: [String: Float] = [:]
    private var doorNodes: [String: DrawNode] = [:]
    private var glassNodes: [String: DrawNode] = [:]
    private var doorAngles: [String: Float] = [:]
    private var waterNodes: [String: DrawNode] = [:]
    private var bucketNodes: [String: DrawNode] = [:]

    private var windows: [RoomWindow] = []
    private var windowNodes: [DrawNode] = []
    private var windowPaneNodes: [DrawNode] = []
    private var windowMotions: [FixtureMotion] = []
    public private(set) var windowTravel: [Float] = []

    private var faucetMotion = FixtureMotion(duration: 0.30)
    private var faucetHandleNode: DrawNode?
    private var faucetWaterNode: DrawNode?
    private var faucetSplashNode: DrawNode?

    // Pre-sorted pipeline draw caches (rebuilt only when geometry membership changes, never per frame).
    private var drawCacheDirty: Bool = true
    private var cachedShadowCasters: [DrawNode] = []
    private var cachedSurfaceNodes: [DrawNode] = []
    private var cachedDrumNodes: [DrawNode] = []
    private var cachedGlowNodes: [DrawNode] = []
    private var cachedGlassNodes: [DrawNode] = []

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

    // Cached static light projection (independent of camera orbit/zoom).
    private static let lightDirectionNormalized: SIMD3<Float> = simd_normalize(SIMD3<Float>(-0.42, -1.0, -0.35))
    private static let cachedLightViewProjection: simd_float4x4 = {
        let lightCenter = SIMD3<Float>(0, 0.9, 1.0)
        let lightEye = lightCenter - lightDirectionNormalized * 7.5
        let lightView = MetalRoomRenderer.lookAtMatrix(eye: lightEye, target: lightCenter, up: SIMD3<Float>(0, 1, 0))
        let lightProj = MetalRoomRenderer.orthographicMatrix(left: -4.2, right: 4.2, bottom: -4.5, top: 4.5, near: 0.5, far: 16.0)
        return lightProj * lightView
    }()

    // Stats & GPU timing
    private let gpuTimingBox = GpuTimingBox()
    public private(set) var renderedFrames: UInt64 = 0
    public private(set) var shadowPassCount: UInt64 = 0
    public private(set) var rejectedFrames: UInt64 = 0
    public private(set) var disposed: Bool = false

    private var roomHalfWidth: Float { roomScene == .liuyuan ? 1.72 : 2.05 }
    private var roomRearZ: Float { roomScene == .liuyuan ? RoomUtilityLayout.liuyuanRearWall : -2.10 }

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
        environmentNodes.count + bodyNodes.count + statusNodes.count + garmentNodes.count
            + doorNodes.count + glassNodes.count + waterNodes.count + bucketNodes.count
            + windowNodes.count + windowPaneNodes.count
            + (faucetHandleNode != nil ? 1 : 0)
            + (faucetWaterNode != nil ? 1 : 0)
            + (faucetSplashNode != nil ? 1 : 0)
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
        shadowMapDirty = true
    }

    public func loadScene(_ scene: RoomSceneKind) throws {
        guard !disposed else { return }
        roomScene = scene
        machines.removeAll()
        positions.removeAll()
        extraDepth = 0
        clearMachineMeshes()
        environmentNodes.removeAll()
        windowNodes.removeAll()
        windowPaneNodes.removeAll()
        faucetHandleNode = nil
        faucetWaterNode = nil
        faucetSplashNode = nil
        faucetMotion = FixtureMotion(duration: 0.30)

        let env = scene == .liuyuan ? RoomGeometry.liuyuanEnvironment() : RoomGeometry.environment(extraDepth: 0)
        for (kind, data) in env {
            if let node = try uploadNode(data, material: kind) {
                environmentNodes.append(node)
            }
        }

        windows = RoomInteractions.windows(for: scene)
        windowMotions = Array(repeating: FixtureMotion(duration: 0.34), count: windows.count)
        windowTravel = Array(repeating: 0, count: windows.count)
        for win in windows {
            if let sash = try uploadNode(RoomGeometry.windowSash(for: win), material: .metal) {
                sash.setModelMatrix(Self.poseMatrix(center: win.hinge, yaw: win.angle(travel: 0)))
                windowNodes.append(sash)
            }
            if let pane = try uploadNode(RoomGeometry.windowPane(for: win), material: .glass) {
                pane.setModelMatrix(Self.poseMatrix(center: win.hinge, yaw: win.angle(travel: 0)))
                windowPaneNodes.append(pane)
            }
        }

        if scene == .guiyuan {
            if let handle = try uploadNode(RoomGeometry.faucetHandle(), material: .metal) {
                handle.setModelMatrix(Self.poseMatrix(center: RoomUtilityLayout.faucetLever, yaw: 0))
                faucetHandleNode = handle
            }
        }

        drawCacheDirty = true
        shadowMapDirty = true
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
                environmentNodes.removeAll()
                for (kind, data) in RoomGeometry.environment(extraDepth: depth) {
                    if let node = try uploadNode(data, material: kind) {
                        environmentNodes.append(node)
                    }
                }
            }
            if !positions.isEmpty {
                for (kind, data) in RoomGeometry.machineBodies(slots: positions) {
                    if let node = try uploadNode(data, material: kind) {
                        bodyNodes.append(node)
                    }
                }
            }
            drawCacheDirty = true
            shadowMapDirty = true
        }

        var geometryChanged = layoutChanged
        var shadowAffected = layoutChanged

        for (index, slot) in positions.enumerated() {
            let machine = next[slot.slot]
            if doorNodes[slot.slot] == nil {
                let initialAngle: Float = machine?.state == .idle ? Self.openDoorAngle : 0
                doorAngles[slot.slot] = initialAngle
                if let door = try uploadNode(RoomGeometry.door(for: slot), material: .steel) {
                    doorNodes[slot.slot] = door
                    geometryChanged = true
                    shadowAffected = true
                }
                if let glass = try uploadNode(RoomGeometry.doorGlass(for: slot), material: .glass) {
                    glassNodes[slot.slot] = glass
                    geometryChanged = true
                }
                updateDoorTransforms(slot: slot, angle: initialAngle)
            }

            if !preview && (previous[slot.slot]?.state != machine?.state || statusNodes[slot.slot] == nil) {
                let state = machine?.state ?? .unknown
                statusNodes[slot.slot] = try uploadNode(RoomGeometry.statusRing(for: slot, state: state), material: .glow)
                updateDoorTransforms(slot: slot, angle: doorAngles[slot.slot] ?? 0)
                geometryChanged = true
            }

            if let state = machine?.state, Self.contentStates.contains(state) {
                if garmentNodes[slot.slot] == nil {
                    garmentNodes[slot.slot] = try uploadNode(RoomGeometry.garments(slotIndex: index), material: .cloth)
                    garmentAngles[slot.slot] = 0
                    updateGarmentTransform(slot: slot, angle: 0)
                    geometryChanged = true
                }
            } else if garmentNodes.removeValue(forKey: slot.slot) != nil {
                garmentAngles.removeValue(forKey: slot.slot)
                geometryChanged = true
            }

            if !slot.isDryer, let state = machine?.state, Self.animatedStates.contains(state) {
                if waterNodes[slot.slot] == nil {
                    waterNodes[slot.slot] = try uploadNode(RoomGeometry.water(for: slot), material: .paint)
                    geometryChanged = true
                }
            } else if waterNodes.removeValue(forKey: slot.slot) != nil {
                geometryChanged = true
            }

            if previous[slot.slot]?.queueCount != machine?.queueCount || layoutChanged {
                let hadBucket = bucketNodes.removeValue(forKey: slot.slot) != nil
                let count = machine?.queueCount ?? 0
                if count > 0 {
                    bucketNodes[slot.slot] = try uploadNode(RoomGeometry.queueBuckets(for: slot, count: count), material: .paint)
                    geometryChanged = true
                    shadowAffected = true
                } else if hadBucket {
                    geometryChanged = true
                    shadowAffected = true
                }
            }
        }

        if geometryChanged { drawCacheDirty = true }
        if shadowAffected { shadowMapDirty = true }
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
                shadowMapDirty = true
            }

            // Internal drum garments rotate inside opaque cabinets; no shadow map rebuild needed.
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

    /// Encodes shadow (only when `shadowMapDirty`) and main pass using a non-blocking 3-frame semaphore.
    /// Returns `false` when 3 GPU frames are already in flight (signaling backpressure without stalling main thread).
    @discardableResult
    public func encodeAndCommit(
        renderPassDescriptor: MTLRenderPassDescriptor,
        drawable: MTLDrawable?,
        viewportSize: (width: Int, height: Int),
        onGPUComplete: (@Sendable (TimeInterval) -> Void)? = nil
    ) throws -> Bool {
        guard !disposed else { return false }
        guard inFlightSemaphore.wait(timeout: .now()) == .success else {
            rejectedFrames &+= 1
            return false
        }
        var committed = false
        defer {
            if !committed {
                inFlightSemaphore.signal()
            }
        }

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

        rebuildDrawCachesIfNeeded()
        var frameCopy = makeFrameUniforms()

        // Pass 1: Dirty-tracked directional shadow depth pass (skipped during pure orbit/zoom/tumbling).
        if shadowMapDirty {
            try encodeShadowPass(commandBuffer: commandBuffer, shadowTex: shadowTex, frameUniforms: &frameCopy)
            shadowMapDirty = false
            shadowPassCount &+= 1
        }

        // Pass 2: Main color pass (grouped by pipeline: surfaces -> drum -> glow -> glass).
        try encodeMainPass(
            commandBuffer: commandBuffer,
            renderPassDescriptor: renderPassDescriptor,
            shadowTex: shadowTex,
            frameUniforms: &frameCopy
        )

        if let drawable {
            commandBuffer.present(drawable)
        }

        let timingBox = self.gpuTimingBox
        let sem = self.inFlightSemaphore
        commandBuffer.addCompletedHandler { cb in
            sem.signal()
            let gpuDuration = cb.gpuEndTime - cb.gpuStartTime
            if gpuDuration > 0 {
                timingBox.store(gpuDuration)
                onGPUComplete?(gpuDuration)
            }
        }
        commandBuffer.commit()
        committed = true
        renderedFrames &+= 1
        return true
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
        return try renderCurrentStateOffscreen(width: width, height: height)
    }

    /// Renders the renderer's current camera/scene state synchronously offscreen without resetting scene/camera.
    public func renderCurrentStateOffscreen(width: Int = 320, height: Int = 480) throws -> [UInt8] {
        if width != viewportWidth || height != viewportHeight {
            updateViewport(width: width, height: height)
        }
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

        guard let shadowTex = shadowTexture,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            throw MetalRoomError.commandBufferUnavailable
        }
        rebuildDrawCachesIfNeeded()
        var frameCopy = makeFrameUniforms()

        if shadowMapDirty {
            try encodeShadowPass(commandBuffer: commandBuffer, shadowTex: shadowTex, frameUniforms: &frameCopy)
            shadowMapDirty = false
            shadowPassCount &+= 1
        }
        try encodeMainPass(
            commandBuffer: commandBuffer,
            renderPassDescriptor: pass,
            shadowTex: shadowTex,
            frameUniforms: &frameCopy
        )

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        renderedFrames &+= 1

        var bgra = [UInt8](repeating: 0, count: width * height * 4)
        resolveTex.getBytes(&bgra, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        for i in stride(from: 0, to: bgra.count, by: 4) {
            bgra.swapAt(i, i + 2)
        }
        return bgra
    }

    public func dispose() {
        guard !disposed else { return }
        disposed = true
        clearMachineMeshes()
        environmentNodes.removeAll()
        windowNodes.removeAll()
        windowPaneNodes.removeAll()
        faucetHandleNode = nil
        faucetWaterNode = nil
        faucetSplashNode = nil
        cachedShadowCasters.removeAll()
        cachedSurfaceNodes.removeAll()
        cachedDrumNodes.removeAll()
        cachedGlowNodes.removeAll()
        cachedGlassNodes.removeAll()
        shadowTexture = nil
    }

    // MARK: - Pass Encoders

    private func encodeShadowPass(
        commandBuffer: MTLCommandBuffer,
        shadowTex: MTLTexture,
        frameUniforms: inout RoomFrameUniforms
    ) throws {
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
        shadowEncoder.setDepthBias(2.0, slopeScale: 2.5, clamp: 0.015)
        shadowEncoder.setVertexBytes(&frameUniforms, length: MemoryLayout<RoomFrameUniforms>.stride, index: 1)

        let drawStride = MemoryLayout<RoomDrawUniforms>.stride
        for node in cachedShadowCasters {
            shadowEncoder.setVertexBuffer(node.vertexBuffer, offset: 0, index: 0)
            shadowEncoder.setVertexBytes(&node.drawUniforms, length: drawStride, index: 2)
            shadowEncoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: node.indexCount,
                indexType: .uint32,
                indexBuffer: node.indexBuffer,
                indexBufferOffset: 0
            )
        }
        shadowEncoder.endEncoding()
    }

    private func encodeMainPass(
        commandBuffer: MTLCommandBuffer,
        renderPassDescriptor: MTLRenderPassDescriptor,
        shadowTex: MTLTexture,
        frameUniforms: inout RoomFrameUniforms
    ) throws {
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0.039, green: 0.067, blue: 0.098, alpha: 1.0)
        renderPassDescriptor.colorAttachments[0].loadAction = .clear
        renderPassDescriptor.depthAttachment.clearDepth = 1.0
        renderPassDescriptor.depthAttachment.loadAction = .clear

        guard let mainEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            throw MetalRoomError.encoderUnavailable
        }
        mainEncoder.label = "WeShirt.MainPass"
        mainEncoder.setFrontFacing(.counterClockwise)
        mainEncoder.setVertexBytes(&frameUniforms, length: MemoryLayout<RoomFrameUniforms>.stride, index: 1)

        let drawStride = MemoryLayout<RoomDrawUniforms>.stride

        // Opaque passes with backface culling & depth write, grouped strictly by pipeline state.
        mainEncoder.setDepthStencilState(depthWriteState)
        mainEncoder.setCullMode(.back)

        // 1. PBR surfaces (`room_surfaces_fragment`: uses fragment buffer 0, buffer 1, texture 0, sampler 0).
        if !cachedSurfaceNodes.isEmpty {
            mainEncoder.setRenderPipelineState(surfacesPipeline)
            mainEncoder.setFragmentBytes(&frameUniforms, length: MemoryLayout<RoomFrameUniforms>.stride, index: 0)
            mainEncoder.setFragmentTexture(shadowTex, index: 0)
            mainEncoder.setFragmentSamplerState(shadowSampler, index: 0)
            for node in cachedSurfaceNodes {
                mainEncoder.setVertexBuffer(node.vertexBuffer, offset: 0, index: 0)
                mainEncoder.setVertexBytes(&node.drawUniforms, length: drawStride, index: 2)
                mainEncoder.setFragmentBytes(&node.drawUniforms, length: drawStride, index: 1)
                mainEncoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: node.indexCount,
                    indexType: .uint32,
                    indexBuffer: node.indexBuffer,
                    indexBufferOffset: 0
                )
            }
        }

        // 2. Perforated stainless drum (`room_drum_fragment`: uses fragment buffer 0, texture 0, sampler 0; NO buffer 1).
        if !cachedDrumNodes.isEmpty {
            mainEncoder.setRenderPipelineState(drumPipeline)
            if cachedSurfaceNodes.isEmpty {
                mainEncoder.setFragmentBytes(&frameUniforms, length: MemoryLayout<RoomFrameUniforms>.stride, index: 0)
                mainEncoder.setFragmentTexture(shadowTex, index: 0)
                mainEncoder.setFragmentSamplerState(shadowSampler, index: 0)
            }
            for node in cachedDrumNodes {
                mainEncoder.setVertexBuffer(node.vertexBuffer, offset: 0, index: 0)
                mainEncoder.setVertexBytes(&node.drawUniforms, length: drawStride, index: 2)
                mainEncoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: node.indexCount,
                    indexType: .uint32,
                    indexBuffer: node.indexBuffer,
                    indexBufferOffset: 0
                )
            }
        }

        // 3. Unlit status rings & lamps (`room_lights_fragment`: no fragment buffers bound -> zero MTL debug warnings).
        if !cachedGlowNodes.isEmpty {
            mainEncoder.setRenderPipelineState(lightsPipeline)
            for node in cachedGlowNodes {
                mainEncoder.setVertexBuffer(node.vertexBuffer, offset: 0, index: 0)
                mainEncoder.setVertexBytes(&node.drawUniforms, length: drawStride, index: 2)
                mainEncoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: node.indexCount,
                    indexType: .uint32,
                    indexBuffer: node.indexBuffer,
                    indexBufferOffset: 0
                )
            }
        }

        // 4. Transparent double-sided porthole & window glass last (`depthWrite = false`, `cullMode = .none`).
        if !cachedGlassNodes.isEmpty {
            mainEncoder.setRenderPipelineState(glassPipeline)
            mainEncoder.setDepthStencilState(depthReadOnlyState)
            mainEncoder.setCullMode(.none)
            for node in cachedGlassNodes {
                mainEncoder.setVertexBuffer(node.vertexBuffer, offset: 0, index: 0)
                mainEncoder.setVertexBytes(&node.drawUniforms, length: drawStride, index: 2)
                mainEncoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: node.indexCount,
                    indexType: .uint32,
                    indexBuffer: node.indexBuffer,
                    indexBufferOffset: 0
                )
            }
        }

        mainEncoder.endEncoding()
    }

    // MARK: - Private helpers

    private func clearMachineMeshes() {
        bodyNodes.removeAll()
        statusNodes.removeAll()
        garmentNodes.removeAll()
        garmentAngles.removeAll()
        doorNodes.removeAll()
        glassNodes.removeAll()
        doorAngles.removeAll()
        waterNodes.removeAll()
        bucketNodes.removeAll()
        drawCacheDirty = true
    }

    private func rebuildDrawCachesIfNeeded() {
        guard drawCacheDirty else { return }
        drawCacheDirty = false

        cachedShadowCasters.removeAll(keepingCapacity: true)
        cachedSurfaceNodes.removeAll(keepingCapacity: true)
        cachedDrumNodes.removeAll(keepingCapacity: true)
        cachedGlowNodes.removeAll(keepingCapacity: true)
        cachedGlassNodes.removeAll(keepingCapacity: true)

        func classify(_ node: DrawNode) {
            if node.material.castsShadow {
                cachedShadowCasters.append(node)
            }
            switch node.material {
            case .drum:
                cachedDrumNodes.append(node)
            case .glow:
                cachedGlowNodes.append(node)
            case .glass:
                cachedGlassNodes.append(node)
            default:
                cachedSurfaceNodes.append(node)
            }
        }

        for n in environmentNodes { classify(n) }
        for n in bodyNodes { classify(n) }
        for n in doorNodes.values { classify(n) }
        for n in garmentNodes.values { classify(n) }
        for n in waterNodes.values { classify(n) }
        for n in bucketNodes.values { classify(n) }
        for n in windowNodes { classify(n) }
        if let h = faucetHandleNode { classify(h) }
        if let w = faucetWaterNode { classify(w) }
        if let s = faucetSplashNode { classify(s) }
        for n in statusNodes.values { classify(n) }
        for n in glassNodes.values { classify(n) }
        for n in windowPaneNodes { classify(n) }
    }

    private func uploadNode(_ data: MeshData, material: RoomMaterialKind) throws -> DrawNode? {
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
        return DrawNode(
            vertexBuffer: vb,
            indexBuffer: ib,
            indexCount: data.indices.count,
            vertexCount: data.vertexCount,
            material: material,
            roomHalfWidth: roomHalfWidth,
            roomRearZ: roomRearZ
        )
    }

    private func updateDoorTransforms(slot: RoomSlot, angle: Float) {
        let radius = slot.portholeRadius
        let hinge = slot.point(-radius * 0.95, 0.53, 0.365)
        let matrix = Self.poseMatrix(center: hinge, yaw: slot.yaw + angle)
        doorNodes[slot.slot]?.setModelMatrix(matrix)
        glassNodes[slot.slot]?.setModelMatrix(matrix)
        statusNodes[slot.slot]?.setModelMatrix(matrix)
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
        garmentNodes[slot.slot]?.setModelMatrix(simd_float4x4(col0, col1, col2, col3))
    }

    private func updateWindowTransform(index: Int) {
        guard index < windows.count else { return }
        let travel = windowMotions[index].position
        windowTravel[index] = travel
        let win = windows[index]
        let matrix = Self.poseMatrix(center: win.hinge, yaw: win.angle(travel: travel))
        if index < windowNodes.count { windowNodes[index].setModelMatrix(matrix) }
        if index < windowPaneNodes.count { windowPaneNodes[index].setModelMatrix(matrix) }
        shadowMapDirty = true
    }

    private func updateFaucetMeshes() throws {
        let opening = faucetMotion.position
        faucetHandleNode?.setModelMatrix(Self.poseMatrix(center: RoomUtilityLayout.faucetLever, yaw: opening * -1.28))
        let flow = min(max((opening - 0.12) / 0.88, 0), 1)
        if flow > 0.005 {
            if faucetWaterNode == nil {
                faucetWaterNode = try uploadNode(RoomGeometry.faucetWater(), material: .paint)
                drawCacheDirty = true
            }
            faucetWaterNode?.setModelMatrix(Self.poseMatrix(
                center: RoomUtilityLayout.faucetSpout, yaw: 0,
                verticalScale: flow, horizontalScale: 0.16 + 0.84 * flow
            ))
        } else if faucetWaterNode != nil {
            faucetWaterNode = nil
            drawCacheDirty = true
        }
        let splash = min(max((flow - 0.92) / 0.08, 0), 1)
        if splash > 0.005 {
            if faucetSplashNode == nil {
                faucetSplashNode = try uploadNode(RoomGeometry.faucetSplash(), material: .paint)
                drawCacheDirty = true
            }
            let floor = SIMD3<Double>(RoomUtilityLayout.faucetSpout.x, 0, RoomUtilityLayout.faucetSpout.z)
            faucetSplashNode?.setModelMatrix(Self.poseMatrix(center: floor, yaw: 0, verticalScale: 1, horizontalScale: splash))
        } else if faucetSplashNode != nil {
            faucetSplashNode = nil
            drawCacheDirty = true
        }
        shadowMapDirty = true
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

        var u = RoomFrameUniforms()
        u.viewProjection = proj * view
        u.lightViewProjection = Self.cachedLightViewProjection
        u.cameraPosition = SIMD3<Float>(Float(eye.x), Float(eye.y), Float(eye.z))
        u.exposure = 1.04
        u.lightDirection = Self.lightDirectionNormalized
        u.shadowBias = 0.0032
        u.lightColor = SIMD3<Float>(2.05, 1.99, 1.88)
        u.ambientStrength = 0.62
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
