import XCTest

final class PortraitPhotoPickerTests: XCTestCase {
    func testPhotoPickerOpensFromSettingsCardAndCancelsWithoutChangingRole() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--theme-ui-smoke", "-companion", "linchuang"]
        app.launch()
        XCTAssertTrue(app.buttons["open-settings"].waitForExistence(timeout:15)); app.buttons["open-settings"].tap()
        let card = app.buttons["settings-character-linchuang"]
        for _ in 0..<8 { if card.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(card.waitForExistence(timeout:8)); card.tap()
        let photo = app.buttons["eb-pick-portrait"]
        for _ in 0..<10 { if photo.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(photo.isHittable)
        XCTAssertTrue(app.buttons["eb-pick-portrait-open"].exists)
        XCTAssertFalse(app.buttons["eb-voice-provider"].exists)
        photo.tap()
        let cancel = app.buttons.matching(NSPredicate(format:"label IN %@", ["取消", "Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout:10)); cancel.tap()
        XCTAssertTrue(photo.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["eb-editor-save"].isEnabled)
    }
}
