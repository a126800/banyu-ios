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
    case invalidConfiguration, emptyText, textTooLong, missingKey, invalidKey, missingTranslation
    case invalidResponse, http(Int), provider(Int), invalidAudio, playbackFailed
    case endpointRequiresHTTPS
    case providerDetail(Int, String, String?)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration: return "声音配置缺失或不完整。"
        case .emptyText: return "没有可朗读的台词。"
        case .textTooLong: return "请将台词按短句拆分，每次不超过 2000 个字符。"
        case .missingKey: return "请先配置自己的 MiniMax Key。"
        case .invalidKey: return "MiniMax Key 格式异常，请只粘贴完整 API Key，不要包含换行或请求代码。"
        case .missingTranslation: return "中文配音需要先接入日文翻译服务。"
        case .invalidResponse: return "语音接口响应格式不正确。"
        case .http(let status): return "语音接口返回 HTTP \(status)，请检查账户或接口状态。"
        case .provider(let code): return Self.providerMessage(code)
        case .providerDetail(let code, let message, let trace):
            return Self.providerMessage(code) + (message.isEmpty ? "" : "\n服务说明：" + message) + (trace.map { "\n请求编号：" + $0 } ?? "")
        case .invalidAudio: return "服务没有返回有效音频。"
        case .playbackFailed: return "音频播放失败。"
        case .endpointRequiresHTTPS: return "请配置有效的 HTTPS 语音接口地址。"
        }
    }
}

extension VoiceError {
    static func providerMessage(_ code: Int) -> String {
        switch code {
        case 1004: return "MiniMax 1004：鉴权失败。请确认这是 MiniMax 开放平台 API Key，且账号与国内／国际接口匹配；已保存不等于服务端验证通过。"
        case 1008: return "MiniMax 1008：余额不足，请检查开放平台账户余额。"
        case 1002, 1039: return "MiniMax 请求过于频繁，请稍后重试（\(code)）。"
        case 2013: return "MiniMax 2013：请求参数无效，请检查所选模型和音色。"
        default: return "MiniMax 请求失败（\(code)），请查看服务说明后重试。"
        }
    }
}

public enum MiniMaxCredential {
    public static func normalize(_ input: String) throws -> String {
        var value = input.replacingOccurrences(of: "\u{200B}", with: "").replacingOccurrences(of: "\u{FEFF}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Users sometimes copy the whole Authorization value rather than just its key.
        if value.lowercased().hasPrefix("bearer ") { value = String(value.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines) }
        if value.count >= 2, let first = value.first, let last = value.last,
           (first == "\"" && last == "\"") || (first == "'" && last == "'") { value = String(value.dropFirst().dropLast()) }
        guard !value.isEmpty else { throw VoiceError.missingKey }
        guard value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              value.unicodeScalars.allSatisfy({ $0.value >= 33 && $0.value <= 126 }) else { throw VoiceError.invalidKey }
        return value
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
        struct Status: Decodable { let status_code: Int; let status_msg: String? }
        struct Payload: Decodable { let audio: String? }
        let base_resp: Status
        let data: Payload?
        let trace_id: String?
    }

    public static func failure(_ response: Data, redacting secrets: [String] = []) -> VoiceError? {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: response), reply.base_resp.status_code != 0 else { return nil }
        guard let raw = reply.base_resp.status_msg, !raw.isEmpty else { return .provider(reply.base_resp.status_code) }
        var message = raw
        for secret in secrets where !secret.isEmpty { message = message.replacingOccurrences(of: secret, with: "[密钥已隐藏]") }
        message = message.replacingOccurrences(of: #"(?i)Bearer\s+\S+"#, with: "Bearer [已隐藏]", options: .regularExpression)
            .replacingOccurrences(of: #"[A-Za-z0-9_\-]{24,}"#, with: "[已隐藏]", options: .regularExpression)
            .replacingOccurrences(of: #"[\r\n\t]+"#, with: " ", options: .regularExpression)
        let trace = reply.trace_id.flatMap { value in value.count <= 80 && value.range(of: #"^[A-Za-z0-9_\-]+$"#, options: .regularExpression) != nil ? value : nil }
        return .providerDetail(reply.base_resp.status_code, String(message.prefix(180)), trace)
    }

    public static func decode(_ response: Data, redacting secrets: [String] = []) throws -> Data {
        let reply = try JSONDecoder().decode(Reply.self, from: response)
        if let failure = failure(response, redacting: secrets) { throw failure }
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
