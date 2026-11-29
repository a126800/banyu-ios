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
    static let groupIDPreference = "emptybox.minimax.groupID"
    enum Region: String, CaseIterable {
        case china, international, custom
        var title: String { switch self { case .china: return "国内开放平台"; case .international: return "国际开放平台"; case .custom: return "自定义地址" } }
        var endpoint: String { self == .international ? "https://api.minimax.io/v1/t2a_v2" : "https://api.minimax.cn/v1/t2a_v2" }
        static func identify(_ endpoint: String) -> Region {
            switch URL(string: endpoint)?.host?.lowercased() {
            case "api.minimax.cn", "api.minimaxi.com": return .china
            case "api.minimax.io", "api.minimax.chat": return .international
            default: return .custom
            }
        }
    }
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
              url.user == nil, url.password == nil, url.fragment == nil else { throw VoiceError.endpointRequiresHTTPS }
        if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
           items.contains(where: { $0.name.caseInsensitiveCompare("GroupId") == .orderedSame }) == false,
           !items.isEmpty { throw VoiceError.endpointRequiresHTTPS }
    }
    static func requestEndpoint(_ input: String) throws -> URL {
        try validateEndpoint(input)
        guard var components = URLComponents(string: input) else { throw VoiceError.endpointRequiresHTTPS }
        let existing = components.queryItems?.first(where: { $0.name.caseInsensitiveCompare("GroupId") == .orderedSame })?.value
        let group = (existing ?? UserDefaults.standard.string(forKey: groupIDPreference) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !group.isEmpty else {
            guard let url = components.url else { throw VoiceError.endpointRequiresHTTPS }
            return url
        }
        var items = components.queryItems ?? []
        if existing == nil { items.append(URLQueryItem(name: "GroupId", value: group)) }
        components.queryItems = items
        guard let url = components.url else { throw VoiceError.endpointRequiresHTTPS }
        return url
    }
    @MainActor
    static func service(binding: EBVoiceBinding, session: URLSession = Services.session, key: (() async throws -> String)? = nil) throws -> DirectMiniMaxVoiceService {
        let endpoint = try requestEndpoint(binding.endpoint)
        return try DirectMiniMaxVoiceService(configuration: .bundled(), endpoint: endpoint, session: session,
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
