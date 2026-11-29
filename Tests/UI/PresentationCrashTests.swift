import XCTest

final class PresentationCrashTests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--theme-ui-smoke", "-companion", "deepseekChan"]
        app.launch()
        XCTAssertTrue(app.buttons["open-chat"].waitForExistence(timeout: 15))
        return app
    }
    private func pick(_ role: String, in app: XCUIApplication) {
        app.buttons["role-selector"].tap()
        let option = app.buttons["select-companion-" + role]
        XCTAssertTrue(option.waitForExistence(timeout: 5)); option.tap()
        let value = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", role), object: app.buttons["role-selector"])
        XCTAssertEqual(XCTWaiter.wait(for: [value], timeout: 5), .completed)
    }
    private func selectInRoom(_ role: String, app: XCUIApplication) {
        app.buttons["choose-role"].tap()
        XCTAssertTrue(app.buttons["role-selector"].waitForExistence(timeout: 5))
        pick(role, in: app)
        app.buttons["confirm-companion"].tap()
        XCTAssertTrue(app.buttons["open-chat"].waitForExistence(timeout: 8))
    }
    func testInlineRoleSwitchKeepsSelectorUntilDismissalThenOpensCorrectChat() {
        let app = launch()
        for role in ["zuojian", "linchuang", "load"] {
            app.buttons["open-chat"].tap()
            XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 8))
            app.buttons["choose-role"].tap()
            XCTAssertTrue(app.buttons["role-selector"].waitForExistence(timeout: 5))
            pick(role, in: app)
            // Reproduces the reported iOS 16 path: Build34 started a cover here
            // while UIKit was still presenting the selector/menu.
            XCTAssertTrue(app.buttons["confirm-companion"].isHittable)
            XCTAssertFalse(app.textViews["eb-composer"].exists)
            app.buttons["confirm-companion"].tap()
            XCTAssertTrue(app.textViews["eb-composer"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.descendants(matching: .any)["eb-portrait-" + role].firstMatch.exists)
            app.buttons["eb-return-room"].tap()
            XCTAssertTrue(app.buttons["open-chat"].waitForExistence(timeout: 8))
            selectInRoom("deepseekChan", app: app)
        }
    }
    func testLatestRoleWinsAndSettingsDismissalDoesNotPresentAnotherModal() {
        let app = launch()
        app.buttons["open-chat"].tap()
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 8))
        app.buttons["choose-role"].tap()
        XCTAssertTrue(app.buttons["role-selector"].waitForExistence(timeout: 5))
        for role in ["zuojian", "linchuang", "load"] { pick(role, in: app) }
        app.buttons["confirm-companion"].tap()
        XCTAssertTrue(app.textViews["eb-composer"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["eb-portrait-load"].firstMatch.exists)
        app.buttons["eb-return-room"].tap()
        XCTAssertTrue(app.buttons["open-chat"].waitForExistence(timeout: 8))
        selectInRoom("deepseekChan", app: app)
        app.buttons["open-chat"].tap()
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 8))
        app.buttons["open-settings"].tap()
        let selector = app.buttons["settings-role-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 5)); selector.tap()
        app.buttons["settings-select-companion-linchuang"].tap()
        let closeSettings = app.navigationBars["设置"].buttons["关闭"]
        XCTAssertTrue(closeSettings.waitForExistence(timeout: 8))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: closeSettings)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        closeSettings.tap()
        XCTAssertTrue(app.textViews["eb-composer"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["eb-portrait-linchuang"].firstMatch.exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Build35-safe-role-transition"; screenshot.lifetime = .keepAlways; add(screenshot)
        app.buttons["eb-return-room"].tap()
    }
    func testRepeatedChatEntryAndReturnKeepsAppAliveAndDraft() {
        let app = launch()
        selectInRoom("zuojian", app: app)
        app.buttons["open-chat"].tap()
        let input = app.textViews["eb-composer"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap(); input.typeText("保留这条未发送的草稿")
        app.buttons["eb-return-room"].tap()
        for _ in 0..<12 {
            XCTAssertTrue(app.buttons["open-chat"].waitForExistence(timeout: 8))
            app.buttons["open-chat"].tap()
            XCTAssertTrue(input.waitForExistence(timeout: 8))
            XCTAssertEqual(input.value as? String, "保留这条未发送的草稿")
            app.buttons["eb-return-room"].tap()
        }
        XCTAssertEqual(app.state, .runningForeground)
    }
}
