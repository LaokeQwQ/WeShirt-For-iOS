import XCTest
@testable import WeShirtRoomCore

final class AdaptiveFrameControllerTests: XCTestCase {
    private let budget60: TimeInterval = 1.0 / 60.0

    private func makeActive(refreshRate: Float = 60) -> AdaptiveFrameController {
        var c = AdaptiveFrameController(displayRefreshRate: refreshRate)
        c.setActivity(interacting: true, animated: true)
        return c
    }

    private func feed(_ c: inout AdaptiveFrameController, start: TimeInterval, seconds: Int, work: TimeInterval, fps: Int = 60) -> [String] {
        var toasts: [String] = []
        let step = 1.0 / Double(fps)
        for frame in 0..<(seconds * fps) {
            let out = c.observeFrame(
                timestamp: start + Double(frame) * step,
                gpuSeconds: work,
                cpuSeconds: 0.001,
                scheduledBudgetSeconds: step
            )
            if let t = out.toastMessage { toasts.append(t) }
        }
        return toasts
    }

    func test1StartsAtFullResolutionAndUsesProMotionCeiling() {
        var c = makeActive(refreshRate: 144)
        XCTAssertEqual(c.fpsLadder, [120, 80, 60, 30])
        XCTAssertEqual(c.state().targetFps, 120)
        XCTAssertEqual(c.state().resolutionScale, 1.0)
        XCTAssertEqual(c.currentLevelIndex, 0)

        c.setDisplayRefreshRate(80)
        XCTAssertEqual(c.fpsLadder, [80, 60, 30])
        XCTAssertEqual(c.state().targetFps, 80)

        c.setDisplayRefreshRate(60)
        XCTAssertEqual(c.fpsLadder, [60, 30])
        XCTAssertEqual(c.state().targetFps, 60)
    }

    func test2SingleStutterDoesNotDegrade() {
        var c = makeActive()
        _ = feed(&c, start: 0, seconds: 9, work: 0.003)
        _ = c.observeFrame(timestamp: 9.0, gpuSeconds: 0.090, cpuSeconds: 0.002, scheduledBudgetSeconds: budget60)
        _ = feed(&c, start: 9.0 + budget60, seconds: 5, work: 0.003)
        XCTAssertEqual(c.currentLevelIndex, 0)
        XCTAssertEqual(c.state().resolutionScale, 1.0)
    }

    func test3SustainedPressureDropsFpsBeforeResolutionAndHonorsCooldownWithToast() {
        var c = makeActive(refreshRate: 120)
        let early = feed(&c, start: 0, seconds: 14, work: 0.025)
        XCTAssertEqual(c.currentLevelIndex, 0)
        XCTAssertTrue(early.isEmpty)

        let drop1 = feed(&c, start: 14, seconds: 1, work: 0.025)
        XCTAssertEqual(c.currentLevelIndex, 1)
        XCTAssertEqual(c.state().targetFps, 80)
        XCTAssertEqual(c.state().resolutionScale, 1.0)
        XCTAssertEqual(drop1, ["为保持流畅，已自动调整画质 · 80 帧"])

        // Cooldown prevents immediate second downgrade.
        _ = feed(&c, start: 15, seconds: 28, work: 0.025)
        XCTAssertEqual(c.currentLevelIndex, 1)

        let drop2 = feed(&c, start: 43, seconds: 4, work: 0.025)
        XCTAssertEqual(c.currentLevelIndex, 2)
        XCTAssertEqual(c.state().targetFps, 60)
        XCTAssertEqual(c.state().resolutionScale, 0.9, accuracy: 0.001)
        XCTAssertEqual(drop2, ["为保持流畅，已自动调整画质 · 60 帧"])
    }

    func test4Intentional30FpsIntervalsAreNotDroppedFrames() {
        var c = makeActive(refreshRate: 120)
        let step = 1.0 / 30.0
        for frame in 0...400 {
            _ = c.observeFrame(timestamp: Double(frame) * step, gpuSeconds: 0.003, cpuSeconds: 0.001, scheduledBudgetSeconds: step)
        }
        XCTAssertEqual(c.currentLevelIndex, 0)
    }

