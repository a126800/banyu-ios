import AVFoundation
import Foundation

// MARK: - Providers

/// Which service speaks her replies. MiMo keeps its own local clone samples; Volcano Engine and Breeze Blue
/// keep cloned voices on their servers and are addressed by an ID.
enum VoiceProvider: String, Codable, CaseIterable, Identifiable {
    case mimo, volcano, breeze
    var id: String { rawValue }

    var title: String {
        switch self {
        case .mimo: return "小米 MiMo"
        case .volcano: return "火山引擎"
        case .breeze: return "Breeze Blue"
        }
    }

    var shortTitle: String {
        switch self {
        case .mimo: return "MiMo"
        case .volcano: return "火山"
        case .breeze: return "Breeze"
        }
    }

    /// Keychain account for the API key.
    var keyName: String { rawValue }

    var caption: String {
        switch self {
        case .mimo: return "小米 MiMo 语音合成"
        case .volcano: return "豆包语音合成 2.0 · 声音复刻 2.0"
        case .breeze: return "Breeze TTS 2 · 中文 · 声音克隆"
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .mimo: return "粘贴 MiMo 密钥"
        case .volcano: return "粘贴火山引擎 API Key"
        case .breeze: return "粘贴 Breeze 密钥（brz_…）"
        }
    }

    var keyHint: String? {
        switch self {
        case .mimo: return nil
        case .volcano: return "在火山引擎控制台「API Key 管理」创建，并开通「豆包语音合成 2.0」；用克隆音色还要开通「声音复刻 2.0」。旧版控制台可填「APP ID:Access Token」。"
        case .breeze: return "在 Breeze Blue 开发者控制台（breezeblue.ai）创建 API Key。"
        }
    }
}

/// What a speech request should use for a cloud provider.
struct CloudTarget: Equatable {
    let provider: VoiceProvider
    /// Volcano: speaker / speaker_id. Breeze: voice_id ("" = Breeze's most popular Chinese voice).
    let voiceID: String
    let clone: Bool
}

/// A voice offered by the service (official / public catalog).
struct PresetVoice: Identifiable, Equatable {
    let id: String
    let name: String
    let note: String
    var previewURL: String? = nil
}

/// A cloned voice that lives on the provider's server.
struct CloudVoice: Codable, Identifiable, Equatable {
    var id: String
    var provider: VoiceProvider
    var name: String
    var demoURL: String?
    var demoSaved: Date?
    var created = Date()
    /// Volcano post-paid voice (custom ID): the first real synthesis is billed as a voice slot.
    var postpaid: Bool?
}

// MARK: - Local list of cloned voices

enum CloudVoiceStore {
    private static let key = "cloudVoices"
    private static let namesKey = "cloudVoiceNames"

    static func all() -> [CloudVoice] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([CloudVoice].self, from: data) else { return [] }
        return list
    }

    static func list(_ provider: VoiceProvider) -> [CloudVoice] {
        all().filter { $0.provider == provider }.sorted { $0.created < $1.created }
    }

    private static func write(_ list: [CloudVoice]) {
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func upsert(_ voice: CloudVoice) {
        var list = all()
        if let index = list.firstIndex(where: { $0.id == voice.id && $0.provider == voice.provider }) { list[index] = voice }
        else { list.append(voice) }
        write(list)
        rememberName(voice.name, for: voice.id, provider: voice.provider)
    }

    static func remove(_ voice: CloudVoice) {
        write(all().filter { !($0.id == voice.id && $0.provider == voice.provider) })
    }

    static func rename(_ voice: CloudVoice, to name: String) throws -> CloudVoice {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 40 else { throw AppError.message("音色名称需为 1–40 个字符。") }
        var updated = voice
        updated.name = value
        upsert(updated)
        return updated
    }

    static func isClone(_ id: String, provider: VoiceProvider) -> Bool {
        if provider == .volcano, id.hasPrefix("S_") || id.hasPrefix("feiyu") { return true }
        return list(provider).contains { $0.id == id }
    }

    static func rememberName(_ name: String, for id: String, provider: VoiceProvider) {
        var names = UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String] ?? [:]
        names[provider.rawValue + ":" + id] = name
        UserDefaults.standard.set(names, forKey: namesKey)
    }

    static func name(for id: String, provider: VoiceProvider) -> String? {
        if let clone = list(provider).first(where: { $0.id == id }) { return clone.name }
        if provider == .volcano, let preset = VolcanoTTS.presets.first(where: { $0.id == id }) { return preset.name }
        return (UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String])?[provider.rawValue + ":" + id]
    }
}

