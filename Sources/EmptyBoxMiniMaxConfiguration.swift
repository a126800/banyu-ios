import Foundation

public enum CharacterVoice: String, CaseIterable, Codable, Identifiable, Sendable {
    case load, zj, lc
    public var id: String { rawValue }
    public var title: String {
        switch self { case .load: return "Load"; case .zj: return "左见"; case .lc: return "林创" }
    }
}

public enum VoiceInputLanguage: String, Codable, CaseIterable, Sendable { case ja, zh }

public enum VoiceError: LocalizedError, Equatable {
    case invalidConfiguration, emptyText, textTooLong, missingKey, missingGroupID, missingTranslation
    case invalidResponse, http(Int), provider(Int), invalidAudio, playbackFailed
    case endpointRequiresHTTPS

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration: return "声音配置缺失或不完整。"
        case .emptyText: return "没有可朗读的台词。"
        case .textTooLong: return "请将台词按短句拆分，每次不超过 2000 个字符。"
        case .missingKey: return "请先配置自己的 MiniMax Key。"
        case .missingGroupID: return "MiniMax 还需要账户 GroupId；请到 MiniMax 控制台复制所属组 ID。"
        case .missingTranslation: return "中文配音需要先接入日文翻译服务。"
        case .invalidResponse: return "语音接口响应格式不正确。"
        case .http(let status): return "语音接口返回 HTTP \(status)，请检查账户或接口状态。"
        case .provider(let code): return code == 1004 ? "MiniMax 1004：鉴权失败。请同时检查 API Key、GroupId 和接口区域。" : "MiniMax 业务状态码为 \(code)，请检查额度和音色/模型权限。"
        case .invalidAudio: return "服务没有返回有效音频。"
        case .playbackFailed: return "音频播放失败。"
        case .endpointRequiresHTTPS: return "请配置有效的 HTTPS 语音接口地址。"
        }
    }
}

public struct VoiceConfiguration: Decodable, Sendable {
    public struct Preset: Decodable, Sendable {
        public let name: String
        public let voice_id: String
        public let speed: Double
        public let vol: Int
        public let pitch: Int
    }
    public struct AudioSetting: Codable, Equatable, Sendable {
        public let sample_rate: Int
        public let bitrate: Int
        public let format: String
        public let channel: Int
    }
    public let endpoint: URL
    public let model: String
    public let stream: Bool
    public let language_boost: String
    public let audio_setting: AudioSetting
    public let characters: [String: Preset]

    public static func bundled() throws -> VoiceConfiguration {
        guard let url = Bundle.main.url(forResource: "voices", withExtension: "json", subdirectory: "EmptyBoxVoice/config") else {
            throw VoiceError.invalidConfiguration
        }
        let value = try JSONDecoder().decode(VoiceConfiguration.self, from: Data(contentsOf: url))
        guard value.endpoint.scheme?.lowercased() == "https", value.endpoint.host != nil, !value.model.isEmpty, !value.stream, value.audio_setting.format == "mp3", CharacterVoice.allCases.allSatisfy({ value.characters[$0.rawValue].map { !$0.voice_id.isEmpty && $0.speed > 0 } ?? false }) else {
            throw VoiceError.invalidConfiguration
        }
        return value
    }
}

public struct MiniMaxSpeechRequest: Encodable, Sendable {
    public struct VoiceSetting: Encodable, Equatable, Sendable {
        public let voice_id: String
        public let speed: Double
        public let vol: Int
        public let pitch: Int
    }
    public let model: String
    public let text: String
    public let stream: Bool
    public let voice_setting: VoiceSetting
    public let audio_setting: VoiceConfiguration.AudioSetting
    public let language_boost: String

    public static func make(character: CharacterVoice, japaneseText: String,
                            configuration: VoiceConfiguration) throws -> MiniMaxSpeechRequest {
        try VoiceText.validate(japaneseText)
        guard let preset = configuration.characters[character.rawValue] else {
            throw VoiceError.invalidConfiguration
        }
        return MiniMaxSpeechRequest(model: configuration.model,
            text: japaneseText.trimmingCharacters(in: .whitespacesAndNewlines),
            stream: configuration.stream,
            voice_setting: VoiceSetting(voice_id: preset.voice_id, speed: preset.speed,
                                        vol: preset.vol, pitch: preset.pitch),
            audio_setting: configuration.audio_setting,
            language_boost: configuration.language_boost)
    }
}

public enum VoiceText {
    public static func validate(_ text: String) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw VoiceError.emptyText }
        guard text.count <= 2000 else { throw VoiceError.textTooLong }
    }

    public static func clean(_ text: String) throws -> String {
        try validate(text)
        let result = text.components(separatedBy: .newlines).compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.range(of: #"^\[narrate\]"#, options: [.regularExpression, .caseInsensitive]) != nil { return nil }
            let clean = trimmed
                .replacingOccurrences(of: #"\[(emotion|action):[^\]]*\]"#, with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"（[^）]*）|\([^)]*\)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"[“”「」]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }.joined(separator: "\n")
        try validate(result)
        return result
    }
}

public enum MiniMaxAudioDecoder {
    private struct Reply: Decodable {
        struct Status: Decodable { let status_code: Int }
        struct Payload: Decodable { let audio: String? }
        let base_resp: Status
        let data: Payload?
    }

    public static func decode(_ response: Data) throws -> Data {
        let reply = try JSONDecoder().decode(Reply.self, from: response)
        guard reply.base_resp.status_code == 0 else { throw VoiceError.provider(reply.base_resp.status_code) }
        guard let hex = reply.data?.audio, !hex.isEmpty else { throw VoiceError.invalidAudio }
        let digits = Array(hex.utf8)
        guard digits.count.isMultiple(of: 2) else { throw VoiceError.invalidAudio }
        func nibble(_ value: UInt8) -> UInt8? {
            switch value {
            case 48...57: return value - 48
            case 65...70: return value - 55
            case 97...102: return value - 87
            default: return nil
            }
        }
        var result = Data(capacity: digits.count / 2)
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = nibble(digits[index]), let low = nibble(digits[index + 1]) else {
                throw VoiceError.invalidAudio
            }
            result.append((high << 4) | low)
        }
        return result
    }
}
