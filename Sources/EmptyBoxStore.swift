import Foundation
import Combine
import AVFoundation

@MainActor
final class EBStore: ObservableObject {
    @Published var archive = EBArchive()
    @Published private(set) var generating = false
    @Published private(set) var loadPresent = false
    @Published private(set) var entering = false
    @Published private(set) var activeMessageID: UUID?
    let playback = EBPlaybackState()
    var mouth: Double { get { playback.opening } set { playback.opening = newValue } }
    static weak var active: EBStore?
    @Published private(set) var guestRole: EBRole?
    @Published private(set) var ready = false
    private var pendingGuest: EBRole?
    @Published var liveChinese = ""
    @Published var metrics: [EBRequestMetric] = []
    @Published var storageProblem: String?
    @Published var pendingImages: [MessageImage] = []
    private var saveTask: Task<Void, Never>?
    private var saveRevision: UInt64 = UInt64(Date().timeIntervalSince1970 * 1_000_000)
    private var hydration: Task<Void, Never>?
    private var pendingSave = false
    @Published private(set) var paused = false
    @Published private(set) var previewState = ""
    @Published private(set) var previewRole: EBRole?
    @Published var problem: String?
    @Published var followNewest = true
    @Published private var nextSpeaker: EBRole?
    private var replySpeaker: EBRole?
    private var generation = UUID()
    private var replyTask: Task<Void, Never>?
    private var audioTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var audioEvents: Set<AnyCancellable> = []
    private var queue: [UUID] = []
    private var processingMessageID: UUID?
    private var waitingEntrance = false
    private var entranceSettings: Settings?
    private var voiceGeneration = UUID()
    private let model: EBModelServing
    private let synth: EBVoiceSynthesizing
    private let player: EBPlaying
    private let file: URL
    let audioFolder: URL
    private var canSave = true
    var now: () -> Date = Date.init
    var random: () -> Double = { Double.random(in: 0..<1) }