// MARK: - Shared helpers

enum CloudTTS {
    /// Speaks `text` as 24 kHz mono PCM16 chunks (the same format MiMo streams).
    static func stream(_ text: String, target: CloudTarget, emotion: String?, key: String? = nil,
                       onAudio: @escaping (Data) async -> Void) async throws {
        let credential = (key ?? Secrets.read(target.provider.keyName)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !credential.isEmpty else {
            throw AppError.message("请在设置中保存\(target.provider.title) API Key。")
        }
        switch target.provider {
        case .mimo:
            throw AppError.message("MiMo 使用自己的语音流程。")
        case .volcano:
            try await VolcanoTTS.stream(text, voice: target.voiceID, clone: target.clone, emotion: emotion, key: credential, onAudio: onAudio)
        case .breeze:
            var id = target.voiceID
            if id.isEmpty { id = try await BreezeTTS.defaultVoiceID(key: credential) }
            try await BreezeTTS.stream(text, voice: id, clone: target.clone, emotion: emotion, key: credential, onAudio: onAudio)
        }
    }

    private final class Box { var data = Data() }

    /// The whole sentence as a playable WAV (used by 试听 / 测试).
    static func synthesize(_ text: String, target: CloudTarget, emotion: String? = nil, key: String? = nil) async throws -> Data {
        let box = Box()
        try await stream(text, target: target, emotion: emotion, key: key) { box.data.append($0) }
        guard box.data.count > 2_400 else { throw AppError.message("\(target.provider.title) 没有返回可播放的语音。") }
        return WAV.make(pcm16: box.data)
    }

    static func download(_ url: URL, headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 60)
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        let (data, response) = try await Services.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), !data.isEmpty else {
            throw AppError.message("试听音频下载失败（HTTP \(status)）。" + (status == 403 || status == 404 ? "链接可能已过期。" : ""))
        }
        return data
    }

    /// Voice.play expects WAV; MP3 / M4A / FLAC previews are decoded to PCM16 WAV first.
    static func playable(_ data: Data) throws -> Data {
        if data.prefix(4).elementsEqual(Array("RIFF".utf8)) { return data }
        let bytes = [UInt8](data.prefix(12))
        let ext: String
        if bytes.starts(with: Array("fLaC".utf8)) { ext = "flac" }
        else if bytes.count >= 8, bytes[4..<8].elementsEqual(Array("ftyp".utf8)) { ext = "m4a" }
        else if bytes.starts(with: Array("OggS".utf8)) { ext = "ogg" }
        else { ext = "mp3" }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pc-remote-" + UUID().uuidString).appendingPathExtension(ext)
        try data.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw AppError.message("无法解码这段试听音频。") }
        let format = file.processingFormat
        guard file.length > 0, file.length < 48_000 * 120,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw AppError.message("试听音频为空或过长。")
        }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { throw AppError.message("无法解码这段试听音频。") }
        let frames = Int(buffer.frameLength)
        var samples = [Int16](repeating: 0, count: frames)
        for index in 0..<frames { samples[index] = Int16(max(-1, min(1, channel[index])) * 32_767).littleEndian }
        let pcm = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        return WAV.make(pcm16: pcm, sampleRate: Int(format.sampleRate))
    }

    /// Converts a picked recording to trimmed 24 kHz mono WAV for uploading as a clone reference.
    static func prepareSample(_ source: URL, maxSeconds: Double) throws -> (wav: Data, seconds: Double) {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("clone-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let role = Companion.deepseekChan
        _ = try Samples.save(source, for: role, in: scratch)
        let converted = try Data(contentsOf: scratch.appendingPathComponent(role.id).appendingPathExtension("wav"))
        return try trimmed(converted, maxSeconds: maxSeconds)
    }

    /// An existing MiMo sample file (already 24 kHz WAV) reused as a clone reference.
    static func prepareStored(_ file: URL, maxSeconds: Double) throws -> (wav: Data, seconds: Double) {
        try trimmed(try Data(contentsOf: file), maxSeconds: maxSeconds)
    }

    private static func trimmed(_ wav: Data, maxSeconds: Double) throws -> (wav: Data, seconds: Double) {
        guard let pcm = WAV.parse(wav), pcm.bits == 16, pcm.channels == 1, pcm.sampleRate > 0 else {
            throw AppError.message("这个样本无法转换为兼容的语音格式。")
        }
        let samples = WAV.trimReference(pcm.samples, sampleRate: pcm.sampleRate, maxSeconds: maxSeconds)
        let seconds = Double(samples.count) / Double(pcm.sampleRate * 2)
        guard seconds >= 3 else { throw AppError.message("有效人声不足 3 秒，请换一段更长、更清晰的录音。") }
        return (WAV.make(pcm16: samples, sampleRate: pcm.sampleRate), seconds)
    }

    /// Short mood words used in delivery instructions.
    static func mood(_ emotion: String?) -> String? {
        switch emotion {
        case "happy": return "开心、轻快"
        case "excited": return "兴奋、元气满满"
        case "shy": return "害羞、小声"
        case "sad": return "有点低落、轻柔"
        case "angry": return "傲娇、假装生气"
        case "surprised": return "惊讶"
        case "smug": return "得意、调皮"
        case "confused": return "疑惑、迷糊"
        default: return nil
        }
    }

    static func jsonString(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    static func message(from data: Data, fallback: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let text = String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? fallback : text
        }
        let header = object["header"] as? [String: Any]
        let error = object["error"]
        let detail = object["detail"] as? String ?? object["message"] as? String ?? header?["message"] as? String
            ?? (error as? [String: Any])?["message"] as? String ?? error as? String
        let code = object["code"].map { "\($0)" } ?? header?["code"].map { "\($0)" }
        let text = [code, detail].compactMap { $0 }.filter { !$0.isEmpty && $0 != "0" }.joined(separator: " · ")
        return text.isEmpty ? fallback : String(text.prefix(300))
    }
}

