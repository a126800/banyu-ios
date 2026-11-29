import XCTest

final class RoomLayoutTests: XCTestCase {
    func testThreeCharacterSubtitlesStayBelowFacesAndAboveDock() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--theme-ui-smoke"]
        app.launch()
        for role in ["zuojian", "linchuang", "load"] {
            let header = app.buttons["choose-role"]
            XCTAssertTrue(header.waitForExistence(timeout: 15))
            header.tap()
            let selector = app.buttons["role-selector"]
            XCTAssertTrue(selector.waitForExistence(timeout: 8))
            selector.tap()
            app.buttons["select-companion-" + role].tap()
            app.buttons["confirm-companion"].tap()
            let subtitle = app.buttons["room-subtitle"]
            XCTAssertTrue(subtitle.waitForExistence(timeout: 8))
            let dock = app.buttons["open-chat"]
            XCTAssertTrue(dock.waitForExistence(timeout: 5))
            let bounds = subtitle.frame
            XCTAssertGreaterThan(bounds.minY, app.frame.height * 0.55, "Subtitle must stay out of the upper face region")
            XCTAssertLessThanOrEqual(bounds.maxY, dock.frame.minY - 4, "Subtitle must not cover chat controls")
            XCTAssertLessThan(bounds.height, app.frame.height * 0.25, "Long text must stay bounded")
            XCTAssertGreaterThanOrEqual(bounds.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(bounds.maxX, app.frame.maxX)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Bottom-subtitle-" + role
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
