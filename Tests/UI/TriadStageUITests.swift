import XCTest

final class TriadStageUITests: XCTestCase {
    func testPortraitEntryForcesLandscapeBothDirectionsAndReturnRestoresPortrait() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--theme-ui-smoke", "-companion", "zuojian"]
        app.launch()
        let companion = app.buttons["open-emptybox"]
        let roomReady = companion.waitForExistence(timeout: 35)
        capture(app, "00-room-portrait")
        if !roomReady { print(app.debugDescription) }
        XCTAssertTrue(roomReady)
        XCTAssertTrue(waitForWindow(app, landscape: false))
        companion.tap()
        let entry = app.buttons["triad-open-scene"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        let background = app.buttons["triad-background-picker"]
        let sceneReady = background.waitForExistence(timeout: 12)
        capture(app, "01-scene-entry")
        if !sceneReady { print(app.debugDescription) }
        XCTAssertTrue(sceneReady)
        let automaticLandscape = waitForWindow(app, landscape: true)
        capture(app, "02-automatic-landscape")
        XCTAssertTrue(automaticLandscape, "Entering from portrait must rotate without turning the device")
        background.tap()
        let cherry = app.buttons["triad-select-background-sakura"]
        XCTAssertTrue(cherry.waitForExistence(timeout: 6)); cherry.tap()
        XCTAssertTrue(background.waitForExistence(timeout: 6))
        capture(app, "03-landscape-background")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitForWindow(app, landscape: true))
        capture(app, "04-landscape-left")
        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(waitForWindow(app, landscape: true))
        capture(app, "05-landscape-right")
        app.textFields["triad-composer"].tap()
        XCTAssertTrue(app.buttons["triad-send"].waitForExistence(timeout: 5))
        capture(app, "06-keyboard-landscape")
        app.buttons["triad-exit"].tap()
        XCTAssertTrue(companion.waitForExistence(timeout: 10))
        let restored = waitForWindow(app, landscape: false)
        capture(app, "07-restored-portrait")
        XCTAssertTrue(restored, "Leaving must restore portrait even while the device is still sideways")
    }
    private func waitForWindow(_ app: XCUIApplication, landscape: Bool) -> Bool {
        let window = app.windows.firstMatch
        let expected = NSPredicate { _, _ in
            let frame = window.frame
            return frame.width > 0 && frame.height > 0 && ((frame.width > frame.height) == landscape)
        }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: expected, object: nil)], timeout: 10) == .completed
    }
    private func capture(_ app: XCUIApplication, _ title: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = title; attachment.lifetime = .keepAlways; add(attachment)
    }
}
