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

    func testLiveProductionJSONShapesDecodeWithoutError() throws {
        let decoder = WeShirtDateCoding.makeDecoder()

        // 1. Live /api/site (buildings omit `enabled`)
        let siteJSON = """
        {
          "name": "WeShirt",
          "iconUrl": "/icon.png",
          "schoolLabel": "Campus",
          "buildings": [
            { "code": "guiyuan", "name": "桂园" },
            { "code": "liuyuan", "name": "柳园" }
          ]
        }
        """
        let site = try decoder.decode(SiteConfig.self, from: Data(siteJSON.utf8))
        XCTAssertEqual(site.enabledBuildings.count, 2)

        // 2. Live /api/machines?dorm=guiyuan (floors omit `name`, timestamps have fractional seconds, calibration.lastCalibratedAt is null)
        let machinesJSON = """
        {
          "board": {
            "idle": 6,
            "total": 9,
            "faulty": 0,
            "unknown": 0,
            "occupied": 3,
            "updatedAt": "2026-12-05T10:21:10.537Z",
            "buildingId": "b1",
            "buildingName": "桂园",
            "dormBuilding": "guiyuan",
            "slotMapping": { "1": "m1", "D1": "d1" },
            "floors": [
              {
                "code": "1",
                "machines": [
                  {
                    "id": "m1",
                    "kind": "washer",
                    "name": "1 号洗衣机",
                    "displayName": "1 号洗衣机",
                    "originalName": "1 号洗衣机",
                    "remarkName": "",
                    "slot": "1",
                    "state": "occupied",
                    "upstreamState": "occupied",
                    "leftMin": 18,
                    "finishAt": "2026-12-05T10:39:10.537Z",
                    "platformFinishAt": "2026-12-05T10:39:10.537Z",
                    "timeObservedAt": "2026-12-05T10:21:10.537Z",
                    "platformCompletionAt": "2026-12-05T10:00:00.000Z",
                    "platformCompletionConfirmed": false,
                    "timeSource": "upstream",
                    "timeOffsetMinutes": 0,
                    "timeStale": false,
                    "suspectedUncollected": false,
                    "floorCode": "1",
                    "floorName": "1 楼",
                    "dormBuilding": "guiyuan",
                    "rawState": 2,
                    "categoryCode": "W",
                    "originalFloorCode": "1",
                    "health": {
                      "confirmedFault": false,
                      "suspectedFault": false,
                      "recovering": false,
                      "stale": false,
                      "label": ""
                    },
                    "calibration": {
                      "offsetMinutes": 0,
                      "autoEnabled": false,
                      "learnedOffsetMinutes": 0,
                      "effectiveOffsetMinutes": 0,
                      "sampleCount": 0,
                      "lastCalibratedAt": null
                    }
                  }
                ]
              }
            ]
          },
          "mapping": { "1": "m1" },
          "freshness": {
            "serverNow": "2026-12-05T10:21:40.796Z",
            "updatedAt": "2026-12-05T10:21:10.537Z",
            "ageSeconds": 33,
            "stale": false,
            "syncFailed": false
          }
        }
        """
        let machinesResp = try decoder.decode(MachinesAPIResponse.self, from: Data(machinesJSON.utf8))
        let snapshot = try machinesResp.toBoardSnapshot(expectedBuilding: "guiyuan", receivedUptime: 1000)
        XCTAssertEqual(snapshot.machines.count, 1)
        XCTAssertEqual(snapshot.machines[0].slot, "1")
        XCTAssertEqual(snapshot.machines[0].floorCode, "1")
        XCTAssertEqual(snapshot.machines[0].floorName, "1 楼")
        XCTAssertNotNil(snapshot.machines[0].finishAt)
        XCTAssertEqual(snapshot.freshness.ageSeconds, 33)

        // 3. Live /api/occupancy, /api/announcements, /api/queue, /api/mobile/config
        let occ = try decoder.decode(OccupancyResponse.self, from: Data(#"{"occupancy":{}}"#.utf8))
        XCTAssertTrue(occ.occupancy.isEmpty)

        let ann = try decoder.decode(AnnouncementsResponse.self, from: Data(#"{"announcements":[]}"#.utf8))
        XCTAssertTrue(ann.announcements.isEmpty)

        let queue = try decoder.decode(QueueResponse.self, from: Data(#"{"queue":[],"updatedAt":"2026-12-05T10:21:46.659Z"}"#.utf8))
        XCTAssertTrue(queue.queue.isEmpty)

        let mobileConfigJSON = """
        {
          "protocolVersion": 1,
          "packageName": "com.laoke.weshirt",
          "auth": {
            "enabled": true,
            "provider": "dingtalk",
            "authCodeType": "oauth2",
            "reason": null,
            "accessTokenTtlSeconds": 900,
            "refreshTokenTtlSeconds": 2592000
          },
          "push": { "registrationEnabled": true, "providers": ["apns"] },
          "realtime": { "transport": "http", "minRefreshIntervalSeconds": 30 },
          "widget": { "enabled": true }
        }
        """
        let mobileConfig = try decoder.decode(MobileConfig.self, from: Data(mobileConfigJSON.utf8))
        XCTAssertEqual(mobileConfig.protocolVersion, 1)
        XCTAssertNil(mobileConfig.platforms)
    }
}
