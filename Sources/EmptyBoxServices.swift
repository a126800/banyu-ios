import Foundation
import AVFoundation

@MainActor
protocol EBModelServing {
    func reply(_ context: EBContext, settings: Settings) async throws -> EBReply
    func translate(_ chinese: String, character: EBCharacter, persona: String, emotion: String, glossary: String, settings: Settings) async throws -> String
}
@MainActor
protocol EBVoiceSynthesizing { func synthesize(_ japanese: String, binding: EBVoiceBinding, speaker: EBRole, emotion: String) async throws -> EBSpeech }
struct EBSpeech { var audio: Data; var timeline: [EBMouthCue]? }

struct EBModelService: EBModelServing {
    func reply(_ context: EBContext, settings: Settings) async throws -> EBReply {
        var messages: [[String: Any]] = [["role": "system", "content": context.prompt]]
        messages += context.messages.suffix(36).map { message in
            ["role": message.speakerID == context.character.id ? "assistant" : "user",
             "content": message.speakerID.map { "[\($0.rawValue)] " + message.chinese } ?? "[用户] " + message.chinese]
        }
        if context.entrance { messages.append(["role": "user", "content": "你刚走近，看到这两个人正在聊天。现在说一句自然的入场台词。"]) }
        let raw = try await Services.emptyBoxCompletion(settings: settings, messages: messages)
        try Task.checkCancellation()
        let content = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let json = content.firstIndex(of: "{").flatMap { start in content.lastIndex(of: "}").map { String(content[start...$0]) } }
        var reply: EBReply
        if let json, let parsed = try? JSONDecoder().decode(EBReply.self, from: Data(json.utf8)) { reply = parsed }
        else if content.hasPrefix("{") || content.hasPrefix("```") { throw AppError.message("角色回复格式异常，请重试。") }
        else { reply = EBReply(chinese: content) }
        reply.chinese = EBText.dialogue(reply.chinese, names: [context.character.displayName])
        guard !reply.chinese.isEmpty else { throw AppError.message("角色没有返回可显示的中文台词。") }
        return reply
    }
    func translate(_ chinese: String, character: EBCharacter, persona: String, emotion: String, glossary: String, settings: Settings) async throws -> String {
        let prompt = "将中文原句忠实翻译为可朗读的日语。只返回日语台词，不要标签、解释、旁白、动作、代码块或 JSON。保留语气、称呼和情绪，不增删事实。\n角色：\(character.displayName)\n人设：\(persona)\n情绪：\(emotion)\n专名对照（用户可编辑，优先使用）：\n\(glossary)"
        let result = try await Services.emptyBoxCompletion(settings: settings, messages: [["role":"system","content":prompt],["role":"user","content":chinese]])
        try Task.checkCancellation()
        let spoken = EBText.dialogue(result, names: [character.displayName]).trimmingCharacters(in: CharacterSet(charactersIn: "\"「」").union(.whitespacesAndNewlines))
        guard !spoken.isEmpty, !spoken.contains("```"), !spoken.hasPrefix("{"), EBTranslationValidation.accepts(spoken) else { throw AppError.message("翻译未返回可朗读的日语台词，中文已保留。") }
        return spoken
    }
}

struct EBVoiceService: EBVoiceSynthesizing {
    var cloudSynthesis: ((String, CloudTarget, String) async throws -> Data)? = nil
    var mimoSynthesis: ((String, Companion, URL?) async throws -> Data)? = nil
    func synthesize(_ japanese: String, binding: EBVoiceBinding, speaker: EBRole, emotion: String) async throws -> EBSpeech {
        guard binding.ready else { throw AppError.message("原声未配置；请选择音色并确认配音语言。") }
        if binding.provider == .minimax {
            let data = try await EBMiniMax.service(binding: binding).audio(character: speaker.miniMaxPreset, text: japanese, inputLanguage: .ja)
            return EBSpeech(audio: data)
        }
        if binding.provider == .mimo {
            let companion = Companion(rawValue: speaker.rawValue)
            let sample: URL?
            if binding.voiceID == "default" { sample = nil }
            else {
                guard let item = VoiceSamples.list(companion).first(where: { $0.id == binding.voiceID }) else { throw AppError.message("该角色的 MiMo 音色样本已移除，请重新选择。") }
                sample = VoiceSamples.file(item, for: companion)
            }
            let audio: Data
            if let mimoSynthesis { audio = try await mimoSynthesis(japanese, companion, sample) }
            else { audio = try await Services.speech(japanese, role: companion, sample: sample) }
            try Task.checkCancellation()
            return EBSpeech(audio: try CloudTTS.playable(audio))
        }
        if binding.provider != .custom {
            let provider: VoiceProvider = binding.provider == .volcano ? .volcano : .breeze
            let target = CloudTarget(provider: provider, voiceID: binding.voiceID, clone: CloudVoiceStore.isClone(binding.voiceID, provider: provider))
            let data: Data
            if let cloudSynthesis { data = try await cloudSynthesis(japanese, target, emotion) }
            else { data = try await CloudTTS.synthesize(japanese, target: target, emotion: emotion) }
            try Task.checkCancellation()
            return EBSpeech(audio: data)
        }
        guard let url = URL(string: binding.endpoint), url.scheme?.lowercased() == "https", url.host != nil else { throw AppError.message("语音接口需填写完整 HTTPS 合成地址。") }
        let key = Secrets.read("emptybox.voice." + speaker.rawValue)
        guard !key.isEmpty else { throw AppError.message("请保存该角色语音接口的密钥。") }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("audio/wav, audio/mpeg, application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model":binding.model,"voice":binding.voiceID,"input":japanese,"language":binding.spokenLanguage.rawValue,"response_format":"wav"])
        let (data,response) = try await Services.session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty else { throw AppError.message("语音服务失败，文字已保留。") }
        guard data.count <= 32 * 1024 * 1024 else { throw AppError.message("语音文件超过 32 MB。") }
        if http.value(forHTTPHeaderField: "Content-Type")?.contains("json") == true {
            struct Response: Decodable { var audio_base64: String; var mouth: [EBMouthCue]? }
            guard let result = try? JSONDecoder().decode(Response.self, from: data), let audio = Data(base64Encoded: result.audio_base64) else { throw AppError.message("接口应返回音频或 audio_base64 JSON。") }
            let cues = result.mouth?.filter { $0.time.isFinite && $0.time >= 0 && $0.opening.isFinite }.sorted { $0.time < $1.time }
            return EBSpeech(audio: try CloudTTS.playable(audio), timeline: cues)
        }
        return EBSpeech(audio: try CloudTTS.playable(data))
    }
}

@MainActor
protocol EBPlaying: AnyObject {
    var isPlaying: Bool { get }
    var currentTime: Double { get }
    var isPaused: Bool { get }
    var opening: Double { get }
    func play(_ data: Data) throws
    func stop()
    func pause()
    func resume()
}
@MainActor
final class EBPlayer: EBPlaying {
    let voice: Voice
    init(_ voice: Voice) { self.voice = voice }
    var isPlaying: Bool { voice.playing }
    var currentTime: Double { voice.playbackTime }
    var isPaused: Bool { voice.playbackPaused }
    var opening: Double { voice.lips.opening }
    func play(_ data: Data) throws { try voice.play(data) }
    func stop() { voice.stopPlayback() }
    func pause() { voice.pauseFilePlayback() }
    func resume() { voice.resumeFilePlayback() }
}