    init(player: EBPlaying, model: EBModelServing? = nil, synth: EBVoiceSynthesizing? = nil, file: URL? = nil) {
        self.player = player; self.model = model ?? EBModelService(); self.synth = synth ?? EBVoiceService()
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("EmptyBox", isDirectory: true)
        self.file = file ?? base.appendingPathComponent("sessions-v1.json")
        self.audioFolder = self.file.deletingLastPathComponent().appendingPathComponent("Audio", isDirectory: true)
        if file != nil, FileManager.default.fileExists(atPath: self.file.path) {
            do { archive = try JSONDecoder().decode(EBArchive.self, from: Data(contentsOf: self.file)) }
            catch {
                let backup = self.file.appendingPathExtension("backup")
                if let data = try? Data(contentsOf: backup), let saved = try? JSONDecoder().decode(EBArchive.self, from: data) {
                    archive = saved; problem = "已从备份恢复空盒子会话。"
                } else { canSave = false; problem = "空盒子存档读取失败，已保留原文件；请先导出存档再恢复。" }
            }
        }
        Self.active = self
        if file == nil {
            hydration = Task { [weak self] in
                guard let self else { return }
                do { let value = try await EBArchiveDisk.shared.load(self.file); if !Task.isCancelled { self.archive = value; self.normalizeVoices() } }
                catch { self.canSave = false; self.storageProblem = "空盒子存档读取失败，原文件已保留。" }
                self.hydration = nil; self.ready = true
            }
        }
        if file != nil { ready = true }
        NotificationCenter.default.publisher(for: .ebFlush).sink { [weak self] _ in self?.save() }.store(in: &audioEvents)
        // Existing manually configured providers stay available. Unconfigured roles adopt the requested kit.
        for i in archive.characters.indices {
            if archive.characters[i].voice.kind == .unconfigured || archive.characters[i].voice.provider == .minimax {
                do { archive.characters[i].voice = try EBMiniMax.binding(for: archive.characters[i].id, preserving: archive.characters[i].voice) }
                catch { problem = "固定音色配置读取失败，请重新安装完整资源。" }
            }
        }
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      raw == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor [weak self] in self?.suspend() }
            }.store(in: &audioEvents)
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                Task { @MainActor [weak self] in self?.suspend() }
            }.store(in: &audioEvents)
        for i in archive.sessions.indices {
            for j in archive.sessions[i].messages.indices where [.queued,.translating,.synthesizing,.playing,.paused].contains(archive.sessions[i].messages[j].voiceStatus) {
                archive.sessions[i].messages[j].voiceStatus = .stopped
            }
        }
    }
    var selected: EBRole { archive.selected }
    var session: EBSession { archive.sessions[sessionIndex] }
    var speakingRole: EBRole? { previewRole ?? session.messages.first { $0.id == activeMessageID }?.speakerID }
    var subtitle: EBMessage? { session.messages.first { $0.id == activeMessageID } ?? session.messages.last { $0.speakerID != nil } }
    var nextRole: EBRole { nextSpeaker ?? selected }
    var audioBusy: Bool { audioTask != nil || previewTask != nil || !queue.isEmpty }
    func character(_ role: EBRole) -> EBCharacter { archive.characters.first { $0.id == role }! }
    var sessionIndex: Int { archive.sessions.firstIndex { $0.id == archive.selectedSessionID && $0.owner == selected } ?? archive.sessions.firstIndex { $0.owner == selected }! }
    func normalizeVoices() {
        for i in archive.characters.indices where archive.characters[i].voice.kind == .unconfigured || archive.characters[i].voice.provider == .minimax {
            if let binding = try? EBMiniMax.binding(for: archive.characters[i].id, preserving: archive.characters[i].voice) { archive.characters[i].voice = binding }
        }
        for i in archive.sessions.indices {
            for j in archive.sessions[i].messages.indices where [.queued,.translating,.synthesizing,.playing,.paused].contains(archive.sessions[i].messages[j].voiceStatus) { archive.sessions[i].messages[j].voiceStatus = .stopped }
        }
    }
    func save(debounce: Bool = false) {
        guard canSave else { return }
        saveTask?.cancel(); pendingSave = true
        saveRevision += 1
        let revision = saveRevision
        saveTask = Task { [weak self] in
            guard let self else { return }
            if debounce { try? await Task.sleep(nanoseconds: 450_000_000) }
            guard !Task.isCancelled else { return }
            if let hydration = self.hydration { await hydration.value }
            guard self.canSave, !Task.isCancelled else { return }
            let value = self.archive
            do {
                try await EBArchiveDisk.shared.write(value, to: self.file, revision: revision)
                if self.saveRevision == revision { self.pendingSave = false; self.storageProblem = nil }
            } catch { self.storageProblem = "存档保存失败，请释放空间后重试保存。" }
        }
    }
    func flush() async throws {
        if let hydration { await hydration.value }
        guard canSave else { throw AppError.message("存档无法读取，原文件已保留。") }
        saveTask?.cancel(); saveRevision += 1
        try await EBArchiveDisk.shared.write(archive, to: file, revision: saveRevision)
        pendingSave = false
    }
    func updateCharacter(_ value: EBCharacter) {
        guard let i = archive.characters.firstIndex(where: { $0.id == value.id }) else { return }
        archive.characters[i] = value
        if value.voice.provider == .minimax {
            for j in archive.characters.indices where archive.characters[j].voice.provider == .minimax {
                if let refreshed = try? EBMiniMax.binding(for: archive.characters[j].id, preserving: archive.characters[j].voice) { archive.characters[j].voice = refreshed }
            }
        }
        save()
        if !value.voice.enabled {
            let affected = session.messages.filter { $0.speakerID == value.id }.map(\.id)
            if previewRole == value.id || previewTask != nil || (processingMessageID.map { affected.contains($0) } ?? false) { stopVoice() }
            else {
                let removed = queue.filter { affected.contains($0) }; queue.removeAll { affected.contains($0) }
                for id in removed { changeMessage(id) { $0.voiceStatus = .disabled } }
            }
        }
    }
    func updateOptions(_ value: EBOptions) {
        let disable = archive.options.allowIntrusions && !value.allowIntrusions
        archive.options = value
        if disable { waitingEntrance = false; if entering { generation = UUID(); replyTask?.cancel(); replyTask = nil; generating = false; entering = false } }
        save()
    }
    func setDraft(_ text: String) { archive.sessions[sessionIndex].draft = text; save(debounce: true) }
    func setScene(_ text: String) { archive.sessions[sessionIndex].scene = text; save(debounce: true) }
    func setScroll(_ id: UUID) { archive.sessions[sessionIndex].lastVisibleID = id }
    func setDND(_ value: Bool) {
        archive.sessions[sessionIndex].doNotDisturb = value
        if value { waitingEntrance = false; if entering { generation = UUID(); replyTask?.cancel(); replyTask = nil; generating = false; entering = false } }
        save()
    }
    func select(_ role: EBRole) {
        guard ready, role != selected else { return }
        suspend(); pendingImages = []; archive.selectedSessionID = nil; archive.selected = role; followNewest = false; save()
    }
    func suspend() {
        generation = UUID(); replyTask?.cancel(); replyTask = nil; generating = false; entering = false
        waitingEntrance = false; stopVoice(); nextSpeaker = nil; liveChinese = ""
        if loadPresent { archive.options.nextIntrusionAt = now().addingTimeInterval(archive.options.frequency.cooldown) }
        loadPresent = false; guestRole = nil; save()
    }
    func context(for role: EBRole, entrance: Bool = false) -> EBContext {
        let current = session
        var memories = current.memories.filter { $0.owner == role || $0.visibleTo.contains(role) }.sorted { ($0.pinned == true ? 1:0) < ($1.pinned == true ? 1:0) }.map(\.text)
        if archive.options.crossSessionMemory {
            memories += archive.sessions.filter { $0.id != current.id }.flatMap { $0.memories.map(\.text) + $0.summaries.values.map(\.text) }
        }
        return EBContext(character: character(role), sessionID: current.id, scene: current.scene + (entrance ? "；你刚入场，眼前用户正在和" + character(selected).displayName + "交谈，听不到此前私聊。" : ""),
            messages: current.visible(to: role), memories: Array(memories.suffix(30)), summary: current.suppressAutomaticMemory == true ? "" : current.summaries[role.rawValue]?.text ?? "", entrance: entrance, suppressMemory: current.suppressAutomaticMemory == true)
    }
    func send(settings: Settings) {
        let text = session.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!text.isEmpty || !pendingImages.isEmpty), !generating, !entering, hydration == nil else { return }
        // Sending a new turn explicitly cancels an earlier preview, translation, synthesis or playback.
        waitingEntrance = false; stopVoice()
        let role = nextRole; nextSpeaker = nil
        var audience: Set<EBRole> = [selected]
        if loadPresent { audience.insert(guestRole ?? .load) }
        archive.sessions[sessionIndex].messages.append(EBMessage(sessionID: session.id, speakerID: nil, chinese: text.isEmpty ? "请看看这张图片。" : text, audience: audience, images: pendingImages.isEmpty ? nil : pendingImages))
        pendingImages = []
        archive.sessions[sessionIndex].draft = ""
        archive.sessions[sessionIndex].tendency.observe(text)
        followNewest = true; save()
        generate(role: role, entrance: false, settings: settings)
    }
    func retryReply(settings: Settings) {
        guard !generating, !audioBusy, session.messages.last?.speakerID == nil else { return }
        generate(role: nextRole, entrance: false, settings: settings)
    }
    func generate(role: EBRole, entrance: Bool, settings: Settings, extraScene: String = "", invited: Bool = false) {
        let token = generation, sid = session.id
        var ctx = context(for: role, entrance: entrance); ctx.scene += extraScene; ctx.useStreaming = experience.useStreaming ?? true
        generating = true; entering = entrance; replySpeaker = role; problem = nil; liveChinese = ""
        let started = Date()
        replyTask = Task { [weak self] in
            guard let self else { return }
            do {
                let reply: EBReply
                if let streaming = self.model as? EBStreamingModelServing {
                    reply = try await streaming.streamReply(ctx, settings: settings) { [weak self] text in
                        guard let self, self.generation == token, self.session.id == sid else { return }
                        self.liveChinese = text
                    }
                } else { reply = try await self.model.reply(ctx, settings: settings) }
                self.recordMetric("中文回复", start: started, success: true)
                try Task.checkCancellation()
                guard self.generation == token, self.session.id == sid else { return }
                if entrance {
                    guard invited || (self.archive.options.allowIntrusions && !self.session.doNotDisturb), !self.loadPresent else { return }
                    self.loadPresent = true; self.guestRole = role
                    self.archive.options.nextIntrusionAt = self.now().addingTimeInterval(self.archive.options.frequency.cooldown)
                    self.archive.sessions[self.sessionIndex].tendency = EBIntrusionState()
                }
                var audience: Set<EBRole> = [self.selected]
                if self.loadPresent { audience.insert(self.guestRole ?? .load) }
                let character = self.character(role)
                let status: EBVoiceStatus = !character.voice.enabled ? .disabled : (character.voice.ready ? .queued : .unconfigured)
                var message = EBMessage(sessionID: sid, speakerID: role, chinese: reply.chinese, audience: audience, interjection: entrance, emotion: reply.emotion ?? "normal", voiceStatus: status)
                message.voiceBinding = character.voice; message.personaPrompt = ctx.character.prompt
                message.suggestions = reply.suggestions?.map { String($0.prefix(14)) }.filter { !$0.isEmpty }.prefix(3).map { $0 }
                self.archive.sessions[self.sessionIndex].messages.append(message)
                if !ctx.suppressMemory, let memory = reply.memory, !memory.isEmpty { self.archive.sessions[self.sessionIndex].memories.append(EBMemory(owner: role, text: String(memory.prefix(1000)), visibleTo: [role], sourceMessageID: message.id, created: Date())) }
                if !ctx.suppressMemory, let summary = reply.summary, !summary.isEmpty { self.archive.sessions[self.sessionIndex].summaries[role.rawValue] = EBSummary(text: String(summary.prefix(4000)), throughMessageID: message.id) }
                self.followNewest = true; self.save()
                if status == .queued { self.queue.append(message.id); self.drain(settings: settings) }
                if !entrance { self.considerIntrusion(settings: settings) }
            } catch is CancellationError {} catch {
                if self.generation == token { self.problem = entrance ? "Load 插话生成失败，可稍后重试。" : "回复失败，已保留消息。\(self.safeError(error))" }
            }
            if self.generation == token { self.generating = false; self.liveChinese = ""; self.entering = false; self.replySpeaker = nil; self.replyTask = nil; self.startEntranceIfReady() }
        }
    }
    private func considerIntrusion(settings: Settings, force: Bool = false) {
        var tendency = session.tendency
        let trigger = tendency.decide(owner: selected, present: loadPresent || entering || waitingEntrance, options: archive.options, dnd: session.doNotDisturb, now: now(), random: random, force: force)
        archive.sessions[sessionIndex].tendency = tendency
        if trigger { waitingEntrance = true; pendingGuest = nil; entranceSettings = settings }
        save(); startEntranceIfReady()
    }
    #if DEBUG
    func forceIntrusion(settings: Settings) { considerIntrusion(settings: settings, force: true) }
    #endif
    func invite(_ role: EBRole, settings: Settings) {
        guard role != selected, !loadPresent, !generating else { return }
        waitingEntrance = true; pendingGuest = role; entranceSettings = settings; startEntranceIfReady()
    }
    private func startEntranceIfReady() {
        guard waitingEntrance, !generating, !audioBusy, let settings = entranceSettings else { return }
        let invited = pendingGuest; pendingGuest = nil; waitingEntrance = false
        guard !loadPresent else { return }
        if let invited { generate(role:invited,entrance:true,settings:settings,invited:true); return }
        guard archive.options.allowIntrusions, !session.doNotDisturb, selected != .load, now() >= archive.options.nextIntrusionAt else { return }
        generate(role:.load,entrance:true,settings:settings)
    }
    func respondToLoad() { if loadPresent { nextSpeaker = guestRole ?? .load } }
    func continueOwner() { nextSpeaker = selected }
    func dismissLoad() {
        guard loadPresent else { return }
        if generating, replySpeaker == guestRole {
            generation = UUID(); replyTask?.cancel(); replyTask = nil; generating = false; entering = false; replySpeaker = nil
        }
        if let id = processingMessageID, session.messages.first(where: { $0.id == id })?.speakerID == guestRole { stopVoice() }
        let removed = queue.filter { id in session.messages.first { $0.id == id }?.speakerID == guestRole }
        queue.removeAll { removed.contains($0) }
        for id in removed { changeMessage(id) { $0.voiceStatus = .stopped } }
        loadPresent = false; guestRole = nil; nextSpeaker = selected; waitingEntrance = false
        archive.options.nextIntrusionAt = now().addingTimeInterval(archive.options.frequency.cooldown); save()
    }
    private func changeMessage(_ id: UUID, _ edit: (inout EBMessage) -> Void) {
        guard let i = archive.sessions[sessionIndex].messages.firstIndex(where: { $0.id == id }) else { return }
        edit(&archive.sessions[sessionIndex].messages[i]); save()
    }
    func replay(_ id: UUID, settings: Settings) {
        guard let message = session.messages.first(where: { $0.id == id }), let role = message.speakerID else { return }
        guard role == selected || (role == guestRole && loadPresent) else { problem = "该角色已离场，请在该角色在场时重播。"; return }
        let binding = character(role).voice
        guard binding.enabled else { problem = "该角色配音已关闭。"; return }
        guard binding.ready else { problem = "原声未配置。"; return }
        guard !queue.contains(id), processingMessageID != id else { return }
        // A retry always uses an explicit per-message snapshot; a changed binding invalidates cached audio.
        changeMessage(id) { value in
            if value.voiceBinding != binding { value.audioFile = nil; value.timeline = nil; value.speechSegments = nil; value.japanese = nil }
            value.voiceBinding = binding; value.voiceStatus = .queued; value.voiceError = nil
        }
        queue.append(id); drain(settings: settings)
    }
    private func drain(settings: Settings) {
        guard audioTask == nil, !queue.isEmpty else { return }
        let token = generation, audioToken = voiceGeneration
        audioTask = Task { [weak self] in
            guard let self else { return }
            while !self.queue.isEmpty, self.generation == token, self.voiceGeneration == audioToken, !Task.isCancelled {
                let id = self.queue.removeFirst()
                guard let message = self.session.messages.first(where: { $0.id == id }), let role = message.speakerID,
                      let binding = message.voiceBinding, binding.ready, self.character(role).voice.enabled else { continue }
                self.processingMessageID = id
                do {
                    var segments = message.speechSegments ?? EBSentenceSplitter.split(message.chinese).map { EBSpeechSegment(chinese:$0) }
                    if segments.count == 1 {
                        segments[0].japanese = segments[0].japanese ?? message.japanese
                        segments[0].audioFile = segments[0].audioFile ?? message.audioFile
                        segments[0].timeline = segments[0].timeline ?? message.timeline
                    }
                    for i in segments.indices {
                        try Task.checkCancellation()
                        guard self.generation==token,self.voiceGeneration==audioToken,self.character(role).voice.enabled else {return}
                        var segment=segments[i]
                        let audio:Data
                        if let cached=segment.audioFile,let data=await self.cachedAudio(cached){audio=data}
                        else {
                            if binding.spokenLanguage == .japanese && segment.japanese==nil {
                                let spoken=try EBMiniMax.dialogue(segment.chinese,names:[self.character(role).displayName])
                                if !EBMiniMax.shouldTranslate(spoken){segment.japanese=spoken}
                                else {
                                    self.changeMessage(id){$0.voiceStatus = .translating}
                                    let start=Date()
                                    segment.japanese=try await self.model.translate(spoken,character:self.character(role),persona:message.personaPrompt ?? self.character(role).prompt,emotion:message.emotion,glossary:self.archive.options.glossary,settings:settings)
                                    try Task.checkCancellation();guard self.generation==token,self.voiceGeneration==audioToken else{return}
                                    self.recordMetric("日语翻译",start:start,success:true)
                                }
                                segments[i]=segment
                                self.changeMessage(id){$0.speechSegments=segments;if segments.count==1{$0.japanese=segment.japanese}}
                            }
                            self.changeMessage(id){$0.voiceStatus = .synthesizing}
                            let start=Date()
                            let speech=try await self.synth.synthesize(binding.spokenLanguage == .chinese ? try EBMiniMax.dialogue(segment.chinese,names:[self.character(role).displayName]) : segment.japanese!,binding:binding,speaker:role,emotion:message.emotion)
                            try Task.checkCancellation();guard self.generation==token,self.voiceGeneration==audioToken else{return}
                            self.recordMetric("语音合成",start:start,success:true)
                            audio=speech.audio;segment.timeline=speech.timeline
                            let filename=id.uuidString+"-"+segment.id.uuidString+(binding.provider == .minimax ? ".mp3":".wav")
                            try await self.persistAudio(audio,filename:filename)
                            try Task.checkCancellation();guard self.generation==token,self.voiceGeneration==audioToken else{return}
                            segment.audioFile=filename;segments[i]=segment
                            self.changeMessage(id){$0.speechSegments=segments;if segments.count==1{$0.audioFile=filename;$0.timeline=segment.timeline}}
                        }
                        try Task.checkCancellation();guard self.generation==token,self.voiceGeneration==audioToken else{return}
                        guard self.character(role).voice.enabled,role==self.selected || (self.loadPresent && self.guestRole==role) else{break}
                        self.activeMessageID=id;self.mouth=0
                        EBMusic.shared.pauseForVoice();try self.player.play(audio)
                        self.changeMessage(id){$0.voiceStatus = .playing}
                        while self.player.isPlaying,!Task.isCancelled {
                            let at=self.player.currentTime
                            if self.player.isPaused{self.mouth=0}
                            else if let cues=segment.timeline,!cues.isEmpty{self.mouth=cues.last(where:{$0.time<=at}).map{min(1,max(0,$0.opening))} ?? 0}
                            else{self.mouth=self.player.opening}
                            try await Task.sleep(nanoseconds:33_333_333)
                        }
                        try Task.checkCancellation();self.mouth=0
                    }
                    self.activeMessageID=nil;self.paused=false
                    self.changeMessage(id){$0.voiceStatus = .complete};EBMusic.shared.resumeAfterVoice()
                } catch is CancellationError { return } catch {
                    guard self.generation == token, self.voiceGeneration == audioToken else { return }
                    self.player.stop(); EBMusic.shared.resumeAfterVoice(); self.mouth = 0; self.activeMessageID = nil
                    self.changeMessage(id) { $0.voiceStatus = .failed; $0.voiceError = EBMiniMax.safeFailure(error) }
                }
            }
            if self.generation == token, self.voiceGeneration == audioToken { self.processingMessageID = nil; self.audioTask = nil; self.startEntranceIfReady() }
        }
    }
    func preview(_ role: EBRole) {
        waitingEntrance = false; stopVoice()
        let binding = character(role).voice
        guard binding.enabled else { previewState = "配音已关闭，未发送请求。"; return }
        guard binding.ready else { previewState = "请先选择音色并保存。"; return }
        previewState = "正在合成当前人物试听…"
        let token = voiceGeneration
        previewTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.voiceGeneration == token { self.previewTask = nil; self.previewRole = nil; self.mouth = 0; EBMusic.shared.resumeAfterVoice() } }
            do {
                let speech = try await self.synth.synthesize(binding.spokenLanguage == .chinese ? "你好，我是" + self.character(role).displayName + "。很高兴见到你。" : EBMiniMax.previewText, binding: binding, speaker: role, emotion: "normal")
                try Task.checkCancellation()
                guard self.voiceGeneration == token, self.character(role).voice.enabled else { return }
                EBMusic.shared.pauseForVoice(); try self.player.play(speech.audio); self.previewRole = role; self.previewState = "正在播放" + binding.spokenLanguage.title + "试听"
                while self.player.isPlaying {
                    try Task.checkCancellation(); self.mouth = self.player.isPaused ? 0 : self.player.opening
                    try await Task.sleep(nanoseconds: 33_333_333)
                }
                self.previewState = "试听结束"
            } catch is CancellationError { } catch {
                guard self.voiceGeneration == token else { return }
                self.player.stop(); self.previewState = EBMiniMax.safeFailure(error)
            }
        }
    }
    func togglePause() {
        guard let id = activeMessageID else { return }
        if paused { player.resume(); paused = false; changeMessage(id) { $0.voiceStatus = .playing } }
        else { player.pause(); paused = true; mouth = 0; changeMessage(id) { $0.voiceStatus = .paused } }
    }
    func stopVoice() {
        voiceGeneration = UUID(); audioTask?.cancel(); audioTask = nil
        previewTask?.cancel(); previewTask = nil; previewRole = nil
        if !previewState.isEmpty { previewState = "已停止" }
        player.stop(); EBMusic.shared.resumeAfterVoice(); mouth = 0; paused = false
        let stopped = queue + (processingMessageID.map { [$0] } ?? [])
        queue.removeAll(); activeMessageID = nil; processingMessageID = nil
        for id in stopped { changeMessage(id) { $0.voiceStatus = .stopped } }
        startEntranceIfReady()
    }
    private func safeError(_ error: Error) -> String {
        // Upstream response bodies may contain credentials; surface a local category only.
        if error is URLError { return "请检查网络后重试。" }
        return "请检查原 App 的模型配置后重试。"
    }
}
