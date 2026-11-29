import Foundation

final class FixtureProtocol: URLProtocol {
    static var respond: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, body) = try Self.respond!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

@main
enum IntegrationSmoke {
    static func main() async throws {
        // Companion.allCases now also carries the three Empty Box characters merged into the
        // main Room/Chat roster (see Companion.embeddedRole) — 大肥鱼 plus 左见/林创/L.
        precondition(Companion.allCases == [.deepseekChan, .zuojian, .linchuang, .load])
        precondition(ReplyStream.preview(#"{"text":"边生成\n边显示","emotion":"happy"}"#) == "边生成\n边显示")
        precondition(ReplyStream.preview(#"{"text":"尚未结束"#) == "尚未结束")
        precondition(ReplyStream.emotion(#"{"emotion": "Happy", "text":"嗨"#) == "happy")
        precondition(ReplyStream.emotion(#"{"text":"还没写情绪"#) == nil)
        var chunker = SpeechChunker()
        let spokenText = "诶嘿，你终于来啦！本鱼刚才还在想你呢。今天过得怎么样呀？有没有好好吃饭，别又只喝奶茶哦～我跟你说，我今天看到一条会发光的水母！"
        var spoken: [String] = []
        for count in 1...spokenText.count { spoken += chunker.take(String(spokenText.prefix(count)), final: false) }
        spoken += chunker.take(spokenText, final: true)
        precondition(spoken.first == "诶嘿，你终于来啦！", "first sentence must be spoken on its own")
        precondition(spoken.joined() == spokenText.replacingOccurrences(of: " ", with: ""), "chunks must cover the whole reply")
        precondition(spoken.count <= 4)
        var cloneChunker = SpeechChunker()
        cloneChunker.firstMinimum = 8; cloneChunker.laterMinimum = 50; cloneChunker.laterLimit = 120
        let cloned = cloneChunker.take(spokenText, final: true)
        precondition(cloned.first.map { SpeechChunker.speakable($0) >= 8 } == true, "cloned voice never starts with a tiny clip")
        precondition(cloned.joined() == spokenText.replacingOccurrences(of: " ", with: ""))
        let pcm = Data((0..<48_000).flatMap { index -> [UInt8] in
            let value = Int16(index > 12_000 && index < 36_000 ? (index % 40 < 20 ? 9_000 : -9_000) : 0)
            return [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
        })
        let wav = WAV.make(pcm16: pcm)
        let parsed = WAV.parse(wav)
        precondition(parsed?.sampleRate == 24_000 && parsed?.channels == 1 && parsed?.bits == 16 && parsed?.samples == pcm)
        precondition(WAV.pcmPayload(wav) == pcm && WAV.pcmPayload(pcm) == pcm)
        let trimmed = WAV.trimReference(pcm, sampleRate: 24_000, maxSeconds: 12)
        precondition(trimmed.count < pcm.count && trimmed.count >= 24_000 * 2, "silence around the reference voice is trimmed")
        let legacy = try JSONDecoder().decode(Conversation.self, from: Data(#"{"messages":[{"role":"user","text":"hi"}],"memories":[]}"#.utf8))
        precondition(legacy.messages.first?.text == "hi" && legacy.messages.first?.images.isEmpty == true)
        precondition(legacy.affinity == 25 && legacy.relationship == "熟悉")
        var rules = legacy
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let midday = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!
        precondition(rules.allowsProactive(at: midday, calendar: calendar))
        rules.markProactive(at: midday, calendar: calendar)
        precondition(!rules.allowsProactive(at: midday.addingTimeInterval(1799), calendar: calendar))
        precondition(rules.allowsProactive(at: midday.addingTimeInterval(1800), calendar: calendar))
        for index in 1...4 { rules.markProactive(at: midday.addingTimeInterval(Double(index) * 1800), calendar: calendar) }
        precondition(!rules.allowsProactive(at: midday.addingTimeInterval(9000), calendar: calendar))
        precondition(!legacy.allowsProactive(at: midday.addingTimeInterval(39600), calendar: calendar))
        let oldSettings = try JSONDecoder().decode(Settings.self, from: Data(#"{"provider":"relay","deepSeekModel":"a","relayURL":"","relayModel":"b","autoVoice":true,"autoMemory":true,"cloneRoles":[]}"#.utf8))
        precondition(oldSettings.visionModel == nil && oldSettings.imageModel == nil && oldSettings.proactive == nil)
        let deviceA = UUID().uuidString, deviceB = UUID().uuidString
        var a = SyncArchive(), b = SyncArchive()
        let m1 = Memory(text: "one", manual: true), m2 = Memory(text: "two", manual: true)
        try a.capture(personas: [:], conversations: ["deepseekChan": Conversation(memories: [m1])], device: deviceA, previouslySeen: [])
        try b.capture(personas: [:], conversations: ["deepseekChan": Conversation(memories: [m2])], device: deviceB, previouslySeen: [])
        try a.merge(b)
        let baseline = Set(a.records.keys)
        let combined = try a.materialized()
        precondition(combined.conversations["deepseekChan"]?.memories.count == 2)
        try a.capture(personas: [:], conversations: ["deepseekChan": Conversation(memories: [m1])], device: deviceA, previouslySeen: baseline)
        try b.merge(a)
        let sealed = try SyncEncryption.seal(b, password: "test-passphrase")
        let roundtrip = try SyncEncryption.open(sealed, password: "test-passphrase").materialized()
        precondition(roundtrip.conversations["deepseekChan"]?.memories.map(\.id) == [m1.id])
        do { _ = try SyncEncryption.open(sealed, password: "wrong-passphrase"); fatalError("Wrong password accepted") } catch {}

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        Services.session = URLSession(configuration: config)
        FixtureProtocol.respond = { request in
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
            switch request.url!.path {
            case "/proxy/v1/models", "/proxy/v1/chat/completions": return (404, Data(#"{"error":{"message":"Missing route"}}"#.utf8))
            case "/proxy/models": return (200, Data(#"{"models":["alpha",{"id":"beta"},"alpha"]}"#.utf8))
            case "/proxy/chat/completions": return (200, Data(#"{"choices":[{"message":{"content":[{"type":"text","text":"OK"}]}}]}"#.utf8))
            case "/v1/chat/completions" where request.url?.host == "api.xiaomimimo.com":
                return (200, Data(#"{"choices":[{"message":{"content":null,"audio":{"data":"UklGRg=="}}}]}"#.utf8))
            default: fatalError("Unexpected path: \(request.url!.path)")
            }
        }
        var settings = Settings(); settings.provider = .relay
        settings.relayURL = "https://fixture.invalid/proxy/"; settings.relayModel = "alpha"
        let models = try await Services.models(settings: settings, key: "fixture")
        precondition(models == ["alpha", "beta"])
        try await Services.test(settings, key: "fixture")
        let spokenData = try await Services.speech("你好", role: .deepseekChan, sample: nil, key: "fixture")
        precondition(spokenData == Data("RIFF".utf8))
        print("PASS: speech chunking, emotion parsing, WAV helpers; encrypted merge, deletions, wrong passphrase; relay route fallback, model list, text parts, MiMo response fixtures")
    }
}
