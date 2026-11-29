import Foundation

/// Speaks a reply with as little delay as possible:
/// - the first sentence is sent to MiMo while the text model is still writing,
/// - later sentences are synthesized ahead (in parallel) and played strictly in order,
/// - built-in voices start playing on the first streamed PCM chunk.
/// The whole utterance is also collected into one WAV so the message can be replayed later.
@MainActor
final class SpeechPipeline {
    struct Output {
        let file: String
        let duration: Double
    }

    private let voice: Voice
    private let role: Companion
    private let sample: URL?
    private let cloud: CloudTarget?
    /// Collect everything, then play once with AVAudioPlayer (no AVAudioEngine streaming).
    private let compat: Bool
    private let lookahead: Int
    private let maxInFlight: Int
    private var inFlight = 0
    private var emotion: String?
    private var chunker = SpeechChunker()
    private var texts: [String] = []
    private var audio: [Data] = []
    private var done: [Bool] = []
    private var forwarded: [Int] = []
    private var tasks: [Task<Void, Never>] = []
    private var playIndex = 0
    private var closed = false
    private var cancelled = false
    private var finalized = false
    private var started = false
    private var collected = Data()
    private var result: Output?
    private var waiters: [CheckedContinuation<Output?, Never>] = []
    private(set) var lastText = ""
    private(set) var error: Error?
    var onStart: (() -> Void)?

    var hasStarted: Bool { started }

    init(voice: Voice, role: Companion, sample: URL?, emotion: String? = nil, cloud: CloudTarget? = nil, compat: Bool = false) {
        self.compat = compat
        self.voice = voice
        self.role = role
        self.sample = cloud == nil ? sample : nil
        self.cloud = cloud
        self.emotion = emotion
        // Cloned voices: one request at a time (parallel clone requests get rate-limited and used to
        // drop whole sentences), bigger pieces so there are fewer requests, and a first piece long enough
        // to sound like the reference voice.
        lookahead = 2
        if let cloud {
            // Volcano streams fine in parallel; Breeze plans have a small concurrency limit.
            maxInFlight = cloud.provider == .breeze ? 1 : 2
        } else {
            maxInFlight = sample == nil ? 2 : 1
        }
        // Short-ish pieces: MiMo's clone model stops early on long text ("只念了一半").
        if cloud == nil, sample != nil { chunker.firstMinimum = 8; chunker.laterMinimum = 22; chunker.laterLimit = 56 }
    }

    func setEmotion(_ value: String) {
        if emotion == nil { emotion = value }
    }

    /// Feed the visible reply text while it streams in.
    func update(_ text: String) {
        guard !closed, !cancelled else { return }
        lastText = text
        for piece in chunker.take(text, final: false) { enqueue(piece) }
    }

    /// Everything that should be spoken is known: the rest of the first message plus follow-up bubbles.
    func finish(text: String, extra: [String]) {
        guard !closed, !cancelled else { return }
        // Follow-up bubbles continue the same text, so they are split by the same rules (no oversized piece).
        let followUps = extra.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let whole = followUps.isEmpty ? text : text + "\n" + followUps.joined(separator: "\n")
        for piece in chunker.take(whole, final: true) { enqueue(piece) }
        closed = true
        flush()
    }

    /// Resolves once every sentence has been synthesized (playback may still be running).
    func wait() async -> Output? {
        if finalized { return result }
        return await withCheckedContinuation { waiters.append($0) }
    }

    func cancel(stopAudio: Bool = true) {
        guard !cancelled else { return }
        cancelled = true
        for task in tasks { task.cancel() }
        if stopAudio, started, voice.isStreaming || compat { voice.stopPlayback() }
        resolve(nil)
    }

    private func enqueue(_ raw: String) {
        let piece = Services.cleanNarration(raw)
        guard SpeechChunker.speakable(piece) > 0 else { return }
        texts.append(piece)
        audio.append(Data())
        done.append(false)
        forwarded.append(0)
        pump()
    }

    private func pump() {
        while !cancelled, tasks.count < texts.count, tasks.count < playIndex + lookahead, inFlight < maxInFlight {
            launch(tasks.count)
        }
    }

    private func launch(_ index: Int) {
        let text = texts[index], role = role, sample = sample, cloud = cloud, emotion = emotion
        let style = sample == nil ? Services.speechStyle(for: emotion) : Services.cloneStyle(for: emotion)
        inFlight += 1
        tasks.append(Task { [weak self] in
            var failure: Error?
            let waits: [UInt64] = [700_000_000, 1_600_000_000, 3_200_000_000]
            for attempt in 0...waits.count {
                do {
                    if let cloud {
                        try await CloudTTS.stream(text, target: cloud, emotion: emotion) { data in
                            await self?.received(data, at: index)
                        }
                    } else if let sample {
                        // Cloned voices arrive in one piece anyway: check it is complete before it is heard.
                        let data = try await Self.completeClone(text, style: style, role: role, sample: sample, depth: 0)
                        await self?.received(data, at: index)
                    } else {
                        try await Services.speechStream(text, style: style, role: role, sample: nil) { data in
                            await self?.received(data, at: index)
                        }
                    }
                    failure = nil
                    break
                } catch {
                    failure = error
                    if Task.isCancelled || error is CancellationError || attempt == waits.count { break }
                    // Retry only if nothing of this piece has been played yet (otherwise it would repeat).
                    guard await self?.discardUnplayed(at: index) == true else { break }
                    try? await Task.sleep(nanoseconds: waits[attempt])
                }
            }
            await self?.completed(index, error: failure)
        })
    }

