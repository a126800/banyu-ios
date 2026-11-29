import XCTest
import AVFoundation
@testable import PocketCompanion

@MainActor
private final class EBTestModel: EBModelServing {
    var contexts: [EBContext] = []
    var translations = 0
    var failTranslation = false
    var delay: UInt64 = 0
    var replyText = "我听见了。"
    func reply(_ context: EBContext, settings: Settings) async throws -> EBReply {
        contexts.append(context)
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        return EBReply(chinese: context.entrance ? "我刚过来，你们在聊什么？" : replyText, emotion: "happy", memory: "用户刚才说的话属于本次在场交流", summary: "仅概括在场交流")
    }
    func translate(_ chinese: String, character: EBCharacter, persona: String, emotion: String, glossary: String, settings: Settings) async throws -> String {
        translations += 1
        if failTranslation { throw AppError.message("test") }
        return "わかりました。"
    }
}
@MainActor
private final class EBTestSynth: EBVoiceSynthesizing {
    var calls: [EBRole] = []
    var delay: UInt64 = 0
    var texts: [String] = []
    func synthesize(_ japanese: String, binding: EBVoiceBinding, speaker: EBRole, emotion: String) async throws -> EBSpeech { calls.append(speaker); texts.append(japanese); if delay > 0 { await withCheckedContinuation { continuation in DispatchQueue.main.asyncAfter(deadline: .now() + Double(delay) / 1_000_000_000) { continuation.resume() } } }; return EBSpeech(audio: Data([0,1,2])) }
}
@MainActor
private final class EBTestPlayer: EBPlaying {
    var isPlaying = false
    var currentTime = 0.0
    var opening: Double { isPlaying ? 0.8 : 0 }
    var isPaused = false
    func pause() { isPaused = true }
    func resume() { isPaused = false }
    var starts = 0
    var overlaps = 0
    func play(_ data: Data) throws { if isPlaying { overlaps += 1 }; starts += 1; isPlaying = true }
    func stop() { isPlaying = false }
}

