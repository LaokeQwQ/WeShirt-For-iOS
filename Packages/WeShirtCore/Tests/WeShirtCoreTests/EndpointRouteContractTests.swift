import Foundation
import XCTest
@testable import WeShirtCore

final class EndpointRouteContractTests: XCTestCase {
    private struct CapturedRequest: Sendable {
        let method: String
        let path: String
        let query: String
        let contentType: String
        let body: Data
        let authorization: String?
        let adminToken: String?
    }

    private func makeClient(
        testId: String,
        handler: @escaping @Sendable (CapturedRequest) throws -> (Int, Data)
    ) -> APIClient {
        let now = Date()
        let store = InMemorySessionStore(
            initialSession: StoredSession(
                accessToken: "ma1.routeSess.valid",
                refreshToken: "mr1.routeSess.r1",
                accessExpiresAt: now.addingTimeInterval(900),
                refreshExpiresAt: now.addingTimeInterval(86400),
                sessionId: "routeSess",
                userId: "u1"
            )
        )
        let coordinator = TokenRefreshCoordinator(storage: store)

        MockURLProtocol.register(id: testId) { request in
            let bodyData = Self.extractBody(from: request)
            let captured = CapturedRequest(
                method: request.httpMethod ?? "",
                path: request.url?.path ?? "",
                query: request.url?.query ?? "",
                contentType: request.value(forHTTPHeaderField: "Content-Type") ?? "",
                body: bodyData,
                authorization: request.value(forHTTPHeaderField: "Authorization"),
                adminToken: request.value(forHTTPHeaderField: "X-Admin-Token")
            )
            let (status, data) = try handler(captured)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (response, data)
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        config.httpAdditionalHeaders = ["X-Mock-Test-Id": testId]
        return APIClient(
            endpoint: ServiceEndpoint(),
            session: URLSession(configuration: config),
            tokenCoordinator: coordinator
        )
    }

    private static func extractBody(from request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    private func decodeJSONObject(_ data: Data) throws -> [String: Any] {
        let obj = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap(obj as? [String: Any])
    }

    func testNativeLoginMembershipAndInvitationFollowServerContract() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }
        let challengeId = String(repeating: "A", count: 43)
        let state = String(repeating: "B", count: 22)
        let verifier = String(repeating: "C", count: 43)
        let invite = "https://h5.dingtalk.com/invite-page/index.html?corpId=dingdemo12345678&inviteCode=SampleInvite123"
        let client = makeClient(testId: testId) { req in
            XCTAssertNil(req.authorization)
            switch (req.method, req.path) {
            case ("POST", "/api/mobile/auth/challenge"):
                let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: req.body) as? [String: String])
                XCTAssertEqual(Set(body.keys), ["installationId", "state", "codeChallenge", "platform", "bundleId"])
                XCTAssertEqual(body["platform"], "ios")
                return (200, Data("""
                    {"challengeId":"\(challengeId)","state":"\(state)","expiresIn":180,"provider":{
                      "clientId":"fixture-client","scope":"openid","bundleId":"com.laoke.weshirt","redirectUri":"https://example.com/auth/ios-callback"
                    }}
                    """.utf8))
            case ("POST", "/api/mobile/auth/exchange"):
                let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: req.body) as? [String: String])
                XCTAssertEqual(body, ["challengeId": challengeId, "state": state, "codeVerifier": verifier, "authCode": "fixture-code"])
                return (403, Data(#"{"error":{"code":"account_not_in_org","message":"请先加入钉钉组织"}}"#.utf8))
            case ("POST", "/api/mobile/auth/refresh"), ("POST", "/api/mobile/auth/logout"):
                let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: req.body) as? [String: String])
                XCTAssertEqual(body, ["refreshToken": "fixture-refresh", "installationId": "installation_fixture"])
                return (200, Data(#"{"ok":true,"accessToken":"fixture-access","refreshToken":"fixture-rotated"}"#.utf8))
            case ("GET", "/api/site"):
                return (200, Data("""
                    {"name":"Fixture","dingTalkJoinUrl":"\(invite)"}
                    """.utf8))
            default:
                return (404, Data())
            }
        }

        let challenge = try await client.createNativeLoginChallenge(
            NativeLoginChallengeRequest(installationId: "installation_fixture", state: state, codeChallenge: verifier)
        )
        XCTAssertEqual(challenge.provider.clientId, "fixture-client")
        XCTAssertEqual(challenge.challengeId, challengeId)

        do {
            _ = try await client.exchangeNativeLogin(
                MobileAuthExchangeRequest(challengeId: challengeId, authCode: "fixture-code", state: state, codeVerifier: verifier)
            )
            XCTFail("Expected membership rejection")
        } catch let error as APIError {
            XCTAssertTrue(error.requiresDingTalkOrganization)
        }
        XCTAssertFalse(APIError(status: 403, code: "account_disabled", message: "").requiresDingTalkOrganization)
        XCTAssertFalse(APIError(status: 503, code: "mobile_directory_unavailable", message: "").requiresDingTalkOrganization)
        let session = try await client.refreshMobileToken(refreshToken: "fixture-refresh", installationId: "installation_fixture")
        XCTAssertEqual(session.refreshToken, "fixture-rotated")
        try await client.logoutMobile(refreshToken: "fixture-refresh", installationId: "installation_fixture")

        let site = try await client.fetchSiteConfig()
        XCTAssertEqual(site.dingTalkOrganizationInvite?.absoluteString, invite)
        XCTAssertNil(SiteConfig().dingTalkOrganizationInvite)
        XCTAssertNil(SiteConfig(dingTalkJoinUrl: invite.replacingOccurrences(of: "https:", with: "http:")).dingTalkOrganizationInvite)
        XCTAssertNil(SiteConfig(dingTalkJoinUrl: invite.replacingOccurrences(of: "h5.dingtalk.com", with: "h5.dingtalk.com.example.org")).dingTalkOrganizationInvite)
        XCTAssertNil(SiteConfig(dingTalkJoinUrl: invite + "&inviteCode=second").dingTalkOrganizationInvite)
    }

    func testAccountProfilePermissionsAndNotifyRoutes() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }
        let captured = LockedArray<CapturedRequest>()

        let client = makeClient(testId: testId) { req in
            captured.append(req)
            switch (req.method, req.path) {
            case ("GET", "/api/auth/me"):
                return (200, Data(#"{"user":{"id":"u1","nick":"小林"}}"#.utf8))
            case ("POST", "/api/user/profile"):
                return (200, Data(#"{"user":{"id":"u1","nick":"新昵称"}}"#.utf8))
            case ("GET", "/api/user/permissions"):
                return (200, Data(#"{"role":"user","permissions":{}}"#.utf8))
            case ("GET", "/api/user/dingtalk-avatar"):
                return (200, Data(#"{"url":"https://example.com/a.png","user":{"id":"u1","nick":"小林"}}"#.utf8))
            case ("GET", "/api/user/random"):
                return (200, Data(#"{"nick":"随机名","avatar":"cat"}"#.utf8))
            case ("POST", "/api/user/notify"):
                return (200, Data(#"{"user":{"id":"u1","notifyOn":true,"notifyLeadMin":5}}"#.utf8))
            default:
                return (404, Data())
            }
        }

        let me = try await client.fetchProfile()
        XCTAssertEqual(me.nick, "小林")
        let updated = try await client.updateProfile(ProfileUpdateRequest(nick: "新昵称", dormBuilding: "guiyuan"))
        XCTAssertEqual(updated.nick, "新昵称")
        _ = try await client.fetchUserPermissions()
        let avatar = try await client.fetchDingTalkAvatar()
        XCTAssertEqual(avatar.url, "https://example.com/a.png")
        let random = try await client.fetchRandomProfile(field: "nick")
        XCTAssertEqual(random.nick, "随机名")
        let notified = try await client.updateNotificationPreferences(on: true, leadMin: 5)
        XCTAssertEqual(notified.notifyLeadMin, 5)

        let reqs = captured.snapshot()
        XCTAssertEqual(
            reqs.map { "\($0.method) \($0.path)" },
            [
                "GET /api/auth/me",
                "POST /api/user/profile",
                "GET /api/user/permissions",
                "GET /api/user/dingtalk-avatar",
                "GET /api/user/random",
                "POST /api/user/notify",
            ]
        )
        XCTAssertEqual(reqs[4].query, "field=nick")
        let notifyBody = try decodeJSONObject(reqs[5].body)
        XCTAssertEqual(notifyBody["on"] as? Bool, true)
        XCTAssertEqual(notifyBody["leadMin"] as? Int, 5)
    }

    func testFeedbackUrgeRevealFaultRecoveryAndDryerStuckRoutes() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }
        let captured = LockedArray<CapturedRequest>()

        let client = makeClient(testId: testId) { req in
            captured.append(req)
            return (200, Data(#"{"ok":true}"#.utf8))
        }

        _ = try await client.submitMachineFeedback(machineId: "m12", type: .state, detail: "实际为空闲")
        _ = try await client.submitUrgeReveal(
            UrgeRevealRequest(
                machineId: "m12",
                confirmEmpty: true,
                photoOccupied: "data:image/jpeg;base64,AAA",
                photoAround: "data:image/jpeg;base64,BBB"
            )
        )
        _ = try await client.recoverMachineFault(machineId: "m12")
        _ = try await client.reportDryerStuck(machineId: "d3")

        let reqs = captured.snapshot()
        XCTAssertEqual(
            reqs.map { "\($0.method) \($0.path)" },
            [
                "POST /api/machines/m12/feedback",
                "POST /api/urge/reveal",
                "POST /api/faults/recover",
                "POST /api/dryer/stuck",
            ]
        )
        let fbBody = try decodeJSONObject(reqs[0].body)
        XCTAssertEqual(Set(fbBody.keys), ["type", "detail"])
        XCTAssertEqual(fbBody["type"] as? String, "state")

        let revealBody = try decodeJSONObject(reqs[1].body)
        XCTAssertEqual(revealBody["machineId"] as? String, "m12")
        XCTAssertEqual(revealBody["confirmEmpty"] as? Bool, true)
        XCTAssertEqual(revealBody["photoOccupied"] as? String, "data:image/jpeg;base64,AAA")
        XCTAssertEqual(revealBody["photoAround"] as? String, "data:image/jpeg;base64,BBB")
    }

    func testQueueFavoritesAndAnnouncementsRoutes() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }
        let captured = LockedArray<CapturedRequest>()

        let client = makeClient(testId: testId) { req in
            captured.append(req)
            switch (req.method, req.path) {
            case ("POST", "/api/queue"), ("DELETE", "/api/queue"):
                return (200, Data(#"{"ok":true}"#.utf8))
            case ("GET", "/api/user/laundry-preferences"),
                 ("PATCH", "/api/user/laundry-preferences"),
                 ("POST", "/api/user/favorites/toggle"):
                return (200, Data(#"{"preferences":{"enabled":true,"favorites":["m1"],"timeWindows":[]}}"#.utf8))
            case ("GET", "/api/announcements"):
                return (200, Data(#"{"announcements":[]}"#.utf8))
            case ("GET", "/api/user/announcements"), ("PATCH", "/api/user/announcements"):
                return (200, Data(#"{"enabled":true,"dismissed":{"a1":2}}"#.utf8))
            default:
                return (404, Data())
            }
        }

        _ = try await client.joinQueue(machineId: "m1", durationMin: 42, dorm: "guiyuan")
        _ = try await client.leaveQueue(machineId: "m1")
        let prefs = try await client.fetchFavorites()
        XCTAssertEqual(prefs.favorites, ["m1"])
        _ = try await client.updateFavorites(LaundryPreferences(enabled: true, favorites: ["m1"]))
        _ = try await client.toggleFavoriteMachine(machineId: "m2")
        _ = try await client.fetchAnnouncements(dorm: "guiyuan")
        _ = try await client.fetchAnnouncementSettings()
        let dismissed = try await client.dismissAnnouncement(id: "a1", version: "2")
        XCTAssertEqual(dismissed.dismissed["a1"], "2")
        _ = try await client.updateAnnouncementsEnabled(false)

        let reqs = captured.snapshot()
        XCTAssertEqual(
            reqs.map { "\($0.method) \($0.path)" },
            [
                "POST /api/queue",
                "DELETE /api/queue",
                "GET /api/user/laundry-preferences",
                "PATCH /api/user/laundry-preferences",
                "POST /api/user/favorites/toggle",
                "GET /api/announcements",
                "GET /api/user/announcements",
                "PATCH /api/user/announcements",
                "PATCH /api/user/announcements",
            ]
        )
        XCTAssertEqual(reqs[1].query, "machineId=m1")
        XCTAssertEqual(reqs[5].query, "dorm=guiyuan")

        let dismissBody = try decodeJSONObject(reqs[7].body)
        let dismissObj = try XCTUnwrap(dismissBody["dismiss"] as? [String: Any])
        XCTAssertEqual(dismissObj["id"] as? String, "a1")
        XCTAssertEqual(dismissObj["version"] as? Int, 2)

        let enabledBody = try decodeJSONObject(reqs[8].body)
        XCTAssertEqual(enabledBody["enabled"] as? Bool, false)
    }

    func testAssistantStreamAndMemoryRoutes() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }
        let captured = LockedArray<CapturedRequest>()

        let client = makeClient(testId: testId) { req in
            captured.append(req)
            switch (req.method, req.path) {
            case ("GET", "/api/assistant/status"):
                return (200, Data(#"{"enabled":true,"ready":true,"usage":{"day":"2026-12-05","used":3,"dailyLimit":20}}"#.utf8))
            case ("POST", "/api/assistant/chat/stream"):
                let sse = "event: delta\ndata: {\"delta\":\"你好\"}\n\nevent: done\ndata: {\"reply\":\"你好\",\"messages\":[]}\n\n"
                return (200, Data(sse.utf8))
            case ("PATCH", "/api/assistant/memory"), ("DELETE", "/api/assistant/memory"):
                return (200, Data(#"{"enabled":true,"note":"习惯晚上洗"}"#.utf8))
            default:
                return (404, Data())
            }
        }

        let status = try await client.fetchAssistantStatus()
        XCTAssertEqual(status.usage?.used, 3)

        var streamEvents: [AssistantSSEEvent] = []
        for try await ev in client.streamAssistant(AssistantChatRequest(message: "有空机吗")) {
            streamEvents.append(ev)
        }
        XCTAssertEqual(streamEvents.count, 2)

        _ = try await client.updateAssistantMemory(enabled: true, note: "习惯晚上洗")
        _ = try await client.clearAssistantMemory()

        let reqs = captured.snapshot()
        XCTAssertEqual(
            reqs.map { "\($0.method) \($0.path)" },
            [
                "GET /api/assistant/status",
                "POST /api/assistant/chat/stream",
                "PATCH /api/assistant/memory",
                "DELETE /api/assistant/memory",
            ]
        )
        // Stream has NO ?stream=1 query param.
        XCTAssertEqual(reqs[1].query, "")
    }

    func testCommunityMessagesAndRawBinaryMediaRoutes() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }
        let captured = LockedArray<CapturedRequest>()

        let rawJpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])

        let client = makeClient(testId: testId) { req in
            captured.append(req)
            switch (req.method, req.path) {
            case ("GET", "/api/messages/channels"):
                return (200, Data(#"{"channels":[]}"#.utf8))
            case ("GET", "/api/messages"):
                return (200, Data(#"{"messages":[]}"#.utf8))
            case ("POST", "/api/messages"):
                return (200, Data(#"{"ok":true,"message":{"id":"m_1","nick":"小林","text":"大家好"}}"#.utf8))
            case ("DELETE", "/api/messages/m_1"):
                return (200, Data(#"{"ok":true}"#.utf8))
            case ("PATCH", "/api/messages/m_1/pin"):
                return (200, Data(#"{"ok":true}"#.utf8))
            case ("POST", "/api/messages/m_1/report"):
                return (200, Data(#"{"ok":true}"#.utf8))
            case ("POST", "/api/messages/read"):
                return (200, Data(#"{"ok":true}"#.utf8))
            case ("GET", "/api/messages/notices"):
                return (200, Data(#"{"notices":[]}"#.utf8))
            case ("POST", "/api/messages/notices/read"):
                return (200, Data(#"{"ok":true}"#.utf8))
            case ("GET", "/api/messages/participants"):
                return (200, Data(#"{"participants":[]}"#.utf8))
            case ("POST", "/api/messages/media"):
                return (200, Data(#"{"media":{"id":"media_1","kind":"image","mime":"image/jpeg","size":6}}"#.utf8))
            case ("GET", "/api/messages/media/media_1"):
                return (200, rawJpeg)
            default:
                return (404, Data())
            }
        }

        _ = try await client.fetchChannels()
        _ = try await client.fetchChannelMessages(channel: "guiyuan", page: 2, limit: 20, machineId: "w1")
        let posted = try await client.sendChannelMessage(
            channel: "guiyuan",
            text: "大家好",
            machineId: "w1",
            replyTo: "m_0",
            mentions: ["ref_1"]
        )
        XCTAssertEqual(posted.id, "m_1")
        try await client.deleteChannelMessage(messageId: "m_1")
        try await client.pinChannelMessage(messageId: "m_1", pinned: true)
        _ = try await client.reportChannelMessage(messageId: "m_1", reason: "spam", detail: "广告")
        try await client.markChannelRead(channel: "guiyuan", throughMessageId: "m_1")
        _ = try await client.fetchChannelNotices()
        try await client.markChannelNoticesRead(channel: "guiyuan")
        _ = try await client.fetchChannelParticipants(channel: "guiyuan", machineId: "w1")
        let uploaded = try await client.uploadChannelMedia(channel: "guiyuan", data: rawJpeg, mimeType: "image/jpeg")
        XCTAssertEqual(uploaded.id, "media_1")
        let (downloaded, _) = try await client.downloadChannelMedia(mediaId: "media_1")
        XCTAssertEqual(downloaded, rawJpeg)

        let reqs = captured.snapshot()
        XCTAssertEqual(
            reqs.map { "\($0.method) \($0.path)" },
            [
                "GET /api/messages/channels",
                "GET /api/messages",
                "POST /api/messages",
                "DELETE /api/messages/m_1",
                "PATCH /api/messages/m_1/pin",
                "POST /api/messages/m_1/report",
                "POST /api/messages/read",
                "GET /api/messages/notices",
                "POST /api/messages/notices/read",
                "GET /api/messages/participants",
                "POST /api/messages/media",
                "GET /api/messages/media/media_1",
            ]
        )

        // Verify POST /api/messages uses `replyTo` (NOT `replyToId`).
        let msgBody = try decodeJSONObject(reqs[2].body)
        XCTAssertEqual(msgBody["channel"] as? String, "guiyuan")
        XCTAssertEqual(msgBody["replyTo"] as? String, "m_0")
        XCTAssertNil(msgBody["replyToId"])

        // Verify POST /api/messages/read uses `throughMessageId` without `messageIds`.
        let readBody = try decodeJSONObject(reqs[6].body)
        XCTAssertEqual(readBody["channel"] as? String, "guiyuan")
        XCTAssertEqual(readBody["throughMessageId"] as? String, "m_1")
        XCTAssertNil(readBody["messageIds"])

        // Verify raw binary media upload (NO multipart).
        XCTAssertEqual(reqs[10].query, "channel=guiyuan")
        XCTAssertEqual(reqs[10].contentType, "image/jpeg")
        XCTAssertFalse(reqs[10].contentType.contains("multipart"))
        XCTAssertEqual(reqs[10].body, rawJpeg)
    }

    func testSocialPickupsAndAdminLoginRoutes() async throws {
        let testId = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testId) }
        let captured = LockedArray<CapturedRequest>()

        let client = makeClient(testId: testId) { req in
            captured.append(req)
            switch (req.method, req.path) {
            case ("GET", "/api/social/invite"):
                return (200, Data(#"{"kind":"friend","nick":"阿明"}"#.utf8))
            case ("POST", "/api/social/accept"),
                 ("POST", "/api/social/contact"),
                 ("POST", "/api/social/threads/th1/accept"),
                 ("POST", "/api/social/threads/th1/messages"),
                 ("POST", "/api/social/threads/th1/block"),
                 ("POST", "/api/social/pickup"),
                 ("POST", "/api/social/pickups/pk1/respond"):
                return (200, Data(#"{"ok":true}"#.utf8))
            case ("GET", "/api/social/threads/th1"):
                return (200, Data(#"{"thread":{"id":"th1","state":"accepted","incoming":false,"requestText":"请取衣"}}"#.utf8))
            case ("GET", "/api/social/pickups"):
                return (200, Data(#"{"received":[],"sent":[]}"#.utf8))
            case ("POST", "/api/admin/login"), ("GET", "/api/admin/session"):
                return (200, Data(#"{"ok":true,"session":"wac_sess","kind":"temporary"}"#.utf8))
            case ("POST", "/api/admin/logout"):
                return (200, Data(#"{"ok":true}"#.utf8))
            default:
                return (404, Data())
            }
        }

        let preview = try await client.previewInvite(ticket: "ticket_12345678")
        XCTAssertEqual(preview.nick, "阿明")
        _ = try await client.acceptInvite(ticket: "ticket_12345678")
        _ = try await client.sendClothingContactRequest(toUserId: "u2", template: "done", machineId: "m1")
        let thread = try await client.fetchClothingThread(threadId: "th1")
        XCTAssertEqual(thread.id, "th1")
        _ = try await client.respondClothingThread(threadId: "th1", action: "accept")
        _ = try await client.replyClothingThread(threadId: "th1", text: "好的马上到")
        _ = try await client.blockClothingThread(threadId: "th1")
        _ = try await client.fetchPickups()
        _ = try await client.createPickupRequest(friendId: "u2", taskId: "t1")
        _ = try await client.respondPickupRequest(id: "pk1", action: "complete")
        let adminLogin = try await client.loginAdmin(token: "wac1.demo")
        XCTAssertEqual(adminLogin.kind, "temporary")
        _ = try await client.fetchAdminSession(adminToken: "wac_sess")
        try await client.logoutAdmin(adminToken: "wac_sess")

        let reqs = captured.snapshot()
        XCTAssertEqual(
            reqs.map { "\($0.method) \($0.path)" },
            [
                "GET /api/social/invite",
                "POST /api/social/accept",
                "POST /api/social/contact",
                "GET /api/social/threads/th1",
                "POST /api/social/threads/th1/accept",
                "POST /api/social/threads/th1/messages",
                "POST /api/social/threads/th1/block",
                "GET /api/social/pickups",
                "POST /api/social/pickup",
                "POST /api/social/pickups/pk1/respond",
                "POST /api/admin/login",
                "GET /api/admin/session",
                "POST /api/admin/logout",
            ]
        )
        XCTAssertEqual(reqs[0].query, "ticket=ticket_12345678")
        XCTAssertEqual(try decodeJSONObject(reqs[1].body)["ticket"] as? String, "ticket_12345678")
        XCTAssertEqual(try decodeJSONObject(reqs[8].body)["friendId"] as? String, "u2")
        XCTAssertEqual(try decodeJSONObject(reqs[8].body)["taskId"] as? String, "t1")
        XCTAssertEqual(try decodeJSONObject(reqs[10].body)["token"] as? String, "wac1.demo")
        XCTAssertEqual(reqs[11].adminToken, "wac_sess")
        XCTAssertNil(reqs[11].authorization)
        XCTAssertEqual(reqs[12].adminToken, "wac_sess")
    }
}