/// Keeps PCM16 chunks on whole samples when the server splits mid-sample.
private final class PCMAligner {
    private var carry: UInt8?
    func push(_ data: Data) -> Data {
        var bytes = Data()
        if let carry { bytes.append(carry) }
        bytes.append(data)
        if bytes.count % 2 == 1 { carry = bytes.removeLast() } else { carry = nil }
        return bytes
    }
}

// MARK: - Volcano Engine (豆包语音)

enum VolcanoTTS {
    static let defaultVoice = "zh_female_vv_uranus_bigtts"

    /// Doubao TTS 2.0 voices (seed-tts-2.0). Others can be typed in by ID.
    static let presets: [PresetVoice] = [
        PresetVoice(id: "zh_female_vv_uranus_bigtts", name: "Vivi 2.0", note: "通用 · 活泼 · 支持方言"),
        PresetVoice(id: "zh_female_sajiaoxuemei_uranus_bigtts", name: "撒娇学妹 2.0", note: "角色扮演 · 甜"),
        PresetVoice(id: "zh_female_mengyatou_uranus_bigtts", name: "萌丫头 2.0", note: "可爱 · 元气"),
        PresetVoice(id: "zh_female_qiaopinv_uranus_bigtts", name: "俏皮女声 2.0", note: "俏皮"),
        PresetVoice(id: "zh_female_yingtaowanzi_uranus_bigtts", name: "樱桃丸子 2.0", note: "角色扮演 · 童趣"),
        PresetVoice(id: "zh_female_tianmeitaozi_uranus_bigtts", name: "甜美桃子 2.0", note: "甜美"),
        PresetVoice(id: "zh_female_tianmeixiaoyuan_uranus_bigtts", name: "甜美小源 2.0", note: "甜美"),
        PresetVoice(id: "zh_female_tianmeiyueyue_uranus_bigtts", name: "甜美悦悦 2.0", note: "甜美"),
        PresetVoice(id: "zh_female_linjianvhai_uranus_bigtts", name: "邻家女孩 2.0", note: "自然 · 亲切"),
        PresetVoice(id: "zh_female_kailangjiejie_uranus_bigtts", name: "开朗姐姐 2.0", note: "开朗"),
        PresetVoice(id: "zh_female_shuangkuaisisi_uranus_bigtts", name: "爽快思思 2.0", note: "通用 · 爽快"),
        PresetVoice(id: "zh_female_xiaohe_uranus_bigtts", name: "小何 2.0", note: "通用 · 温柔"),
        PresetVoice(id: "zh_female_cancan_uranus_bigtts", name: "知性灿灿 2.0", note: "知性"),
        PresetVoice(id: "zh_female_meilinvyou_uranus_bigtts", name: "魅力女友 2.0", note: "温柔 · 撩"),
        PresetVoice(id: "zh_female_roumeinvyou_uranus_bigtts", name: "柔美女友 2.0", note: "柔美"),
        PresetVoice(id: "zh_female_qingchezizi_uranus_bigtts", name: "清澈梓梓 2.0", note: "清澈"),
        PresetVoice(id: "zh_female_gaolengyujie_uranus_bigtts", name: "高冷御姐 2.0", note: "御姐"),
        PresetVoice(id: "zh_male_shaonianzixin_uranus_bigtts", name: "少年梓辛 2.0", note: "男声 · 少年"),
        PresetVoice(id: "zh_male_m191_uranus_bigtts", name: "云舟 2.0", note: "男声 · 通用"),
        PresetVoice(id: "zh_male_taocheng_uranus_bigtts", name: "小天 2.0", note: "男声 · 通用")
    ]

