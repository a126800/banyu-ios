import XCTest
@testable import PocketCompanion

final class MiniMaxConfigurationTests: XCTestCase {
    func testThreePresetsMatchSourceAPK() throws {
        let config = try VoiceConfiguration.bundled()
        let expected: [(CharacterVoice, String, Double)] = [
            (.load, "Japanese_IntellectualSenior", 0.95),
            (.zj, "Japanese_SportyStudent", 0.88),
            (.lc, "Japanese_InnocentBoy", 0.90)
        ]
        for (character, voiceID, speed) in expected {
            let body = try MiniMaxSpeechRequest.make(character: character, japaneseText: "こんにちは", configuration: config)
            XCTAssertEqual(body.voice_setting.voice_id, voiceID)
            XCTAssertEqual(body.voice_setting.speed, speed, accuracy: 0.000001)
            XCTAssertEqual(body.voice_setting.vol, 1)
            XCTAssertEqual(body.voice_setting.pitch, 0)
            XCTAssertEqual(body.model, "speech-02-hd")
            XCTAssertEqual(body.language_boost, "Japanese")
            XCTAssertFalse(body.stream)
            XCTAssertEqual(body.audio_setting.sample_rate, 44100)
            XCTAssertEqual(body.audio_setting.bitrate, 256000)
            XCTAssertEqual(body.audio_setting.format, "mp3")
            XCTAssertEqual(body.audio_setting.channel, 1)
        }
    }

    func testJSONFieldsHaveExactNamesAndNoExtraEmotion() throws {
        let request = try MiniMaxSpeechRequest.make(character: .load, japaneseText: "こんにちは", configuration: .bundled())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        let setting = try XCTUnwrap(json["voice_setting"] as? [String: Any])
        XCTAssertEqual(Set(setting.keys), Set(["voice_id", "speed", "vol", "pitch"]))
        XCTAssertNotNil(json["audio_setting"])
        XCTAssertNil(json["apiKey"])
        XCTAssertNil(json["authorization"])
    }

    func testTextCleaning() throws {
        XCTAssertEqual(try VoiceText.clean("[narrate]他走过来。\n[emotion:smile][action:close]「こんにちは」（微笑）\n(动作) またね"), "こんにちは\nまたね")
    }

    func testEmptyAndOverlongTextFail() {
        XCTAssertThrowsError(try VoiceText.clean("  "))
        XCTAssertThrowsError(try VoiceText.clean("[narrate]只有旁白"))
        XCTAssertThrowsError(try VoiceText.validate(String(repeating: "あ", count: 2001)))
    }

    func testHexDecodingIsExact() throws {
        let response = Data(#"{"base_resp":{"status_code":0},"data":{"audio":"494433"}}"#.utf8)
        XCTAssertEqual(try MiniMaxAudioDecoder.decode(response), Data("ID3".utf8))
        // ID3 is only a byte-decoding fixture, not actual playable audio.
    }

    func testBrokenHexAndBusinessFailureAreRejected() {
        for hex in ["", "abc", "gg", "49 44"] {
            let json = "{\"base_resp\":{\"status_code\":0},\"data\":{\"audio\":\"\(hex)\"}}"
            XCTAssertThrowsError(try MiniMaxAudioDecoder.decode(Data(json.utf8)))
        }
        XCTAssertThrowsError(try MiniMaxAudioDecoder.decode(Data(#"{"base_resp":{"status_code":1008}}"#.utf8)))
    }
    func testCredentialNormalizationAndCorrectErrorCategories() throws {
        XCTAssertEqual(try MiniMaxCredential.normalize(" Bearer 'test-key' "), "test-key")
        XCTAssertEqual(try MiniMaxCredential.normalize("\u{200B}test-key\n"), "test-key")
        XCTAssertThrowsError(try MiniMaxCredential.normalize("test\nkey"))
        XCTAssertTrue(VoiceError.provider(1004).localizedDescription.contains("鉴权失败"))
        XCTAssertFalse(VoiceError.provider(1004).localizedDescription.contains("余额不足"))
        XCTAssertTrue(VoiceError.provider(1008).localizedDescription.contains("余额不足"))
    }
    func testOptionalLegacyGroupIDDoesNotBlockModernBearerOnlyEndpoint() throws {
        let defaults = UserDefaults.standard, key = EBMiniMax.groupIDPreference
        let previous = defaults.object(forKey: key)
        defer { if let previous { defaults.set(previous, forKey: key) } else { defaults.removeObject(forKey: key) } }
        defaults.removeObject(forKey: key)
        XCTAssertEqual(try EBMiniMax.requestEndpoint("https://api.minimax.cn/v1/t2a_v2").absoluteString, "https://api.minimax.cn/v1/t2a_v2")
        let url = try EBMiniMax.requestEndpoint("https://api.minimax.cn/v1/t2a_v2?GroupId=legacy")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "legacy")
    }

}

@MainActor
final class MiniMaxReferenceServiceTests: XCTestCase {
    func testBackendRejectsNonHTTPSURL() {
        XCTAssertThrowsError(try BackendVoiceService(endpoint: URL(string: "http://example.invalid/api/voice")!))
    }

    func testDirectRejectsEmptyKeyBeforeNetwork() async throws {
        let service = try DirectMiniMaxVoiceService(configuration: .bundled(), apiKey: { " " })
        do {
            _ = try await service.audio(character: .load, text: "こんにちは", inputLanguage: .ja)
            XCTFail("Expected missingKey")
        } catch VoiceError.missingKey { }
        catch { XCTFail("Unexpected error: \(error)") }
    }

    func testChineseRequiresTranslatorBeforeNetwork() async throws {
        let service = try DirectMiniMaxVoiceService(configuration: .bundled(), apiKey: { "OFFLINE_NOT_A_REAL_KEY" })
        do {
            _ = try await service.audio(character: .zj, text: "你好", inputLanguage: .zh)
            XCTFail("Expected missingTranslation")
        } catch VoiceError.missingTranslation { }
        catch { XCTFail("Unexpected error: \(error)") }
    }
}
