import SwiftUI
import UIKit

@main
@MainActor
struct PocketCompanionApp: App {
    @UIApplicationDelegateAdaptor(PocketOrientationDelegate.self) private var orientationDelegate
    init() {
        // Install startup tracking before chat, audio or room state is constructed.
        LaunchGuard.start()
        LaunchGuard.mark("App 初始化")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--reset-theme") {
            UserDefaults.standard.set(AppTheme.day.rawValue, forKey: "appearanceTheme")
        }
        #endif
    }

    var body: some Scene {
        WindowGroup { StartupRoot() }
    }
}

@MainActor final class PocketOrientationDelegate: NSObject, UIApplicationDelegate {
    static var allowed: UIInterfaceOrientationMask = .portrait
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.allowed }
}

/// Commit a small first scene before resolving the larger room's generic metadata.
@MainActor
private final class StartupSession: ObservableObject {
    @Published private(set) var content: AnyView?
    private var scheduled = false

    func prepare() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            LaunchGuard.mark("首帧后初始化聊天与语音")
            let chat = ChatStore()
            let voice = Voice()
            self.content = AnyView(CompanionContent(chat: chat, voice: voice))
        }
    }
}

@MainActor
private struct StartupRoot: View {
    @StateObject private var session = StartupSession()

    var body: some View {
        Group {
            if let content = session.content {
                content
            } else {
                VStack(spacing: 16) {
                    Text("伴屿").font(.system(size: 32, weight: .semibold))
                    ProgressView()
                    Text("正在打开…").font(.subheadline)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundColor(.white)
                .background(Color(red: 0.04, green: 0.07, blue: 0.15).ignoresSafeArea())
                .accessibilityIdentifier("startup-screen")
                .onAppear { session.prepare() }
            }
        }
    }
}

@MainActor
private struct CompanionContent: View {
    @ObservedObject var chat: ChatStore
    @ObservedObject var voice: Voice

    private var screen: AnyView {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--triad-stage-smoke") {
            return AnyView(TriadScreen(chat: chat, voice: voice, onExit: { }, onVoiceSettings: { }))
        }
        if ProcessInfo.processInfo.arguments.contains("--emptybox-ui-smoke") || ProcessInfo.processInfo.arguments.contains("--emptybox-flow-smoke") {
            return AnyView(EmptyBoxScreen(chat: chat, voice: voice))
        }
        if ProcessInfo.processInfo.arguments.contains("--sample-picker-smoke") {
            return AnyView(SettingsScreen(chat: chat, voice: voice))
        }
        #endif
        return AnyView(ChatScreen(chat: chat, voice: voice))
    }

    var body: some View {
        AnyView(SplashHost(chat: chat) { screen }.modifier(CompanionThemeScope()))
    }
}

@MainActor
final class ChatStore: ObservableObject {
    private var embeddedStore: EBStore?
    func emptyBoxStore(voice: Voice) -> EBStore {
        if let embeddedStore { return embeddedStore }
        let store = EBStore(player: EBPlayer(voice))
        embeddedStore = store
        return store
    }
    @Published private(set) var companion: Companion
    @Published private(set) var conversations: [String: Conversation]
    @Published private(set) var personas: [String: Persona]
    @Published private(set) var avatarModels: Set<Companion>
    @Published private(set) var voiceSampleIDs: [String: String]
    @Published private(set) var albums: [String: [MessageImage]]
    @Published var settings: Settings { didSet { persist(settings, key: "settings") } }
    @Published private(set) var pending = false
    @Published private(set) var expression = ""
    @Published private(set) var activity = ""
    @Published private(set) var replyPreview = ""
    @Published var error: String?
    @Published private(set) var syncing = false
    /// Increments whenever she greets you on her own, so the stage can wave.
    @Published private(set) var greetingToken = 0
    /// Voice-only turn (touch reactions): she speaks, but the room shows no caption bubble.
    @Published private(set) var quietTurn = false
    /// The opening animation is on screen: she waits with greetings, idle chat and the first sticker shoot.
    @Published private(set) var splashing = Splash.shouldShow

    func finishSplash() { splashing = false }
    /// Saved personalities; the ticked one is copied into the role's persona and used by every reply.
    @Published private(set) var presets: [PersonaPreset] = []
    @Published private(set) var activePresetIDs: [String: UUID] = [:]
    private var task: Task<Void, Never>?
    private var speech: SpeechPipeline?
    private var expressionTask: Task<Void, Never>?
    private var requestID: UUID?
    private var syncArchive = SyncArchive()
    private let syncDevice: String
    private var syncSeenKeys: Set<String>
    private var initialConversations: [String: Conversation] = [:]
    private var lastTouchAt = Date.distantPast

