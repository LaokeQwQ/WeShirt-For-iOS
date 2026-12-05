import Foundation
import XCTest
@testable import WeShirtCore

final class CacheAndTombstoneTests: XCTestCase {
    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WeShirtCoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testPublicRoomCacheKeyLimitAnd30MinuteExpiry() {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = PublicRoomCache(directoryURL: dir)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let origin = "https://weshirt.laoker.cc"

        // Save 7 buildings; cap is 6 so oldest building gets evicted.
        for i in 1...7 {
            let snap = BoardSnapshot(
                dormBuilding: "b\(i)",
                buildingName: "\(i) 号楼",
                machines: [MachineSnapshot.stub(id: "m-\(i)", dormBuilding: "b\(i)")],
                updatedAt: base.addingTimeInterval(TimeInterval(i * 10))
            )
            XCTAssertTrue(cache.save(snapshot: snap, origin: origin, savedAt: base.addingTimeInterval(TimeInterval(i * 10))))
        }

        XCTAssertEqual(cache.cachedFileCount(), 6)
        XCTAssertNil(cache.load(building: "b1", origin: origin, now: base.addingTimeInterval(100)))

        let loaded = cache.load(building: "b7", origin: origin, now: base.addingTimeInterval(120))
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.bannerMessage, PublicRoomCache.historicalBoardLoadingMessage)
        XCTAssertTrue(loaded?.snapshot.freshness.stale == true)

        // Different origin produces distinct SHA-256 key -> cache miss.
        XCTAssertNil(cache.load(building: "b7", origin: "https://other.example.com", now: base.addingTimeInterval(120)))

