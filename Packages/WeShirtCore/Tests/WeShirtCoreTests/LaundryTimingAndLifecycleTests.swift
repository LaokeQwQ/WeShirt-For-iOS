import Foundation
import XCTest
@testable import WeShirtCore

final class LaundryTimingAndLifecycleTests: XCTestCase {
    func testTaskRegistrationValidatorBoundsAndSelfClean() throws {
        // Washer allows 1..180 including 6-min self_clean preset.
        let selfClean = try TaskRegistrationValidator.validate(
            TaskRegistrationPayload(machineId: "w1", kind: .washer, program: .selfClean)
        )
        XCTAssertEqual(selfClean.minutes, 6)
        XCTAssertTrue(selfClean.selfCleaned)

        let minWash = try TaskRegistrationValidator.validate(
            TaskRegistrationPayload(machineId: "w1", kind: .washer, minutes: 1)
        )
        XCTAssertEqual(minWash.minutes, 1)

        XCTAssertThrowsError(
            try TaskRegistrationValidator.validate(
                TaskRegistrationPayload(machineId: "w1", kind: .washer, minutes: 0)
            )
        ) { error in
            XCTAssertEqual(error as? TaskValidationError, .invalidDuration(min: 1, max: 180))
        }

        // Dryer requires 10..180 and forbids self_clean.
        XCTAssertThrowsError(
            try TaskRegistrationValidator.validate(
                TaskRegistrationPayload(machineId: "d1", kind: .dryer, minutes: 9)
            )
        ) { error in
            XCTAssertEqual(error as? TaskValidationError, .invalidDuration(min: 10, max: 180))
        }

        XCTAssertThrowsError(
            try TaskRegistrationValidator.validate(
                TaskRegistrationPayload(machineId: "d1", kind: .dryer, minutes: 30, program: .selfClean)
            )
        ) { error in
            XCTAssertEqual(error as? TaskValidationError, .unsupportedProgramForDryer)
        }

        // Note > 200 chars rejected.
        let longNote = String(repeating: "衣", count: 201)
        XCTAssertThrowsError(
            try TaskRegistrationValidator.validate(
                TaskRegistrationPayload(machineId: "w1", kind: .washer, minutes: 30, note: longNote)
            )
        ) { error in
            XCTAssertEqual(error as? TaskValidationError, .noteTooLong(max: 200))
        }
    }

    func testLaundryTimingDisplayAndNewerRunningMachine() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        // Task at 00:00 while machine still occupied -> awaiting confirmation ("即将完成"), NOT ready.
        let activeTask = LaundryTask(
            id: "t1",
            machineId: "m1",
            machineName: "1 号洗衣机",
            endAt: now.addingTimeInterval(-10),
            userId: "user-1"
        )
        let stillOccupiedMachine = MachineSnapshot.stub(
            id: "m1",
            state: .occupied,
            finishAt: now.addingTimeInterval(-10)
        )
        let zeroDisplay = LaundryTiming.displayTask(activeTask, machine: stillOccupiedMachine, now: now)
        XCTAssertEqual(zeroDisplay.remainingMinutes, 0)
        XCTAssertTrue(zeroDisplay.awaitingConfirmation)
        XCTAssertFalse(zeroDisplay.completionConfirmed)
        XCTAssertEqual(zeroDisplay.timeLabel, "即将完成")
        XCTAssertFalse(zeroDisplay.canShowTake)

