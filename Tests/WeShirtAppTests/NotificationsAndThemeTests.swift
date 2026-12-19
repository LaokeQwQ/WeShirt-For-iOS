import Foundation
import UIKit
import XCTest
import WeShirtCore
#if canImport(WeShirt)
@testable import WeShirt
#elseif canImport(WeShirtApp)
@testable import WeShirtApp
#endif

@MainActor
final class NotificationsAndThemeTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "com.laoke.weshirt.notifytests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testPushCoordinatorDeepLinkAllowlistAndRevisionDedup() async {
        let coordinator = PushNotificationCoordinator()

        // Valid TASK_REGISTERED silent push triggers wakeup and deduplicates on identical (eventId, revision).
        var wakeupCalls = 0
        coordinator.onSilentTaskRegisteredWakeup = {
            wakeupCalls += 1
            return true
        }

        let validWakeup: [AnyHashable: Any] = [
            "weshirt": [
                "eventId": "ev-wake-1",
                "revision": "1",
                "kind": "TASK_REGISTERED",
                "taskId": "task-1",
            ]
        ]
        let firstResult = await coordinator.handleRemoteNotification(userInfo: validWakeup)
        XCTAssertEqual(firstResult, .newData)
        XCTAssertEqual(wakeupCalls, 1)

        // Duplicate same revision MUST be suppressed.
        let dupResult = await coordinator.handleRemoteNotification(userInfo: validWakeup)
        XCTAssertEqual(dupResult, .noData)
        XCTAssertEqual(wakeupCalls, 1)

        // Higher revision is accepted.
        let newerWakeup: [AnyHashable: Any] = [
            "weshirt": [
                "eventId": "ev-wake-1",
                "revision": "2",
                "kind": "TASK_REGISTERED",
                "taskId": "task-1",
            ]
        ]
        let secondResult = await coordinator.handleRemoteNotification(userInfo: newerWakeup)
        XCTAssertEqual(secondResult, .newData)
        XCTAssertEqual(wakeupCalls, 2)

        // Untrusted / arbitrary URL payload MUST be rejected (.noData).
        let maliciousPayload: [AnyHashable: Any] = [
            "kind": "open_external_url",
            "url": "https://evil.example.com/phishing",
        ]
        let blockedResult = await coordinator.handleRemoteNotification(userInfo: maliciousPayload)
        XCTAssertEqual(blockedResult, .noData)

        // Strict allowlist resolves known events while ignoring embedded URLs.
        let parsedTask = NotificationPayload.parse(userInfo: [
            "weshirt": [
                "kind": "TASK_FINISHED",
                "taskId": "t-9",
                "url": "https://evil.example.com/override",
            ]
        ])
        XCTAssertEqual(parsedTask?.destination, .myLaundry(taskId: "t-9"))

        let parsedChannel = NotificationPayload.parse(userInfo: [
            "weshirt": [
                "kind": "CHAT_MENTION",
                "channel": "guiyuan",
                "messageId": "m-42",
            ]
        ])
        XCTAssertEqual(parsedChannel?.destination, .channels(channel: "guiyuan", messageId: "m-42"))
    }

    func testUnauthenticatedPendingGuestNotifyEnablePersistsAcrossLaunches() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let endpoint = ServiceEndpoint(baseURL: URL(string: "https://guest-notify.weshirt.local")!)
        let store1 = AppStore(
            endpoint: endpoint,
            sessionStore: InMemorySessionStore(installationId: "inst_guest_1234567890"),
            defaults: defaults
        )
        XCTAssertFalse(store1.isLoggedIn)
        XCTAssertFalse(store1.pendingGuestNotifyEnable)

        store1.pendingGuestNotifyEnable = true

        // Recreate AppStore against same UserDefaults -> intent persists until user logs in.
        let store2 = AppStore(
            endpoint: endpoint,
            sessionStore: InMemorySessionStore(installationId: "inst_guest_1234567890"),
            defaults: defaults
        )
        XCTAssertTrue(store2.pendingGuestNotifyEnable)
    }

    func testThemeStorePersistsAllPalettesAppearanceAnd3DQualityAndNotifiesWidgets() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        var themeChangeCount = 0
        let themeStore = WeShirtThemeStore(defaults: defaults)
        themeStore.onThemeChanged = {
            themeChangeCount += 1
        }

        XCTAssertEqual(AccentPalette.allCases, [.blue, .green, .purple, .system])
        XCTAssertEqual(AppearanceMode.allCases, [.system, .light, .dark])
        XCTAssertEqual(RoomQualityPreference.allCases, [.auto, .high, .smooth, .battery])

        themeStore.appearance = .dark
        themeStore.palette = .purple
        themeStore.roomQuality = .battery

        XCTAssertEqual(themeChangeCount, 2)
        XCTAssertEqual(themeStore.widgetThemePreference.appearance, .dark)
        XCTAssertEqual(themeStore.widgetThemePreference.palette, .purple)

        let reloaded = WeShirtThemeStore(defaults: defaults)
        XCTAssertEqual(reloaded.appearance, .dark)
        XCTAssertEqual(reloaded.palette, .purple)
        XCTAssertEqual(reloaded.roomQuality, .battery)
    }

    func testDingTalkAuthBridgeBuildsWebOAuthURLAndValidatesCallbacks() throws {
        let issuedAt = Date()
        let request = DingTalkAuthRequest(
            clientId: "ding_client_test",
            redirectUri: "https://weshirt.laoker.cc/auth/ios-callback",
            state: "state_secret_12345",
            issuedAt: issuedAt
        )

        // Official DingTalk OAuth URL for ASWebAuthenticationSession is constructed cleanly.
        let authURL = try DingTalkAuthBridge.buildWebAuthURL(for: request)
        let authComponents = try XCTUnwrap(URLComponents(url: authURL, resolvingAgainstBaseURL: false))
        XCTAssertEqual(authComponents.scheme, "https")
        XCTAssertEqual(authComponents.host, "login.dingtalk.com")
        XCTAssertEqual(authComponents.path, "/oauth2/auth")
        let queryMap = Dictionary(
            uniqueKeysWithValues: (authComponents.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            }
        )
        XCTAssertEqual(queryMap["client_id"], "ding_client_test")
        XCTAssertEqual(queryMap["redirect_uri"], "https://weshirt.laoker.cc/auth/ios-callback")
        XCTAssertEqual(queryMap["response_type"], "code")
        XCTAssertEqual(queryMap["scope"], "openid")
        XCTAssertEqual(queryMap["prompt"], "consent")
        XCTAssertEqual(queryMap["state"], "state_secret_12345")

        // Empty clientId or non-HTTPS redirectUri is rejected before opening a session.
        XCTAssertThrowsError(
            try DingTalkAuthBridge.buildWebAuthURL(
                for: DingTalkAuthRequest(clientId: "", redirectUri: "https://weshirt.laoker.cc/auth/ios-callback", state: "state_secret_12345")
            )
        )
        XCTAssertThrowsError(
            try DingTalkAuthBridge.buildWebAuthURL(
                for: DingTalkAuthRequest(clientId: "ding_client_test", redirectUri: "http://insecure.example/cb", state: "state_secret_12345")
            )
        )

        // Valid custom scheme callback (from ASWebAuthenticationSession redirect) parses cleanly.
        let customSchemeURL = URL(string: "weshirt://auth/callback?authCode=code_web_123&state=state_secret_12345")!
        let customCallback = try DingTalkAuthBridge.parseCallbackURL(
            customSchemeURL,
            expectedHost: "weshirt.laoker.cc",
            expectedState: "state_secret_12345",
            issuedAt: issuedAt,
            now: issuedAt.addingTimeInterval(15)
        )
        XCTAssertEqual(customCallback?.authCode, "code_web_123")
        XCTAssertEqual(customCallback?.state, "state_secret_12345")

        // Empty authCode falls back to non-empty code parameter on subpath callback.
        let fallbackCodeURL = URL(string: "weshirt://auth/callback/done?authCode=&code=code_fallback_456&state=state_secret_12345")!
        let fallbackCallback = try DingTalkAuthBridge.parseCallbackURL(
            fallbackCodeURL,
            expectedHost: "weshirt.laoker.cc",
            expectedState: "state_secret_12345",
            issuedAt: issuedAt,
            now: issuedAt.addingTimeInterval(15)
        )
        XCTAssertEqual(fallbackCallback?.authCode, "code_fallback_456")

        // User cancellation via custom scheme maps to .cancelled.
        let cancelledURL = URL(string: "weshirt://auth/callback?error=access_denied&state=state_secret_12345")!
        XCTAssertThrowsError(
            try DingTalkAuthBridge.parseCallbackURL(
                cancelledURL,
                expectedHost: "weshirt.laoker.cc",
                expectedState: "state_secret_12345",
                issuedAt: issuedAt,
                now: issuedAt.addingTimeInterval(15)
            )
        ) { error in
            XCTAssertEqual(error as? DingTalkAuthError, .cancelled)
        }

        // Valid same-origin Universal Link callback still parses cleanly.
        let validURL = URL(string: "https://weshirt.laoker.cc/auth/ios-callback?authCode=code_abc&state=state_secret_12345")!
        let callback = try DingTalkAuthBridge.parseCallbackURL(
            validURL,
            expectedHost: "weshirt.laoker.cc",
            expectedState: "state_secret_12345",
            issuedAt: issuedAt,
            now: issuedAt.addingTimeInterval(15)
        )
        XCTAssertEqual(callback?.authCode, "code_abc")
        XCTAssertEqual(callback?.state, "state_secret_12345")

        // Cross-origin host ignored (returns nil).
        let wrongHostURL = URL(string: "https://evil.example.com/auth/ios-callback?authCode=code_abc&state=state_secret_12345")!
        XCTAssertNil(
            try DingTalkAuthBridge.parseCallbackURL(
                wrongHostURL,
                expectedHost: "weshirt.laoker.cc",
                expectedState: "state_secret_12345",
                issuedAt: issuedAt,
                now: issuedAt.addingTimeInterval(15)
            )
        )

        for path in [
            "weshirt://other/path",
            "weshirt://auth/callback-evil",
            "https://weshirt.laoker.cc/auth/ios-callback-evil",
        ] {
            let unrelated = try XCTUnwrap(URL(string: "\(path)?authCode=code_abc&state=state_secret_12345"))
            XCTAssertNil(try DingTalkAuthBridge.parseCallbackURL(
                unrelated, expectedState: request.state, issuedAt: issuedAt
            ), path)
        }

        // Idle bridge ignores incoming callback URLs cleanly.
        let idleBridge = DingTalkAuthBridge(expectedCallbackHost: "weshirt.laoker.cc")
        XCTAssertFalse(idleBridge.handleIncomingURL(customSchemeURL))

        for query in ["authCode=code_abc", "error=access_denied"] {
            let wrongState = try XCTUnwrap(URL(string: "weshirt://auth/callback?\(query)&state=tampered"))
            XCTAssertThrowsError(try DingTalkAuthBridge.parseCallbackURL(
                wrongState, expectedState: request.state, issuedAt: issuedAt
            )) { error in
                XCTAssertEqual(error as? DingTalkAuthError, .stateMismatch)
            }
        }

        // Expired (> 300s) rejected.
        XCTAssertThrowsError(
            try DingTalkAuthBridge.parseCallbackURL(
                customSchemeURL,
                expectedHost: "weshirt.laoker.cc",
                expectedState: "state_secret_12345",
                issuedAt: issuedAt,
                now: issuedAt.addingTimeInterval(305)
            )
        ) { error in
            XCTAssertEqual(error as? DingTalkAuthError, .callbackExpired)
        }
    }
}