    init() {
        LaunchGuard.mark("读取聊天数据…")
        let defaults = UserDefaults.standard
        syncDevice = defaults.string(forKey: "syncDeviceID").flatMap { UUID(uuidString: $0)?.uuidString } ?? UUID().uuidString
        defaults.set(syncDevice, forKey: "syncDeviceID")
        syncArchive = Self.restore(SyncArchive.self, key: "syncArchive") ?? SyncArchive()
        syncSeenKeys = Set(defaults.stringArray(forKey: "syncSeenKeys") ?? [])
        companion = defaults.string(forKey: "companion").flatMap(Companion.init(rawValue:)) ?? .deepseekChan
        var restoredConversations = Self.restore([String: Conversation].self, key: "conversations") ?? [:]
        var removedOldTouchPrompts = false
        for key in Array(restoredConversations.keys) {
            guard var thread = restoredConversations[key] else { continue }
            let oldCount = thread.messages.count
            thread.messages.removeAll { $0.role == .user && Self.isLegacyTouchPrompt($0.text) }
            if thread.messages.count != oldCount {
                removedOldTouchPrompts = true
                restoredConversations[key] = thread
            }
        }
        conversations = restoredConversations
        if removedOldTouchPrompts, let data = try? JSONEncoder().encode(restoredConversations) {
            defaults.set(data, forKey: "conversations")
        }
        personas = Self.restore([String: Persona].self, key: "personas") ?? [:]
        avatarModels = Set((defaults.stringArray(forKey: "avatarModels") ?? []).map(Companion.init(rawValue:))
            .filter { ModelLibrary.modelFile(for: $0) != nil })
        voiceSampleIDs = Self.restore([String: String].self, key: "voiceSampleIDs") ?? [:]
        albums = Self.restore([String: [MessageImage]].self, key: "roleAlbums") ?? [:]
        settings = Self.restore(Settings.self, key: "settings") ?? Settings()
        if Companion.legacyCases.contains(companion) || (!Companion.allCases.contains(companion) && personas[companion.id] == nil) {
            companion = .deepseekChan
            defaults.set(companion.id, forKey: "companion")
        }
        if let saved = Self.restore([PersonaPreset].self, key: "personaPresets"), !saved.isEmpty {
            presets = saved
            activePresetIDs = Self.restore([String: UUID].self, key: "activePersonaPresets") ?? [:]
        } else {
            migratePresets()
        }
        LaunchGuard.mark("聊天数据读取完成：\(conversations.values.reduce(0) { $0 + $1.messages.count }) 条消息，\(presets.count) 套人设")
    }

    // MARK: - Persona presets

    /// First launch of the preset library: keep whatever the user already wrote and make it the active one.
    private func migratePresets() {
        let role = Companion.deepseekChan
        let builtin = Persona(for: role)
        var list = [PersonaPreset(title: "默认 · 元气本鱼", profile: builtin.profile, name: builtin.name, greeting: builtin.greeting)]
        var active = list[0].id
        if let saved = personas[role.id], saved.profile != builtin.profile {
            let mine = PersonaPreset(title: "我的设定", profile: saved.profile, name: saved.name, greeting: saved.greeting)
            list.append(mine)
            active = mine.id
        }
        for (key, value) in personas.sorted(by: { $0.key < $1.key }) where key.hasPrefix("custom-") {
            list.append(PersonaPreset(title: String(value.name.prefix(30)), profile: value.profile, name: value.name, greeting: value.greeting))
        }
        presets = list
        activePresetIDs = [role.id: active]
        persist(list, key: "personaPresets")
        persist(activePresetIDs, key: "activePersonaPresets")
    }

    func activePreset(for role: Companion) -> PersonaPreset? {
        guard let id = activePresetIDs[role.id] else { return nil }
        return presets.first { $0.id == id }
    }

    func isActive(_ id: UUID, for role: Companion) -> Bool { activePresetIDs[role.id] == id }

    /// Copies a preset into the role's persona. Chat history and memories are kept.
    func activatePreset(_ id: UUID, for role: Companion) throws {
        guard let preset = presets.first(where: { $0.id == id }) else { throw AppError.message("这套人设已不存在。") }
        guard !pending else { throw AppError.message("请等她说完这句，再切换人设。") }
        var value = persona(for: role)
        value.name = preset.name
        value.profile = preset.profile
        value.greeting = preset.greeting.isEmpty ? Persona(for: role).greeting : preset.greeting
        try savePersona(value, for: role)
        var active = activePresetIDs
        active[role.id] = id
        activePresetIDs = active
        persist(active, key: "activePersonaPresets")
    }

    @discardableResult
    func savePreset(_ preset: PersonaPreset, activateFor role: Companion?) throws -> PersonaPreset {
        let checked = try preset.validated()
        var targets = activePresetIDs.filter { $0.value == checked.id }.map { Companion(rawValue: $0.key) }
        if let role, !targets.contains(role) { targets.append(role) }
        guard targets.isEmpty || !pending else { throw AppError.message("请等她说完这句，再保存正在使用的人设。") }
        var list = presets
        if let index = list.firstIndex(where: { $0.id == checked.id }) { list[index] = checked } else { list.append(checked) }
        presets = list
        persist(list, key: "personaPresets")
        for target in targets { try activatePreset(checked.id, for: target) }
        return checked
    }

