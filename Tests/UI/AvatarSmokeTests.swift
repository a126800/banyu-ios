import XCTest

final class AvatarSmokeTests: XCTestCase {
    func testThemesSwitchAndPersist() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--theme-ui-smoke", "--reset-theme", "-companion", "deepseekChan"]
        app.launch()
        let quick = app.buttons["quick-theme-toggle"]
        XCTAssertTrue(quick.waitForExistence(timeout: 10))
        XCTAssertEqual(quick.label, "切换到深海星环")
        app.buttons["open-settings"].tap()
        let night = app.buttons["theme-option-night"]
        XCTAssertTrue(night.waitForExistence(timeout: 5))
        night.tap()
        XCTAssertEqual(night.value as? String, "已选中")
        app.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(quick.waitForExistence(timeout: 5))
        XCTAssertEqual(quick.label, "切换到极光白昼")
        capture(app, "Night room")
        app.terminate()
        app.launchArguments = ["--theme-ui-smoke", "-companion", "deepseekChan"]
        app.launch()
        XCTAssertTrue(quick.waitForExistence(timeout: 10))
        XCTAssertEqual(quick.label, "切换到极光白昼", "Theme must survive a process restart")
        app.buttons["open-chat"].tap()
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 5))
        quick.tap()
        XCTAssertEqual(quick.label, "切换到深海星环")
        XCTAssertTrue(app.textFields["chat-input"].exists, "Switching themes must keep the chat open")
        capture(app, "Day chat")
        app.buttons["return-room"].tap()
        XCTAssertTrue(app.buttons["open-chat"].exists)
        capture(app, "Day room")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testLiveModelAndSamplePicker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--sample-picker-smoke", "-companion", "deepseekChan"]
        app.launch()
        let select = app.buttons["select-voice-sample"]
        XCTAssertTrue(app.buttons["theme-option-day"].waitForExistence(timeout: 10))
        for _ in 0..<8 {
            if select.exists && select.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(select.exists)
        XCTAssertTrue(select.isHittable)
        select.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15), "The iOS audio document picker must be presented.")
        let picker = XCTAttachment(screenshot: app.screenshot())
        picker.name = "Audio sample file picker"
        picker.lifetime = .keepAlways
        add(picker)
        cancel.tap()
    }

}
