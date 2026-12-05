import XCTest
@testable import WeShirtRoomCore

final class WebRoomProjectionTests: XCTestCase {
    private func input(
        id: String,
        slot: String = "",
        state: String = "idle",
        endMs: Int64? = nil,
        clockOffsetMs: Int64 = 0,
        suspectedUncollected: Bool = false
    ) -> RoomMachineInput {
        RoomMachineInput(
            id: id,
            name: "机器",
            slot: slot,
            kind: slot.hasPrefix("D") ? "dryer" : "washer",
            state: state,
            finishAtMs: endMs,
            clockOffsetMs: clockOffsetMs,
            suspectedUncollected: suspectedUncollected
        )
    }

    func testExplicitBindingsKeepAllNineSlotsAndIgnoreUnmappedFloors() {
        let projection = projectWebRoom(machines: [input(id: "real-dryer", slot: "D1"), input(id: "upper-floor")], nowMs: 1_000)
        XCTAssertTrue(projection.hasBoundMachines)
        XCTAssertEqual(projection.machines.count, 9)
        XCTAssertEqual(projection.machines.first { $0.slot == "D1" }?.id, "real-dryer")
        XCTAssertFalse(projection.machines.contains { $0.id == "upper-floor" })
        XCTAssertEqual(projection.machines.filter { $0.state == .unknown }.count, 8)
    }

    func testAmbiguousOrMissingBindingsDoNotClaimRoom() {
        XCTAssertFalse(projectWebRoom(machines: [input(id: "arbitrary-1")], nowMs: 0).hasBoundMachines)
        XCTAssertFalse(projectWebRoom(machines: [input(id: "first", slot: "1"), input(id: "second", slot: "1")], nowMs: 0).hasBoundMachines)
    }

    func testElapsedCountdownNeverInfersIdleAndMockFallbackWorks() {
        let projection = projectWebRoom(
            machines: [input(id: "1F-01", state: "occupied", endMs: 500), input(id: "other-id-2")],
            nowMs: 1_000
        )
        XCTAssertTrue(projection.hasBoundMachines)
        XCTAssertEqual(projection.machines.first { $0.slot == "1" }?.state, .running)
        XCTAssertEqual(projection.machines.first { $0.slot == "2" }?.id, "unbound:2")
    }

    func testAbnormalReviewVsSuspectedUncollectedAndFinishingWindow() {
        let now: Int64 = 1_000_000
        let review = input(id: "review", slot: "1", state: "abnormal", endMs: 500)
        let pickup = input(id: "pickup", slot: "2", state: "abnormal", suspectedUncollected: true)
        let proj = projectWebRoom(machines: [review, pickup], nowMs: now)
        XCTAssertEqual(proj.machines.first { $0.id == "review" }?.state, .review)
        XCTAssertEqual(proj.machines.first { $0.id == "pickup" }?.state, .awaitingPickup)

        for offset: Int64 in [-600_000, 600_000] {
            let finishing = projectWebRoom(machines: [input(id: "r1", slot: "1", state: "occupied", endMs: now + offset + 180_000, clockOffsetMs: offset)], nowMs: now).machines.first { $0.slot == "1" }!
            XCTAssertEqual(finishing.state, .finishing)
            XCTAssertEqual(finishing.finishAtMs, now + 180_000)

            let running = projectWebRoom(machines: [input(id: "r2", slot: "1", state: "occupied", endMs: now + offset + 180_001, clockOffsetMs: offset)], nowMs: now).machines.first { $0.slot == "1" }!
            XCTAssertEqual(running.state, .running)

            let elapsed = projectWebRoom(machines: [input(id: "r3", slot: "1", state: "occupied", endMs: now + offset, clockOffsetMs: offset)], nowMs: now).machines.first { $0.slot == "1" }!
            XCTAssertEqual(elapsed.state, .running)
        }
    }
}
