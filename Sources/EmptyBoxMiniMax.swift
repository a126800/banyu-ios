import Foundation
import CryptoKit

extension EBRole {
    var miniMaxPreset: CharacterVoice {
        switch self { case .load: return .load; case .zuojian: return .zj; case .linchuang: return .lc }
    }
}

enum EBMiniMax {
    static let keyAccount = "emptybox.minimax.user"
    static let endpointPreference = "emptybox.minimax.endpoint"
    static let previewText = "……来てくれたんだ。ずっと待っていた。"
    // This configuration file is the sole source of model, preset, speed and encoding parameters.
    static func binding(for role: EBRole, preserving original: EBVoiceBinding) throws -> EBVoiceBinding {
        let configuration = try VoiceConfiguration.bundled()
        guard let preset = configuration.characters[role.miniMaxPreset.rawValue],
              let file = Bundle.main.url(forResource: "voices", withExtension: "json", subdirectory: "EmptyBoxVoice/config") else { throw VoiceError.invalidConfiguration }
        var binding = original
        binding.provider = .minimax; binding.kind = .alternative
        binding.voiceID = preset.voice_id; binding.model = configuration.model
        binding.supportsJapaneseSynthesis = true; binding.language = .japanese
        binding.configurationSignature = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
        // Only the user may select a different account-region host; no automatic domain fallback.
        let override = UserDefaults.standard.string(forKey: endpointPreference)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        binding.endpoint = override.isEmpty ? configuration.endpoint.absoluteString : override
        return binding
    }
    static func validateEndpoint(_ input: String) throws {
        guard let url = URL(string: input), url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { throw VoiceError.endpointRequiresHTTPS }
    }
    @MainActor
    static func service(binding: EBVoiceBinding, session: URLSession = Services.session, key: (() async throws -> String)? = nil) throws -> DirectMiniMaxVoiceService {
        try validateEndpoint(binding.endpoint)
        return try DirectMiniMaxVoiceService(configuration: .bundled(), endpoint: URL(string: binding.endpoint), session: session,
            apiKey: key ?? { Secrets.read(keyAccount) })
    }
    static func shouldTranslate(_ spoken: String) -> Bool {
        // Kana makes Japanese explicit. Han-only input remains ambiguous and goes through translation.
        spoken.range(of: #"[ぁ-ゖァ-ヺ]"#, options: .regularExpression) == nil
    }
    static func dialogue(_ text: String, names: [String]) throws -> String {
        try VoiceText.clean(EBText.dialogue(try VoiceText.clean(text), names: names))
    }
    static func safeFailure(_ error: Error) -> String {
        if let voiceError = error as? VoiceError { return voiceError.localizedDescription }
        if error is URLError { return "语音网络请求失败，未自动重试。" }
        return "配音失败，中文已保留，可手动重试。"
    }
}
