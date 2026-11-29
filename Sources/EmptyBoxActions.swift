import Foundation

@MainActor extension EBStore {
    var experience: EBExperiences { archive.experiences ?? EBExperiences() }
    func updateExperience(_ edit: (inout EBExperiences) -> Void) {
        var value=experience; edit(&value); archive.experiences=value; save(debounce:true)
    }
    func recordMetric(_ stage: String, start: Date, success: Bool) {
        metrics.append(EBRequestMetric(stage:stage,seconds:Date().timeIntervalSince(start),success:success))
        if metrics.count > 60 { metrics.removeFirst(metrics.count-60) }
        updateExperience { $0.requestCounts[stage,default:0] += 1 }
    }
    func cachedAudio(_ name: String) async -> Data? {
        guard name == URL(fileURLWithPath:name).lastPathComponent else { return nil }
        let url=audioFolder.appendingPathComponent(name)
        return await Task.detached(priority:.utility) {
            guard let data=try? Data(contentsOf:url) else { return nil }
            try? FileManager.default.setAttributes([.modificationDate:Date()],ofItemAtPath:url.path)
            return data
        }.value
    }
    func persistAudio(_ data: Data, filename: String) async throws {
        let folder=audioFolder
        try await Task.detached(priority:.utility) {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try data.write(to:folder.appendingPathComponent(filename),options:.atomic)
        }.value
        _ = try await EBArchiveDisk.shared.pruneAudio(folder,limit:experience.audioBudgetMB*1_024*1_024,keep:[filename])
    }
    func cacheBytes() async -> Int { await EBArchiveDisk.shared.audioSize(audioFolder) }
    func clearAudioCache() async throws {
        stopVoice(); _ = try await EBArchiveDisk.shared.pruneAudio(audioFolder,limit:0)
        for i in archive.sessions.indices { for j in archive.sessions[i].messages.indices { archive.sessions[i].messages[j].audioFile=nil; if let count=archive.sessions[i].messages[j].speechSegments?.count { for k in 0..<count { archive.sessions[i].messages[j].speechSegments?[k].audioFile=nil } } } }
        save()
    }
    func putMemory(id: UUID? = nil, text: String, visible: Set<EBRole>, pinned: Bool) {
        let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines); guard !trimmed.isEmpty else { return }
        if let id, let i=archive.sessions[sessionIndex].memories.firstIndex(where:{$0.id==id}) {
            archive.sessions[sessionIndex].memories[i].text=String(trimmed.prefix(2000))
            archive.sessions[sessionIndex].memories[i].visibleTo=visible.union([selected])
            archive.sessions[sessionIndex].memories[i].pinned=pinned
            archive.sessions[sessionIndex].memories[i].modified=Date()
        } else {
            archive.sessions[sessionIndex].memories.append(EBMemory(owner:selected,text:String(trimmed.prefix(2000)),visibleTo:visible.union([selected]),created:Date(),pinned:pinned,modified:Date()))
        }
        archive.sessions[sessionIndex].summaries=[:]
        archive.sessions[sessionIndex].suppressAutomaticMemory=true
        save()
    }
    func removeMemory(_ id: UUID) {
        archive.sessions[sessionIndex].memories.removeAll{$0.id==id}
        archive.sessions[sessionIndex].summaries=[:]; archive.sessions[sessionIndex].suppressAutomaticMemory=true; save()
    }
    func bookmark(_ id: UUID) {
        guard let i=archive.sessions[sessionIndex].messages.firstIndex(where:{$0.id==id}) else { return }
        archive.sessions[sessionIndex].messages[i].bookmarked = !(archive.sessions[sessionIndex].messages[i].bookmarked ?? false)
        archive.sessions[sessionIndex].messages[i].modified=Date(); save()
    }
    func editMessage(_ id: UUID, text: String) {
        guard let i=archive.sessions[sessionIndex].messages.firstIndex(where:{$0.id==id}), !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        suspend(); archive.sessions[sessionIndex].messages[i].chinese=text
        archive.sessions[sessionIndex].messages[i].speechSegments=nil; archive.sessions[sessionIndex].messages[i].japanese=nil; archive.sessions[sessionIndex].messages[i].audioFile=nil
        archive.sessions[sessionIndex].messages[i].modified=Date(); invalidateDerivedMemory(); save()
    }
    func deleteMessage(_ id: UUID) {
        suspend(); archive.sessions[sessionIndex].messages.removeAll{$0.id==id}; invalidateDerivedMemory(); save()
    }
    private func invalidateDerivedMemory() {
        archive.sessions[sessionIndex].summaries=[:]
        archive.sessions[sessionIndex].memories.removeAll{$0.sourceMessageID != nil}
        archive.sessions[sessionIndex].suppressAutomaticMemory=true
    }
    func branch(at id: UUID) {
        guard let end=session.messages.firstIndex(where:{$0.id==id}) else { return }
        let original=session; suspend()
        var branch=EBSession(owner:selected); branch.title="分支 · " + Date().formatted(date:.abbreviated,time:.shortened)
        branch.branchOf=original.id; branch.created=Date(); branch.scene=original.scene
        branch.messages=original.messages.prefix(end+1).map { value in var m=value; m.id=UUID(); m.sessionID=branch.id; m.audioFile=nil; m.speechSegments=nil; return m }
        branch.suppressAutomaticMemory=true
        archive.sessions.append(branch); archive.selectedSessionID=branch.id; followNewest=true; save()
    }
    func openSession(_ id: UUID) {
        guard let value=archive.sessions.first(where:{$0.id==id}) else { return }
        suspend(); archive.selected=value.owner; archive.selectedSessionID=id; pendingImages=[]; save()
    }
    func addJournal(title: String, text: String, source: UUID? = nil, kind: String = "手动记录") {
        let role=selected
        updateExperience { $0.journal.append(EBJournalEntry(role:role,title:title,text:text,sourceMessageID:source,kind:kind)) }
    }
    func deleteJournal(_ id: UUID) { updateExperience{$0.journal.removeAll{$0.id==id}} }
    func saveLook(title: String) {
        let role=selected, scene=session.scene, art=character(role).art
        updateExperience{$0.looks.append(EBLook(role:role,title:title.isEmpty ? "我的场景" : title,scene:scene,art:art,background:experience.backgrounds?[role.rawValue]))}
    }
    func applyLook(_ look: EBLook) {
        guard look.role==selected else { return }
        var role=character(selected); role.art=look.art; updateCharacter(role); setScene(look.scene)
        updateExperience{$0.activeLooks[selected.rawValue]=look.id;if $0.backgrounds==nil{$0.backgrounds=[:]};$0.backgrounds?[selected.rawValue]=look.background}
    }
    func requestCare(settings: Settings) {
        guard EBCarePolicy.allows(role:selected,options:experience,now:now()), !generating, !audioBusy, !session.doNotDisturb, now().timeIntervalSince(session.messages.last?.created ?? now()) >= 1_200 else { return }
        let role=selected
        updateExperience{$0.careDates[role.rawValue,default:[]].append(now())}
        generate(role:role,entrance:false,settings:settings,extraScene:"用户开启主动关心，当前前台闲暇。结合已知约定自然关心一句，不编造用户正在做的事，不声称监视用户。")
    }
    func requestGuest(_ role: EBRole = .load, settings: Settings) {
        guard selected != role, !loadPresent, !generating else { return }
        invite(role,settings:settings)
    }
    func canRetryReply() -> Bool { !generating && !audioBusy && session.messages.last?.speakerID == nil }
}

