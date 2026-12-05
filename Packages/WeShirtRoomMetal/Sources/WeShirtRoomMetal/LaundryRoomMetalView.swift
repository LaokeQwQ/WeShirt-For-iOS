#if canImport(UIKit)
import UIKit
import MetalKit
import QuartzCore
import WeShirtRoomCore

/// Native iOS MTKView + CADisplayLink host for `MetalRoomRenderer`.
/// Implements standard `MTKViewDelegate` (`autoResizeDrawable = false`, `isPaused = true`, `enableSetNeedsDisplay = false`)
/// so `MTKView` cleanly cycles `_currentDrawable`, paints the initial frame synchronously on first valid layout,
/// pauses `CADisplayLink` completely when idle/backgrounded (true 0 FPS), and feeds real `MTLCommandBuffer` GPU timings
/// + backpressure into `AdaptiveFrameController`.
@MainActor
public final class LaundryRoomMetalView: UIView, RoomRendererProtocol, MTKViewDelegate {
    public var onSelectMachine: ((String) -> Void)?
    public var onSelectFacility: ((RoomFacilityKind) -> Void)?
    public var onQualityDowngradeToast: ((String) -> Void)?
    public var onFatalRenderFailure: ((String) -> Void)? {
        didSet {
            if let existing = failureEvent {
                onFatalRenderFailure?(existing)
            }
        }
    }

    public var qualityState: QualityState { controller.state() }
    public var renderStatistics: RoomRenderStatistics {
        renderer?.statistics(surfaceReady: hasDrawnOnce, failureEvent: failureEvent)
            ?? RoomRenderStatistics(failureEvent: failureEvent, disposed: isDisposed)
    }

    private let mtkView: MTKView
    private var renderer: MetalRoomRenderer?
    private var controller: AdaptiveFrameController
    private nonisolated(unsafe) var displayLink: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval = 0
    private var nextAllowedFrameTime: CFTimeInterval = 0
    private var pendingDrawTimestamp: CFTimeInterval = 0
    private var pendingDrawDuration: CFTimeInterval = 1.0 / 60.0
    private var lastAppliedFps: Int = -1
    private var lastAppliedScale: Float = -1
    private var lastAppliedDrawableSize: CGSize = .zero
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
        mtkView.delegate = self
        mtkView.autoResizeDrawable = false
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
            if hasValidLayoutSize {
                applyResolutionScale(force: true)
                requestFrame()
            }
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

    private static func safePixelDimension(_ value: CGFloat) -> Int? {
        guard value.isFinite, value >= 1.0 else { return nil }
        return min(max(Int(value.rounded()), 1), 8192)
    }