    private static let ttsURL = URL(string: "https://openspeech.bytedance.com/api/v3/tts/unidirectional")!
    private static let cloneURL = URL(string: "https://openspeech.bytedance.com/api/v3/tts/voice_clone")!
    private static let statusURL = URL(string: "https://openspeech.bytedance.com/api/v3/tts/get_voice")!

    /// New console: one API Key. Old console: "APP ID:Access Token".
    private static func authorize(_ request: inout URLRequest, key: String, clone: Bool) {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "X-Api-Request-Id")
        if let colon = key.firstIndex(of: ":") {
            let app = String(key[..<colon]).trimmingCharacters(in: .whitespaces)
            let token = String(key[key.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            request.setValue(app, forHTTPHeaderField: clone ? "X-Api-App-Key" : "X-Api-App-Id")
            request.setValue(token, forHTTPHeaderField: "X-Api-Access-Key")
        } else {
            request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        }
    }

    /// The resource decides model version and billing; the second entry is tried when the first is not enabled.
    static func resources(for voice: String, clone: Bool) -> [String] {
        if clone || voice.hasPrefix("S_") { return ["seed-icl-2.0", "seed-icl-1.0"] }
        if voice.contains("_uranus_") || voice.contains("_saturn_") { return ["seed-tts-2.0", "seed-tts-1.0"] }
        return ["seed-tts-1.0", "seed-tts-2.0"]
    }

    private struct Failure: LocalizedError {
        let text: String
        let received: Bool
        var errorDescription: String? { text }
    }

    private static var uid: String {
        UserDefaults.standard.string(forKey: "syncDeviceID") ?? "feiyu-companion"
    }

    static func stream(_ text: String, voice: String, clone: Bool, emotion: String?, key: String,
                       onAudio: @escaping (Data) async -> Void) async throws {
        let speaker = voice.isEmpty ? defaultVoice : voice
        var last: Error?
        for resource in resources(for: speaker, clone: clone) {
            do {
                try await attempt(text, speaker: speaker, resource: resource, clone: clone, emotion: emotion, key: key, onAudio: onAudio)
                return
            } catch let failure as Failure where !failure.received {
                last = failure
                continue
            }
        }
        throw last ?? AppError.message("火山引擎没有返回语音。")
    }

    private static func attempt(_ text: String, speaker: String, resource: String, clone: Bool, emotion: String?, key: String,
                                onAudio: @escaping (Data) async -> Void) async throws {
        var additions: [String: Any] = ["disable_markdown_filter": true]
        if !clone, resource == "seed-tts-2.0", let mood = CloudTTS.mood(emotion) {
            additions["context_texts"] = ["你可以用\(mood)的语气说话吗？"]
        }
        let body: [String: Any] = [
            "user": ["uid": uid],
            "req_params": [
                "text": text,
                "speaker": speaker,
                "audio_params": ["format": "pcm", "sample_rate": 24_000],
                "additions": CloudTTS.jsonString(additions)
            ]
        ]
        var request = URLRequest(url: ttsURL, timeoutInterval: 60)
        request.httpMethod = "POST"
        authorize(&request, key: key, clone: false)
        request.setValue(resource, forHTTPHeaderField: "X-Api-Resource-Id")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await Services.session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            var data = Data()
            for try await byte in bytes { data.append(byte); if data.count > 8_000 { break } }
            throw Failure(text: explain(status: status, detail: CloudTTS.message(from: data, fallback: "HTTP \(status)"), resource: resource),
                          received: false)
        }
        // The body is a run of JSON objects; split them by brace depth (newlines are not guaranteed).
        let aligner = PCMAligner()
        var received = false
        var buffer = [UInt8]()
        buffer.reserveCapacity(96_000)
        var depth = 0, inString = false, escaped = false
        reading: for try await byte in bytes {
            if depth == 0 {
                if byte == 0x7B { depth = 1; buffer.removeAll(keepingCapacity: true); buffer.append(byte) }
                continue
            }
            buffer.append(byte)
            if inString {
                if escaped { escaped = false } else if byte == 0x5C { escaped = true } else if byte == 0x22 { inString = false }
                continue
            }
            switch byte {
            case 0x22: inString = true
            case 0x7B: depth += 1
            case 0x7D:
                depth -= 1
                if depth == 0 {
                    try Task.checkCancellation()
                    guard let object = try? JSONSerialization.jsonObject(with: Data(buffer)) as? [String: Any] else { continue }
                    let code = (object["code"] as? NSNumber)?.intValue ?? 0
                    if code == 20_000_000 { break reading }
                    if code != 0 {
                        let detail = (object["message"] as? String) ?? "错误码 \(code)"
                        throw Failure(text: explain(status: 200, detail: "\(code) · \(detail)", resource: resource), received: received)
                    }
                    if let encoded = object["data"] as? String, let audio = Data(base64Encoded: encoded), !audio.isEmpty {
                        let aligned = aligner.push(audio)
                        if !aligned.isEmpty {
                            received = true
                            await onAudio(aligned)
                        }
                    }
                }
            default: break
            }
        }
        guard received else { throw Failure(text: "火山引擎没有返回语音（\(resource)）。", received: false) }
    }

