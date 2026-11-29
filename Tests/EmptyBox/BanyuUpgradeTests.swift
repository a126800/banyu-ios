import XCTest
import Combine
@testable import PocketCompanion

@MainActor private final class UpgradeModel:EBModelServing {
    var text="我在听。"
    func reply(_ context:EBContext,settings:Settings) async throws -> EBReply {EBReply(chinese:text,memory:"这次约定",summary:"在场的交流")}
    func translate(_ chinese:String,character:EBCharacter,persona:String,emotion:String,glossary:String,settings:Settings) async throws->String{"了解。"}
}
@MainActor private final class UpgradePlayer:EBPlaying {
    var isPlaying=false;var currentTime=0.0;var isPaused=false;var opening=0.5
    func play(_ data:Data)throws{isPlaying=true};func stop(){isPlaying=false};func pause(){isPaused=true};func resume(){isPaused=false}
}
@MainActor private final class UpgradeSynth:EBVoiceSynthesizing {
    var calls:[String]=[]
    func synthesize(_ japanese:String,binding:EBVoiceBinding,speaker:EBRole,emotion:String)async throws->EBSpeech{calls.append(japanese);return EBSpeech(audio:Data([1,2,3]))}
}
@MainActor final class BanyuUpgradeTests:XCTestCase {
    private func make()throws->(EBStore,URL){
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        addTeardownBlock{try? FileManager.default.removeItem(at:folder)}
        let file=folder.appendingPathComponent("archive.json")
        try JSONEncoder().encode(EBArchive()).write(to:file)
        return (EBStore(player:UpgradePlayer(),model:UpgradeModel(),file:file),file)
    }
    func testDraftDebouncesAndFlushPersistsLatestValue()async throws{
        let(store,file)=try make();let old=try Data(contentsOf:file)
        for i in 0..<100{store.setDraft("中文输入\(i)")}
        XCTAssertEqual(try Data(contentsOf:file),old,"Typing must not synchronously write a full archive")
        var saved=try JSONDecoder().decode(EBArchive.self,from:Data(contentsOf:file))
        for _ in 0..<60 {
            if saved.sessions.first?.draft == "中文输入99" { break }
            try await Task.sleep(nanoseconds:50_000_000)
            saved=try JSONDecoder().decode(EBArchive.self,from:Data(contentsOf:file))
        }
        XCTAssertEqual(saved.sessions.first?.draft,"中文输入99")
        store.setDraft("最后草稿");try await store.flush()
        saved=try JSONDecoder().decode(EBArchive.self,from:Data(contentsOf:file));XCTAssertEqual(saved.sessions.first?.draft,"最后草稿")
    }
    func testMouthDoesNotPublishWholeStoreChanges()throws{
        let(store,_)=try make();var storeChanges=0,lipChanges=0
        let a=store.objectWillChange.sink{storeChanges+=1};let b=store.playback.objectWillChange.sink{lipChanges+=1}
        for i in 0..<100{store.mouth=Double(i)/100}
        XCTAssertEqual(storeChanges,0);XCTAssertEqual(lipChanges,100);withExtendedLifetime([a,b]){}
    }
    func testDiskRejectsLateOlderRevision()async throws{
        let(_,file)=try make();let disk=EBArchiveDisk()
        var old=EBArchive();old.sessions[0].draft="old"
        var new=old;new.sessions[0].draft="new"
        try await disk.write(new,to:file,revision:2);try await disk.write(old,to:file,revision:1)
        let saved=try await disk.load(file);XCTAssertEqual(saved.sessions[0].draft,"new")
    }
    func testSyncCoversEmptyBoxAndDeletionWithoutCredentials()throws{
        let device=UUID().uuidString;var local=EBArchive()
        let sid=local.sessions[0].id
        let message=EBMessage(sessionID:sid,speakerID:.load,chinese:"只给Load",audience:[.load])
        local.sessions[0].messages=[message]
        local.characters[0].voice.endpoint="https://private.invalid/voice"
        local.characters[0].voice.voiceID="local-voice"
        local.characters[0].voice.enabled=true
        var sync=EBSyncArchive();try sync.capture(local,device:device)
        let text=String(decoding:try JSONEncoder().encode(sync),as:UTF8.self)
        XCTAssertFalse(text.contains("private.invalid"));XCTAssertFalse(text.contains("local-voice"))
        var transport=SyncArchive();transport.emptyBox=sync
        let encrypted=try SyncEncryption.seal(transport,password:"12345678")
        let opened=try SyncEncryption.open(encrypted,password:"12345678")
        let restored=try opened.emptyBox!.materialized(local:EBArchive())
        XCTAssertTrue(restored.sessions.flatMap(\.messages).contains{$0.id==message.id && $0.audience == [.load]})
        local.sessions[0].messages=[];try sync.capture(local,device:device)
        let deleted=try sync.materialized(local:local)
        XCTAssertFalse(deleted.sessions.flatMap(\.messages).contains{$0.id==message.id})
    }
    func testMemoryForgetClearsSummaryAndSuppressesReextraction()throws{
        let(store,_)=try make()
        store.putMemory(text:"不喝咖啡",visible:[.load],pinned:true)
        XCTAssertEqual(store.session.memories.count,1)
        store.archive.sessions[store.sessionIndex].summaries["load"]=EBSummary(text:"旧摘要",throughMessageID:UUID())
        store.removeMemory(store.session.memories[0].id)
        XCTAssertTrue(store.session.memories.isEmpty);XCTAssertTrue(store.session.summaries.isEmpty)
        XCTAssertTrue(store.context(for:.load).suppressMemory)
    }
    func testBranchUsesNewStableMessageAndSessionIDs()throws{
        let(store,_)=try make();let sid=store.session.id
        let message=EBMessage(sessionID:sid,speakerID:.load,chinese:"你好",audience:[.load])
        store.archive.sessions[store.sessionIndex].messages=[message];store.branch(at:message.id)
        XCTAssertNotEqual(store.session.id,sid);XCTAssertEqual(store.session.branchOf,sid)
        XCTAssertNotEqual(store.session.messages[0].id,message.id);XCTAssertEqual(store.session.messages[0].sessionID,store.session.id)
        store.openSession(sid);XCTAssertEqual(store.session.messages[0].id,message.id)
    }
    func testChineseJSONStreamingNeverShowsPartialJSON(){
        XCTAssertEqual(ReplyStream.preview("{\"chinese\":\"你来了",field:"chinese"),"你来了")
        XCTAssertEqual(ReplyStream.preview("{\"emotion\":\"happy\"",field:"chinese"),"")
    }
    func testJapaneseShortSentencesAndInvalidText(){
        XCTAssertTrue(EBTranslationValidation.accepts("了解。"));XCTAssertTrue(EBTranslationValidation.accepts("わかった。\n待って。"))
        XCTAssertFalse(EBTranslationValidation.accepts("我知道了。"));XCTAssertFalse(EBTranslationValidation.accepts(""))
    }
    func testCarePolicyQuietHoursRateLimitsAndOptOut(){
        var options=EBExperiences();let calendar=Calendar(identifier:.gregorian)
        let day=calendar.date(from:DateComponents(year:2026,month:11,day:29,hour:12))!
        XCTAssertFalse(EBCarePolicy.allows(role:.load,options:options,now:day,calendar:calendar))
        options.careEnabled=[.load];XCTAssertTrue(EBCarePolicy.allows(role:.load,options:options,now:day,calendar:calendar))
        options.careDates["load"]=[day.addingTimeInterval(-60)];XCTAssertFalse(EBCarePolicy.allows(role:.load,options:options,now:day,calendar:calendar))
        options.careDates=[:];let night=calendar.date(bySettingHour:23,minute:0,second:0,of:day)!
        XCTAssertFalse(EBCarePolicy.allows(role:.load,options:options,now:night,calendar:calendar))
    }
    func testArchiveLoadsPreviousVersionWithoutNewOptionalFields()throws{
        let data=try JSONEncoder().encode(EBArchive());let decoded=try JSONDecoder().decode(EBArchive.self,from:data)
        XCTAssertNil(decoded.experiences);XCTAssertNil(decoded.sync);XCTAssertEqual(decoded.characters.count,3)
    }
    func testTimerUsesElapsedClockAndCompletesOnce() {
        let timer=EBCompanionTimer();var now=Date();var completed=0
        timer.now={now};timer.start(minutes:1){_ in completed+=1}
        now=now.addingTimeInterval(20);timer.update();XCTAssertEqual(timer.remaining,40,accuracy:0.1)
        timer.togglePause();now=now.addingTimeInterval(500);XCTAssertEqual(timer.remaining,40,accuracy:0.1)
        timer.togglePause();now=now.addingTimeInterval(41);timer.update();timer.update()
        XCTAssertEqual(completed,1);XCTAssertTrue(timer.completed);timer.cancel()
    }
    func testSyncKeepsRemoteChangeWhenLocalUnchanged() throws {
        var a=EBArchive();let deviceA=UUID().uuidString,deviceB=UUID().uuidString
        var baseline=EBSyncArchive();try baseline.capture(a,device:deviceA)
        var remote=a;remote.characters[0].displayName="新显示名"
        var b=baseline;try b.capture(remote,device:deviceB)
        var local=baseline;try local.capture(a,device:deviceA);try local.merge(b)
        a=try local.materialized(local:a);XCTAssertEqual(a.characters[0].displayName,"新显示名")
    }
    func testSentenceSplittingPreservesExactChineseAndBoundsRequests() {
        let text=String(repeating:"今天也想和你一起慢慢说话。",count:8)
        let parts=EBSentenceSplitter.split(text)
        XCTAssertEqual(parts.joined(),text);XCTAssertLessThanOrEqual(parts.count,4);XCTAssertGreaterThan(parts.count,1)
        XCTAssertEqual(EBSentenceSplitter.split("你好。"),["你好。"])
    }
    func testPinnedMemoryAndMessageEditInvalidateDerivedData() throws {
        let(store,_)=try make()
        store.putMemory(text:"手动约定",visible:[.load],pinned:true)
        let m=EBMessage(sessionID:store.session.id,speakerID:.load,chinese:"原句",audience:[.load],japanese:"旧日文",audioFile:"old.mp3")
        store.archive.sessions[store.sessionIndex].messages=[m]
        store.editMessage(m.id,text:"修改后")
        XCTAssertNil(store.session.messages[0].japanese);XCTAssertNil(store.session.messages[0].audioFile)
        XCTAssertEqual(store.session.memories.first?.text,"手动约定")
    }
    func testSentenceVoiceQueuesWithoutOverlapAndStopsOnSwitch()async throws {
        let(_,file)=try make();let player=UpgradePlayer(),model=UpgradeModel(),synth=UpgradeSynth()
        model.text=String(repeating:"今天也想和你一起慢慢说话。",count:4)
        let store=EBStore(player:player,model:model,synth:synth,file:file)
        var character=store.character(.load);character.voice.enabled=true;store.updateCharacter(character)
        store.setDraft("你好");store.send(settings:Settings())
        for _ in 0..<100{if player.isPlaying{break};try await Task.sleep(nanoseconds:10_000_000)}
        XCTAssertTrue(player.isPlaying);XCTAssertEqual(synth.calls.count,1)
        player.isPlaying=false
        for _ in 0..<100{if synth.calls.count==2{break};try await Task.sleep(nanoseconds:10_000_000)}
        XCTAssertEqual(synth.calls.count,2)
        store.select(.linchuang);try await Task.sleep(nanoseconds:60_000_000)
        XCTAssertFalse(player.isPlaying);XCTAssertEqual(store.mouth,0);XCTAssertEqual(synth.calls.count,2)
    }
}

