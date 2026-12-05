import XCTest

final class WeShirtSmokeUITests: XCTestCase {
    @MainActor
    private func attachScreenshot(named name: String, from app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testLightModeLaunchFiveTabsAndSettingsDefaultExpansion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-uitest-mock-mode",
            "-weshirt.theme.appearance", "light",
        ]
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        // Verify all 5 bottom navigation tabs exist and are interactive.
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 8))

        let expectedTabs = ["洗衣房", "我的洗衣", "AI 助手", "频道", "设置"]
        for title in expectedTabs {
            let button = tabBar.buttons[title]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab bar item: \(title)")
        }

        // Capture Room tab in Light mode.
        tabBar.buttons["洗衣房"].tap()
        attachScreenshot(named: "01-room-light", from: app)

        // Tap through Laundry, Assistant, and Channels tabs ensuring zero crash.
        tabBar.buttons["我的洗衣"].tap()
        XCTAssertEqual(app.state, .runningForeground)

        tabBar.buttons["AI 助手"].tap()
        XCTAssertEqual(app.state, .runningForeground)

        tabBar.buttons["频道"].tap()
        XCTAssertEqual(app.state, .runningForeground)

        // Open Settings and verify core sections exist & default expanded sections render cleanly.
        tabBar.buttons["设置"].tap()
        XCTAssertEqual(app.state, .runningForeground)

        let accountHeader = app.buttons["settings-section-header-account"]
        let fallbackAccountText = app.staticTexts["资料与账号"]
        XCTAssertTrue(
            accountHeader.waitForExistence(timeout: 5) || fallbackAccountText.waitForExistence(timeout: 5),
            "Settings account section did not render"
        )

        attachScreenshot(named: "02-settings-light", from: app)
    }

    @MainActor
    func testDarkModeRoomAndSettingsVisualEvidence() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-uitest-mock-mode",
            "-weshirt.theme.appearance", "dark",
        ]
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 8))

        tabBar.buttons["洗衣房"].tap()
        attachScreenshot(named: "03-room-dark", from: app)

        tabBar.buttons["设置"].tap()
        XCTAssertEqual(app.state, .runningForeground)
        attachScreenshot(named: "04-settings-dark", from: app)
    }
}
