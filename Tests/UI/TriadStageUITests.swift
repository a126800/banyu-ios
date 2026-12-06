import XCTest

final class TriadStageUITests: XCTestCase {
    func testLandscapeBackgroundSwitchKeyboardAndHistory() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--triad-stage-smoke", "--theme-ui-smoke"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let backgrounds = app.buttons["triad-background-picker"]
        let ready = backgrounds.waitForExistence(timeout: 25)
        capture(app, "00-launch-diagnostic")
        if !ready { print(app.debugDescription) }
        XCTAssertTrue(ready)
        XCTAssertTrue(app.otherElements["triad-portrait-zuojian"].exists || app.images["triad-portrait-zuojian"].exists)
        capture(app, "01-stage-painting-room")
        for id in ["house", "campus", "studio", "sakura", "sunset"] {
            backgrounds.tap()
            let card = app.buttons["triad-select-background-" + id]
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            card.tap()
            XCTAssertTrue(backgrounds.waitForExistence(timeout: 5))
            capture(app, "02-background-" + id)
        }
        XCUIDevice.shared.orientation = .landscapeRight
        capture(app, "03-landscape-right")
        let composer = app.textFields["triad-composer"]
        composer.tap()
        composer.typeText("Hello")
        XCTAssertTrue(app.buttons["triad-send"].isHittable)
        XCTAssertTrue(app.staticTexts["triad-current-speaker"].exists)
        capture(app, "04-keyboard-visible")
        app.buttons["triad-exit"].tap()
    }
    private func capture(_ app: XCUIApplication, _ title: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = title; shot.lifetime = .keepAlways; add(shot)
    }
}