    func deletePreset(_ id: UUID) throws {
        guard presets.count > 1 else { throw AppError.message("至少要保留一套人设。") }
        let affected = activePresetIDs.filter { $0.value == id }.map(\.key)
        guard affected.isEmpty || !pending else { throw AppError.message("请等她说完这句，再删除正在使用的人设。") }
        presets.removeAll { $0.id == id }
        persist(presets, key: "personaPresets")
        var active = activePresetIDs
        for key in affected { active[key] = nil }
        activePresetIDs = active
        persist(active, key: "activePersonaPresets")
        if let fallback = presets.first {
            for key in affected { try activatePreset(fallback.id, for: Companion(rawValue: key)) }
        }
    }

    var roles: [Companion] {
        Companion.allCases + personas.keys.filter { $0.hasPrefix("custom-") }.map { Companion(rawValue: $0) }
            .sorted { $0.id < $1.id }
    }

    func persona(for role: Companion) -> Persona { personas[role.id] ?? Persona(for: role) }
    func name(_ role: Companion) -> String { persona(for: role).name }
    // Custom personas all share 大肥鱼's Live2D look (persona = name/personality only, not appearance).
    // The three Empty Box characters are the one exception: they keep their own illustrated portrait.
    func appearance(for role: Companion) -> Companion { role.embeddedRole != nil ? role : .deepseekChan }
    func avatarModelID(for role: Companion) -> String? { avatarModels.contains(role) ? role.id : nil }

    func selectedVoice(for role: Companion) -> VoiceSamples.Item? {
        let items = VoiceSamples.list(role)
        if let id = voiceSampleIDs[role.id], let selected = items.first(where: { $0.id == id }) { return selected }
        return items.first
    }

    // MARK: - Voice provider (MiMo / 火山引擎 / Breeze Blue)

    var voiceProvider: VoiceProvider { settings.voiceProvider ?? .mimo }

