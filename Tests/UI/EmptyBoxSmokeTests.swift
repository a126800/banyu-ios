import XCTest
final class EmptyBoxSmokeTests: XCTestCase {
    private func capture(_ app: XCUIApplication, _ name: String) { let a = XCTAttachment(screenshot:app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    func testRolesCardsAndSettings() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--emptybox-ui-smoke"]; app.launch()
        XCTAssertTrue(app.buttons["eb-menu"].waitForExistence(timeout:15))
        XCTAssertTrue(app.buttons["林创"].exists)
        XCTAssertTrue(app.textViews["eb-composer"].exists)
        capture(app, "EmptyBox-chat")
        app.buttons["eb-card"].tap()
        XCTAssertTrue(app.buttons["eb-new-persona"].waitForExistence(timeout:5))
        let shot = XCTAttachment(screenshot:app.screenshot()); shot.name = "EmptyBox-character-card"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["关闭"].tap(); app.buttons["eb-menu"].tap()
        XCTAssertTrue(app.switches["eb-allow-intrusion"].waitForExistence(timeout:5))
        app.buttons["完成"].tap(); app.buttons["林创"].tap()
        let stage = XCTAttachment(screenshot:app.screenshot()); stage.name = "EmptyBox-Linchuang"; stage.lifetime = .keepAlways; add(stage)
    }
    func testIntrusionWaitsForAudioThenShowsTwoCharacters() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--emptybox-flow-smoke"]; app.launch()
        let input = app.textViews["eb-composer"]; XCTAssertTrue(input.waitForExistence(timeout:15))
        input.tap(); input.typeText("你好"); app.buttons["eb-send"].tap()
        let speaker = app.staticTexts["eb-active-speaker"]
        let ownerSpeaks = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","zuojian"),object:speaker)
        XCTAssertEqual(XCTWaiter.wait(for:[ownerSpeaks],timeout:25),.completed)
        app.buttons["eb-force-test"].tap()
        let loadSpeaks = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","load"),object:speaker)
        XCTAssertEqual(XCTWaiter.wait(for:[loadSpeaks],timeout:25),.completed)
        XCTAssertTrue(app.buttons["eb-continue"].exists)
        capture(app,"EmptyBox-Load-intrusion-two-characters")
        app.buttons["eb-continue"].tap()
        let finishes = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","silent"),object:speaker)
        XCTAssertEqual(XCTWaiter.wait(for:[finishes],timeout:25),.completed)
        input.tap(); input.typeText("继续聊"); app.buttons["eb-send"].tap()
        let resumes = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","zuojian"),object:speaker)
        XCTAssertEqual(XCTWaiter.wait(for:[resumes],timeout:25),.completed)
        app.buttons["林创"].tap()
        XCTAssertEqual(speaker.label,"silent"); XCTAssertEqual(app.staticTexts["eb-mouth-state"].label,"closed")
        capture(app,"EmptyBox-switched-session-closed-mouth")
    }
    func testMiniMaxControlsAndMissingKeyPreview() throws {
        continueAfterFailure = false
        let app=XCUIApplication(); app.launchArguments=["--emptybox-ui-smoke"]; app.launch()
        XCTAssertTrue(app.buttons["eb-card"].waitForExistence(timeout:15)); app.buttons["eb-card"].tap()
        XCTAssertTrue(app.buttons["eb-new-persona"].waitForExistence(timeout:8))
        XCTAssertFalse(app.descendants(matching: .any)["eb-voice-provider"].exists)
        app.buttons["关闭"].firstMatch.tap()
        app.buttons["eb-menu"].tap()
        XCTAssertTrue(app.buttons["eb-open-all-settings"].waitForExistence(timeout:8)); app.buttons["eb-open-all-settings"].tap()
        let selector = app.buttons["settings-role-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout:8)); selector.tap()
        app.buttons["settings-select-companion-zuojian"].tap()
        let voiceEntry=app.buttons["settings-embedded-voice"]
        for _ in 0..<12 { if voiceEntry.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(voiceEntry.waitForExistence(timeout:8)); voiceEntry.tap()
        let toggle=app.switches["eb-voice-enabled"]
        for _ in 0..<12 {
            if toggle.exists && toggle.isHittable && toggle.frame.maxY < app.frame.maxY - 100 { break }
            app.coordinate(withNormalizedOffset:CGVector(dx:0.8,dy:0.72)).press(forDuration:0.1,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.8,dy:0.57)))
        }
        XCTAssertTrue(toggle.exists)
        if toggle.value as? String == "0" { toggle.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap() }
        let enabled=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","1"),object:toggle)
        XCTAssertEqual(XCTWaiter.wait(for:[enabled],timeout:5),.completed)
        let preview=app.buttons["eb-voice-preview"]
        for _ in 0..<12 {
            if preview.exists && preview.isHittable && preview.frame.maxY < app.frame.maxY - 100 { break }
            app.coordinate(withNormalizedOffset:CGVector(dx:0.8,dy:0.72)).press(forDuration:0.1,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.8,dy:0.57)))
        }
        XCTAssertTrue(preview.isHittable); XCTAssertTrue(preview.isEnabled); preview.tap()
        let status=app.staticTexts["eb-preview-status"]
        for _ in 0..<3 { if status.exists { break }; app.swipeDown() }
        XCTAssertTrue(status.waitForExistence(timeout:5))
        let failed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@","Key"),object:status)
        XCTAssertEqual(XCTWaiter.wait(for:[failed],timeout:5),.completed); capture(app,"MiniMax-personal-key-settings")
        app.buttons["eb-voice-stop"].tap()
    }
    func testCompanionHubMemoryAndTimerEntrances() throws {
        continueAfterFailure=false
        let app=XCUIApplication();app.launchArguments=["--emptybox-ui-smoke"];app.launch()
        XCTAssertTrue(app.buttons["eb-hub"].waitForExistence(timeout:15));app.buttons["eb-hub"].tap()
        let memory=app.buttons["eb-memory-entry"]
        if !memory.isHittable { app.swipeUp() }
        XCTAssertTrue(memory.waitForExistence(timeout:5));memory.tap()
        let draft=app.textViews["eb-memory-draft"];XCTAssertTrue(draft.waitForExistence(timeout:5))
        draft.tap();draft.typeText("升级测试记忆")
        app.buttons["eb-memory-save"].tap()
        capture(app,"Banyu-memory-editor")
    }
    func testListeningSleepFocusAndCallPages() throws {
        continueAfterFailure=false
        let app=XCUIApplication();app.launchArguments=["--emptybox-ui-smoke"];app.launch()
        XCTAssertTrue(app.buttons["eb-hub"].waitForExistence(timeout:15));app.buttons["eb-hub"].tap()
        app.buttons["eb-listening-entry"].tap()
        XCTAssertTrue(app.buttons["eb-import-song"].waitForExistence(timeout:5));capture(app,"Banyu-listening")
        app.navigationBars.buttons.element(boundBy:0).tap()
        app.buttons["eb-sleep-entry"].tap()
        XCTAssertTrue(app.buttons["eb-timer-start"].waitForExistence(timeout:5));app.buttons["eb-timer-start"].tap()
        XCTAssertTrue(app.buttons["eb-timer-pause"].waitForExistence(timeout:5));app.buttons["eb-timer-pause"].tap()
        XCTAssertEqual(app.buttons["eb-timer-pause"].label,"继续");capture(app,"Banyu-sleep-paused")
        app.buttons["eb-timer-stop"].tap();app.navigationBars.buttons.element(boundBy:0).tap()
        app.buttons["eb-focus-entry"].tap()
        XCTAssertTrue(app.buttons["eb-timer-start"].waitForExistence(timeout:5));capture(app,"Banyu-focus")
        app.navigationBars.buttons.element(boundBy:0).tap();app.buttons["完成"].tap()
        app.buttons["eb-call"].tap()
        XCTAssertTrue(app.staticTexts["陪伴通话"].waitForExistence(timeout:5));capture(app,"Banyu-call-entry")
        app.buttons["关闭"].tap()
    }
}