    private var hasValidLayoutSize: Bool {
        bounds.width.isFinite && bounds.height.isFinite
            && bounds.width >= 1.0 && bounds.height >= 1.0
            && bounds.width <= 8192.0 && bounds.height <= 8192.0
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            pauseDisplayLink()
            return
        }
        refreshSystemEnvironment()
        guard hasValidLayoutSize else { return }
        applyResolutionScale(force: true)
        drawImmediatelyIfReady()
        requestFrame()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        mtkView.layoutIfNeeded()
        guard hasValidLayoutSize else { return }
        let sizeChanged = applyResolutionScale(force: true)
        if !hasDrawnOnce || dirty || sizeChanged {
            dirty = true
            drawImmediatelyIfReady()
        }
        requestFrame()
    }

    // MARK: - RoomRendererProtocol

    public func setScene(_ scene: RoomSceneKind) {
        guard !isDisposed, let renderer else { return }
        guard renderer.roomScene != scene else { return }
        do {
            try renderer.loadScene(scene)
            dirty = true
            drawImmediatelyIfReady()
            requestFrame()
        } catch {
            failRenderer(error)
        }
    }

    public func setMachines(_ machines: [RoomMachine]) {
        guard !isDisposed, let renderer else { return }
        do {
            try renderer.setMachines(machines)
            dirty = true
            if !hasDrawnOnce && hasValidLayoutSize {
                drawImmediatelyIfReady()
            }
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
            if hasValidLayoutSize {
                applyResolutionScale(force: true)
                if !hasDrawnOnce {
                    dirty = true
                    drawImmediatelyIfReady()
                }
            }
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
        mtkView.delegate = nil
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
        guard let viewW = Self.safePixelDimension(bounds.width),
              let viewH = Self.safePixelDimension(bounds.height) else { return }
        do {
            let result = try renderer.handleTap(
                x: Float(pt.x),
                y: Float(pt.y),
                viewWidth: viewW,
                viewHeight: viewH,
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

    // MARK: - DisplayLink & MTKViewDelegate Adaptive Loop

    private func requestFrame() {
        dirty = true
        guard renderingActive, !isDisposed, failureEvent == nil, renderer != nil, hasValidLayoutSize, window != nil else { return }
        ensureDisplayLinkRunning()
    }

    private func drawImmediatelyIfReady() {
        guard renderingActive, !isDisposed, failureEvent == nil, renderer != nil, hasValidLayoutSize, window != nil else { return }
        applyResolutionScale(force: false)
        guard Self.safePixelDimension(mtkView.drawableSize.width) != nil,
              Self.safePixelDimension(mtkView.drawableSize.height) != nil else { return }
        pendingDrawTimestamp = CACurrentMediaTime()
        pendingDrawDuration = 1.0 / 60.0
        mtkView.draw()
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
        guard hasValidLayoutSize, window != nil else { return }

        let motionEnabled = !UIAccessibility.isReduceMotionEnabled
        let animated = renderer.hasActiveAnimations(motionEnabled: motionEnabled)
        let moving = touching || renderer.isCameraMoving
        controller.setActivity(interacting: moving, animated: animated)

        let quality = controller.state()
        let needsDraw = dirty || !hasDrawnOnce || moving || animated
        applyDisplayFrameRate(quality.targetFps, needsImmediateFrame: dirty || !hasDrawnOnce)
        applyResolutionScale(force: false)

        if !needsDraw {
            // True 0-FPS idle pause once the initial frame is rendered and the room is still.
            pauseDisplayLink()
            return
        }

        let now = link.timestamp
        let period = 1.0 / Double(max(1, quality.targetFps))
        if !dirty && hasDrawnOnce && nextAllowedFrameTime > 0 && now + 0.001 < nextAllowedFrameTime {
            return
        }

        pendingDrawTimestamp = now
        pendingDrawDuration = link.duration
        mtkView.draw()
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        guard let w = Self.safePixelDimension(size.width),
              let h = Self.safePixelDimension(size.height) else { return }
        renderer?.updateViewport(width: w, height: h)
    }

    public func draw(in view: MTKView) {
        guard renderingActive, !isDisposed, failureEvent == nil, let renderer else { return }
        guard hasValidLayoutSize else { return }

        if Self.safePixelDimension(view.drawableSize.width) == nil
            || Self.safePixelDimension(view.drawableSize.height) == nil {
            applyResolutionScale(force: true)
        }
        guard let w = Self.safePixelDimension(view.drawableSize.width),
              let h = Self.safePixelDimension(view.drawableSize.height) else { return }

        let now = pendingDrawTimestamp > 0 ? pendingDrawTimestamp : CACurrentMediaTime()
        let motionEnabled = !UIAccessibility.isReduceMotionEnabled
        let moving = touching || renderer.isCameraMoving
        let animated = renderer.hasActiveAnimations(motionEnabled: motionEnabled)
        controller.setActivity(interacting: moving, animated: animated)

        let quality = controller.state()
        let period = 1.0 / Double(max(1, quality.targetFps))
        let dt = lastFrameTimestamp == 0 ? 0 : min(max(now - lastFrameTimestamp, 0), 0.08)
        lastFrameTimestamp = now
        let cpuStart = CACurrentMediaTime()

        do {
            try renderer.stepAnimations(deltaSeconds: dt, touching: touching, motionEnabled: motionEnabled)
            guard let pass = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable else {
                return
            }

            let submitted = try renderer.encodeAndCommit(
                renderPassDescriptor: pass,
                drawable: drawable,
                viewportSize: (w, h)
            )
            let cpuDuration = CACurrentMediaTime() - cpuStart
            let missed = nextAllowedFrameTime > 0 ? max(0, now - nextAllowedFrameTime - pendingDrawDuration) : 0
            let decision = controller.observeFrame(
                timestamp: now,
                gpuSeconds: renderer.latestGpuDurationSeconds,
                cpuSeconds: cpuDuration,
                scheduledBudgetSeconds: period,
                rendererBusy: !submitted,
                missedVsyncSeconds: missed
            )
            if let toast = decision.toastMessage {
                onQualityDowngradeToast?(toast)
            }
            if decision.resolutionScale != lastAppliedScale {
                try renderer.setShadowMapSize(decision.resolutionScale <= 0.85 ? 512 : 1024)
                applyResolutionScale(force: true)
            }
            if submitted {
                hasDrawnOnce = true
                dirty = false
                nextAllowedFrameTime = now + period
                if !moving && !animated && !renderer.hasActiveAnimations(motionEnabled: motionEnabled) {
                    pauseDisplayLink()
                }
            }
        } catch {
            failRenderer(error)
        }
    }

    private func applyDisplayFrameRate(_ fps: Int, needsImmediateFrame: Bool) {
        guard fps != lastAppliedFps, let link = displayLink else { return }
        if fps <= 0 && needsImmediateFrame {
            // Never pause displayLink before a dirty/initial frame has rendered.
            return
        }
        lastAppliedFps = fps
        guard fps > 0 else {
            link.isPaused = true
            return
        }
        let target = Float(fps)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, target), maximum: target, preferred: target)
    }

    @discardableResult
    private func applyResolutionScale(force: Bool) -> Bool {
        guard hasValidLayoutSize else { return false }
        let rawControllerScale = controller.state().resolutionScale
        let scale: Float = (rawControllerScale.isFinite && rawControllerScale > 0.1) ? rawControllerScale : 1.0
        let rawDisplayScale = window?.windowScene?.screen.scale ?? traitCollection.displayScale
        let screenScale: CGFloat = (rawDisplayScale.isFinite && rawDisplayScale > 0) ? rawDisplayScale : 2.0
        guard let w = Self.safePixelDimension(bounds.width * screenScale * CGFloat(scale)),
              let h = Self.safePixelDimension(bounds.height * screenScale * CGFloat(scale)) else {
            return false
        }
        let targetSize = CGSize(width: w, height: h)
        guard force || scale != lastAppliedScale || targetSize != lastAppliedDrawableSize else { return false }
        lastAppliedScale = scale
        lastAppliedDrawableSize = targetSize
        mtkView.drawableSize = targetSize
        renderer?.updateViewport(width: w, height: h)
        return true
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
