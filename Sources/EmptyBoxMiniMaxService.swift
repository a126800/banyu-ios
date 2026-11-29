import Foundation

@MainActor
public protocol VoiceAudioService {
    func audio(character: CharacterVoice, text: String, inputLanguage: VoiceInputLanguage) async throws -> Data
}

/// Default integration: app calls its own HTTPS backend; backend owns the provider key.
@MainActor
public final class BackendVoiceService: VoiceAudioService {
    private let endpoint: URL
    private let session: URLSession
    private let accessToken: () async throws -> String?

    public init(endpoint: URL, session: URLSession = .shared,
                accessToken: @escaping () async throws -> String? = { nil }) throws {
        guard endpoint.scheme?.lowercased() == "https", endpoint.host != nil else { throw VoiceError.endpointRequiresHTTPS }
        self.endpoint = endpoint
        self.session = session
        self.accessToken = accessToken
    }

    public func audio(character: CharacterVoice, text: String, inputLanguage: VoiceInputLanguage) async throws -> Data {
        struct Body: Encodable { let character: CharacterVoice; let text: String; let inputLanguage: VoiceInputLanguage }
        let clean = try VoiceText.clean(text)
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        guard let token = try await accessToken(), !token.isEmpty else { throw VoiceError.missingKey }
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(Body(character: character, text: clean, inputLanguage: inputLanguage))
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw VoiceError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw VoiceError.http(http.statusCode) }
        guard http.mimeType?.lowercased() == "audio/mpeg", !data.isEmpty else { throw VoiceError.invalidAudio }
        return data
    }
}

/// Optional BYOK mode. The key belongs to this user and is supplied by their secure storage.
@MainActor
public final class DirectMiniMaxVoiceService: VoiceAudioService {
    private let configuration: VoiceConfiguration
    private let endpoint: URL
    private let session: URLSession
    private let apiKey: () async throws -> String
    private let translate: ((String) async throws -> String)?

    public init(configuration: VoiceConfiguration, endpoint: URL? = nil,
                session: URLSession = .shared,
                apiKey: @escaping () async throws -> String,
                translateToJapanese: ((String) async throws -> String)? = nil) throws {
        let target = endpoint ?? configuration.endpoint
        guard target.scheme?.lowercased() == "https", target.host != nil else { throw VoiceError.endpointRequiresHTTPS }
        self.configuration = configuration
        self.endpoint = target
        self.session = session
        self.apiKey = apiKey
        self.translate = translateToJapanese
    }

    public func audio(character: CharacterVoice, text: String, inputLanguage: VoiceInputLanguage) async throws -> Data {
        let key = try MiniMaxCredential.normalize(try await apiKey())
        let clean = try VoiceText.clean(text)
        let japanese: String
        switch inputLanguage {
        case .ja: japanese = clean
        case .zh:
            guard let translate else { throw VoiceError.missingTranslation }
            japanese = try await translate(clean)
        }
        try Task.checkCancellation()
        let body = try MiniMaxSpeechRequest.make(character: character, japaneseText: japanese, configuration: configuration)
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw VoiceError.invalidResponse }
        guard data.count <= 64 * 1024 * 1024 else { throw VoiceError.invalidAudio }
        guard (200..<300).contains(http.statusCode) else {
            if let failure = MiniMaxAudioDecoder.failure(data, redacting: [key]) { throw failure }
            throw VoiceError.http(http.statusCode)
        }
        return try MiniMaxAudioDecoder.decode(data, redacting: [key])
    }
}
