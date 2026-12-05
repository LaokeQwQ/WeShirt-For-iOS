import Foundation
import XCTest
@testable import WeShirtCore

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private final class HandlerRegistry: @unchecked Sendable {
        private let lock = NSLock()
        private var handlers: [String: Handler] = [:]

        func register(id: String, handler: @escaping Handler) {
            lock.withLock { handlers[id] = handler }
        }

        func unregister(id: String) {
            _ = lock.withLock { handlers.removeValue(forKey: id) }
        }

        func handler(for id: String) -> Handler? {
            lock.withLock { handlers[id] }
        }
    }

    private static let registry = HandlerRegistry()

    static func register(id: String, handler: @escaping Handler) {
        registry.register(id: id, handler: handler)
    }

    static func unregister(id: String) {
        registry.unregister(id: id)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let sessionKey = request.value(forHTTPHeaderField: "X-Mock-Test-Id") ?? ""
        let handler = Self.registry.handler(for: sessionKey)
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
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

final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int = 0

    func increment() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }

    func get() -> Int {
        lock.withLock { value }
    }
}

final class LockedArray<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Element] = []

    func append(_ element: Element) {
        lock.withLock { items.append(element) }
    }

    func snapshot() -> [Element] {
        lock.withLock { items }
    }
}

final class TokenRefreshAndAPIClientTests: XCTestCase {
    private func makeMockSession(testId: String) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        config.httpAdditionalHeaders = ["X-Mock-Test-Id": testId]
        return URLSession(configuration: config)
    }

    func testConcurrent401CoalescesIntoSingleRefresh() async throws {
        let now = Date()
        let initial = StoredSession(
            accessToken: "ma1.sess1.old",
            refreshToken: "mr1.sess1.r1",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshExpiresAt: now.addingTimeInterval(86400),
            sessionId: "sess1",
            userId: "u1"
        )
        let store = InMemorySessionStore(initialSession: initial, installationId: "inst-1")
        let refreshCalls = LockedCounter()

        let coordinator = TokenRefreshCoordinator(storage: store, executor: { refreshToken, installationId in
            XCTAssertEqual(refreshToken, "mr1.sess1.r1")
            XCTAssertEqual(installationId, "inst-1")
            _ = refreshCalls.increment()
            try await Task.sleep(nanoseconds: 40_000_000)
            return MobileAuthTokensResponse(
                accessToken: "ma1.sess1.new",
                refreshToken: "mr1.sess1.r2",
                accessExpiresIn: 900,
                refreshExpiresIn: 86400,
                sessionId: "sess1"
            )
        })

        async let t1 = coordinator.refresh(rejectedAccessToken: "ma1.sess1.old")
        async let t2 = coordinator.refresh(rejectedAccessToken: "ma1.sess1.old")
        async let t3 = coordinator.refresh(rejectedAccessToken: "ma1.sess1.old")
        let results = try await [t1, t2, t3]

        XCTAssertEqual(results, ["ma1.sess1.new", "ma1.sess1.new", "ma1.sess1.new"])
        XCTAssertEqual(refreshCalls.get(), 1)
        XCTAssertEqual(store.readSession()?.refreshToken, "mr1.sess1.r2")
    }

    func testStale401FailureNeverClearsNewerLoginSession() async throws {
        let now = Date()
        let oldSession = StoredSession(
            accessToken: "ma1.oldSess.a1",
            refreshToken: "mr1.oldSess.r1",
            accessExpiresAt: now.addingTimeInterval(10),
            refreshExpiresAt: now.addingTimeInterval(86400),
            sessionId: "oldSess",
            userId: "u1"
        )
        let newSession = StoredSession(
            accessToken: "ma1.newSess.a2",
            refreshToken: "mr1.newSess.r2",
            accessExpiresAt: now.addingTimeInterval(900),
            refreshExpiresAt: now.addingTimeInterval(86400),
            sessionId: "newSess",
            userId: "u2"
        )
        let store = InMemorySessionStore(initialSession: oldSession, installationId: "inst-2")

        let coordinator = TokenRefreshCoordinator(storage: store, executor: { _, _ in
            // User logs into a brand new session while old refresh is in flight.
            try store.saveNewLogin(newSession)
            throw APIError.local(code: "invalid_refresh_token", message: "expired", status: 401)
        })

        do {
            _ = try await coordinator.refresh(rejectedAccessToken: "ma1.oldSess.a1")
            XCTFail("Expected refresh failure")
        } catch let err as APIError {
            XCTAssertEqual(err.code, "invalid_refresh_token")
        }

        // Newer login session MUST remain intact!
        XCTAssertEqual(store.readSession()?.sessionId, "newSess")
        XCTAssertEqual(store.readSession()?.refreshToken, "mr1.newSess.r2")
    }

    func testTransient500RefreshNeverClearsStoredSession() async throws {
        let now = Date()
        let session = StoredSession(
            accessToken: "ma1.s1.a1",
            refreshToken: "mr1.s1.r1",
            accessExpiresAt: now.addingTimeInterval(5),
            refreshExpiresAt: now.addingTimeInterval(86400),
            sessionId: "s1",
            userId: "u1"
        )
        let store = InMemorySessionStore(initialSession: session, installationId: "inst-3")
        let coordinator = TokenRefreshCoordinator(storage: store, executor: { _, _ in
            throw APIError.local(code: "server_error", message: "busy", status: 503)
        })

        do {
            _ = try await coordinator.validAccessToken(now: now)
            XCTFail("Expected 503 error")
        } catch let err as APIError {
            XCTAssertEqual(err.status, 503)
        }
        XCTAssertEqual(store.readSession()?.refreshToken, "mr1.s1.r1")
    }

    func testCallerCancellationNeverDropsRotatedRefreshToken() async throws {
        let now = Date()
        let session = StoredSession(
            accessToken: "ma1.cancel.a1",
            refreshToken: "mr1.cancel.r1",
            accessExpiresAt: now.addingTimeInterval(5),
            refreshExpiresAt: now.addingTimeInterval(86400),
            sessionId: "cancel",
            userId: "u1"
        )
        let store = InMemorySessionStore(initialSession: session, installationId: "inst-cancel")
        let coordinator = TokenRefreshCoordinator(storage: store, executor: { _, _ in
            try await Task.sleep(nanoseconds: 60_000_000)
            return MobileAuthTokensResponse(
                accessToken: "ma1.cancel.a2",
                refreshToken: "mr1.cancel.r2",
                accessExpiresIn: 900,
                refreshExpiresIn: 86400,
                sessionId: "cancel"
            )
        })

        let callerTask = Task {
            try await coordinator.refresh(rejectedAccessToken: "ma1.cancel.a1")
        }
        try await Task.sleep(nanoseconds: 15_000_000)
        callerTask.cancel()
        _ = try? await callerTask.value

        // Even though callerTask was cancelled mid-flight, rotated mr1 token was persisted via CAS.
        XCTAssertEqual(store.readSession()?.refreshToken, "mr1.cancel.r2")
        XCTAssertEqual(store.readSession()?.accessToken, "ma1.cancel.a2")
    }

    func testAPIClientRegisterTaskRetriesTransientWithSameIdempotencyKey() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }

        let now = Date()
        let store = InMemorySessionStore(
            initialSession: StoredSession(
                accessToken: "ma1.s1.valid",
                refreshToken: "mr1.s1.r1",
                accessExpiresAt: now.addingTimeInterval(900),
                refreshExpiresAt: now.addingTimeInterval(86400),
                sessionId: "s1",
                userId: "u1"
            )
        )
        let coordinator = TokenRefreshCoordinator(storage: store)
        let attempts = LockedCounter()
        let seenKeys = LockedArray<String>()

        MockURLProtocol.register(id: testId) { request in
            let count = attempts.increment()
            seenKeys.append(request.value(forHTTPHeaderField: "Idempotency-Key") ?? "")
            let url = request.url!
            if count == 1 {
                let resp = HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: ["X-Event-ID": "srv_503"])!
                return (resp, Data(#"{"error":{"code":"service_busy","message":"busy"}}"#.utf8))
            }
            if count == 2 {
                let resp = HTTPURLResponse(url: url, statusCode: 409, httpVersion: nil, headerFields: nil)!
                return (resp, Data(#"{"error":{"code":"idempotency_in_progress","message":"processing"}}"#.utf8))
            }
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let body = #"{"ok":true,"task":{"id":"task-99","machineId":"m1","machineName":"1 号洗衣机","kind":"washer","mode":"duration","minutes":30}}"#
            return (resp, Data(body.utf8))
        }

        let client = APIClient(
            endpoint: ServiceEndpoint(),
            session: makeMockSession(testId: testId),
            tokenCoordinator: coordinator,
            registrationRetryDelaysNanoseconds: [5_000_000, 5_000_000]
        )

        let created = try await client.registerTask(
            TaskRegistrationPayload(machineId: "m1", kind: .washer, minutes: 30),
            idempotencyKey: "idem-fixed-key"
        )
        XCTAssertEqual(created.task.id, "task-99")
        XCTAssertEqual(attempts.get(), 3)
        XCTAssertEqual(seenKeys.snapshot(), ["idem-fixed-key", "idem-fixed-key", "idem-fixed-key"])
    }

    func testAPIClient401RetryOnlyForGetAndIdempotentTaskWrites() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }

        let now = Date()
        let store = InMemorySessionStore(
            initialSession: StoredSession(
                accessToken: "ma1.s2.expired",
                refreshToken: "mr1.s2.r1",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshExpiresAt: now.addingTimeInterval(86400),
                sessionId: "s2",
                userId: "u1"
            )
        )
        let refreshCount = LockedCounter()
        let coordinator = TokenRefreshCoordinator(storage: store, executor: { _, _ in
            _ = refreshCount.increment()
            return MobileAuthTokensResponse(
                accessToken: "ma1.s2.fresh",
                refreshToken: "mr1.s2.r2",
                accessExpiresIn: 900,
                refreshExpiresIn: 86400,
                sessionId: "s2"
            )
        })

        let postMessageCount = LockedCounter()
        MockURLProtocol.register(id: testId) { request in
            let url = request.url!
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            if url.path == "/api/tasks/t1/take" {
                if auth == "Bearer ma1.s2.expired" {
                    let resp = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: ["X-Event-ID": "ev_401"])!
                    return (resp, Data(#"{"error":{"code":"token_expired","message":"expired"}}"#.utf8))
                }
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(#"{"ok":true,"occupancyReleased":true}"#.utf8))
            }
            if url.path == "/api/messages" {
                _ = postMessageCount.increment()
                let resp = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!
                return (resp, Data(#"{"error":{"code":"token_expired","message":"expired"}}"#.utf8))
            }
            let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
            return (resp, Data())
        }

        let client = APIClient(
            endpoint: ServiceEndpoint(),
            session: makeMockSession(testId: testId),
            tokenCoordinator: coordinator
        )

        // takeTask (idempotent write) DOES refresh & retry once!
        let takeResult = try await client.takeTask(taskId: "t1", idempotencyKey: "take-key")
        XCTAssertTrue(takeResult.ok)
        XCTAssertTrue(takeResult.occupancyReleased)
        XCTAssertEqual(refreshCount.get(), 1)

        // sendChannelMessage (non-idempotent POST) does NOT auto-retry on 401!
        do {
            _ = try await client.sendChannelMessage(channel: "general", text: "你好")
            XCTFail("Expected 401 error without retry")
        } catch let err as APIError {
            XCTAssertEqual(err.status, 401)
            XCTAssertTrue(err.eventId.hasPrefix("client_"))
        }
        XCTAssertEqual(postMessageCount.get(), 1)
        XCTAssertEqual(refreshCount.get(), 1)
    }

    func testAdminAccessCodeUsesXAdminTokenHeaderWithoutBearerCollision() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }

        MockURLProtocol.register(id: testId) { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Admin-Token"), "wac1.temp_token")
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(#"{"codes":[]}"#.utf8))
        }

        let client = APIClient(endpoint: ServiceEndpoint(), session: makeMockSession(testId: testId))
        let codes = try await client.fetchAdminAccessCodes(adminToken: "wac1.temp_token")
        XCTAssertTrue(codes.isEmpty)
    }

    func testNativeLoginPreparationPKCE503RetryAndCallbackValidation() async throws {
        let attempts = LockedCounter()
        let seenStates = LockedArray<String>()
        let seenChallenges = LockedArray<String>()

        let prep = NativeLoginPreparation(
            installationIdProvider: { "inst-ios-1" },
            retryDelayNanoseconds: 5_000_000
        ) { req in
            let attempt = attempts.increment()
            seenStates.append(req.state)
            seenChallenges.append(req.codeChallenge)
            XCTAssertEqual(req.platform, "ios")
            XCTAssertEqual(req.bundleId, "com.laoke.weshirt")
            if attempt == 1 {
                throw APIError.local(code: "mobile_busy", message: "busy", status: 503)
            }
            return NativeLoginChallengeResponse(
                challengeId: String(repeating: "A", count: 43),
                authorizeUrl: "https://login.dingtalk.com/oauth2/auth",
                state: req.state,
                expiresIn: 300,
                provider: .init(clientId: "fixture-client", redirectUri: "https://example.com/auth/ios-callback")
            )
        }

        let prepared = try await prep.prepare()
        XCTAssertEqual(attempts.get(), 2)
        // Fresh PKCE state and challenge generated on the single 503 retry!
        XCTAssertNotEqual(seenStates.snapshot()[0], seenStates.snapshot()[1])
        XCTAssertNotEqual(seenChallenges.snapshot()[0], seenChallenges.snapshot()[1])
        XCTAssertEqual(PKCEGenerator.codeChallenge(for: prepared.codeVerifier), prepared.codeChallenge)

        // Wrong state rejected.
        do {
            _ = try await prep.consumeAndValidateCallback(authCode: "validCode123", state: "wrong-state")
            XCTFail("Expected state mismatch error")
        } catch let err as APIError {
            XCTAssertEqual(err.code, "login_state_mismatch")
        }

        // Correct state consumes single-use challenge.
        let validated = try await prep.consumeAndValidateCallback(authCode: "validCode123", state: prepared.state)
        XCTAssertEqual(validated.authCode, "validCode123")
        XCTAssertEqual(validated.challengeId, prepared.challengeId)
        XCTAssertEqual(validated.codeVerifier, prepared.codeVerifier)

        // Replay of consumed challenge MUST fail.
        do {
            _ = try await prep.consumeAndValidateCallback(authCode: "validCode123", state: prepared.state)
            XCTFail("Expected replay failure")
        } catch let err as APIError {
            XCTAssertEqual(err.code, "login_challenge_missing")
        }
    }

    func testServiceEndpointValidationAndReleaseLockdown() throws {
        let prod = try ServiceEndpoint.resolve(overrideRaw: nil, allowDebugOverride: false)
        XCTAssertEqual(prod.baseURL, ServiceEndpoint.productionOrigin)

        XCTAssertThrowsError(
            try ServiceEndpoint.resolve(overrideRaw: "https://staging.example.com", allowDebugOverride: false)
        ) { error in
            XCTAssertEqual(error as? ServiceEndpointError, .overrideNotAllowedInRelease)
        }

        let debugStaging = try ServiceEndpoint.resolve(overrideRaw: "https://staging.example.com/", allowDebugOverride: true)
        XCTAssertEqual(debugStaging.originString, "https://staging.example.com")

        XCTAssertThrowsError(try ServiceEndpoint.validateOverrideOrigin("http://insecure.example.com"))
        XCTAssertThrowsError(try ServiceEndpoint.validateOverrideOrigin("https://user:pass@example.com"))
        XCTAssertThrowsError(try ServiceEndpoint.validateOverrideOrigin("https://example.com/subpath"))
        XCTAssertThrowsError(try ServiceEndpoint.validateOverrideOrigin("https://example.com/?a=1"))
    }

    func testKeychainQueryEnforcesDeviceOnlyWithoutAccessGroupSharing() {
        let attrs = KeychainSessionStore.makeWriteAttributes(
            service: KeychainSessionStore.defaultService,
            account: KeychainSessionStore.defaultSessionAccount,
            data: Data("payload".utf8)
        )
        XCTAssertNil(attrs[kSecAttrAccessGroup as String])
        XCTAssertEqual(
            attrs[kSecAttrAccessible as String] as? String,
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
        )
    }

    func testPhase0MobileEndpointsMatchExactBackendContract() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }

        let now = Date()
        let store = InMemorySessionStore(
            initialSession: StoredSession(
                accessToken: "ma1.s9.valid",
                refreshToken: "mr1.s9.r1",
                accessExpiresAt: now.addingTimeInterval(900),
                refreshExpiresAt: now.addingTimeInterval(86400),
                sessionId: "s9",
                userId: "u9"
            )
        )
        let coordinator = TokenRefreshCoordinator(storage: store)
        let seenPaths = LockedArray<String>()

        MockURLProtocol.register(id: testId) { request in
            let path = request.url!.path
            seenPaths.append("\(request.httpMethod ?? "") \(path)")
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            switch path {
            case "/api/mobile/installations/inst_1234567890123456":
                return (resp, Data(#"{"ok":true}"#.utf8))
            case "/api/mobile/live-activities/task-1":
                return (resp, Data(#"{"ok":true}"#.utf8))
            case "/api/mobile/widget-snapshot":
                return (resp, Data(#"{"generatedAt":"2026-12-05T08:00:00Z","serverNow":"2026-12-05T08:00:00Z","dormBuilding":"guiyuan","tasks":[]}"#.utf8))
            case "/api/user/test-notify":
                return (resp, Data(#"{"accepted":true,"provider":"apns","hint":"ok"}"#.utf8))
            case "/updates/ios/latest.json":
                return (resp, Data(#"{"version":"1.1.0","build":42,"testflightUrl":"https://testflight.apple.com/join/demo"}"#.utf8))
            default:
                let nf = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (nf, Data())
            }
        }

        let client = APIClient(
            endpoint: ServiceEndpoint(),
            session: makeMockSession(testId: testId),
            tokenCoordinator: coordinator
        )

        _ = try await client.registerInstallation(
            installationId: "inst_1234567890123456",
            MobileInstallationRequest(
                provider: "apns",
                token: String(repeating: "a", count: 64),
                notificationsEnabled: true,
                appVersion: "1.0.0",
                platform: "ios",
                pushEnvironment: "sandbox",
                liveActivityPushToStartToken: String(repeating: "b", count: 64)
            )
        )
        _ = try await client.registerLiveActivity(
            taskId: "task-1",
            LiveActivityRegistrationRequest(
                installationId: "inst_1234567890123456",
                activityToken: String(repeating: "c", count: 64),
                pushEnvironment: "sandbox"
            )
        )
        try await client.unregisterLiveActivity(taskId: "task-1", installationId: "inst_1234567890123456")
        let widgetSnap = try await client.fetchMobileWidgetSnapshot()
        XCTAssertEqual(widgetSnap.dormBuilding, "guiyuan")
        let testNotify = try await client.sendCurrentClientTestNotification(installationId: "inst_1234567890123456")
        XCTAssertTrue(testNotify.accepted)
        XCTAssertTrue(testNotify.userDisplayMessage.contains("APNs"))
        let manifest = try await client.fetchIOSUpdateManifest()
        XCTAssertTrue(manifest.isNewer(thanBuild: 41))
        XCTAssertFalse(manifest.isNewer(thanBuild: 42))

        XCTAssertEqual(
            seenPaths.snapshot(),
            [
                "PUT /api/mobile/installations/inst_1234567890123456",
                "PUT /api/mobile/live-activities/task-1",
                "DELETE /api/mobile/live-activities/task-1",
                "GET /api/mobile/widget-snapshot",
                "POST /api/user/test-notify",
                "GET /updates/ios/latest.json",
            ]
        )
    }
}
