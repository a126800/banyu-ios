import Foundation

struct EBSessionMetadata: Codable {
    var session: EBSession
    init(_ value: EBSession) { session=value; session.messages=[]; session.memories=[]; session.draft="";session.doNotDisturb=false;session.tendency=EBIntrusionState() }
}
struct EBSyncSettings: Codable { var options: EBOptions; var experiences: EBExperiences }
extension EBSyncArchive {
    mutating func capture(_ value: EBArchive, device: String) throws {
        let previous=Set(records.keys); var present=Set<String>()
        func key(_ kind:String,_ id:String)->String { kind+"/"+id }
        for var role in value.characters {
            // Voice endpoints and local file paths stay local; credentials never occur in these records.
            role.voice=EBVoiceBinding(); role.art=EBArt()
            let k=key("character",role.id.rawValue);try put(role,key:k,device:device);present.insert(k)
        }
        for session in value.sessions {
            let k=key("session",session.id.uuidString);try put(EBSessionMetadata(session),key:k,device:device);present.insert(k)
            for var message in session.messages {
                message.speechSegments=nil;message.audioFile=nil;message.timeline=nil;message.voiceBinding=nil;message.voiceStatus = .stopped
                // Image bytes are intentionally not embedded in chat synchronization. Missing media is labelled in the UI.
                let k=key("message",message.id.uuidString);try put(message,key:k,device:device);present.insert(k)
            }
            for memory in session.memories {
                struct Item:Codable { var sessionID:UUID;var memory:EBMemory }
                let k=key("memory",memory.id.uuidString);try put(Item(sessionID:session.id,memory:memory),key:k,device:device);present.insert(k)
            }
        }
        var experience=value.experiences ?? EBExperiences()
        for item in experience.journal { let k=key("journal",item.id.uuidString);try put(item,key:k,device:device);present.insert(k) }
        for var item in experience.looks { item.art=EBArt();item.background=nil;let k=key("look",item.id.uuidString);try put(item,key:k,device:device);present.insert(k) }
        experience.journal=[];experience.looks=[];experience.reminders=[];experience.activeLooks=[:];experience.backgrounds=nil
        let k="settings/global";try put(EBSyncSettings(options:value.options,experiences:experience),key:k,device:device);present.insert(k)
        for k in previous.subtracting(present) where records[k]?.body != nil {
            records[k]?.body=nil;records[k]?.modified=Date();records[k]?.device=device
        }
    }
    func materialized(local: EBArchive) throws -> EBArchive {
        var result=local, sessions:[UUID:EBSession]=[:], chars:[EBRole:EBCharacter]=[:]
        let decoder=JSONDecoder()
        for r in records.values where r.body != nil {
            let body=r.body!, parts=r.key.split(separator:"/")
            if parts[0]=="character" {
                var c=try decoder.decode(EBCharacter.self,from:body)
                guard c.id.rawValue==String(parts[1]),c.displayName.count<300,c.canon.count<100_000 else { throw AppError.message("角色同步数据无效。") }
                if let old=local.characters.first(where:{$0.id==c.id}) { c.voice=old.voice;c.art=old.art }
                chars[c.id]=c
            } else if parts[0]=="session" {
                var s=try decoder.decode(EBSessionMetadata.self,from:body).session
                guard s.id.uuidString==String(parts[1]) else { throw AppError.message("会话同步编号无效。") }
                s.messages=[];s.memories=[]
                if let old=local.sessions.first(where:{$0.id==s.id}) { s.draft=old.draft;s.lastVisibleID=old.lastVisibleID;s.doNotDisturb=old.doNotDisturb }
                sessions[s.id]=s
            } else if parts[0]=="settings" {
                let settings=try decoder.decode(EBSyncSettings.self,from:body);result.options=settings.options
                var e=settings.experiences;e.reminders=local.experiences?.reminders ?? [];e.activeLooks=local.experiences?.activeLooks ?? [:];e.backgrounds=local.experiences?.backgrounds;result.experiences=e
            }
        }
        for r in records.values where r.body != nil {
            let body=r.body!, parts=r.key.split(separator:"/")
            switch parts[0] {
            case "message":
                var m=try decoder.decode(EBMessage.self,from:body)
                guard m.id.uuidString==String(parts[1]),m.chinese.count<200_000 else { throw AppError.message("消息同步数据无效。") }
                if let old=local.sessions.flatMap(\.messages).first(where:{$0.id==m.id && $0.chinese==m.chinese}) { m.audioFile=old.audioFile;m.voiceBinding=old.voiceBinding;m.timeline=old.timeline;m.speechSegments=old.speechSegments }
                sessions[m.sessionID]?.messages.append(m)
            case "memory":
                struct Item:Decodable { var sessionID:UUID;var memory:EBMemory }
                let item=try decoder.decode(Item.self,from:body)
                guard item.memory.id.uuidString==String(parts[1]) else { throw AppError.message("记忆同步编号无效。") }
                sessions[item.sessionID]?.memories.append(item.memory)
            case "journal": result.experiences?.journal.append(try decoder.decode(EBJournalEntry.self,from:body))
            case "look":
                var look=try decoder.decode(EBLook.self,from:body)
                if let old=local.experiences?.looks.first(where:{$0.id==look.id}) { look.art=old.art;look.background=old.background }
                result.experiences?.looks.append(look)
            default:break
            }
        }
        result.characters=EBRole.allCases.map{ role in chars[role] ?? local.characters.first(where:{$0.id==role}) ?? EBCharacter(role) }
        result.sessions=sessions.values.map{value in var s=value;s.messages.sort{$0.created==$1.created ? $0.id.uuidString<$1.id.uuidString : $0.created<$1.created};return s}.sorted{ $0.id.uuidString<$1.id.uuidString }
        for role in EBRole.allCases where !result.sessions.contains(where:{$0.owner==role}) { result.sessions.append(EBSession(owner:role)) }
        if result.selectedSessionID == nil {result.selectedSessionID=local.sessions.first(where:{$0.owner==local.selected})?.id}
        result.sync=self
        return result
    }
}
@MainActor enum EBSyncBridge {
    static func prepare(device:String) async throws -> EBSyncArchive {
        let archive:EBArchive
        if let store=EBStore.active { try await store.flush();archive=store.archive }
        else { archive=try await EBArchiveDisk.shared.load(EBArchiveDisk.defaultFile) }
        var result=archive.sync ?? EBSyncArchive();try result.capture(archive,device:device)
        // Persist the captured baseline so unchanged local records do not get a newer timestamp after the download.
        if let store=EBStore.active {store.archive.sync=result;try await store.flush()}
        else{var value=archive;value.sync=result;try await EBArchiveDisk.shared.write(value,to:EBArchiveDisk.defaultFile,revision:UInt64(Date().timeIntervalSince1970*1_000_000))}
        return result
    }
    static func apply(_ incoming:EBSyncArchive,device:String) async throws {
        let local:EBArchive
        if let store=EBStore.active { try await store.flush();local=store.archive;store.suspend() }
        else { local=try await EBArchiveDisk.shared.load(EBArchiveDisk.defaultFile) }
        var reconciled=local.sync ?? EBSyncArchive();try reconciled.capture(local,device:device);try reconciled.merge(incoming)
        let value=try reconciled.materialized(local:local)
        if let store=EBStore.active { store.archive=value;store.normalizeVoices();try await store.flush() }
        else { try await EBArchiveDisk.shared.write(value,to:EBArchiveDisk.defaultFile,revision:UInt64(Date().timeIntervalSince1970*1_000_000)) }
    }
}

