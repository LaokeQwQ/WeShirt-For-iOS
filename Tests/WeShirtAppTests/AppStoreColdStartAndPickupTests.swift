import Foundation
import XCTest
import WeShirtCore
#if canImport(WeShirt)
@testable import WeShirt
#elseif canImport(WeShirtApp)
@testable import WeShirtApp
#endif

/// Thread-safe URLProtocol intercepting ONLY `*.weshirt.local` test origins for isolated AppStore tests.
final class AppTestMockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var handlersByHost: [String: Handler] = [:]

        func set(host: String, handler: @escaping Handler) {
            lock.withLock { handlersByHost[host.lowercased()] = handler }
        }

        func remove(host: String) {
            _ = lock.withLock { handlersByHost.removeValue(forKey: host.lowercased()) }
        }

        func handler(for host: String?) -> Handler? {
            guard let host else { return nil }
            return lock.withLock { handlersByHost[host.lowercased()] }
        }
    }

    private static let registry = Registry()

    static func register(host: String, handler: @escaping Handler) {
        URLProtocol.registerClass(AppTestMockURLProtocol.self)
        registry.set(host: host, handler: handler)
    }

    static func unregister(host: String) {
        registry.remove(host: host)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host?.lowercased() else { return false }
        return host.hasSuffix(".weshirt.local") && registry.handler(for: host) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.registry.handler(for: request.url?.host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@MainActor
final class AppStoreColdStartAndPickupTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "com.laoke.weshirt.apptests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testColdStartHydratesPublicRoomCacheAndOfflineLaundryWithoutLoginFlicker() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let host = "cold-\(UUID().uuidString.prefix(8).lowercased()).weshirt.local"
        let endpoint = ServiceEndpoint(baseURL: URL(string: "https://\(host)")!)
        let origin = endpoint.originString
        let now = Date()

        // Seed cached board + offline laundry tasks before AppStore initializes.
        defaults.set("guiyuan", forKey: "weshirt.selectedDorm")

        let cachedMachine = MachineSnapshot.stub(
            id: "w-1",
            displayName: "1 号洗衣机",
            dormBuilding: "guiyuan",
            state: .occupied,
            finishAt: now.addingTimeInterval(15 * 60)
        )
        let cachedBoard = BoardSnapshot(
            dormBuilding: "guiyuan",
            buildingName: "桂园",
            machines: [cachedMachine],
            updatedAt: now.addingTimeInterval(-90)
        )
        let roomCache = PublicRoomCache()
        XCTAssertTrue(roomCache.save(snapshot: cachedBoard, origin: origin, savedAt: now.addingTimeInterval(-60)))

        let offlineTask = LaundryTask(
            id: "task-offline-1",
            machineId: "w-1",
            machineName: "1 号洗衣机",
            endAt: now.addingTimeInterval(15 * 60),
            userId: "u-cold"
        )
        let savedStore = SavedLaundryStore()
        XCTAssertTrue(
            savedStore.save(
                tasks: [offlineTask],
                origin: origin,
                userId: "u-cold",
                sessionId: "sess-cold",
                syncedAt: now.addingTimeInterval(-30)
            )
        )

        let session = StoredSession(
            accessToken: "ma1.sess-cold.tok",
            refreshToken: "mr1.sess-cold.ref",
            accessExpiresAt: now.addingTimeInterval(900),
            refreshExpiresAt: now.addingTimeInterval(86_400),
            sessionId: "sess-cold",
            userId: "u-cold",
            cachedProfile: UserProfile(id: "u-cold", nick: "冷启动同学", dormBuilding: "guiyuan")
        )
        let memStore = InMemorySessionStore(initialSession: session, installationId: "inst_cold_1234567890")

        // Synchronous hydration happens inside AppStore.init before first UI frame.
        let store = AppStore(
            endpoint: endpoint,
            sessionStore: memStore,
            defaults: defaults
        )

        XCTAssertTrue(store.boardFromCache)
        XCTAssertEqual(store.board?.dormBuilding, "guiyuan")
        XCTAssertEqual(store.board?.machines.count, 1)
        XCTAssertEqual(store.board?.warning, PublicRoomCache.historicalBoardLoadingMessage)

        // Session is immediately restored in read-only mode without flashing a logged-out screen.
        XCTAssertTrue(store.isLoggedIn)
        XCTAssertTrue(store.sessionRestoring)
        XCTAssertFalse(store.authReady)
        XCTAssertEqual(store.profile?.nick, "冷启动同学")
        XCTAssertEqual(store.tasks.map(\.id), ["task-offline-1"])
        XCTAssertNotNil(store.savedLaundrySyncedAt)
    }

    func testConfirmTakeTaskClearsOccupancyImmediatelyAndSurvivesLaggingPoll() async throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let host = "take-\(UUID().uuidString.prefix(8).lowercased()).weshirt.local"
        defer { AppTestMockURLProtocol.unregister(host: host) }

        let endpoint = ServiceEndpoint(baseURL: URL(string: "https://\(host)")!)
        let now = Date()

        AppTestMockURLProtocol.register(host: host) { request in
            let url = request.url!
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            switch (request.httpMethod ?? "", url.path) {
            case ("POST", "/api/tasks/task-take-1/take"):
                let body = """
                {
                  "ok": true,
                  "occupancyReleased": true,
                  "task": {
                    "id": "task-take-1",
                    "machineId": "m-1",
                    "machineName": "1 号洗衣机",
                    "done": true,
                    "takeState": "taken"
                  }
                }
                """
                return (resp, Data(body.utf8))
            case ("GET", "/api/auth/me"):
                return (resp, Data(#"{"user":{"id":"u-take","nick":"取衣同学","dormBuilding":"guiyuan"}}"#.utf8))
            case ("GET", "/api/tasks"):
                // Simulate a lagging poll that still returns task-take-1 as undone!
                let body = """
                {
                  "tasks": [
                    {
                      "id": "task-take-1",
                      "machineId": "m-1",
                      "machineName": "1 号洗衣机",
                      "done": false,
                      "takeState": "ready"
                    }
                  ]
                }
                """
                return (resp, Data(body.utf8))
            default:
                return (resp, Data(#"{"ok":true}"#.utf8))
            }
        }

        let session = StoredSession(
            accessToken: "ma1.sess-take.tok",
            refreshToken: "mr1.sess-take.ref",
            accessExpiresAt: now.addingTimeInterval(900),
            refreshExpiresAt: now.addingTimeInterval(86_400),
            sessionId: "sess-take",
            userId: "u-take"
        )
        let store = AppStore(
            endpoint: endpoint,
            sessionStore: InMemorySessionStore(initialSession: session, installationId: "inst_take_1234567890"),
            defaults: defaults
        )

        let task = LaundryTask(
            id: "task-take-1",
            machineId: "m-1",
            machineName: "1 号洗衣机",
            completionConfirmed: true,
            done: false,
            takeState: "ready",
            userId: "u-take"
        )
        let occupiedMachine = MachineSnapshot(
            id: "m-1",
            displayName: "1 号洗衣机",
            dormBuilding: "guiyuan",
            state: .idle,
            suspectedUncollected: true,
            occupantId: "u-take",
            note: "蓝色外套",
            useDisinfectant: true
        )
        store.tasks = [task]
        store.board = BoardSnapshot(
            dormBuilding: "guiyuan",
            buildingName: "桂园",
            machines: [occupiedMachine],
            updatedAt: now
        )
        store.overduePromptTask = task

        try await store.confirmTakeTask(task)

        // Immediate optimistic pickup effects: task done, occupancy cleared, overdue prompt dismissed.
        XCTAssertTrue(store.tasks.first?.done == true)
        XCTAssertEqual(store.tasks.first?.takeState, "taken")
        XCTAssertEqual(store.board?.machines.first?.occupantId, "")
        XCTAssertEqual(store.board?.machines.first?.note, "")
        XCTAssertFalse(store.board?.machines.first?.suspectedUncollected ?? true)
        XCTAssertNil(store.overduePromptTask)

        // Lagging poll must still see the task as taken because of the taken tombstone!
        await store.refreshAccountAndTasks()
        XCTAssertTrue(store.tasks.first(where: { $0.id == "task-take-1" })?.done == true)
        XCTAssertEqual(store.tasks.first(where: { $0.id == "task-take-1" })?.takeState, "taken")
    }

    func testSelectDormSwitchesBuildingAndIgnoresMismatchedOrOlderSnapshots() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let host = "dorm-\(UUID().uuidString.prefix(8).lowercased()).weshirt.local"
        defer { AppTestMockURLProtocol.unregister(host: host) }

        let endpoint = ServiceEndpoint(baseURL: URL(string: "https://\(host)")!)

        AppTestMockURLProtocol.register(host: host) { request in
            let url = request.url!
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            switch url.path {
            case "/api/site":
                let body = """
                {
                  "name": "WeShirt",
                  "buildings": [
                    {"code": "guiyuan", "name": "桂园", "enabled": true},
                    {"code": "liuyuan", "name": "柳园", "enabled": true}
                  ]
                }
                """
                return (resp, Data(body.utf8))
            case "/api/machines":
                let dorm = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "dorm" })?.value ?? ""
                let body = """
                {
                  "board": {
                    "dormBuilding": "\(dorm)",
                    "buildingName": "\(dorm == "liuyuan" ? "柳园" : "桂园")",
                    "updatedAt": "2026-12-05T10:00:00Z",
                    "floors": [
                      {
                        "code": "1F",
                        "name": "一楼",
                        "machines": [
                          {"id": "\(dorm)-1", "name": "1 号洗衣机", "kind": "washer", "state": "idle"}
                        ]
                      }
                    ]
                  },
                  "freshness": {
                    "serverNow": "2026-12-05T10:00:05Z",
                    "updatedAt": "2026-12-05T10:00:00Z",
                    "stale": false,
                    "syncFailed": false
                  }
                }
                """
                return (resp, Data(body.utf8))
            case "/api/occupancy":
                return (resp, Data(#"{"occupancy":{}}"#.utf8))
            case "/api/queue":
                return (resp, Data(#"{"queue":[]}"#.utf8))
            default:
                return (resp, Data(#"{"ok":true}"#.utf8))
            }
        }

        let store = AppStore(
            endpoint: endpoint,
            sessionStore: InMemorySessionStore(installationId: "inst_dorm_1234567890"),
            defaults: defaults
        )

        await store.selectDorm("liuyuan")
        XCTAssertEqual(store.selectedDorm, "liuyuan")
        XCTAssertEqual(store.board?.dormBuilding, "liuyuan")
        XCTAssertEqual(store.board?.machines.map(\.id), ["liuyuan-1"])
        XCTAssertFalse(store.boardFromCache)

        // Older snapshot for same building never rewinds newer state.
        let older = BoardSnapshot(
            dormBuilding: "liuyuan",
            buildingName: "柳园",
            machines: [MachineSnapshot.stub(id: "liuyuan-old", dormBuilding: "liuyuan", state: .occupied)],
            updatedAt: Date(timeIntervalSince1970: 1_000_000)
        )
        let preferred = BoardSnapshot.preferLatest(incoming: older, current: store.board)
        XCTAssertEqual(preferred.machines.map(\.id), ["liuyuan-1"])
    }

    func testLogoutClearsSessionAppGroupSnapshotAndAuthenticatedState() async throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let host = "logout-\(UUID().uuidString.prefix(8).lowercased()).weshirt.local"
        defer { AppTestMockURLProtocol.unregister(host: host) }

        let endpoint = ServiceEndpoint(baseURL: URL(string: "https://\(host)")!)
        let now = Date()

        AppTestMockURLProtocol.register(host: host) { request in
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(#"{"ok":true}"#.utf8))
        }

        let session = StoredSession(
            accessToken: "ma1.sess-out.tok",
            refreshToken: "mr1.sess-out.ref",
            accessExpiresAt: now.addingTimeInterval(900),
            refreshExpiresAt: now.addingTimeInterval(86_400),
            sessionId: "sess-out",
            userId: "u-out",
            cachedProfile: UserProfile(id: "u-out", nick: "退出测试")
        )
        let memStore = InMemorySessionStore(initialSession: session, installationId: "inst_out_1234567890")
        let store = AppStore(
            endpoint: endpoint,
            sessionStore: memStore,
            defaults: defaults
        )
        store.tasks = [LaundryTask(id: "t-out", machineId: "m1", machineName: "1 号机")]
        await store.syncWidgetsAndLiveActivities()
        XCTAssertNotNil(store.appGroupStore.load())

        await store.logout()

        XCTAssertNil(memStore.readSession())
        XCTAssertFalse(store.isLoggedIn)
        XCTAssertNil(store.profile)
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertNil(store.appGroupStore.load())
        XCTAssertTrue(store.liveActivityManager.activeTaskIds.isEmpty)
    }
}
