import Foundation

public struct FrameDecision: Equatable, Sendable {
    public let targetFps: Int
    public let resolutionScale: Float
    public let reason: QualityReason
    public let adaptiveLevel: Int
    public let toastMessage: String?

    public init(
        targetFps: Int,
        resolutionScale: Float,
        reason: QualityReason,
        adaptiveLevel: Int,
        toastMessage: String?
    ) {
        self.targetFps = targetFps
        self.resolutionScale = resolutionScale
        self.reason = reason
        self.adaptiveLevel = adaptiveLevel
        self.toastMessage = toastMessage
    }
}

/// Pure policy state machine for adaptive ProMotion FPS & dynamic resolution scaling.
/// No UIKit, Metal, or wall-clock dependencies; all timings are explicitly supplied by the caller.
public struct AdaptiveFrameController: Sendable {
    public static let warmupSeconds: TimeInterval = 8.0
    public static let windowSeconds: TimeInterval = 2.0
    public static let minWindowFrames: Int = 20
    public static let requiredBadWindows: Int = 3
    public static let cooldownSeconds: TimeInterval = 30.0
    public static let recoverySeconds: TimeInterval = 24.0
    public static let scaleLadder: [Float] = [1.0, 1.0, 0.9, 0.8]

    public private(set) var mode: RoomPerformanceMode
    public private(set) var foreground: Bool = true
    public private(set) var deviceMaxFps: Int
    public private(set) var fpsLadder: [Int]
    public private(set) var currentLevelIndex: Int = 0

    private var interacting: Bool = false
    private var animated: Bool = false
    private var isLowPowerMode: Bool = false
    private var thermalLevel: RoomThermalLevel = .nominal

    private var warmupStart: TimeInterval?
    private var windowStart: TimeInterval?
    private var lastSampleAt: TimeInterval?
    private var lastChangeAt: TimeInterval = -.infinity
    private var goodSince: TimeInterval?
    private var windowFrames: Int = 0
    private var windowBadFrames: Int = 0
    private var windowRecoveryFrames: Int = 0
    private var consecutiveBadWindows: Int = 0
    private var noticePending: Bool = false

    public init(deviceMaxFps: Int = 60, mode: RoomPerformanceMode = .auto) {
        let cap = Self.supportedCap(Float(deviceMaxFps))
        self.deviceMaxFps = cap
        self.fpsLadder = Self.buildLadder(deviceCap: cap)
        self.mode = mode
    }

    public init(displayRefreshRate: Float, mode: RoomPerformanceMode = .auto) {
        let cap = Self.supportedCap(displayRefreshRate)
        self.deviceMaxFps = cap
        self.fpsLadder = Self.buildLadder(deviceCap: cap)
        self.mode = mode
    }

    public static func supportedCap(_ refreshRate: Float) -> Int {
        guard refreshRate.isFinite && refreshRate >= 1 else { return 60 }
        if refreshRate >= 119 { return 120 }
        if refreshRate >= 79 { return 80 }
        if refreshRate >= 59 { return 60 }
        return max(1, Int(refreshRate))
    }

    public static func buildLadder(deviceCap: Int) -> [Int] {
        let candidates = [deviceCap, 120, 80, 60, 30].filter { $0 <= deviceCap }
        var unique: [Int] = []
        for fps in candidates where !unique.contains(fps) {
            unique.append(fps)
        }
        return unique.isEmpty ? [60, 30] : unique
    }

    public var effectiveTargetFps: Int {
        state(consumeNotice: false).targetFps
    }

    public var effectiveResolutionScale: Float {
        state(consumeNotice: false).resolutionScale
    }

    public mutating func setMode(_ value: RoomPerformanceMode) {
        guard mode != value else { return }
        mode = value
        currentLevelIndex = 0
        noticePending = false
        lastChangeAt = -.infinity
        warmupStart = nil
        lastSampleAt = nil
        resetWindow()
    }

    public mutating func setDisplayRefreshRate(_ value: Float) {
        let next = Self.supportedCap(value)
        guard next != deviceMaxFps else { return }
        deviceMaxFps = next
        fpsLadder = Self.buildLadder(deviceCap: next)
        currentLevelIndex = min(currentLevelIndex, max(0, fpsLadder.count - 1))
        resetWindow()
    }