    func test5RecoveredDeviceMustStayHealthyFor24sAnd30sCooldown() {
        var c = makeActive(refreshRate: 80)
        _ = feed(&c, start: 0, seconds: 15, work: 0.025)
        XCTAssertEqual(c.currentLevelIndex, 1)
        _ = feed(&c, start: 15, seconds: 20, work: 0.003)
        XCTAssertEqual(c.currentLevelIndex, 1)
        _ = feed(&c, start: 35, seconds: 12, work: 0.003)
        XCTAssertEqual(c.currentLevelIndex, 0)
        XCTAssertEqual(c.state().targetFps, 80)
    }

    func test6BackgroundHaltsRenderingAndDoesNotPolluteNextSession() {
        var c = makeActive()
        c.setForeground(false)
        _ = feed(&c, start: 0, seconds: 20, work: 0.100)
        XCTAssertEqual(c.state().targetFps, 0)
        XCTAssertEqual(c.state().reason, .background)
        c.setForeground(true)
        XCTAssertEqual(c.state().targetFps, 60)
        XCTAssertEqual(c.currentLevelIndex, 0)
    }

    func test7PowerAndThermalCapsOverrideManualModesWithoutTrainingAdaptive() {
        var c = makeActive(refreshRate: 120)
        c.setMode(.high)
        c.setPowerSaver(true)
        XCTAssertEqual(c.state().targetFps, 30)
        c.setPowerSaver(false)
        c.setThermalLevel(.serious)
        XCTAssertEqual(c.state().targetFps, 60)
        c.setThermalLevel(.critical)
        XCTAssertEqual(c.state().targetFps, 30)
        XCTAssertEqual(c.state().resolutionScale, 0.8, accuracy: 0.001)
        XCTAssertEqual(c.state().reason, .thermal)
        _ = feed(&c, start: 0, seconds: 20, work: 0.100)
        c.setThermalLevel(.nominal)
        XCTAssertEqual(c.state().targetFps, 120)
        XCTAssertEqual(c.state().resolutionScale, 1.0)
        XCTAssertEqual(c.currentLevelIndex, 0)
    }

    func test8RendererBackpressureTriggersDowngradeWithoutGpuTimestamps() {
        var c = makeActive()
        for frame in 0...900 {
            _ = c.observeFrame(
                timestamp: Double(frame) * budget60,
                gpuSeconds: nil,
                cpuSeconds: 0.001,
                scheduledBudgetSeconds: budget60,
                rendererBusy: true
            )
        }
        XCTAssertGreaterThan(c.currentLevelIndex, 0)
    }

    func test9SeparateShortInteractionsNeverAccumulateIntoFailureWindow() {
        var c = makeActive()
        for interaction in 0...20 {
            c.setActivity(interacting: true, animated: false)
            let start = Double(interaction) * 10.0
            for frame in 0...30 {
                _ = c.observeFrame(timestamp: start + Double(frame) * budget60, gpuSeconds: 0.025, cpuSeconds: 0.001, scheduledBudgetSeconds: budget60)
            }
            c.setActivity(interacting: false, animated: false)
        }
        XCTAssertEqual(c.currentLevelIndex, 0)
    }

    func test10Healthy30FpsDoesNotBounceBackToUnsustainable60Fps() {
        var c = makeActive(refreshRate: 60)
        _ = feed(&c, start: 0, seconds: 15, work: 0.020)
        XCTAssertEqual(c.currentLevelIndex, 1)
        XCTAssertEqual(c.state().targetFps, 30)

        let step30 = 1.0 / 30.0
        for frame in 0..<(30 * 35) {
            _ = c.observeFrame(
                timestamp: 15.0 + Double(frame) * step30,
                gpuSeconds: 0.020,
                cpuSeconds: 0.001,
                scheduledBudgetSeconds: step30
            )
        }
        XCTAssertEqual(c.currentLevelIndex, 1)
        XCTAssertEqual(c.state().targetFps, 30)
    }

    func test11WarmupAndTwoBadWindowsKeepFullQuality() {
        var c = makeActive(refreshRate: 120)
        _ = feed(&c, start: 0, seconds: 8, work: 0.090)
        XCTAssertEqual(c.currentLevelIndex, 0)
        let toasts = feed(&c, start: 8, seconds: 5, work: 0.090)
        XCTAssertEqual(c.currentLevelIndex, 0)
        XCTAssertTrue(toasts.isEmpty)
    }
}