    private static func explain(status: Int, detail: String, resource: String) -> String {
        var text = "火山引擎语音失败"
        if status != 200 { text += "（HTTP \(status)）" }
        text += "：" + detail
        let lower = detail.lowercased()
        if status == 401 || lower.contains("auth") || lower.contains("key") {
            text += "。请检查 API Key 是否正确。"
        } else if lower.contains("resource") || lower.contains("grant") || lower.contains("speaker") || status == 403 {
            text += resource.hasPrefix("seed-icl")
                ? "。请确认已开通「声音复刻」，且这个音色已训练完成。"
                : "。请确认已开通「豆包语音合成 2.0」，音色 ID 填写正确。"
        }
        return text
    }

    // MARK: Cloning

    struct CloneStatus {
        let speakerID: String
        let status: Int
        let demoURL: String?
        var ready: Bool { status == 2 || status == 4 }
        var failed: Bool { status == 3 }
    }

    private static func parseStatus(_ data: Data, fallbackID: String) throws -> CloneStatus {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppError.message("火山引擎返回了无法识别的结果。")
        }
        let list = object["speaker_status"] as? [[String: Any]] ?? []
        let preferred = list.first { [4, 5].contains(($0["model_type"] as? NSNumber)?.intValue ?? 0) } ?? list.first
        return CloneStatus(speakerID: object["speaker_id"] as? String ?? fallbackID,
                           status: (object["status"] as? NSNumber)?.intValue ?? 0,
                           demoURL: preferred?["demo_audio"] as? String)
    }

    private static func post(_ url: URL, body: [String: Any], key: String) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        authorize(&request, key: key, clone: true)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await Services.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let detail = CloudTTS.message(from: data, fallback: "HTTP \(status)")
            var text = "火山引擎声音复刻失败（HTTP \(status)）：" + detail
            if detail.contains("45001109") { text += "。录音内容和朗读文本差异过大。" }
            else if status == 401 || status == 403 { text += "。请确认 API Key 正确，且已开通「声音复刻 2.0」。" }
            throw AppError.message(text)
        }
        return data
    }

    /// Uploads one sample and starts training. `speakerID` nil = post-paid voice with a generated custom ID.
    static func clone(wav: Data, speakerID: String?, key: String) async throws -> (status: CloneStatus, postpaid: Bool) {
        guard wav.count <= 10_000_000 else { throw AppError.message("样本超过 10 MB，请换一段更短的录音。") }
        let given = speakerID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let custom = "feiyu" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
        var body: [String: Any] = [
            "speaker_id": given.isEmpty ? "custom_speaker_id" : given,
            "audio": ["data": wav.base64EncodedString(), "format": "wav"],
            "language": 0,
            "extra_params": ["demo_text": "你好呀，我是你的小伙伴，今天也要开开心心的哦！", "enable_audio_denoise": false]
        ]
        if given.isEmpty { body["custom_speaker_id"] = custom }
        let data = try await post(cloneURL, body: body, key: key)
        return (try parseStatus(data, fallbackID: given.isEmpty ? custom : given), given.isEmpty)
    }

    static func status(_ speakerID: String, key: String) async throws -> CloneStatus {
        try parseStatus(try await post(statusURL, body: ["speaker_id": speakerID], key: key), fallbackID: speakerID)
    }

    /// Polls until training finishes (usually a few seconds to a minute).
    static func waitUntilReady(_ speakerID: String, key: String, progress: @escaping (Int) async -> Void) async throws -> CloneStatus {
        let started = Date()
        while true {
            try Task.checkCancellation()
            let current = try await status(speakerID, key: key)
            if current.ready { return current }
            if current.failed { throw AppError.message("火山引擎训练失败，请换一段更清晰、噪音更少的录音再试。") }
            let elapsed = Int(Date().timeIntervalSince(started))
            if elapsed > 180 { throw AppError.message("训练时间过长，稍后可在列表里点「刷新状态」。") }
            await progress(elapsed)
            try await Task.sleep(nanoseconds: 3_000_000_000)
        }
    }
}