    public mutating func setActivity(interacting: Bool, animated: Bool) {
        if (self.interacting || self.animated) != (interacting || animated) {
            resetWindow()
        }
        self.interacting = interacting
        self.animated = animated
    }

    public mutating func setForeground(_ value: Bool) {
        guard foreground != value else { return }
        foreground = value
        warmupStart = nil
        lastSampleAt = nil
        resetWindow()
    }

    public mutating func updateSystemState(isLowPowerMode: Bool, thermalState: RoomThermalLevel) {
        setPowerSaver(isLowPowerMode)
        setThermalLevel(thermalState)
    }

    public mutating func setPowerSaver(_ value: Bool) {
        guard isLowPowerMode != value else { return }
        isLowPowerMode = value
        resetWindow()
    }

    public mutating func setThermalLevel(_ value: RoomThermalLevel) {
        let previous = thermalLevel
        thermalLevel = value
        if (previous >= .serious) != (value >= .serious) {
            resetWindow()
        }
        if previous < .critical && value >= .critical {
            noticePending = true
        }
    }

    public mutating func resetWindow(startWarmupAt timestamp: TimeInterval? = nil) {
        windowStart = nil
        windowFrames = 0
        windowBadFrames = 0
        windowRecoveryFrames = 0
        goodSince = nil
        consecutiveBadWindows = 0
        if let ts = timestamp {
            warmupStart = ts
            lastSampleAt = nil
        }
    }

    public func state(consumeNotice: Bool = false) -> QualityState {
        computeState()
    }

    public mutating func consumeState() -> QualityState {
        let s = computeState()
        noticePending = false
        return s
    }

    private func computeState() -> QualityState {
        var fps: Int
        switch mode {
        case .battery: fps = min(deviceMaxFps, 30)
        case .smooth: fps = min(deviceMaxFps, 60)
        case .auto, .high: fps = deviceMaxFps
        }
        var scale: Float = 1.0
        var reason: QualityReason = .device

        if mode == .auto {
            fps = fpsLadder[min(currentLevelIndex, fpsLadder.count - 1)]
            scale = scaleFor(level: currentLevelIndex)
            if currentLevelIndex > 0 { reason = .performance }
        }
        if !interacting && !animated {
            fps = min(fps, 30)
            if reason == .device { reason = .idle }
        }
        if isLowPowerMode || mode == .battery {
            fps = min(fps, 30)
            reason = .powerSaver
        }
        if thermalLevel >= .serious {
            fps = min(fps, thermalLevel >= .critical ? 30 : 60)
            if thermalLevel >= .critical { scale = min(scale, 0.8) }
            reason = .thermal
        }
        if !foreground {
            fps = 0
            reason = .background
        }
        return QualityState(
            targetFps: fps,
            resolutionScale: scale,
            reason: reason,
            adaptiveLevel: currentLevelIndex,
            showDowngradeNotice: noticePending
        )
    }