        // Past 30-minute archive TTL -> automatically cleared and returns nil.
        XCTAssertNil(cache.load(building: "b7", origin: origin, now: base.addingTimeInterval(70 + 31 * 60)))
    }

    func testBoardSnapshotPreferLatestNeverRewinds() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_100)
        let t2 = Date(timeIntervalSince1970: 1_700_000_200)

        let newer = BoardSnapshot(
            dormBuilding: "guiyuan",
            machines: [MachineSnapshot.stub(id: "m1", state: .idle)],
            updatedAt: t2
        )
        let older = BoardSnapshot(
            dormBuilding: "guiyuan",
            machines: [MachineSnapshot.stub(id: "m1", state: .occupied)],
            updatedAt: t1
        )

        let chosen = BoardSnapshot.preferLatest(incoming: older, current: newer)
        XCTAssertEqual(chosen.updatedAt, t2)
        XCTAssertEqual(chosen.machines[0].state, .idle)
        XCTAssertNotNil(chosen.warning)
    }

    func testSavedLaundryStoreSessionIsolationMonotonicSyncAnd14DayTTL() {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SavedLaundryStore(fileURL: dir.appendingPathComponent("laundry.json"))
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Save 70 tasks -> capped at 60.
        let tasks = (1...70).map { i in
            LaundryTask(id: "t\(i)", machineId: "m\(i)", machineName: "\(i) 号机", createdAt: t0.addingTimeInterval(TimeInterval(i)))
        }
        XCTAssertTrue(store.save(tasks: tasks, origin: "https://weshirt.laoker.cc", userId: "u1", sessionId: "s1", syncedAt: t0))

        // Older syncedAt rejected!
        XCTAssertFalse(store.save(tasks: [], origin: "https://weshirt.laoker.cc", userId: "u1", sessionId: "s1", syncedAt: t0.addingTimeInterval(-60)))

        // Same session loads 60 tasks.
        let loaded = store.load(origin: "https://weshirt.laoker.cc", userId: "u1", sessionId: "s1", now: t0.addingTimeInterval(60))
        XCTAssertEqual(loaded?.tasks.count, 60)

        // Different sessionId or userId rejected!
        XCTAssertNil(store.load(origin: "https://weshirt.laoker.cc", userId: "u1", sessionId: "s2", now: t0.addingTimeInterval(60)))
        XCTAssertNil(store.load(origin: "https://weshirt.laoker.cc", userId: "u2", sessionId: "s1", now: t0.addingTimeInterval(60)))

        // Past 14 days expired!
        XCTAssertNil(store.load(origin: "https://weshirt.laoker.cc", userId: "u1", sessionId: "s1", now: t0.addingTimeInterval(15 * 86_400)))
    }

    func testOptimisticPickupTombstonesAndOccupancyReleased() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var tombstones = TaskTombstoneStore()

        let task = LaundryTask(id: "task-1", machineId: "m1", machineName: "1 号机", done: false, takeState: "ready")
        let occupiedMachine = MachineSnapshot(
            id: "m1",
            displayName: "1 号机",
            state: .idle,
            suspectedUncollected: true,
            occupantId: "u1",
            note: "我的衣服",
            useDisinfectant: true
        )
        let board = BoardSnapshot(dormBuilding: "guiyuan", machines: [occupiedMachine], updatedAt: now)

        let takeResponse = TakeTaskResponse(ok: true, task: nil, occupancyReleased: true)
        let (updatedTasks, updatedBoard) = tombstones.applyTakeResult(
            taskId: "task-1",
            machineId: "m1",
            result: takeResponse,
            tasks: [task],
            board: board,
            now: now
        )

        XCTAssertTrue(updatedTasks[0].done)
        XCTAssertEqual(updatedTasks[0].takeState, "taken")
        XCTAssertEqual(updatedBoard?.machines[0].occupantId, "")
        XCTAssertEqual(updatedBoard?.machines[0].note, "")
        XCTAssertFalse(updatedBoard?.machines[0].suspectedUncollected ?? true)

        // Lagging server poll returning task-1 still undone gets overridden by taken tombstone.
        let reconciled = tombstones.reconcile(incomingTasks: [task], now: now.addingTimeInterval(10))
        XCTAssertTrue(reconciled[0].done)

        // Newly registered task stays visible for 90s even if poll lags.
        let newTask = LaundryTask(id: "task-new", machineId: "m2", machineName: "2 号机")
        tombstones.recordRegistered(newTask, now: now)
        let visibleAt60s = tombstones.reconcile(incomingTasks: [], now: now.addingTimeInterval(60))
        XCTAssertEqual(visibleAt60s.map(\.id), ["task-new"])
        let expiredAt95s = tombstones.reconcile(incomingTasks: [], now: now.addingTimeInterval(95))
        XCTAssertTrue(expiredAt95s.isEmpty)

        // Deleted task suppressed for 10 min.
        tombstones.recordDeleted(taskId: "task-del", now: now)
        let delTask = LaundryTask(id: "task-del", machineId: "m3", machineName: "3 号机")
        XCTAssertTrue(tombstones.reconcile(incomingTasks: [delTask], now: now.addingTimeInterval(300)).isEmpty)
        XCTAssertEqual(tombstones.reconcile(incomingTasks: [delTask], now: now.addingTimeInterval(605)).count, 1)
    }

    func testAppGroupSnapshotStoreRedactsPIIAndClearsOnLogout() throws {
        let suiteName = "com.laoke.weshirt.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppGroupSnapshotStore(userDefaults: defaults)
        let sensitiveTask = LaundryTask(
            id: "t-secret",
            machineId: "m1",
            machineName: "1 号洗衣机",
            note: "SECRET_DORM_402_PHONE_13800000000",
            endAt: Date().addingTimeInterval(1200),
            userId: "SECRET_USER_ID_999"
        )
        let snapshot = WidgetRedactedSnapshot.redacted(
            from: [sensitiveTask],
            dormBuildingName: "桂园",
            theme: WidgetThemePreference(appearance: .dark, palette: .green)
        )
        try store.save(snapshot)

        let rawJSON = String(decoding: store.rawEncodedData() ?? Data(), as: UTF8.self)
        XCTAssertFalse(rawJSON.contains("SECRET_DORM_402"))
        XCTAssertFalse(rawJSON.contains("SECRET_USER_ID_999"))
        XCTAssertFalse(rawJSON.contains("ma1."))
        XCTAssertFalse(rawJSON.contains("mr1."))

        let loaded = store.load()
        XCTAssertEqual(loaded?.tasks.count, 1)
        XCTAssertEqual(loaded?.theme.palette, .green)

        store.clear()
        XCTAssertNil(store.load())
    }
}