@MainActor
final class EmptyBoxTests: XCTestCase {
    private func fixture(voice: Bool = false) throws -> (EBStore,EBTestModel,EBTestSynth,EBTestPlayer) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        addTeardownBlock { try? FileManager.default.removeItem(at:root) }
        let file = root.appendingPathComponent("test.json")
        var archive = EBArchive(); archive.selected = .zuojian
        if voice { for i in archive.characters.indices {
            archive.characters[i].voice.enabled = true; archive.characters[i].voice.kind = .alternative
            archive.characters[i].voice.voiceID = archive.characters[i].id.rawValue
            archive.characters[i].voice.supportsJapaneseSynthesis = true
        } }
        try JSONEncoder().encode(archive).write(to:file)
        let model = EBTestModel(), synth = EBTestSynth(), player = EBTestPlayer()
        let store = EBStore(player:player,model:model,synth:synth,file:file)
        return (store,model,synth,player)
    }
    private func waitFor(_ condition: @escaping () -> Bool, file: StaticString = #filePath,line: UInt = #line) async throws {
        for _ in 0..<150 { if condition() { return }; try await Task.sleep(nanoseconds:10_000_000) }
        XCTFail("Condition timed out",file:file,line:line)
    }
    func testThreeStableIdentitiesAndAlias() {
        XCTAssertEqual(EBRole.allCases.count,3); XCTAssertEqual(EBRole.resolve("L"),.load); XCTAssertEqual(EBRole.resolve("Load"),.load)
    }
    func testPersonaAppliesNextTurnWithoutRemovingHistory() async throws {
        let (store,model,_,_) = try fixture()
        var role = store.character(.zuojian); var preset = EBPersona(); preset.personality = "直率"; preset.address = "星星"
        role.presets.append(preset); role.activePreset = preset.id; store.updateCharacter(role)
        store.setDraft("你好"); store.send(settings:Settings()); try await waitFor { !store.generating }
        XCTAssertTrue(model.contexts[0].prompt.contains("星星"))
        preset.address = "月亮"; role.presets = [preset]; store.updateCharacter(role)
        store.setDraft("再说一句"); store.send(settings:Settings()); try await waitFor { !store.generating }
        XCTAssertEqual(store.session.messages.count,4); XCTAssertTrue(model.contexts.last!.prompt.contains("月亮"))
        XCTAssertEqual(store.session.messages[1].chinese,"我听见了。"); store.suspend()
    }
    func testIntrusionOnlyAfterCurrentAudioEndsAndReturnsToOwner() async throws {
        let (store,model,synth,player) = try fixture(voice:true)
        store.setDraft("这是左见的私密内容"); store.send(settings:Settings())
        try await waitFor { player.isPlaying && !store.generating }
        store.forceIntrusion(settings:Settings())
        XCTAssertFalse(store.loadPresent); XCTAssertEqual(model.contexts.count,1)
        player.isPlaying = false
        try await waitFor { store.loadPresent && player.starts == 2 }
        XCTAssertEqual(synth.calls,[.zuojian,.load]); XCTAssertEqual(player.overlaps,0)
        XCTAssertTrue(model.contexts.last!.messages.isEmpty)
        XCTAssertFalse(model.contexts.last!.prompt.contains("这是左见的私密内容"))
        XCTAssertEqual(store.session.owner,.zuojian); XCTAssertEqual(store.speakingRole,.load)
        XCTAssertEqual(store.session.messages.last?.chinese,"我刚过来，你们在聊什么？")
        store.continueOwner(); player.isPlaying = false; try await waitFor { !store.audioBusy }
        store.setDraft("我们继续"); store.send(settings:Settings()); try await waitFor { !store.generating }
        XCTAssertEqual(model.contexts.last?.character.id,.zuojian); store.suspend(); XCTAssertEqual(store.mouth,0)
    }
    func testLinchuangIntrusionAndLeaveCooldown() async throws {
        let (store,_,_,_) = try fixture(); store.select(.linchuang); store.forceIntrusion(settings:Settings())
        try await waitFor { store.loadPresent }; XCTAssertEqual(store.session.owner,.linchuang)
        store.setDraft("保留草稿"); let sessionID = store.session.id
        store.dismissLoad(); XCTAssertFalse(store.loadPresent); XCTAssertEqual(store.session.draft,"保留草稿"); XCTAssertEqual(store.session.id,sessionID)
        store.forceIntrusion(settings:Settings()); XCTAssertFalse(store.loadPresent); XCTAssertFalse(store.generating); store.suspend()
    }
    func testDisabledIntrusionsAndLoadSolo() async throws {
        let (store,model,_,_) = try fixture(); var options = store.archive.options; options.allowIntrusions = false; store.updateOptions(options)
        store.forceIntrusion(settings:Settings()); XCTAssertFalse(store.generating); XCTAssertTrue(model.contexts.isEmpty)
        options.allowIntrusions = true; store.updateOptions(options); store.setDND(true); store.forceIntrusion(settings:Settings()); XCTAssertFalse(store.generating)
        store.select(.load); store.forceIntrusion(settings:Settings()); XCTAssertFalse(store.generating); store.suspend()
    }
    func testVoiceOffSkipsBothRequestsAndUnconfiguredNeverFallsBack() async throws {
        let (store,model,synth,_) = try fixture(); store.setDraft("你好"); store.send(settings:Settings()); try await waitFor { !store.generating }
        XCTAssertEqual(model.translations,0); XCTAssertTrue(synth.calls.isEmpty)
        var role = store.character(.zuojian); role.voice.enabled = true; role.voice.kind = .unconfigured; role.voice.provider = .custom; store.updateCharacter(role)
        store.setDraft("再聊"); store.send(settings:Settings()); try await waitFor { !store.generating }
        XCTAssertEqual(store.session.messages.last?.voiceStatus,.unconfigured); XCTAssertEqual(model.translations,0); store.suspend()
    }
    func testTranslationFailureKeepsChineseAndRetriesOnlyVoice() async throws {
        let (store,model,_,player) = try fixture(voice:true); model.failTranslation = true
        store.setDraft("你好"); store.send(settings:Settings()); try await waitFor { !store.generating && !store.audioBusy }
        let message = store.session.messages.last!; XCTAssertEqual(message.chinese,"我听见了。"); XCTAssertEqual(message.voiceStatus,.failed)
        model.failTranslation = false; store.replay(message.id,settings:Settings()); try await waitFor { player.isPlaying }
        XCTAssertEqual(model.contexts.count,1); XCTAssertEqual(store.session.messages.count,2); XCTAssertEqual(store.session.messages.last?.id,message.id)
        XCTAssertEqual(store.session.messages.last?.japanese,"わかりました。"); store.suspend()
    }
    func testFastSwitchCancelsOldReplyAndAudioAndPreservesDraft() async throws {
        let (store,model,_,player) = try fixture(voice:true); model.delay = 200_000_000
        store.setDraft("不会跨角色显示"); store.send(settings:Settings()); store.select(.linchuang); store.setDraft("林创草稿")
        try await Task.sleep(nanoseconds:250_000_000); XCTAssertTrue(store.session.messages.isEmpty); XCTAssertFalse(player.isPlaying); XCTAssertEqual(store.mouth,0)
        XCTAssertTrue(store.context(for:.linchuang).messages.isEmpty); XCTAssertTrue(store.context(for:.linchuang).memories.isEmpty)
        store.select(.zuojian); XCTAssertEqual(store.session.messages.count,1); store.select(.linchuang); XCTAssertEqual(store.session.draft,"林创草稿"); store.suspend()
    }
    func testPauseClosesMouthAndSwitchStopsActiveAudio() async throws {
        let (store,_,_,player) = try fixture(voice:true)
        store.setDraft("开始"); store.send(settings:Settings()); try await waitFor { player.isPlaying && store.mouth > 0 }
        XCTAssertEqual(store.speakingRole,.zuojian); store.togglePause(); XCTAssertEqual(store.mouth,0); XCTAssertTrue(player.isPaused)
        try await Task.sleep(nanoseconds:70_000_000); XCTAssertEqual(store.mouth,0)
        store.togglePause(); try await waitFor { store.mouth > 0 }; store.select(.linchuang)
        XCTAssertFalse(player.isPlaying); XCTAssertNil(store.speakingRole); XCTAssertEqual(store.mouth,0); XCTAssertTrue(store.session.messages.isEmpty)
        try await Task.sleep(nanoseconds:70_000_000); XCTAssertEqual(store.mouth,0); store.suspend()
    }
    func testStoppingOriginalAudioDoesNotStallQueuedEntrance() async throws {
        let (store,_,_,player) = try fixture(voice:true)
        store.setDraft("开始"); store.send(settings:Settings()); try await waitFor { player.isPlaying && !store.generating }
        store.forceIntrusion(settings:Settings()); store.stopVoice()
        try await waitFor { store.loadPresent }; XCTAssertEqual(store.session.owner,.zuojian); store.suspend()
    }
    func testCrossSessionMemoryRequiresExplicitOptIn() async throws {
        let (store,_,_,_) = try fixture(); store.setDraft("仅左见知道"); store.send(settings:Settings()); try await waitFor { !store.generating }
        store.select(.linchuang); XCTAssertTrue(store.context(for:.linchuang).memories.isEmpty)
        var options = store.archive.options; options.crossSessionMemory = true; store.updateOptions(options)
        XCTAssertFalse(store.context(for:.linchuang).memories.isEmpty); store.suspend()
    }
    func testUnspokenMemoryIsNotSharedWithOtherPresentRole() async throws {
        let (store,_,_,_) = try fixture()
        store.forceIntrusion(settings:Settings()); try await waitFor { store.loadPresent && !store.generating }
        store.continueOwner(); store.setDraft("我们继续聊"); store.send(settings:Settings()); try await waitFor { !store.generating }
        let ownerMemory = store.session.memories.last!
        XCTAssertEqual(ownerMemory.owner,.zuojian); XCTAssertEqual(ownerMemory.visibleTo,[.zuojian])
        XCTAssertTrue(store.context(for:.load).messages.contains { $0.speakerID == .zuojian })
        store.suspend()
    }
    func testContextPrivacyAndExplicitCrossMemory() throws {
        var session = EBSession(owner:.zuojian)
        session.messages.append(EBMessage(sessionID:session.id,speakerID:nil,chinese:"private",audience:[.zuojian]))
        session.messages.append(EBMessage(sessionID:session.id,speakerID:.load,chinese:"public",audience:[.zuojian,.load]))
        XCTAssertEqual(session.visible(to:.load).map(\.chinese),["public"]); XCTAssertEqual(session.visible(to:.linchuang).count,0)
    }
    func testTendencyEvaluatesPeriodicallyAndRespectsGuards() {
        var state = EBIntrusionState(); var options = EBOptions(); options.frequency = .high; let now = Date()
        for _ in 0..<2 { state.observe("喜欢你，抱抱"); XCTAssertFalse(state.decide(owner:.zuojian,present:false,options:options,dnd:false,now:now,random:{0})) }
        state.observe("喜欢你"); XCTAssertTrue(state.decide(owner:.zuojian,present:false,options:options,dnd:false,now:now,random:{0}))
        state.observe("抱抱"); XCTAssertFalse(state.decide(owner:.zuojian,present:false,options:options,dnd:false,now:now,random:{0}))
        options.nextIntrusionAt = now.addingTimeInterval(100); XCTAssertFalse(state.decide(owner:.linchuang,present:false,options:options,dnd:false,now:now,random:{0},force:true))
    }
    func testDialogueStripsActionsAndLabels() { XCTAssertEqual(EBText.dialogue("Load：（抬头）*动作*你好。",names:[]),"你好。") }
    func testFixedJapanesePreviewSkipsTranslatorAndSwitchDropsLateResult() async throws {
        let (store,model,synth,player) = try fixture(voice:true); synth.delay = 150_000_000
        store.preview(.zuojian); try await waitFor { !synth.calls.isEmpty }
        XCTAssertEqual(synth.texts,[EBMiniMax.previewText]); XCTAssertEqual(model.translations,0)
        store.select(.linchuang); try await Task.sleep(nanoseconds:250_000_000)
        XCTAssertFalse(player.isPlaying); XCTAssertNil(store.speakingRole); XCTAssertEqual(store.mouth,0); store.suspend()
    }
    func testPreviewDisabledAndMuteDuringRequestNeverPlays() async throws {
        let (off,_,offSynth,_) = try fixture(); off.preview(.zuojian)
        XCTAssertTrue(offSynth.calls.isEmpty); off.suspend()
        let (store,_,synth,player) = try fixture(voice:true); synth.delay = 150_000_000
        store.preview(.zuojian); try await waitFor { !synth.calls.isEmpty }
        var character=store.character(.zuojian); character.voice.enabled=false; store.updateCharacter(character)
        try await Task.sleep(nanoseconds:250_000_000); XCTAssertFalse(player.isPlaying); XCTAssertEqual(player.starts,0); store.suspend()
    }
    func testNewMessageStopsPreviewBeforeFreshReply() async throws {
        let (store,model,_,player) = try fixture(voice:true)
        store.preview(.zuojian); try await waitFor { player.isPlaying }
        store.setDraft("新的消息"); store.send(settings:Settings()); try await waitFor { !store.generating }
        XCTAssertNil(store.previewRole); XCTAssertEqual(model.contexts.count,1); XCTAssertEqual(player.overlaps,0); store.suspend()
    }
    func testAlreadyJapaneseReplySkipsTranslationPreservesDisplayedText() async throws {
        let (store,model,synth,player) = try fixture(voice:true); model.replyText="こんにちは。"
        store.setDraft("你好"); store.send(settings:Settings()); try await waitFor { player.isPlaying }
        XCTAssertEqual(model.translations,0); XCTAssertEqual(synth.texts,["こんにちは。"])
        XCTAssertEqual(store.session.messages.last?.chinese,"こんにちは。"); store.suspend()
    }
    func testSystemInterruptionAndHeadphoneRemovalCancelPendingSynthesis() async throws {
        for event in [AVAudioSession.interruptionNotification, AVAudioSession.routeChangeNotification] {
            let (store,_,synth,player) = try fixture(voice:true); synth.delay=150_000_000
            store.preview(.zuojian); try await waitFor { !synth.calls.isEmpty }
            let info: [AnyHashable:Any] = event == AVAudioSession.interruptionNotification
                ? [AVAudioSessionInterruptionTypeKey:AVAudioSession.InterruptionType.began.rawValue]
                : [AVAudioSessionRouteChangeReasonKey:AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue]
            NotificationCenter.default.post(name:event,object:nil,userInfo:info)
            try await Task.sleep(nanoseconds:250_000_000)
            XCTAssertFalse(player.isPlaying); XCTAssertEqual(player.starts,0); XCTAssertEqual(store.mouth,0); store.suspend()
        }
    }
    func testChineseProvidersSpeakOriginalReplyWithoutTranslation() async throws {
        for provider in [EBVoiceBinding.Provider.volcano, .breeze, .mimo] {
            let (store, model, synth, player) = try fixture()
            var character = store.character(.zuojian)
            character.voice.provider = provider; character.voice.kind = .alternative
            character.voice.enabled = true; character.voice.language = .chinese
            character.voice.supportsJapaneseSynthesis = false; character.voice.voiceID = "test-voice"
            store.updateCharacter(character)
            store.setDraft("你好"); store.send(settings: Settings())
            try await waitFor { player.isPlaying }
            XCTAssertEqual(model.translations, 0)
            XCTAssertEqual(synth.texts, [model.replyText])
            XCTAssertNil(store.session.messages.last?.japanese)
            store.suspend()
        }
    }
    func testChangingSpeechLanguageInvalidatesCachedTranslationAndAudio() async throws {
        let (store, model, synth, player) = try fixture(voice: true)
        store.setDraft("你好"); store.send(settings: Settings())
        try await waitFor { player.isPlaying }
        let id = try XCTUnwrap(store.session.messages.last?.id)
        player.isPlaying = false; try await waitFor { !store.audioBusy }
        var character = store.character(.zuojian)
        character.voice.provider = .volcano; character.voice.language = .chinese
        store.updateCharacter(character); store.replay(id, settings: Settings())
        try await waitFor { player.isPlaying }
        XCTAssertEqual(synth.texts.last, model.replyText)
        XCTAssertNil(store.session.messages.last?.japanese)
        XCTAssertEqual(model.translations, 1)
        store.suspend()
    }

}