    /// The chosen provider has an API key saved.
    var voiceReady: Bool { !Secrets.read(voiceProvider.keyName).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Older, simpler playback: synthesize the whole reply, then play it as one file (no streaming engine).
    /// Always on in safe mode; can be switched on in settings for phones where streaming playback misbehaves.
    var compatAudio: Bool { LaunchGuard.safeMode || settings.compatAudio == true }

    private func cloudKey(_ provider: VoiceProvider, _ role: Companion) -> String { provider.rawValue + ":" + role.id }

    func cloudVoiceID(for role: Companion, provider: VoiceProvider) -> String {
        if let id = settings.cloudVoiceIDs?[cloudKey(provider, role)], !id.isEmpty { return id }
        switch provider {
        case .volcano: return VolcanoTTS.defaultVoice
        case .breeze: return UserDefaults.standard.string(forKey: "breezeDefaultVoice") ?? ""
        case .mimo: return ""
        }
    }

    func selectCloudVoice(_ id: String, name: String? = nil, provider: VoiceProvider, for role: Companion) {
        var map = settings.cloudVoiceIDs ?? [:]
        map[cloudKey(provider, role)] = id
        settings.cloudVoiceIDs = map
        if let name { CloudVoiceStore.rememberName(name, for: id, provider: provider) }
    }

    func cloudTarget(for role: Companion, provider: VoiceProvider) -> CloudTarget {
        let id = cloudVoiceID(for: role, provider: provider)
        return CloudTarget(provider: provider, voiceID: id, clone: CloudVoiceStore.isClone(id, provider: provider))
    }

    func voiceLabel(for role: Companion) -> String {
        let provider = voiceProvider
        if provider == .mimo {
            return settings.cloneRoles.contains(role) ? (selectedVoice(for: role)?.name ?? "克隆音色") : "默认音色"
        }
        let id = cloudVoiceID(for: role, provider: provider)
        if id.isEmpty { return "热门音色" }
        return CloudVoiceStore.name(for: id, provider: provider) ?? id
    }

    /// Builds the speech pipeline for the chosen provider and voice.
    func makeSpeech(voice: Voice, role: Companion, emotion: String? = nil) throws -> SpeechPipeline {
        let provider = voiceProvider
        if provider == .mimo {
            let cloning = settings.cloneRoles.contains(role)
            let sample = cloning ? selectedVoice(for: role).map { VoiceSamples.file($0, for: role) } : nil
            if cloning, sample == nil { throw AppError.message("克隆声音样本已丢失，请在设置中重新选择或关闭克隆音色。") }
            return SpeechPipeline(voice: voice, role: appearance(for: role), sample: sample, emotion: emotion, compat: compatAudio)
        }
        return SpeechPipeline(voice: voice, role: appearance(for: role), sample: nil, emotion: emotion,
                              cloud: cloudTarget(for: role, provider: provider), compat: compatAudio)
    }

    func selectVoice(_ item: VoiceSamples.Item?, for role: Companion) {
        var values = voiceSampleIDs
        values[role.id] = item?.id
        voiceSampleIDs = values
        persist(values, key: "voiceSampleIDs")
        if item == nil { settings.cloneRoles.remove(role) }
        if let embedded = role.embeddedRole, let store = embeddedStore, store.ready {
            var character = store.character(embedded)
            if character.voice.provider == .mimo {
                character.voice.voiceID = item?.id ?? "default"
                store.stopVoice(); store.updateCharacter(character)
            }
        }
    }

    func installAvatar(_ source: URL, for role: Companion) async throws {
        _ = try await Task.detached(priority: .userInitiated) { try ModelLibrary.install(source, for: role) }.value
        var updated = avatarModels; updated.insert(role)
        UserDefaults.standard.set(updated.map(\.rawValue).sorted(), forKey: "avatarModels")
        avatarModels = updated
    }

    func removeAvatar(for role: Companion) throws {
        try ModelLibrary.remove(role)
        var updated = avatarModels; updated.remove(role)
        UserDefaults.standard.set(updated.map(\.rawValue).sorted(), forKey: "avatarModels")
        avatarModels = updated
    }

    func synchronize(password: String) async throws {
        guard !syncing, !pending else { throw AppError.message("请等当前操作完成后再同步。") }
        guard password.count >= 8 else { throw AppError.message("同步口令至少 8 个字符。") }
        syncing = true
        defer { syncing = false }
        let device = syncDevice
        var snapshot = syncArchive
        try snapshot.capture(personas: personas, conversations: conversations, device: device, previouslySeen: syncSeenKeys)
        snapshot.emptyBox = try await EBSyncBridge.prepare(device:device)
        let outgoing = snapshot
        let received = try await Task.detached(priority: .userInitiated) {
            try FolderSync.exchange(outgoing, password: password, device: device)
        }.value
        // Reconcile edits made while Files was downloading the other device's archive.
        try snapshot.capture(personas: personas, conversations: conversations, device: device,
                             previouslySeen: syncSeenKeys)
        try snapshot.merge(received)
        if let eb=snapshot.emptyBox { try await EBSyncBridge.apply(eb,device:device) }
        var local = try snapshot.materialized()
        for (key, previous) in conversations {
            guard var merged = local.conversations[key] else { continue }
            merged.affinity = previous.affinity
            merged.lastProactiveAt = previous.lastProactiveAt
            merged.proactiveDayCount = previous.proactiveDayCount
            merged.summary = previous.summary
            local.conversations[key] = merged
        }
        conversationWrite?.cancel()
        conversationWrite = nil
        let encoder = JSONEncoder()
        let profileData = try encoder.encode(local.personas)
        let conversationData = try encoder.encode(local.conversations)
        let archiveData = try encoder.encode(snapshot)
        let defaults = UserDefaults.standard
        defaults.set(profileData, forKey: "personas")
        defaults.set(conversationData, forKey: "conversations")
        defaults.set(archiveData, forKey: "syncArchive")
        let seen = Set(snapshot.records.keys)
        defaults.set(Array(seen).sorted(), forKey: "syncSeenKeys")
        syncSeenKeys = seen
        syncArchive = snapshot
        personas = local.personas
        conversations = local.conversations
    }

    @discardableResult
    func savePersona(_ value: Persona, for existing: Companion?) throws -> Companion {
        guard !pending else { throw AppError.message("请等当前回复结束，或先停止回复。") }
        let role = existing ?? Companion(rawValue: "custom-" + UUID().uuidString.lowercased())
        let previous = persona(for: role)
        let checked = try value.validated(for: role)
        var updated = personas
        updated[role.id] = checked
        let data = try JSONEncoder().encode(updated)
        UserDefaults.standard.set(data, forKey: "personas")
        personas = updated
        if previous != checked { DSHBridge.setSession(nil, for: role) }
        // If this is still a fresh thread, replace the old default greeting so
        // the first model request immediately reflects the saved persona.
        if var thread = conversations[role.id], thread.messages.count == 1,
           thread.messages[0].role == .assistant, thread.messages[0].text == previous.greeting {
            thread.messages[0] = Message(id: thread.messages[0].id, role: .assistant, text: checked.greeting)
            save(thread, for: role)
        }
        return role
    }

    func resetPersona(for role: Companion) throws {
        guard Companion.allCases.contains(role), !pending else {
            throw AppError.message("请先停止回复，再恢复内置角色人设。")
        }
        var updated = personas
        updated.removeValue(forKey: role.id)
        UserDefaults.standard.set(try JSONEncoder().encode(updated), forKey: "personas")
        personas = updated
        DSHBridge.setSession(nil, for: role)
    }

    func putMemory(id: UUID? = nil, text: String, for role: Companion) throws {
        var current = conversation(for: role)
        try current.putMemory(id: id, text: text)
        var updated = conversations
        updated[role.id] = current
        conversationWrite?.cancel()
        conversationWrite = nil
        UserDefaults.standard.set(try JSONEncoder().encode(updated), forKey: "conversations")
        conversations = updated
    }

    func conversation(for role: Companion) -> Conversation {
        if let saved = conversations[role.id] { return saved }
        let greeting = persona(for: role).greeting
        if let initial = initialConversations[role.id], initial.messages.first?.text == greeting { return initial }
        // Synthesizing a fresh UUID on every read makes SwiftUI onChange fire on every redraw.
        let initial = Conversation(messages: [Message(role: .assistant, text: greeting)])
        initialConversations[role.id] = initial
        return initial
    }

    func choose(_ role: Companion, voice: Voice) {
        guard role != companion else { return }
        cancel()
        voice.stopPlayback()
        voice.cancelRecording()
        companion = role
        LaunchGuard.mark("切换角色：" + role.id)
        UserDefaults.standard.set(role.id, forKey: "companion")
    }

    func touch(zone: String, voice: Voice) {
        guard Date().timeIntervalSince(lastTouchAt) > 1.25, !pending, !voice.playing, !voice.recording else { return }
        lastTouchAt = Date()
        let prompt: String
        switch zone {
        case "head": prompt = "我轻轻摸了摸你的头。请用 2 句角色对白回应：表达你当下的感受，再补一句有个性的回应或小抱怨；只写对白，不写动作旁白。"
        case "cheek": prompt = "我戳了戳你的脸。请用 2–3 句俏皮又有个性的角色对白回应，可以反过来吐槽我，但只写对白，不写动作旁白。"
        default: prompt = "我碰了碰你。请用 2 句自然回应，不要只说谢谢；可以表达你喜欢或不喜欢，并说明一点理由。"
        }
        // Touch prompts guide the model but are not user messages; only the
        // generated reply should be added to the visible conversation.
        // Spoken only, no caption — unless no voice is set up, then the text is the only way to hear her.
        send(prompt, voice: voice, readAloud: true, recordUserMessage: false, quiet: voiceReady)
    }

    func cancel() {
        requestID = nil
        task?.cancel()
        task = nil
        speech?.cancel()
        speech = nil
        expressionTask?.cancel()
        pending = false
        expression = ""
        activity = ""
        replyPreview = ""
    }

    func album(for role: Companion) -> [MessageImage] { albums[role.id] ?? [] }

    func addAlbumPhotos(_ photos: [MessageImage], for role: Companion) {
        albums[role.id, default: []].append(contentsOf: photos)
        persist(albums, key: "roleAlbums")
    }

    func removeAlbumPhoto(_ photo: MessageImage, for role: Companion) {
        albums[role.id]?.removeAll { $0.id == photo.id }
        // A previously sent image still belongs to the chat history.
        if !conversations.values.contains(where: { $0.messages.contains { $0.images.contains(photo) } }) {
            MediaLibrary.remove(photo)
        }
        persist(albums, key: "roleAlbums")
    }

    func nudge(voice: Voice) {
        guard !splashing else { return }
        let now = Date()
        let role = companion
        guard role.embeddedRole == nil else { return }
        var current = conversation(for: role)
        guard settings.proactive != false, !pending, !voice.playing, !voice.recording, !voice.finalizing,
              !Secrets.read(settings.provider.rawValue).isEmpty, !settings.model.isEmpty,
              current.allowsProactive(at: now) else { return }
        current.markProactive(at: now)
        save(current, for: role)
        send("（系统提示，不是用户说的话）用户已经安静了一会儿，现在是 \(Services.clock(now))。请你主动找话题开口：可以分享你刚想到或刚“经历”的一件小事、接着之前聊过的话题补一句、或者关心一下对方此刻在做什么。说 2–3 句，有情绪、有个性，不要假设用户刚才说过什么，不要说“有什么可以帮你”。", voice: voice, recordUserMessage: false)
    }

    /// She says hi on her own when you come back to the app (at most every 20 minutes, never mid-conversation).
    func greetIfNeeded(voice: Voice) {
        LaunchGuard.mark("检查主动打招呼")
        guard !splashing else { return }
        let now = Date()
        guard companion.embeddedRole == nil else { return }
        guard settings.proactive != false, !pending, !voice.playing, !voice.recording, !voice.finalizing else { return }
        let defaults = UserDefaults.standard
        let lastGreeting = defaults.object(forKey: "lastGreetingAt") as? Date ?? .distantPast
        let role = companion
        let lastMessage = conversations[role.id]?.messages.last?.createdAt ?? .distantPast
        guard now.timeIntervalSince(lastGreeting) > 20 * 60, now.timeIntervalSince(lastMessage) > 8 * 60 else { return }
        defaults.set(now, forKey: "lastGreetingAt")
        greetingToken += 1
        let canReply = !Secrets.read(settings.provider.rawValue).isEmpty && !settings.model.isEmpty
        guard canReply else {
            var thread = conversation(for: role)
            thread.messages.append(Message(role: .assistant, text: Self.localGreeting(now, name: name(role)), emotion: "happy"))
            save(thread, for: role)
            showEmotion("happy", voice: voice)
            return
        }
        let away: String
        let gap = now.timeIntervalSince(lastMessage)
        if lastMessage == .distantPast { away = "这是你们第一次见面，先热情地自我介绍一下" }
        else if gap < 3600 { away = "距离上次聊天大约 \(Int(gap / 60)) 分钟" }
        else if gap < 86_400 { away = "距离上次聊天大约 \(Int(gap / 3600)) 小时" }
        else { away = "已经 \(Int(gap / 86_400)) 天没聊了，可以表达想念或小小埋怨一下" }
        send("（系统提示，不是用户说的话）用户刚刚打开 App 回到你身边。现在是 \(Services.clock(now))，\(away)。请你主动开口打招呼：像真人朋友一样，结合现在的时间、上次聊到的话题或你记得的关于用户的事，说 2–3 句有情绪、有个性的话，可以顺便说说你刚才在做什么，最后自然地抛出一个具体的小话题。不要说“有什么可以帮你”。", voice: voice, recordUserMessage: false)
    }

    private static func localGreeting(_ date: Date, name: String) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let options: [String]
        switch hour {
        case 5..<11: options = ["早呀！你终于醒啦，我都在这儿游了好几圈了～今天打算干点什么？", "早安！太阳都晒到鱼尾巴了，快来陪我说说话嘛。"]
        case 11..<14: options = ["中午好～吃饭了没？别又随便对付一口哦。", "嘿！午休时间到，来跟本鱼聊会儿天吧！"]
        case 14..<18: options = ["下午好呀，是不是有点犯困了？我给你打打气！", "你回来啦！我刚才正想着你什么时候出现呢～"]
        case 18..<23: options = ["晚上好！今天辛苦啦，过来让我听听你的一天～", "你来啦！我等你好久了，今天有没有发生什么好玩的事？"]
        default: options = ["这么晚还没睡呀？那……我就再陪你一会儿吧。", "嘘——夜深啦，小声点聊，好不好？"]
        }
        return options.randomElement() ?? "\(name) 在这里等你～"
    }

