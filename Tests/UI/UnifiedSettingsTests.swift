import XCTest

final class UnifiedSettingsTests: XCTestCase {
    func testAllCharacterCardsAndProviderSelectionSaveInSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--theme-ui-smoke", "-companion", "zuojian"]
        app.launch()
        XCTAssertTrue(app.buttons["open-settings"].waitForExistence(timeout: 15))
        app.buttons["open-settings"].tap()
        for role in ["zuojian", "linchuang", "load"] {
            let card = app.buttons["settings-character-" + role]
            for _ in 0..<8 { if card.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(card.waitForExistence(timeout: 8)); card.tap()
            XCTAssertTrue(app.buttons["eb-new-persona"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.descendants(matching: .any)["eb-voice-provider"].exists)
            XCTAssertFalse(app.secureTextFields["eb-minimax-key"].exists)
            // Saving a card must not require any voice credentials.
            app.buttons["eb-editor-save"].tap()
            XCTAssertTrue(card.waitForExistence(timeout: 8))
        }
        let entry = app.buttons["settings-embedded-voice"]
        for _ in 0..<12 { if entry.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(entry.waitForExistence(timeout: 8)); entry.tap()
        XCTAssertFalse(app.buttons["eb-new-persona"].exists, "Voice settings must not duplicate character cards")
        let provider = app.buttons["eb-voice-provider"]
        XCTAssertTrue(provider.waitForExistence(timeout: 8))
        provider.tap(); app.buttons["小米 MiMo"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["中文配音 · 直接朗读回复，省去日语翻译等待"].waitForExistence(timeout: 5))
        app.buttons["eb-editor-save"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 8)); entry.tap()
        XCTAssertTrue(provider.waitForExistence(timeout: 8)); XCTAssertEqual(provider.value as? String, "mimo")
        // The one platform selection applies to each role, without opening any role card.
        for role in ["zuojian", "linchuang", "load"] {
            app.buttons["voice-settings-role-selector"].tap()
            app.buttons["voice-settings-role-" + role].tap()
            XCTAssertEqual(provider.value as? String, "mimo")
        }
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Build36-central-voice-settings"
        shot.lifetime = .keepAlways; add(shot)
        provider.tap(); app.buttons["MiniMax · 固定日语音色"].firstMatch.tap()
        app.buttons["eb-editor-save"].tap()
    }
}
