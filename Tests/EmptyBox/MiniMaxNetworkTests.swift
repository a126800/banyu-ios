import XCTest
import AVFoundation
@testable import PocketCompanion

private final class MiniMaxMockURL: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, String, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.badServerResponse) }
            let (status,mime,data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type":mime])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self,didFailWithError:error) }
    }
    override func stopLoading() {}
}

@MainActor
final class MiniMaxNetworkTests: XCTestCase {
    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [MiniMaxMockURL.self]
        let session = URLSession(configuration:config)
        addTeardownBlock { session.invalidateAndCancel(); MiniMaxMockURL.handler = nil }
        return session
    }
    private func json(_ request: URLRequest) throws -> [String:Any] {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }; var bytes=[UInt8](repeating:0,count:4096); var body=Data()
            while stream.hasBytesAvailable { let count=stream.read(&bytes,maxLength:bytes.count); if count <= 0 { break }; body.append(contentsOf:bytes.prefix(count)) }; data=body
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String:Any])
    }
    func testEachMappedRoleSendsExactConfigurationAndOnlyHeaderKey() async throws {
        let session=session(); let configuration=try VoiceConfiguration.bundled()
        for role in EBRole.allCases {
            var count=0
            MiniMaxMockURL.handler = { request in
                count += 1; let body=try self.json(request); let preset=try XCTUnwrap(configuration.characters[role.miniMaxPreset.rawValue])
                XCTAssertEqual(request.url,configuration.endpoint); XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer offline-user-key")
                XCTAssertEqual(body["model"] as? String,"speech-02-hd"); XCTAssertEqual(body["stream"] as? Bool,false)
                XCTAssertEqual(body["language_boost"] as? String,"Japanese")
                let voice=try XCTUnwrap(body["voice_setting"] as? [String:Any]); XCTAssertEqual(voice["voice_id"] as? String,preset.voice_id)
                XCTAssertEqual(voice["speed"] as? Double,preset.speed); XCTAssertEqual(voice["vol"] as? Int,1); XCTAssertEqual(voice["pitch"] as? Int,0)
                let audio=try XCTUnwrap(body["audio_setting"] as? [String:Any]); XCTAssertEqual(audio["sample_rate"] as? Int,44100); XCTAssertEqual(audio["bitrate"] as? Int,256000); XCTAssertEqual(audio["channel"] as? Int,1); XCTAssertEqual(audio["format"] as? String,"mp3")
                XCTAssertFalse(String(data:try JSONSerialization.data(withJSONObject:body),encoding:.utf8)!.contains("offline-user-key"))
                return (200,"application/json",Data(#"{"base_resp":{"status_code":0},"data":{"audio":"494433"}}"#.utf8))
            }
            let service=try DirectMiniMaxVoiceService(configuration:configuration,session:session,apiKey:{"offline-user-key"})
            let result=try await service.audio(character:role.miniMaxPreset,text:EBMiniMax.previewText,inputLanguage:.ja)
            XCTAssertEqual(result,Data("ID3".utf8)); XCTAssertEqual(count,1)
        }
    }
    func testGroupIDIsNotRequiredAndCopiedBearerPrefixIsNormalized() async throws {
        var count = 0
        MiniMaxMockURL.handler = { request in
            count += 1
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer offline-user-key")
            XCTAssertNil(request.url?.query)
            return (200, "application/json", Data(#"{"base_resp":{"status_code":0},"data":{"audio":"494433"}}"#.utf8))
        }
        let service = try DirectMiniMaxVoiceService(configuration: .bundled(), session: session(), apiKey: { "  Bearer offline-user-key\n" })
        _ = try await service.audio(character: .load, text: "こんにちは", inputLanguage: .ja)
        XCTAssertEqual(count, 1)
    }
    func testHTTPAuthFailurePreservesRedactedProviderReasonWithoutRetry() async throws {
        var count = 0
        MiniMaxMockURL.handler = { _ in
            count += 1
            return (401, "application/json", Data(#"{"base_resp":{"status_code":1004,"status_msg":"invalid api key offline-key"},"trace_id":"trace-1004"}"#.utf8))
        }
        let service = try DirectMiniMaxVoiceService(configuration: .bundled(), session: session(), apiKey: { "offline-key" })
        do { _ = try await service.audio(character: .lc, text: "こんにちは", inputLanguage: .ja); XCTFail("Expected auth error") }
        catch {
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("1004")); XCTAssertTrue(message.contains("鉴权失败"))
            XCTAssertTrue(message.contains("trace-1004")); XCTAssertFalse(message.contains("offline-key"))
        }
        XCTAssertEqual(count, 1)
    }
    func testChineseTranslationAndAlreadyJapaneseSkip() async throws {
        var calls=0; var seen=""
        MiniMaxMockURL.handler = { request in
            seen=try self.json(request)["text"] as? String ?? ""
            return (200,"application/json",Data(#"{"base_resp":{"status_code":0},"data":{"audio":"494433"}}"#.utf8))
        }
        let service=try DirectMiniMaxVoiceService(configuration:.bundled(),session:session(),apiKey:{"offline"},translateToJapanese:{ text in calls += 1; XCTAssertEqual(text,"你好"); return "こんにちは" })
        _ = try await service.audio(character:.load,text:"[narrate]旁白\n[action:smile]你好（微笑）",inputLanguage:.zh)
        XCTAssertEqual(calls,1); XCTAssertEqual(seen,"こんにちは")
        _ = try await service.audio(character:.lc,text:EBMiniMax.previewText,inputLanguage:.ja); XCTAssertEqual(calls,1); XCTAssertEqual(seen,EBMiniMax.previewText)
        XCTAssertTrue(EBMiniMax.shouldTranslate("你好")); XCTAssertFalse(EBMiniMax.shouldTranslate("こんにちは"))
    }
    func testHTTPAndProviderFailuresMakeNoAutomaticRetry() async throws {
        let service=try DirectMiniMaxVoiceService(configuration:.bundled(),session:session(),apiKey:{"offline"})
        for status in [401,403,429,500] {
            var count=0; MiniMaxMockURL.handler={_ in count += 1; return (status,"application/json",Data("{}".utf8))}
            do { _ = try await service.audio(character:.load,text:"こんにちは",inputLanguage:.ja); XCTFail("Expected HTTP error") } catch { XCTAssertEqual(error as? VoiceError,.http(status)) }
            XCTAssertEqual(count,1)
        }
        var count=0; MiniMaxMockURL.handler={_ in count += 1; return (200,"application/json",Data(#"{"base_resp":{"status_code":1008}}"#.utf8))}
        do { _ = try await service.audio(character:.load,text:"こんにちは",inputLanguage:.ja); XCTFail("Expected business error") } catch { XCTAssertEqual(error as? VoiceError,.provider(1008)) }; XCTAssertEqual(count,1)
    }
    func testBackendContractUsesLoginBearerAndReturnsBinaryMP3() async throws {
        MiniMaxMockURL.handler={request in
            let body=try self.json(request); XCTAssertEqual(body["character"] as? String,"zj"); XCTAssertEqual(body["inputLanguage"] as? String,"ja")
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer login-session-token")
            XCTAssertEqual(Set(body.keys),["character","text","inputLanguage"])
            return (200,"audio/mpeg",Data("ID3".utf8))
        }
        let service=try BackendVoiceService(endpoint:URL(string:"https://backend.invalid/api/voice")!,session:session(),accessToken:{"login-session-token"})
        let audio=try await service.audio(character:.zj,text:EBMiniMax.previewText,inputLanguage:.ja); XCTAssertEqual(audio,Data("ID3".utf8))
    }
    func testBackendRejectsNoLoginBeforeNetwork() async throws {
        var count=0; MiniMaxMockURL.handler={_ in count += 1; return (200,"audio/mpeg",Data([1]))}
        let service=try BackendVoiceService(endpoint:URL(string:"https://backend.invalid/api/voice")!,session:session())
        do { _ = try await service.audio(character:.load,text:EBMiniMax.previewText,inputLanguage:.ja); XCTFail("Login required") } catch { XCTAssertEqual(error as? VoiceError,.missingKey) }; XCTAssertEqual(count,0)
    }
    func testRealMP3DecodesAndPlaysAtUnitRate() async throws {
        let bundle=Bundle(for:MiniMaxNetworkTests.self)
        let url=try XCTUnwrap(bundle.url(forResource:"synthetic-preview",withExtension:"mp3"))
        let data=try Data(contentsOf:url)
        let decoded=try AVAudioPlayer(data:data); XCTAssertGreaterThan(decoded.duration,0.9)
        let voice=Voice(); try voice.play(data)
        XCTAssertTrue(voice.playing); XCTAssertEqual(voice.playbackRate,1)
        try await Task.sleep(nanoseconds:120_000_000); XCTAssertGreaterThan(voice.playbackTime,0)
        voice.pauseFilePlayback(); XCTAssertTrue(voice.playbackPaused); XCTAssertEqual(voice.lips.opening,0)
        voice.stopPlayback(); XCTAssertFalse(voice.playing); XCTAssertEqual(voice.lips.opening,0)
    }
}