        // Newer running machine started by another occupant after task ended -> allows user to confirm pickup.
        let nextOccupantMachine = MachineSnapshot(
            id: "m1",
            displayName: "1 号洗衣机",
            state: .occupied,
            finishAt: now.addingTimeInterval(40 * 60),
            timeSource: .upstream,
            occupantId: "user-2"
        )
        XCTAssertTrue(LaundryTiming.newerRunningMachine(task: activeTask, machine: nextOccupantMachine, now: now))
        let newerDisplay = LaundryTiming.displayTask(activeTask, machine: nextOccupantMachine, now: now)
        XCTAssertTrue(newerDisplay.newerRunningMachine)
        XCTAssertTrue(newerDisplay.canShowTake)
    }

    func testTaskLifecycle72HourArchive336HourExpireAndOverdueWindow() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let freshActive = LaundryTask(
            id: "active-1",
            machineId: "m1",
            machineName: "1 号机",
            completionConfirmed: true,
            createdAt: now.addingTimeInterval(-3600),
            endAt: now.addingTimeInterval(-15 * 60)
        )
        let overdueTooOld = LaundryTask(
            id: "active-old-overdue",
            machineId: "m2",
            machineName: "2 号机",
            completionConfirmed: true,
            createdAt: now.addingTimeInterval(-5 * 3600),
            endAt: now.addingTimeInterval(-200 * 60) // > 180m window
        )
        let archivedByAge = LaundryTask(
            id: "arch-72h",
            machineId: "m3",
            machineName: "3 号机",
            createdAt: now.addingTimeInterval(-73 * 3600)
        )
        let expiredByAge = LaundryTask(
            id: "exp-336h",
            machineId: "m4",
            machineName: "4 号机",
            createdAt: now.addingTimeInterval(-340 * 3600)
        )

        let partitioned = TaskLifecycle.partition([freshActive, overdueTooOld, archivedByAge, expiredByAge], now: now)
        XCTAssertEqual(Set(partitioned.current.map(\.id)), ["active-1", "active-old-overdue"])
        XCTAssertEqual(partitioned.history.map(\.id), ["arch-72h"])

        let candidate = TaskLifecycle.overdueCollectionCandidate(
            from: [freshActive, overdueTooOld, archivedByAge],
            now: now
        )
        XCTAssertEqual(candidate?.id, "active-1")
    }

    func testAccessPermissionsCoversAll18Resources() {
        XCTAssertEqual(PermissionResource.allCases.count, 18)

        let superPerms = AccessPermissions(identity: UserIdentity(id: "s1", role: .superAdmin))
        XCTAssertTrue(superPerms.isSuperAdmin)
        XCTAssertEqual(superPerms.visibleAdminSections.count, 18)
        XCTAssertTrue(superPerms.canOperate(.accessCode))

        let inspectorPerms = AccessPermissions(identity: UserIdentity(id: "i1", role: .inspector))
        XCTAssertTrue(inspectorPerms.canView(.inspection))
        XCTAssertTrue(inspectorPerms.canOperate(.inspection))
        XCTAssertFalse(inspectorPerms.canOperate(.machine))
        XCTAssertFalse(inspectorPerms.canView(.system))

        let explicitUser = AccessPermissions(
            identity: UserIdentity(
                id: "u1",
                role: .user,
                permissions: [.feedback: ResourcePermission(view: false, operate: true)]
            )
        )
        XCTAssertTrue(explicitUser.canView(.feedback))
        XCTAssertTrue(explicitUser.canOperate(.feedback))
        XCTAssertFalse(explicitUser.canView(.audit))
    }

    func testInspectionValidatorBounds() throws {
        let valid = try InspectionValidator.validate(
            InspectionRoundPayload(
                dormBuilding: "guiyuan",
                checkedMachineIds: ["m2", "m1", "m1"],
                issues: [InspectionIssue(machineId: "m1", reason: .occupiedMismatch, detail: "现场空闲")],
                notes: "例行巡检正常"
            )
        )
        XCTAssertEqual(valid.checkedMachineIds, ["m1", "m2"])

        let oversizedNotes = String(repeating: "注", count: 501)
        XCTAssertThrowsError(
            try InspectionValidator.validate(
                InspectionRoundPayload(dormBuilding: "guiyuan", notes: oversizedNotes)
            )
        ) { error in
            XCTAssertEqual(error as? InspectionValidationError, .notesTooLong(max: 500))
        }

        let hugePhoto = String(repeating: "A", count: 705_000)
        XCTAssertThrowsError(
            try InspectionValidator.validate(
                InspectionRoundPayload(dormBuilding: "guiyuan", photoDataUrl: hugePhoto)
            )
        ) { error in
            XCTAssertEqual(error as? InspectionValidationError, .payloadTooLarge(maxBytes: 700_000))
        }
    }
}
