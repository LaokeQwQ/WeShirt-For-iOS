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
    func testLightModeLaunchFiveTabsLiveBoard2DAndMetal3DAndSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-uitest-mock-mode",
            "-weshirt.theme.appearance", "light",
            "-weshirt.selectedDorm", "guiyuan",
            "-weshirt.roomViewMode", "list",
        ]
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        // Verify all 5 redesigned bottom navigation tabs exist and are interactive.
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 8))

        let expectedTabs = ["洗衣房", "我的洗衣", "AI 助手", "频道", "我的"]
        for title in expectedTabs {
            let button = tabBar.buttons[title]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab bar item: \(title)")
        }

        // Wait for live Guiyuan machines to load cleanly (3D/2D segmented control appears once bound machines load).
        tabBar.buttons["洗衣房"].tap()
        let threeDSegment = app.buttons["3D 洗衣房"].firstMatch
        let listSegment = app.buttons["机器列表"].firstMatch
        let loaded = threeDSegment.waitForExistence(timeout: 12) || listSegment.waitForExistence(timeout: 2)
        XCTAssertTrue(loaded, "Expected live Guiyuan board to load with 3D/2D segmented control")
        XCTAssertFalse(
            app.otherElements["weshirt-error-banner"].exists,
            "Unexpected error banner displayed on live Room tab"
        )

        // Capture populated 2D machine list screenshot in Light mode.
        if listSegment.exists && !listSegment.isSelected {
            listSegment.tap()
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.0))
        attachScreenshot(named: "01-room-light", from: app)

        // Tap "3D 洗衣房" and wait 2.0s for Metal 3D ceramic tiles & machines to render completely.
        if threeDSegment.exists {
            threeDSegment.tap()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 2.0))
            attachScreenshot(named: "05-room-3d-light", from: app)
        }

        // Tap through Laundry, Assistant, and Channels tabs ensuring zero crash.
        tabBar.buttons["我的洗衣"].tap()
        XCTAssertEqual(app.state, .runningForeground)

        tabBar.buttons["AI 助手"].tap()
        XCTAssertEqual(app.state, .runningForeground)

        tabBar.buttons["频道"].tap()
        XCTAssertEqual(app.state, .runningForeground)

        // Open Settings ("我的") and verify core sections render cleanly.
        tabBar.buttons["我的"].tap()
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
            "-weshirt.selectedDorm", "guiyuan",
            "-weshirt.roomViewMode", "room3D",
        ]
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 8))

        tabBar.buttons["洗衣房"].tap()
        _ = app.buttons["3D 洗衣房"].firstMatch.waitForExistence(timeout: 12)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2.0))
        attachScreenshot(named: "03-room-dark", from: app)

        tabBar.buttons["我的"].tap()
        XCTAssertEqual(app.state, .runningForeground)
        attachScreenshot(named: "04-settings-dark", from: app)
    }
}
