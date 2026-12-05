#if canImport(UIKit)
import UIKit
import MetalKit
import QuartzCore
import WeShirtRoomCore

/// Native iOS MTKView + CADisplayLink host for `MetalRoomRenderer`.
/// Pauses CADisplayLink completely when idle or backgrounded (true 0 FPS) and feeds real
/// `MTLCommandBuffer` GPU timings into `AdaptiveFrameController`.
@MainActor
public final class LaundryRoomMetalView: UIView, RoomRendererProtocol {
    public var onSelectMachine: ((String) -> Void)?
    public var onSelectFacility: ((RoomFacilityKind) -> Void)?
    public var onQualityDowngradeToast: ((String) -> Void)?
    public var onFatalRenderFailure: ((String) -> Void)?

    public var qualityState: QualityState { controller.state() }
    public var renderStatistics: RoomRenderStatistics {
        renderer?.statistics(surfaceReady: mtkView.currentDrawable != nil || hasDrawnOnce, failureEvent: failureEvent)
            ?? RoomRenderStatistics(failureEvent: failureEvent, disposed: isDisposed)
    }

    private let mtkView: MTKView
    private var renderer: MetalRoomRenderer?
    private var controller: AdaptiveFrameController
    private nonisolated(unsafe) var displayLink: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval = 0
    private var nextAllowedFrameTime: CFTimeInterval = 0
    private var lastAppliedFps: Int = -1
    private var lastAppliedScale: Float = -1
    private var hasDrawnOnce: Bool = false
    private var dirty: Bool = true
    private var touching: Bool = false
    private var renderingActive: Bool = true
    private var isDisposed: Bool = false
    private var failureEvent: String?
    private var gestureLayoutVersion: UInt64 = 0
    private var multiTouchDetected: Bool = false
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    public init(frame: CGRect = .zero, scene: RoomSceneKind = .guiyuan) {
        self.controller = AdaptiveFrameController(displayRefreshRate: 60, mode: .auto)
        self.mtkView = MTKView(frame: frame, device: MTLCreateSystemDefaultDevice())
        super.init(frame: frame)

        backgroundColor = UIColor(red: 0.039, green: 0.067, blue: 0.098, alpha: 1.0)
        mtkView.translatesAutoresizingMaskIntoConstraints = false
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = false
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.depthStencilPixelFormat = .depth32Float
        mtkView.sampleCount = (mtkView.device?.supportsTextureSampleCount(4) == true) ? 4 : 1
        mtkView.clearColor = MTLClearColor(red: 0.039, green: 0.067, blue: 0.098, alpha: 1.0)
        mtkView.isUserInteractionEnabled = false
        addSubview(mtkView)
        NSLayoutConstraint.activate([
            mtkView.topAnchor.constraint(equalTo: topAnchor),
            mtkView.bottomAnchor.constraint(equalTo: bottomAnchor),
            mtkView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        setupGestures()
        registerSystemObservers()

        do {
            guard let device = mtkView.device else {
                throw MetalRoomError.commandQueueUnavailable
            }
            self.renderer = try MetalRoomRenderer(
                device: device,
                colorPixelFormat: mtkView.colorPixelFormat,
                preferredSampleCount: mtkView.sampleCount,
                scene: scene
            )
            refreshSystemEnvironment()
            requestFrame()
        } catch {
            failRenderer(error)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    deinit {
        displayLink?.invalidate()
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshSystemEnvironment()
        applyResolutionScale(force: true)
        requestFrame()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        applyResolutionScale(force: true)
        requestFrame()
    }

    // MARK: - RoomRendererProtocol

    public func setScene(_ scene: RoomSceneKind) {
        guard !isDisposed, let renderer else { return }
        guard renderer.roomScene != scene else { return }
        do {
            try renderer.loadScene(scene)
            requestFrame()
        } catch {
            failRenderer(error)
        }
    }

    public func setMachines(_ machines: [RoomMachine]) {
        guard !isDisposed, let renderer else { return }
        do {
            try renderer.setMachines(machines)
            requestFrame()
        } catch {
            failRenderer(error)
        }
    }

    public func setPerformanceMode(_ mode: RoomPerformanceMode) {
        guard !isDisposed else { return }
        controller.setMode(mode)
        do {
            try renderer?.setShadowMapSize(mode == .battery ? 512 : 1024)
        } catch {
            failRenderer(error)
        }
        nextAllowedFrameTime = 0
        requestFrame()
    }

    public func focusMachine(id: String?) {
        guard !isDisposed else { return }
        renderer?.focusMachine(id: id, motionEnabled: !UIAccessibility.isReduceMotionEnabled)
        requestFrame()
    }

    public func focusFacility(_ facility: RoomFacilityKind) {
        guard !isDisposed else { return }
        renderer?.focusFacility(facility, motionEnabled: !UIAccessibility.isReduceMotionEnabled)
        requestFrame()
    }

    public func resetOverviewCamera() {
        guard !isDisposed else { return }
        renderer?.resetOverviewCamera()
        requestFrame()
    }

    public func setRenderingActive(_ active: Bool) {
        guard !isDisposed else { return }
        renderingActive = active
        controller.setForeground(active)
        if active {
            refreshSystemEnvironment()
            lastFrameTimestamp = 0
            nextAllowedFrameTime = 0
            requestFrame()
        } else {
            touching = false
            pauseDisplayLink()
        }
    }

    public func dispose() {
        guard !isDisposed else { return }
        isDisposed = true
        pauseDisplayLink()
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
        observers.removeAll()
        renderer?.dispose()
        renderer = nil
        onSelectMachine = nil
        onSelectFacility = nil
        onQualityDowngradeToast = nil
        onFatalRenderFailure = nil
    }

    // MARK: - Gestures

    private func setupGestures() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        addGestureRecognizer(pinch)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.require(toFail: pan)
        addGestureRecognizer(tap)
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        touching = true
        if (event?.allTouches?.count ?? 0) > 1 {
            multiTouchDetected = true
        } else {
            multiTouchDetected = false
            gestureLayoutVersion = renderer?.currentLayoutVersion ?? 0
        }
        renderer?.interruptCameraFlight()
        requestFrame()
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        touching = false
        requestFrame()
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        touching = false
        multiTouchDetected = true
        requestFrame()
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let renderer else { return }
        switch recognizer.state {
        case .began:
            touching = true
            renderer.interruptCameraFlight()
        case .changed:
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            renderer.orbit(deltaX: Double(-translation.x), deltaY: Double(-translation.y))
        case .ended:
            touching = false
            let vel = recognizer.velocity(in: self)
            renderer.applyFling(velocityX: Double(vel.x), motionEnabled: !UIAccessibility.isReduceMotionEnabled)
        default:
            touching = false
        }
        requestFrame()
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard let renderer else { return }
        if recognizer.state == .began || recognizer.state == .changed {
            touching = true
            multiTouchDetected = true
            renderer.applyZoom(scaleFactor: Double(recognizer.scale))
            recognizer.scale = 1.0
        } else {
            touching = false
        }
        requestFrame()
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended,
              !multiTouchDetected,
              let renderer,
              renderer.currentLayoutVersion == gestureLayoutVersion else { return }
        let pt = recognizer.location(in: self)
        do {
            let result = try renderer.handleTap(
                x: Float(pt.x),
                y: Float(pt.y),
                viewWidth: Int(bounds.width),
                viewHeight: Int(bounds.height),
                motionEnabled: !UIAccessibility.isReduceMotionEnabled
            )
            switch result {
            case .machine(let id): onSelectMachine?(id)
            case .facility(let kind): onSelectFacility?(kind)
            case .toggledWindow, .toggledFaucet, .none: break
            }
            requestFrame()
        } catch {
            failRenderer(error)
        }
    }

    // MARK: - DisplayLink & Adaptive Loop

    private func requestFrame() {
        dirty = true
        guard renderingActive, !isDisposed, failureEvent == nil, renderer != nil else { return }
        ensureDisplayLinkRunning()
    }

    private func ensureDisplayLinkRunning() {
        if let link = displayLink {
            link.isPaused = false
            return
        }
        let link = CADisplayLink(target: self, selector: #selector(onDisplayLink(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func pauseDisplayLink() {
        displayLink?.isPaused = true
    }

    @objc private func onDisplayLink(_ link: CADisplayLink) {
        guard renderingActive, !isDisposed, failureEvent == nil, let renderer else {
            pauseDisplayLink()
            return
        }

        let motionEnabled = !UIAccessibility.isReduceMotionEnabled
        let animated = renderer.hasActiveAnimations(motionEnabled: motionEnabled)
        let moving = touching || renderer.isCameraMoving
        controller.setActivity(interacting: moving, animated: animated)

        let quality = controller.state()
        applyDisplayFrameRate(quality.targetFps)
        applyResolutionScale(force: false)

        if !dirty && !moving && !animated {
            // True 0-FPS idle pause when the laundry room is completely still.
            pauseDisplayLink()
            return
        }

        let now = link.timestamp
        let period = 1.0 / Double(max(1, quality.targetFps))
        if !dirty && nextAllowedFrameTime > 0 && now + 0.001 < nextAllowedFrameTime {
            return
        }

        let dt = lastFrameTimestamp == 0 ? 0 : min(max(now - lastFrameTimestamp, 0), 0.08)
        lastFrameTimestamp = now
        let cpuStart = CACurrentMediaTime()

        do {
            try renderer.stepAnimations(deltaSeconds: dt, touching: touching, motionEnabled: motionEnabled)
            guard let pass = mtkView.currentRenderPassDescriptor,
                  let drawable = mtkView.currentDrawable else {
                return
            }
            let w = Int(mtkView.drawableSize.width)
            let h = Int(mtkView.drawableSize.height)
            guard w > 0 && h > 0 else { return }
            try renderer.encodeAndCommit(
                renderPassDescriptor: pass,
                drawable: drawable,
                viewportSize: (w, h)
            )
            hasDrawnOnce = true
            let cpuDuration = CACurrentMediaTime() - cpuStart
            let missed = nextAllowedFrameTime > 0 ? max(0, now - nextAllowedFrameTime - link.duration) : 0
            let decision = controller.observeFrame(
                timestamp: now,
                gpuSeconds: renderer.latestGpuDurationSeconds,
                cpuSeconds: cpuDuration,
                scheduledBudgetSeconds: period,
                rendererBusy: false,
                missedVsyncSeconds: missed
            )
            if let toast = decision.toastMessage {
                onQualityDowngradeToast?(toast)
            }
            if decision.resolutionScale != lastAppliedScale {
                try renderer.setShadowMapSize(decision.resolutionScale <= 0.85 ? 512 : 1024)
                applyResolutionScale(force: true)
            }
            dirty = false
            nextAllowedFrameTime = now + period
            if !moving && !animated && !renderer.hasActiveAnimations(motionEnabled: motionEnabled) {
                pauseDisplayLink()
            }
        } catch {
            failRenderer(error)
        }
    }

    private func applyDisplayFrameRate(_ fps: Int) {
        guard fps != lastAppliedFps, let link = displayLink else { return }
        lastAppliedFps = fps
        guard fps > 0 else {
            link.isPaused = true
            return
        }
        let target = Float(fps)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, target), maximum: target, preferred: target)
    }

    private func applyResolutionScale(force: Bool) {
        let scale = controller.state().resolutionScale
        guard force || scale != lastAppliedScale else { return }
        lastAppliedScale = scale
        let rawScale = window?.windowScene?.screen.scale ?? traitCollection.displayScale
        let screenScale = rawScale > 0 ? rawScale : 2.0
        let w = max(1, Int((bounds.width * screenScale * CGFloat(scale)).rounded()))
        let h = max(1, Int((bounds.height * screenScale * CGFloat(scale)).rounded()))
        mtkView.drawableSize = CGSize(width: w, height: h)
        renderer?.updateViewport(width: w, height: h)
    }

    // MARK: - System Observers & Error Recovery

    private func registerSystemObservers() {
        let nc = NotificationCenter.default
        let powerToken = nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshSystemEnvironment()
                self?.requestFrame()
            }
        }
        let thermalToken = nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshSystemEnvironment()
                self?.requestFrame()
            }
        }
        let motionToken = nc.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.requestFrame()
            }
        }
        observers = [powerToken, thermalToken, motionToken]
    }

    private func refreshSystemEnvironment() {
        let info = ProcessInfo.processInfo
        controller.setPowerSaver(info.isLowPowerModeEnabled)
        let mappedThermal: RoomThermalLevel
        switch info.thermalState {
        case .nominal: mappedThermal = .nominal
        case .fair: mappedThermal = .fair
        case .serious: mappedThermal = .serious
        case .critical: mappedThermal = .critical
        @unknown default: mappedThermal = .nominal
        }
        controller.setThermalLevel(mappedThermal)
        let state = controller.consumeState()
        if let toast = state.downgradeToastMessage {
            onQualityDowngradeToast?(toast)
        }
        if let fps = window?.windowScene?.screen.maximumFramesPerSecond {
            controller.setDisplayRefreshRate(Float(fps))
        }
    }

    private func failRenderer(_ error: Error) {
        guard failureEvent == nil else { return }
        let eventId = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        let summary = "ROOM_RENDERER_UNAVAILABLE · 状态 503 · 事件 \(eventId)"
        failureEvent = summary
        pauseDisplayLink()
        renderer?.dispose()
        renderer = nil
        _ = error
        onFatalRenderFailure?(summary)
    }
}
#endif