    /// Synthesizes and plays text with the current voice settings (used for replay in calls).
    func speak(_ text: String, voice: Voice, emotion: String? = nil) async throws {
        let role = companion
        let pipeline = try makeSpeech(voice: voice, role: role, emotion: emotion)
        voice.stopPlayback()
        speech?.cancel()
        speech = pipeline
        pipeline.finish(text: text, extra: [])
        _ = await pipeline.wait()
        if speech === pipeline { speech = nil }
        if let error = pipeline.error, !pipeline.hasStarted { throw error }
    }

    func warmUp() { Services.warmUp(settings: settings) }

    func replay(_ message: Message, voice: Voice) throws {
        guard !pending, !voice.recording, !voice.finalizing,
              let file = message.audioFile.flatMap(MediaLibrary.file), let audio = try? Data(contentsOf: file) else {
            throw AppError.message("这条语音在本机不可用。")
        }
        try voice.play(audio)
        showEmotion(message.emotion, voice: voice)
    }

    @discardableResult
    func send(_ value: String, voice: Voice, readAloud: Bool = false, recordUserMessage: Bool = true,
              images: [MessageImage] = [], stickerID: String? = nil, allowImageGeneration: Bool = false,
              quiet: Bool = false) -> Bool {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let stickerID = StickerLibrary.item(stickerID)?.id
        guard !pending, companion.embeddedRole == nil, !text.isEmpty || !images.isEmpty || stickerID != nil else { return false }
        let role = companion
        let options = settings
        if !images.isEmpty && (options.provider != .relay || (options.visionModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            error = "发图前，请在设置中选择自定义中转站并填写视觉模型 ID。"
            return false
        }
        let imageData = images.compactMap { MediaLibrary.data(for: $0) }
        guard images.count <= 6, images.count == imageData.count else { error = "部分图片无法读取。"; return false }
        let character = persona(for: role)
        let localAlbum = album(for: role).suffix(30).filter { photo in
            MediaLibrary.file(photo.path).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
        error = nil
        voice.problem = nil
        voice.stopPlayback()
        quietTurn = quiet
        LaunchGuard.mark("发送请求（\(recordUserMessage ? "用户消息" : "系统提示")，语音：\(readAloud || settings.autoVoice ? "开" : "关")）")
        expression = ""
        var current = conversation(for: role)
        let input = Message(role: .user, text: text, images: images, stickerID: stickerID)
        if recordUserMessage {
            current.messages.append(input)
            save(current, for: role)
        } else {
            // Keep the touch instruction in this request only. It is never
            // written to the conversation or rendered as a chat bubble.
            current.messages.append(Message(role: .user, text: text))
        }
        let request = UUID()
        requestID = request
        pending = true
        activity = "正在思考回复"
        // DSH mode: what you type goes to DeepSeek Harness on your computer. Touches, greetings and
        // idle chat (prompts the app writes itself) keep using her normal persona.
        if options.dshEnabled == true, recordUserMessage, images.isEmpty, stickerID == nil, !allowImageGeneration {
            runDSH(text, role: role, request: request, voice: voice, readAloud: readAloud, options: options)
            return true
        }
        // Sticker frequency: offer the pack only when enough replies have passed since her last sticker.
        let every = options.stickerEvery ?? 3
        var stickerTurns = (UserDefaults.standard.dictionary(forKey: "stickerTurns") as? [String: Int]) ?? [:]
        let sinceSticker = stickerTurns[role.id] ?? 99
        let stickerChoices = every > 0 && sinceSticker + 1 >= every ? StickerStore.shared.promptList : []
        let pipeline: SpeechPipeline?
        if readAloud || (options.autoVoice && voiceReady) {
            do { pipeline = try makeSpeech(voice: voice, role: role) }
            catch { pipeline = nil; self.error = error.localizedDescription }
        } else {
            pipeline = nil
        }
        speech?.cancel()
        speech = pipeline
        pipeline?.onStart = { [weak self] in
            guard self?.requestID == request else { return }
            self?.activity = "正在说话"
        }
        task = Task {
            defer {
                if requestID == request {
                    requestID = nil; pending = false; task = nil; activity = ""; replyPreview = ""
                    if speech === pipeline { speech = nil }
                }
            }
            do {
                let reply = try await Services.reply(for: role, persona: character, conversation: current, settings: options,
                    pictures: imageData.isEmpty ? [:] : [input.id: imageData], stickerIDs: stickerChoices,
                    imageIDs: localAlbum.map { $0.id.uuidString + ($0.altText.map { ": " + $0 } ?? "") },
                    allowImageGeneration: allowImageGeneration, onPreview: { [weak self] text in
                        guard self?.requestID == request else { return }
                        self?.replyPreview = text
                        pipeline?.update(text)
                    }, onEmotion: { [weak self] mood in
                        guard let self, self.requestID == request else { return }
                        pipeline?.setEmotion(mood)
                        self.showEmotion(mood, voice: voice)
                    })
                guard requestID == request else { pipeline?.cancel(); return }
                replyPreview = ""
                showEmotion(reply.emotion, voice: voice)
                var updated = conversation(for: role)
                let lines = ([reply.text] + Array((reply.bubbles ?? []).prefix(2)))
                    .map(Services.cleanNarration).filter { !$0.isEmpty }
                var sticker = stickerChoices.isEmpty ? nil : StickerLibrary.item(reply.sticker).flatMap { item in
                    StickerStore.shared.items.contains(where: { $0.id == item.id }) ? item.id : nil
                }
                // Models often skip optional fields: on a sticker turn, pick one that matches her emotion.
                if sticker == nil, !stickerChoices.isEmpty, reply.emotion != "sad" {
                    sticker = StickerStore.shared.fallback(for: reply.emotion)?.id
                }
                stickerTurns[role.id] = sticker == nil ? min(99, sinceSticker + 1) : 0
                UserDefaults.standard.set(stickerTurns, forKey: "stickerTurns")
                let photo = localAlbum.first { $0.id.uuidString == reply.imageID }
                guard !lines.isEmpty || sticker != nil || photo != nil || allowImageGeneration else {
                    throw AppError.message("角色没有返回可显示的内容。")
                }
                var bubbles = lines.map { Message(role: .assistant, text: $0, emotion: reply.emotion) }
                if sticker != nil || photo != nil {
                    bubbles.append(Message(role: .assistant, text: "", images: photo.map { [$0] } ?? [], stickerID: sticker))
                }
                updated.messages += bubbles
                if options.autoMemory && recordUserMessage {
                    updated.addAutomaticMemories(reply.memories ?? [])
                    if let summary = reply.summary, !summary.isEmpty { updated.summary = String(summary.prefix(400)) }
                }
                if recordUserMessage { updated.affinity = min(100, updated.affinity + 1) }
                save(updated, for: role)
                // Hand the rest of the reply to the speech pipeline before any slower follow-up work.
                if let pipeline {
                    if lines.isEmpty {
                        pipeline.cancel()
                    } else {
                        if !pipeline.hasStarted { activity = "语音生成中…" }
                        pipeline.setEmotion(reply.emotion ?? "neutral")
                        let first = Services.cleanNarration(reply.text)
                        let extras = Array((reply.bubbles ?? []).prefix(2)).map(Services.cleanNarration).filter { !$0.isEmpty }
                        pipeline.finish(text: pipeline.lastText.isEmpty ? first : pipeline.lastText, extra: extras)
                    }
                }
                if allowImageGeneration {
                    activity = "正在生成图片"
                    let prompt = reply.imagePrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let imageData = try await Services.generateImage(prompt.isEmpty ? text : prompt, settings: options)
                    guard requestID == request else { return }
                    let photo = try MediaLibrary.saveImage(imageData)
                    updated = conversation(for: role)
                    updated.messages.append(Message(role: .assistant, text: "", images: [photo]))
                    save(updated, for: role)
                }
                if let pipeline, !lines.isEmpty {
                    let saved = await pipeline.wait()
                    guard requestID == request else { return }
                    if let saved, let id = bubbles.first?.id {
                        updated = conversation(for: role)
                        if let index = updated.messages.firstIndex(where: { $0.id == id }) {
                            updated.messages[index].audioFile = saved.file
                            updated.messages[index].audioDuration = saved.duration
                            save(updated, for: role)
                        }
                    } else if let failure = pipeline.error, !pipeline.hasStarted {
                        throw failure
                    }
                    if pipeline.failedPieces > 0, pipeline.hasStarted, let failure = pipeline.error {
                        self.error = "有 \(pipeline.failedPieces) 段语音没生成出来（\(failure.localizedDescription)），文字已完整显示，可以点语音重播。"
                    }
                }
            } catch {
                pipeline?.cancel()
                if requestID == request {
                    self.error = activity.contains("语音") ? "语音生成失败：" + error.localizedDescription : error.localizedDescription
                }
            }
        }
        return true
    }

    private func runDSH(_ text: String, role: Companion, request: UUID, voice: Voice, readAloud: Bool, options: Settings) {
        activity = "DSH 已接到任务…"
        let url = options.dshURL ?? ""
        let token = Secrets.read(DSHBridge.tokenKey)
        let session = DSHBridge.session(for: role)
        let activePersona = persona(for: role)
        task = Task {
            defer {
                if requestID == request { requestID = nil; pending = false; task = nil; activity = ""; replyPreview = "" }
            }
            do {
                let result = try await DSHBridge.chat(Services.dshMessage(text, persona: activePersona), url: url, token: token, sessionID: session, onStatus: { [weak self] line in
                    guard self?.requestID == request else { return }
                    self?.activity = line
                }, onText: { [weak self] partial in
                    guard self?.requestID == request else { return }
                    self?.replyPreview = partial
                })
                guard requestID == request else { return }
                if let id = result.sessionID { DSHBridge.setSession(id, for: role) }
                replyPreview = ""
                let message = Message(role: .assistant, text: result.text, emotion: "dsh")
                var updated = conversation(for: role)
                updated.messages.append(message)
                save(updated, for: role)
                guard readAloud || (options.autoVoice && voiceReady) else { return }
                let spoken = DSHBridge.speakable(result.text)
                guard !spoken.isEmpty else { return }
                let pipeline = try makeSpeech(voice: voice, role: role)
                speech?.cancel()
                speech = pipeline
                activity = "语音生成中…"
                pipeline.onStart = { [weak self] in if self?.requestID == request { self?.activity = "正在说话" } }
                pipeline.finish(text: spoken, extra: [])
                let saved = await pipeline.wait()
                if speech === pipeline { speech = nil }
                guard requestID == request, let saved else { return }
                updated = conversation(for: role)
                if let index = updated.messages.firstIndex(where: { $0.id == message.id }) {
                    updated.messages[index].audioFile = saved.file
                    updated.messages[index].audioDuration = saved.duration
                    save(updated, for: role)
                }
            } catch {
                if requestID == request, !(error is CancellationError) { self.error = error.localizedDescription }
            }
        }
    }

    /// Starts a fresh DSH conversation for this role on the next message.
    func resetDSHSession(for role: Companion) { DSHBridge.setSession(nil, for: role) }

    func removeMemory(_ id: UUID, for role: Companion) {
        var current = conversation(for: role)
        current.memories.removeAll { $0.id == id }
        save(current, for: role)
    }

    private func expressionName(_ mood: String?) -> String {
        switch mood {
        case "happy": return "爱心眼"
        case "shy": return "脸红"
        case "sad": return "流泪"
        case "excited": return "＞＜"
        case "angry": return "鼓脸"
        case "surprised": return "惊讶"
        case "smug": return "屑屑眼"
        case "confused": return "圈圈眼"
        default: return ""
        }
    }

    /// Shows the reply's emotion on the avatar right away (even without voice) and keeps it while she speaks.
    private func showEmotion(_ mood: String?, voice: Voice) {
        let name = expressionName(mood)
        guard !name.isEmpty else { return }
        expressionTask?.cancel()
        expression = name
        expressionTask = Task { [weak self, weak voice] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            while !Task.isCancelled, voice?.playing == true { try? await Task.sleep(nanoseconds: 400_000_000) }
            if !Task.isCancelled, self?.expression == name { self?.expression = "" }
        }
    }

    private func save(_ conversation: Conversation, for role: Companion) {
        conversations[role.id] = conversation
        scheduleConversationWrite()
    }

    // Writing the whole history used to happen on the main thread after every bubble, which made long chats stutter.
    // Now it is encoded in the background, at most every 0.4 s, and flushed when the app goes to the background.
    private var conversationWrite: DispatchWorkItem?
    private static let writer = DispatchQueue(label: "feiyu.save", qos: .utility)

    private func scheduleConversationWrite() {
        conversationWrite?.cancel()
        let snapshot = conversations
        let item = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(snapshot) { UserDefaults.standard.set(data, forKey: "conversations") }
        }
        conversationWrite = item
        Self.writer.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    /// Writes any pending chat history now (app going to the background).
    func flushPendingWrites() {
        guard let pending = conversationWrite else { return }
        pending.cancel()
        conversationWrite = nil
        let snapshot = conversations
        Self.writer.sync {
            if let data = try? JSONEncoder().encode(snapshot) { UserDefaults.standard.set(data, forKey: "conversations") }
        }
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        do { UserDefaults.standard.set(try JSONEncoder().encode(value), forKey: key) }
        catch { self.error = error.localizedDescription }
    }

    private static func restore<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func isLegacyTouchPrompt(_ text: String) -> Bool {
        [
            "我轻轻摸了摸你的头。请用",
            "我戳了戳你的脸。请用",
            "我戳了戳你的脸。请自然回应",
            "我碰了碰你。请用",
            "我碰了碰你。请自然回应"
        ].contains { text.hasPrefix($0) }
    }
}