    private final class Collector { var data = Data() }

    /// Synthesizes with the cloned voice and verifies the audio is as long as the text needs.
    /// If MiMo stopped early (finish reason "length", or clearly too short), the text is split and redone.
    nonisolated private static func completeClone(_ text: String, style: String, role: Companion, sample: URL, depth: Int) async throws -> Data {
        let box = Collector()
        let reason = try await Services.speechStream(text, style: style, role: role, sample: sample) { chunk in box.data.append(chunk) }
        let seconds = Double(box.data.count) / 48_000
        let characters = SpeechChunker.speakable(text)
        let truncated = reason == "length" || (characters >= 6 && seconds < Double(characters) * 0.12)
        if truncated, depth < 2, let (first, second) = halves(text) {
            let head = try await completeClone(first, style: style, role: role, sample: sample, depth: depth + 1)
            let tail = try await completeClone(second, style: style, role: role, sample: sample, depth: depth + 1)
            return head + tail
        }
        guard !box.data.isEmpty else { throw AppError.message("MiMo 没有返回可播放的语音。") }
        return box.data
    }

    /// Splits near the middle, preferring punctuation, so each half stays a natural phrase.
    nonisolated static func halves(_ text: String) -> (String, String)? {
        let chars = Array(text)
        guard SpeechChunker.speakable(text) >= 6, chars.count >= 4 else { return nil }
        let middle = chars.count / 2
        let marks: Set<Character> = ["。", "！", "？", "!", "?", "；", ";", "，", ",", "、", "…", "～", "~", "：", " "]
        var best: Int?
        for distance in 0..<(chars.count / 2) {
            for index in [middle + distance, middle - distance] where index > 1 && index < chars.count - 1 {
                if marks.contains(chars[index]) { best = index + 1; break }
            }
            if best != nil { break }
        }
        let cut = best ?? middle
        let first = String(chars[..<cut]).trimmingCharacters(in: .whitespaces)
        let second = String(chars[cut...]).trimmingCharacters(in: .whitespaces)
        guard SpeechChunker.speakable(first) > 0, SpeechChunker.speakable(second) > 0 else { return nil }
        return (first, second)
    }

    /// Clears partial audio for a piece that has not reached the speaker yet, so it can be retried cleanly.
    private func discardUnplayed(at index: Int) -> Bool {
        guard !cancelled, index < audio.count, forwarded[index] == 0 else { return false }
        audio[index] = Data()
        return true
    }

    private func received(_ data: Data, at index: Int) {
        guard !cancelled, index < audio.count else { return }
        audio[index].append(data)
        if index == playIndex { flush() }
    }

    private func completed(_ index: Int, error: Error?) {
        guard index < done.count else { return }
        inFlight = max(0, inFlight - 1)
        done[index] = true
        if let error, !(error is CancellationError) {
            if self.error == nil { self.error = error }
            failedPieces += 1
        }
        flush()
        pump()
    }

    /// Pieces that could not be synthesized even after retries (shown to the user instead of silently skipping).
    private(set) var failedPieces = 0

    private func flush() {
        guard !cancelled else { return }
        while playIndex < texts.count {
            let available = audio[playIndex].count
            if available > forwarded[playIndex] {
                let slice = audio[playIndex].subdata(in: forwarded[playIndex]..<available)
                forwarded[playIndex] = available
                deliver(slice)
                if cancelled { return }
            }
            guard done[playIndex] else { break }
            playIndex += 1
            pump()
        }
        if closed, playIndex >= texts.count { finalize() }
    }

    private func deliver(_ data: Data) {
        if compat {
            // Played as one file in finalize().
            collected.append(data)
            return
        }
        if !started {
            LaunchGuard.mark("开始流式播放语音")
            do { try voice.beginStream() } catch {
                self.error = error
                cancel(stopAudio: false)
                return
            }
            started = true
            onStart?()
        } else if !voice.isStreaming {
            // The user stopped playback (or started recording): stop synthesizing too.
            cancel(stopAudio: false)
            return
        }
        collected.append(data)
        voice.appendStream(data)
    }

    private func finalize() {
        guard !finalized else { return }
        if compat, !cancelled, collected.count > 4_800 {
            LaunchGuard.mark("兼容模式播放语音")
            do {
                try voice.play(WAV.make(pcm16: collected))
                started = true
                onStart?()
            } catch {
                self.error = error
            }
        }
        if started, !compat { voice.finishStream() }
        var output: Output?
        if collected.count > 4_800, let saved = try? MediaLibrary.saveAudio(WAV.make(pcm16: collected)) {
            output = Output(file: saved.file, duration: saved.duration)
        }
        resolve(output)
    }

    private func resolve(_ output: Output?) {
        guard !finalized else { return }
        finalized = true
        result = output
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume(returning: output) }
    }
}
