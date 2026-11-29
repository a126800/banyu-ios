import XCTest
@testable import PocketCompanion

@MainActor final class VoiceProviderSettingsTests: XCTestCase {
    func testCloudRoutingUsesEachSelectedProviderAndRoleVoice() async throws {
        for provider in [EBVoiceBinding.Provider.volcano, .breeze] {
            for role in EBRole.allCases {
                var binding = EBVoiceBinding()
                binding.provider = provider; binding.kind = .alternative; binding.language = .chinese
                binding.enabled = true; binding.voiceID = "test-" + role.rawValue
                var calls = 0
                let service = EBVoiceService(cloudSynthesis: { text, target, emotion in
                    calls += 1
                    XCTAssertEqual(text, "你好")
                    XCTAssertEqual(target.provider, provider == .volcano ? .volcano : .breeze)
                    XCTAssertEqual(target.voiceID, binding.voiceID)
                    XCTAssertEqual(emotion, "happy")
                    return Data([1, 2, 3])
                })
                let speech = try await service.synthesize("你好", binding: binding, speaker: role, emotion: "happy")
                XCTAssertEqual(calls, 1); XCTAssertEqual(speech.audio, Data([1, 2, 3]))
            }
        }
    }
    func testMimoRoutingUsesSelectedCharacter() async throws {
        for role in EBRole.allCases {
            var binding = EBVoiceBinding()
            binding.provider = .mimo; binding.kind = .alternative; binding.language = .chinese
            binding.voiceID = "default"; binding.enabled = true
            let wav = WAV.make(pcm16: Data(repeating: 0, count: 4_800))
            let service = EBVoiceService(mimoSynthesis: { text, companion, sample in
                XCTAssertEqual(text, "你好"); XCTAssertEqual(companion.embeddedRole, role)
                XCTAssertNil(sample); return wav
            })
            let speech = try await service.synthesize("你好", binding: binding, speaker: role, emotion: "normal")
            XCTAssertFalse(speech.audio.isEmpty)
        }
    }
    func testOldJapaneseBindingDecodesAndNewFieldsRoundTrip() throws {
        let data = Data(#"{"enabled":true,"kind":"alternative","provider":"custom","voiceID":"old-id","endpoint":"https://example.invalid","model":"old","supportsJapaneseSynthesis":true}"#.utf8)
        var binding = try JSONDecoder().decode(EBVoiceBinding.self, from: data)
        XCTAssertEqual(binding.spokenLanguage, .japanese); XCTAssertTrue(binding.ready)
        binding.provider = .breeze; binding.language = .chinese; binding.supportsJapaneseSynthesis = false
        binding.voiceID = ""; binding.providerVoiceIDs = ["volcano": "kept"]
        let restored = try JSONDecoder().decode(EBVoiceBinding.self, from: JSONEncoder().encode(binding))
        XCTAssertEqual(restored, binding); XCTAssertTrue(restored.ready)
    }
    func testSettingsAndChatShareOneStore() {
        let chat = ChatStore(), voice = Voice()
        XCTAssertTrue(chat.emptyBoxStore(voice: voice) === chat.emptyBoxStore(voice: voice))
    }
    func testSharedPlatformRetainsIndependentVoicesAndCharacterData() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("shared-voice-" + UUID().uuidString).appendingPathComponent("archive.json")
        let store = EBStore(player: EBPlayer(Voice()), file: file)
        defer { store.suspend() }
        for role in EBRole.allCases {
            var character = store.character(role)
            character.voice.providerVoiceIDs = ["volcano": "volcano-" + role.rawValue]
            character.displayName = "name-" + role.rawValue
            store.updateCharacter(character)
        }
        let threads = store.archive.sessions.map(\.id)
        try store.useSharedVoiceProvider(.volcano, chat: nil)
        store.setSharedVoiceEnabled(true)
        for role in EBRole.allCases {
            let character = store.character(role)
            XCTAssertEqual(character.voice.provider, .volcano)
            XCTAssertEqual(character.voice.voiceID, "volcano-" + role.rawValue)
            XCTAssertTrue(character.voice.enabled)
            XCTAssertEqual(character.displayName, "name-" + role.rawValue)
        }
        try store.useSharedVoiceProvider(.mimo, chat: nil)
        try store.useSharedVoiceProvider(.volcano, chat: nil)
        XCTAssertEqual(store.archive.sessions.map(\.id), threads)
        for role in EBRole.allCases { XCTAssertEqual(store.character(role).voice.voiceID, "volcano-" + role.rawValue) }
        try await store.flush()
    }

}
