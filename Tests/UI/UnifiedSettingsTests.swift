import XCTest

final class UnifiedSettingsTests: XCTestCase {
    func testAllCharacterCardsAndProviderSelectionSaveInSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--theme-ui-smoke", "-companion", "deepseekChan"]
        app.launch()
        XCTAssertTrue(app.buttons["open-settings"].waitForExistence(timeout: 15))
        app.buttons["open-settings"].tap()
        for role in ["zuojian", "linchuang", "load"] {
            let card = app.buttons["settings-character-" + role]
            for _ in 0..<6 { if card.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(card.waitForExistence(timeout: 8)); card.tap()
            XCTAssertTrue(app.buttons["eb-new-persona"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.descendants(matching: .any)["eb-voice-provider"].exists)
            app.buttons["关闭"].firstMatch.tap()
            let voiceEntry = app.buttons["settings-embedded-voice"]
            for _ in 0..<8 { if voiceEntry.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(voiceEntry.waitForExistence(timeout: 8)); voiceEntry.tap()
            let provider = app.descendants(matching: .any)["eb-voice-provider"].firstMatch
            for _ in 0..<8 { if provider.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(provider.isHittable)
            provider.tap(); app.buttons["小米 MiMo"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["中文配音 · 直接朗读回复，省去日语翻译等待"].waitForExistence(timeout: 5))
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Settings-voice-" + role
            shot.lifetime = .keepAlways; add(shot)
            app.buttons["保存"].firstMatch.tap()
            XCTAssertTrue(card.waitForExistence(timeout: 8)); card.tap()
            for _ in 0..<8 { if provider.isHittable { break }; app.swipeUp() }
            XCTAssertEqual(provider.value as? String, "mimo")
            // Restore the original MiniMax selection to keep other UI fixtures isolated.
            provider.tap(); app.buttons["MiniMax · 固定日语音色"].firstMatch.tap()
            app.buttons["保存"].firstMatch.tap()
        }
    }
}