    /// Observes a rendered frame using real CPU/GPU durations and scheduled frame budget.
    @discardableResult
    public mutating func observeFrame(
        timestamp: TimeInterval,
        gpuSeconds: TimeInterval?,
        cpuSeconds: TimeInterval,
        scheduledBudgetSeconds: TimeInterval,
        rendererBusy: Bool = false,
        missedVsyncSeconds: TimeInterval = 0
    ) -> FrameDecision {
        guard foreground,
              mode == .auto,
              !isLowPowerMode,
              thermalLevel < .serious,
              (interacting || animated),
              scheduledBudgetSeconds > 0 else {
            let current = consumeState()
            return FrameDecision(
                targetFps: current.targetFps,
                resolutionScale: current.resolutionScale,
                reason: current.reason,
                adaptiveLevel: current.adaptiveLevel,
                toastMessage: current.downgradeToastMessage
            )
        }

        // Inactive gaps > 1s cannot turn short separate gestures into a sustained failure window.
        if let prev = lastSampleAt, timestamp - prev > 1.0 {
            resetWindow()
        }
        lastSampleAt = timestamp

        if warmupStart == nil { warmupStart = timestamp }
        if let ws = warmupStart, timestamp - ws < Self.warmupSeconds {
            let current = consumeState()
            return FrameDecision(
                targetFps: current.targetFps,
                resolutionScale: current.resolutionScale,
                reason: current.reason,
                adaptiveLevel: current.adaptiveLevel,
                toastMessage: current.downgradeToastMessage
            )
        }

        if windowStart == nil { windowStart = timestamp }
        windowFrames += 1

        let gpu = (gpuSeconds ?? 0) > 0 ? (gpuSeconds ?? 0) : 0
        let work = max(gpu, max(0, cpuSeconds))
        let bad = rendererBusy
            || work > scheduledBudgetSeconds * 0.90
            || missedVsyncSeconds > scheduledBudgetSeconds * 0.75
        if bad { windowBadFrames += 1 }
        if !bad && hasRecoveryHeadroom(workSeconds: work) {
            windowRecoveryFrames += 1
        }

        let start = windowStart ?? timestamp
        if timestamp - start >= Self.windowSeconds && windowFrames >= Self.minWindowFrames {
            let badRatio = Double(windowBadFrames) / Double(windowFrames)
            let recoveryRatio = Double(windowRecoveryFrames) / Double(windowFrames)
            let maxLevel = max(0, min(Self.scaleLadder.count - 1, fpsLadder.count - 1))

            if badRatio >= 0.25 {
                goodSince = nil
                consecutiveBadWindows = min(consecutiveBadWindows + 1, Self.requiredBadWindows)
                if consecutiveBadWindows >= Self.requiredBadWindows,
                   timestamp - lastChangeAt >= Self.cooldownSeconds,
                   currentLevelIndex < maxLevel {
                    currentLevelIndex += 1
                    lastChangeAt = timestamp
                    noticePending = true
                    consecutiveBadWindows = 0
                }
            } else if badRatio <= 0.05 && recoveryRatio >= 0.90 {
                consecutiveBadWindows = 0
                if goodSince == nil { goodSince = start }
                if currentLevelIndex > 0,
                   let gs = goodSince,
                   timestamp - gs >= Self.recoverySeconds,
                   timestamp - lastChangeAt >= Self.cooldownSeconds {
                    currentLevelIndex -= 1
                    lastChangeAt = timestamp
                    goodSince = timestamp
                }
            } else {
                goodSince = nil
                consecutiveBadWindows = 0
            }

            windowStart = timestamp
            windowFrames = 0
            windowBadFrames = 0
            windowRecoveryFrames = 0
        }

        let next = consumeState()
        return FrameDecision(
            targetFps: next.targetFps,
            resolutionScale: next.resolutionScale,
            reason: next.reason,
            adaptiveLevel: next.adaptiveLevel,
            toastMessage: next.downgradeToastMessage
        )
    }

    /// Convenience adapter for callers without explicit activity tracking (assumes active).
    @discardableResult
    public mutating func recordFrame(
        timestamp: TimeInterval,
        cpuSeconds: TimeInterval,
        gpuSeconds: TimeInterval,
        missedVsyncSeconds: TimeInterval,
        rendererBusy: Bool
    ) -> FrameDecision {
        if !interacting && !animated {
            setActivity(interacting: true, animated: true)
        }
        let budget = 1.0 / Double(max(1, effectiveTargetFps))
        return observeFrame(
            timestamp: timestamp,
            gpuSeconds: gpuSeconds,
            cpuSeconds: cpuSeconds,
            scheduledBudgetSeconds: budget,
            rendererBusy: rendererBusy,
            missedVsyncSeconds: missedVsyncSeconds
        )
    }

    private func hasRecoveryHeadroom(workSeconds: TimeInterval) -> Bool {
        guard currentLevelIndex > 0 else { return true }
        let currentScale = Double(scaleFor(level: currentLevelIndex))
        let nextScale = Double(scaleFor(level: currentLevelIndex - 1))
        let nextFps = Double(fpsLadder[min(currentLevelIndex - 1, fpsLadder.count - 1)])
        let areaScale = (nextScale / currentScale) * (nextScale / currentScale)
        return workSeconds * areaScale < (1.0 / nextFps) * 0.75
    }

    private func scaleFor(level: Int) -> Float {
        Self.scaleLadder[min(max(level, 0), Self.scaleLadder.count - 1)]
    }
}
