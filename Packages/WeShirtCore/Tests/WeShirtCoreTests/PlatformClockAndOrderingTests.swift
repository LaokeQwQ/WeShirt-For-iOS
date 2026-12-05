import Foundation
import XCTest
@testable import WeShirtCore

final class PlatformClockAndOrderingTests: XCTestCase {
    func testPlatformClockProjectsMonotonicallyIgnoringWallClockJump() {
        let serverBase = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = PlatformClock(serverNow: serverBase, receivedUptime: 1000.0)

        // Advance monotonic uptime by 90s; projected server time advances exactly 90s.
        let projected = clock.now(currentUptime: 1090.0)
        XCTAssertEqual(projected.timeIntervalSince1970, 1_700_000_090, accuracy: 0.001)

        // Even if system wall clock jumps 2 hours forward, snapshot age relies strictly on monotonic uptime.
        let updatedAt = serverBase.addingTimeInterval(-120)
        let ageWithUpdatedAt = clock.snapshotAgeSeconds(updatedAt: updatedAt, currentUptime: 1090.0)
        XCTAssertEqual(ageWithUpdatedAt ?? -1, 210.0, accuracy: 0.001)
        XCTAssertEqual(clock.staleMinutes(updatedAt: updatedAt, currentUptime: 1090.0), 3)

        // Reported ageSeconds advances monotonically too.
        let ageWithReported = clock.snapshotAgeSeconds(updatedAt: nil, reportedAgeSeconds: 45, currentUptime: 1090.0)
        XCTAssertEqual(ageWithReported ?? -1, 135.0, accuracy: 0.001)

        // Negative uptime delta clamps to 0.
        XCTAssertEqual(clock.elapsedSinceReceipt(currentUptime: 950.0), 0)

        // Wall clock offset detects spoofed wall clock accurately.
        let jumpedWallClock = serverBase.addingTimeInterval(7200)
        let offset = clock.wallClockOffset(wallNow: jumpedWallClock, currentUptime: 1090.0)
        XCTAssertEqual(offset, 90.0 - 7200.0, accuracy: 0.001)
    }

    func testFiveTierMachineOrderingAndChineseNaturalCompare() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let faulty = MachineSnapshot.stub(id: "m-fault", displayName: "1 号机", state: .faulty, confirmedFault: true)
        let unknown = MachineSnapshot.stub(id: "m-unk", displayName: "1 号机", state: .unknown)
        let suspectedUncollected = MachineSnapshot.stub(
            id: "m-uncol",
            displayName: "2 号机",
            state: .idle,
            suspectedUncollected: true
        )
        let elapsedOccupied = MachineSnapshot.stub(
            id: "m-zero",
            displayName: "3 号机",
            state: .occupied,
            finishAt: now.addingTimeInterval(-30)
        )
        let runningLate = MachineSnapshot.stub(
            id: "m-run-2",
            displayName: "4 号机",
            state: .occupied,
            finishAt: now.addingTimeInterval(25 * 60)
        )
        let runningSoon = MachineSnapshot.stub(
            id: "m-run-1",
            displayName: "5 号机",
            state: .occupied,
            finishAt: now.addingTimeInterval(5 * 60)
        )
        let idle10 = MachineSnapshot.stub(id: "m-idle-10", displayName: "10 号洗衣机", state: .idle)
        let idle2 = MachineSnapshot.stub(id: "m-idle-2", displayName: "2 号洗衣机", state: .idle)

        let sorted = MachineOrdering.sortByAvailability(
            [faulty, unknown, runningLate, idle10, suspectedUncollected, elapsedOccupied, runningSoon, idle2],
            now: now
        )

        XCTAssertEqual(
            sorted.map(\.id),
            ["m-idle-2", "m-idle-10", "m-run-1", "m-run-2", "m-uncol", "m-zero", "m-unk", "m-fault"]
        )

        // Zero countdown never promotes to idle and displays "即将完成".
        XCTAssertEqual(MachineOrdering.rank(of: elapsedOccupied, now: now), .finishingOrUncollected)
        XCTAssertEqual(elapsedOccupied.statusBadge(now: now), "即将完成")
        let zeroBoardStatus = MachineOrdering.boardStatus(of: elapsedOccupied, now: now)
        XCTAssertEqual(zeroBoardStatus.label, "即将完成")
        XCTAssertEqual(zeroBoardStatus.detail, "即将完成，等待设备确认")

        // Suspected uncollected on idle never ranks as idle.
        XCTAssertEqual(MachineOrdering.rank(of: suspectedUncollected, now: now), .finishingOrUncollected)
        XCTAssertEqual(suspectedUncollected.statusBadge(now: now), "疑似未取")
    }

    func testNaturalCompareDigitRunsAndLeadingZeros() {
        XCTAssertEqual(MachineOrdering.naturalCompare("2 号机", "10 号机"), .orderedAscending)
        XCTAssertEqual(MachineOrdering.naturalCompare("A12", "A2"), .orderedDescending)
        XCTAssertEqual(MachineOrdering.naturalCompare("01 号机", "1 号机"), .orderedSame)
    }

    func testMachinesAPIResponseNormalizationAndDuplicateRejection() throws {
        let json = """
        {
          "board": {
            "dormBuilding": "guiyuan",
            "buildingName": "桂园",
            "updatedAt": "2026-12-05T08:00:00Z",
            "floors": [
              {
                "code": "1F",
                "name": "一楼",
                "machines": [
                  {
                    "id": "m1",
                    "name": "1 号洗衣机",
                    "kind": "washer",
                    "state": "occupied",
                    "finishAt": "2026-12-05T08:30:00Z",
                    "timeSource": "upstream",
                    "occupancy": {
                      "userId": "u1",
                      "suspectedUncollected": false,
                      "care": { "note": "轻放", "useDisinfectant": true, "selfCleaned": false }
                    }
                  }
                ]
              }
            ]
          },
          "mapping": { "m1": "slot-1" },
          "freshness": {
            "serverNow": "2026-12-05T08:01:00Z",
            "updatedAt": "2026-12-05T08:00:00Z",
            "stale": false,
            "syncFailed": false
          }
        }
        """
        let decoded = try WeShirtDateCoding.makeDecoder().decode(MachinesAPIResponse.self, from: Data(json.utf8))
        let snapshot = try decoded.toBoardSnapshot(expectedBuilding: "guiyuan", receivedUptime: 500)
        XCTAssertEqual(snapshot.dormBuilding, "guiyuan")
        XCTAssertEqual(snapshot.machines.count, 1)
        XCTAssertEqual(snapshot.machines[0].note, "轻放")
        XCTAssertTrue(snapshot.machines[0].useDisinfectant)
        XCTAssertNotNil(snapshot.clock)

        XCTAssertThrowsError(try decoded.toBoardSnapshot(expectedBuilding: "wrong_building"))
    }
}