// MARK: - Breeze Blue

enum BreezeTTS {
    private static let base = "https://api.breeze.blue/v1"

    private static func makeRequest(_ path: String, method: String = "GET", key: String, query: [URLQueryItem] = []) throws -> URLRequest {
        guard var components = URLComponents(string: base + path) else { throw AppError.message("Breeze 地址无效。") }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw AppError.message("Breeze 地址无效。") }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        return request
    }

    private static func fail(_ status: Int, _ data: Data) -> Error {
        let detail = CloudTTS.message(from: data, fallback: "HTTP \(status)")
        var text = "Breeze Blue 请求失败（HTTP \(status)）：" + detail
        switch status {
        case 401: text += "。请检查 API Key。"
        case 402: text += "。账户额度不足。"
        case 403 where detail.lowercased().contains("slot"): text += "。已保存的音色数量到上限，请先删除不用的音色。"
        case 429: text += "。请求太频繁或并发已满，请稍后再试。"
        default: break
        }
        return AppError.message(text)
    }

    private static func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await Services.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw fail(status, data) }
        return data
    }

    static func stream(_ text: String, voice: String, clone: Bool, emotion: String?, key: String,
                       onAudio: @escaping (Data) async -> Void) async throws {
        var body: [String: Any] = ["text": text, "language_code": "zh"]
        if clone {
            body["voice_settings"] = ["use_speaker_boost": true]
            if let mood = CloudTTS.mood(emotion) { body["instructions"] = "保持原本的音色，语气带一点\(mood)。" }
        } else {
            body["instructions"] = Services.speechStyle(for: emotion)
        }
        var request = try makeRequest("/text-to-speech/\(voice)/stream", method: "POST", key: key,
                                  query: [URLQueryItem(name: "output_format", value: "pcm")])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await Services.session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        guard (200..<300).contains(status), !type.contains("json") else {
            var data = Data()
            for try await byte in bytes { data.append(byte); if data.count > 8_000 { break } }
            throw fail(status, data)
        }
        var chunk = Data()
        chunk.reserveCapacity(9_600)
        var received = false
        for try await byte in bytes {
            chunk.append(byte)
            if chunk.count >= 9_600 {
                try Task.checkCancellation()
                received = true
                await onAudio(chunk)
                chunk = Data()
                chunk.reserveCapacity(9_600)
            }
        }
        if chunk.count >= 2 {
            received = true
            await onAudio(chunk.count % 2 == 0 ? chunk : chunk.dropLast())
        }
        guard received else { throw AppError.message("Breeze Blue 没有返回语音。") }
    }

    private struct VoiceList: Decodable {
        struct Item: Decodable {
            let voice_id: String
            let name: String
            let description: String?
            let preview_url: String?
            let gender: String?
            let tone: [String]?
            let origin: String?
        }
        let voices: [Item]
    }

    private static func note(_ item: VoiceList.Item) -> String {
        let gender = ["female": "女声", "male": "男声", "neutral": "中性"][item.gender ?? ""]
        let tones = (item.tone ?? []).prefix(2).joined(separator: "·")
        let parts = [gender, tones.isEmpty ? nil : tones].compactMap { $0 }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        return String((item.description ?? "").prefix(24))
    }

    /// Popular public Chinese voices.
    static func catalog(key: String) async throws -> [PresetVoice] {
        let data = try await send(try makeRequest("/voices", key: key, query: [
            URLQueryItem(name: "voice_type", value: "default"), URLQueryItem(name: "language_code", value: "zh"),
            URLQueryItem(name: "sort", value: "trend"), URLQueryItem(name: "page_size", value: "40")
        ]))
        let list = try JSONDecoder().decode(VoiceList.self, from: data).voices
        return list.map { PresetVoice(id: $0.voice_id, name: $0.name, note: note($0), previewURL: $0.preview_url) }
    }

    /// Voices saved in the account (clones made here or on the website).
    static func personal(key: String) async throws -> [CloudVoice] {
        let data = try await send(try makeRequest("/voices", key: key, query: [
            URLQueryItem(name: "voice_type", value: "personal"), URLQueryItem(name: "page_size", value: "100")
        ]))
        return try JSONDecoder().decode(VoiceList.self, from: data).voices.map {
            CloudVoice(id: $0.voice_id, provider: .breeze, name: String($0.name.prefix(40)), demoURL: $0.preview_url)
        }
    }

    static func defaultVoiceID(key: String) async throws -> String {
        if let saved = UserDefaults.standard.string(forKey: "breezeDefaultVoice"), !saved.isEmpty { return saved }
        guard let first = try await catalog(key: key).first else {
            throw AppError.message("Breeze 没有可用的中文音色，请在设置里选择一个音色。")
        }
        UserDefaults.standard.set(first.id, forKey: "breezeDefaultVoice")
        CloudVoiceStore.rememberName(first.name, for: first.id, provider: .breeze)
        return first.id
    }

    /// Step 1: upload a sample and get a temporary preview voice.
    static func createClonePreview(wav: Data, name: String, key: String) async throws -> String {
        guard wav.count <= 5_000_000 else { throw AppError.message("Breeze 的样本需小于 5 MB，请换短一点的录音。") }
        let boundary = "FeiYu-" + UUID().uuidString
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("name", String(name.prefix(80)))
        field("reference_language_code", "zh")
        field("remove_background_noise", "false")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"files\"; filename=\"sample.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = try makeRequest("/voice-previews/clone", method: "POST", key: key)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 180
        request.httpBody = body
        let data = try await send(request)
        struct Preview: Decodable { let generated_voice_id: String }
        guard let preview = try? JSONDecoder().decode(Preview.self, from: data) else {
            throw AppError.message("Breeze 没有返回克隆试听。")
        }
        return preview.generated_voice_id
    }

    /// Step 2: hear the preview (WAV).
    static func previewAudio(_ generatedID: String, key: String) async throws -> Data {
        try await send(try makeRequest("/voice-previews/\(generatedID)/stream", key: key,
                                   query: [URLQueryItem(name: "output_format", value: "wav")]))
    }

    /// Step 3: keep it as a private voice.
    static func savePreview(_ generatedID: String, name: String, key: String) async throws -> CloudVoice {
        var request = try makeRequest("/voice-previews/\(generatedID)/save", method: "POST", key: key)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["voice_name": String(name.prefix(80)), "language_code": "zh"])
        let data = try await send(request)
        struct Saved: Decodable { let voice_id: String; let name: String?; let preview_url: String? }
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else { throw AppError.message("Breeze 保存音色失败。") }
        return CloudVoice(id: saved.voice_id, provider: .breeze, name: String(name.prefix(40)), demoURL: saved.preview_url)
    }

    static func delete(_ voiceID: String, key: String) async throws {
        _ = try await send(try makeRequest("/voices/\(voiceID)", method: "DELETE", key: key))
    }

    static func downloadPreview(_ url: URL, key: String) async throws -> Data {
        // Preview links may be public CDN links or API links that need the key.
        let headers = url.host?.contains("breeze.blue") == true ? ["xi-api-key": key] : [:]
        return try await CloudTTS.download(url, headers: headers)
    }
}
