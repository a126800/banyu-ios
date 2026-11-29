import XCTest

final class RoleSwitchTests: XCTestCase {
    private func expectValue(_ value: String, on element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed, file: file, line: line)
    }

    private func choose(_ role: String, in app: XCUIApplication) {
        let header = app.buttons["choose-role"]
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        header.tap()
        let selector = app.buttons["role-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 8))
        selector.tap()
        let option = app.buttons["select-companion-" + role]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
        expectValue(role, on: selector)
        app.buttons["confirm-companion"].tap()
        XCTAssertTrue(header.waitForExistence(timeout: 8))
        expectValue(role, on: header)
    }

    func testAllFourRolesChangeRoomAndChatAndPersist() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--theme-ui-smoke"]
        app.launch()
        for role in ["zuojian", "linchuang", "load", "deepseekChan"] {
            choose(role, in: app)
            if role != "deepseekChan" {
                let portrait = app.descendants(matching: .any)["eb-portrait-" + role].firstMatch
                XCTAssertTrue(portrait.waitForExistence(timeout: 8), "Room must display the selected character art")
                app.buttons["open-chat"].tap()
                XCTAssertTrue(app.textViews["eb-composer"].waitForExistence(timeout: 15))
                XCTAssertTrue(portrait.waitForExistence(timeout: 8), "Chat must use the selected character")
                app.buttons["eb-return-room"].tap()
                expectValue(role, on: app.buttons["choose-role"])
            }
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "Selected-role-" + role
            shot.lifetime = .keepAlways
            add(shot)
        }
        choose("load", in: app)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["choose-role"].waitForExistence(timeout: 15))
        expectValue("load", on: app.buttons["choose-role"])
        choose("deepseekChan", in: app)
    }

    func testSettingsRoleSelectionChangesActiveRoom() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--theme-ui-smoke"]
        app.launch()
        XCTAssertTrue(app.buttons["open-settings"].waitForExistence(timeout: 15))
        app.buttons["open-settings"].tap()
        let selector = app.buttons["settings-role-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 8))
        selector.tap()
        app.buttons["settings-select-companion-linchuang"].tap()
        expectValue("linchuang", on: selector)
        app.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(app.buttons["choose-role"].waitForExistence(timeout: 8))
        expectValue("linchuang", on: app.buttons["choose-role"])
        choose("deepseekChan", in: app)
    }
}
