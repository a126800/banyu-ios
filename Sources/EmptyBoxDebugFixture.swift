#if DEBUG
import Foundation

// Deterministic UI-test fixture only. No game voice is imitated or marked configured in release builds.
@MainActor
struct EBDebugModel: EBModelServing {
    func reply(_ context: EBContext, settings: Settings) async throws -> EBReply {
        try await Task.sleep(nanoseconds: 150_000_000)
        return EBReply(chinese: context.entrance ? "我刚过来，你们在聊什么？" : "我在听，你接着说。",emotion: context.entrance ? "shy" : "happy")
    }
    func translate(_ chinese: String, character: EBCharacter, persona: String, emotion: String, glossary: String, settings: Settings) async throws -> String { "聞いているよ。" }
}
@MainActor
struct EBDebugSynth: EBVoiceSynthesizing {
    func synthesize(_ japanese: String, binding: EBVoiceBinding, speaker: EBRole, emotion: String) async throws -> EBSpeech {
        // Audibly identifiable tone, not a substituted character voice. Tests exercise the real Voice meter.
        var pcm = Data(); let rate = 24_000, seconds = 12
        let hz = speaker == .load ? 280.0 : 220.0
        for frame in 0..<(rate * seconds) {
            let t = Double(frame) / Double(rate)
            let envelope = pow(max(0,sin(t * 8)),2) * 0.4
            var sample = Int16(sin(2 * Double.pi * hz * t) * envelope * Double(Int16.max)).littleEndian
            withUnsafeBytes(of: &sample) { pcm.append(contentsOf:$0) }
        }
        return EBSpeech(audio:WAV.make(pcm16:pcm))
    }
}
#endif
