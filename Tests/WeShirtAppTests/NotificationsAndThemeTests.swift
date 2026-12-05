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

    func testDingTalkAuthBridgeEnforcesNativeOnlyZeroWebFallback() async throws {
        let bridge = DingTalkAuthBridge(expectedCallbackHost: "weshirt.laoker.cc")
        let issuedAt = Date()
        let request = DingTalkAuthRequest(
            clientId: "ding_client_test",
            redirectUri: "https://weshirt.laoker.cc/auth/ios-callback",
            state: "state_secret_12345",
            issuedAt: issuedAt
        )

        // Native-only policy is permanently locked on.
        XCTAssertTrue(request.forbidWebAuth)

        // In iOS Simulator (DingTalk app not installed), startAuthorization MUST fail with .notInstalled (never Safari/WebView).
        if !bridge.isDingTalkInstalled {
            do {
                _ = try await bridge.startAuthorization(request)
                XCTFail("Expected .notInstalled when DingTalk is absent")
            } catch let error as DingTalkAuthError {
                XCTAssertEqual(error, .notInstalled)
            }
        }

        // Valid same-origin Universal Link callback parses cleanly.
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

        // State mismatch rejected.
        let wrongStateURL = URL(string: "https://weshirt.laoker.cc/auth/ios-callback?authCode=code_abc&state=tampered")!
        XCTAssertThrowsError(
            try DingTalkAuthBridge.parseCallbackURL(
                wrongStateURL,
                expectedHost: "weshirt.laoker.cc",
                expectedState: "state_secret_12345",
                issuedAt: issuedAt,
                now: issuedAt.addingTimeInterval(15)
            )
        ) { error in
            XCTAssertEqual(error as? DingTalkAuthError, .stateMismatch)
        }

        // Expired (> 300s) rejected.
        XCTAssertThrowsError(
            try DingTalkAuthBridge.parseCallbackURL(
                validURL,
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
