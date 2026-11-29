import AVFoundation
import SwiftUI
import Speech
import Accelerate

@MainActor
final class LipLevel: ObservableObject {
    @Published var opening = 0.0
    @Published var form = 0.0
}

/// Reads the live mouth level for a small piece of UI, so its parent does not redraw at 60 fps.
struct LipSync<Content: View>: View {
    @ObservedObject var lips: LipLevel
    let content: (Double, Double) -> Content

    init(_ lips: LipLevel, @ViewBuilder content: @escaping (Double, Double) -> Content) {
        self.lips = lips
        self.content = content
    }

    var body: some View { content(lips.opening, lips.form) }
}

@MainActor
final class Voice: ObservableObject {
    /// Mouth level changes ~60× a second while she talks. It lives in its own small object so only the
    /// Live2D stage and the sound bars redraw, not the whole room (that used to make everything stutter).
    let lips = LipLevel()
    private(set) var opening: Double {
        get { lips.opening }
        set { lips.opening = newValue }
    }
    private(set) var mouthForm: Double {
        get { lips.form }
        set { lips.form = newValue }
    }
    @Published private(set) var playing = false
    @Published private(set) var recording = false
    @Published private(set) var finalizing = false
    @Published private(set) var transcript = ""
    @Published var problem: String?

    @Published private(set) var playbackPaused = false
    private var player: AVAudioPlayer?
    private var analysisFile: AVAudioFile?
    private var analysisBuffer: AVAudioPCMBuffer?
    private var analysisURL: URL?
    private var analysisSamples = [Float](repeating: 0, count: 2048)
    private var analysisPosition = 0
    private var analysisCount = 0
    private var fftSetup: FFTSetup?
    private var meter: Task<Void, Never>?
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recordingID = UUID()
    private var finishDeadline: Task<Void, Never>?
    private var silenceDeadline: Task<Void, Never>?
    private var automaticFinish = false
    private var completed: ((String) -> Void)?

    // Streaming playback state (24 kHz mono PCM16 from MiMo)
    private struct StreamChunk {
        var start: Int64            // position on the utterance timeline (frames)
        let samples: [Float]
        let levels: [Float]
        let forms: [Float]
        var end: Int64 { start + Int64(samples.count) }
    }
    private static let streamFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!
    private static let streamHop = 400
    private let streamEngine = AVAudioEngine()
    private let streamNode = AVAudioPlayerNode()
    private var streamAttached = false
    private var streamActive = false
    private var streamFinished = false
    private var streamPending = 0
    private var streamToken = UUID()
    private var streamGeneration = 0
    private var streamLeftover: UInt8?
    private var streamChunks: [StreamChunk] = []
    private var streamScheduledEnd: Int64 = 0
    private var streamTimeOffset: Int64 = 0
    private var streamPosition: Int64 = 0
    private var streamLow: Float = 0
    private var streamRestarts = 0
    private var configObserver: NSObjectProtocol?

    var playbackTime: Double { player?.currentTime ?? 0 }
    var playbackRate: Float { player?.rate ?? 1 }

    func play(_ audio: Data) throws {
        LaunchGuard.mark("播放语音文件（\(audio.count / 1024) KB）")
        stopPlayback()
        guard !recording && !finalizing else { throw AppError.message("正在录音，请先结束录音。") }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        do {
            let wave = audio.starts(with: Array("RIFF".utf8))
            let next = try AVAudioPlayer(data: audio)
            next.enableRate = false; next.rate = 1 // TTS already applies configured speed.
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("pc-play-" + UUID().uuidString + (wave ? ".wav" : ".mp3"))
            try? audio.write(to: file, options: .atomic)
            if let decoded = try? AVAudioFile(forReading: file),
               let buffer = AVAudioPCMBuffer(pcmFormat: decoded.processingFormat, frameCapacity: 4096) {
                analysisURL = file
                analysisFile = decoded
                analysisBuffer = buffer
                analysisSamples = [Float](repeating: 0, count: 2048)
                analysisPosition = 0; analysisCount = 0
                fftSetup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))
            } else {
                try? FileManager.default.removeItem(at: file)
            }
            next.isMeteringEnabled = true
            guard next.play() else { throw AppError.message("无法开始播放语音。") }
            player = next
            playing = true
        } catch {
            stopPlayback()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        meter = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.updateMeter() == true else { return }
                try? await Task.sleep(nanoseconds: 33_333_333)
            }
        }
    }

    func pauseFilePlayback() {
        guard let player, playing else { return }
        player.pause(); playbackPaused = true; opening = 0; mouthForm = 0
    }

    func resumeFilePlayback() {
        guard playbackPaused, let player else { return }
        playbackPaused = false
        if !player.play() { stopPlayback() }
    }

    private func updateMeter() -> Bool {
        if playbackPaused { return true }
        guard let player = player, player.isPlaying else {
            stopPlayback()
            return false
        }
        player.updateMeters()
        let level = Double(player.averagePower(forChannel: 0))
        let target = level < -48 ? 0 : min(1, pow(10, level / 20) * 2.4)
        let newOpening = abs(target - opening) < 0.018 ? target : 0.3 * opening + 0.7 * target
        let targetForm = analyzeForm(player.currentTime) ?? mouthForm
        let newForm = abs(targetForm - mouthForm) < 0.025 ? targetForm : 0.42 * mouthForm + 0.58 * targetForm
        if mouthForm != newForm { mouthForm = newForm }
        if opening != newOpening { opening = newOpening }
        return true
    }

    // Reads decoded frames up to the audio player's clock, so visemes follow rendered audio rather than TTS text timing.
    private func analyzeForm(_ currentTime: TimeInterval) -> Double? {
        guard let file = analysisFile, let buffer = analysisBuffer,
              let channels = buffer.floatChannelData, let setup = fftSetup else { return nil }
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate > 0 else { return nil }
        let targetFrame = min(file.length, AVAudioFramePosition(currentTime * sampleRate))
        if targetFrame - file.framePosition > 4096 {
            file.framePosition = max(0, targetFrame - 2048)
            analysisCount = 0; analysisPosition = 0
        }
        let advance = targetFrame - file.framePosition
        if advance > 0 {
            var remaining = advance
            while remaining > 0 {
                let frames = AVAudioFrameCount(min(Int64(remaining), Int64(buffer.frameCapacity)))
                do { try file.read(into: buffer, frameCount: frames) }
                catch { break }
                guard buffer.frameLength > 0 else { break }
                let channelCount = max(1, Int(buffer.format.channelCount))
                for frame in 0..<Int(buffer.frameLength) {
                    var mixed: Float = 0
                    for channel in 0..<channelCount { mixed += channels[channel][frame] }
                    analysisSamples[analysisPosition] = mixed / Float(channelCount)
                    analysisPosition = (analysisPosition + 1) & 2047
                    analysisCount = min(2048, analysisCount + 1)
                }
                remaining -= Int64(buffer.frameLength)
            }
        }
        guard analysisCount >= 1024 else { return nil }
        var window = [Float](repeating: 0, count: 2048)
        let start = analysisCount == 2048 ? analysisPosition : 0
        for index in 0..<analysisCount { window[2048 - analysisCount + index] = analysisSamples[(start + index) & 2047] }
        var weights = [Float](repeating: 0, count: 2048)
        vDSP_hann_window(&weights, 2048, Int32(vDSP_HANN_NORM))
        for i in window.indices { window[i] *= weights[i] }
        var real = [Float](repeating: 0, count: 1024), imaginary = [Float](repeating: 0, count: 1024)
        var power = [Float](repeating: 0, count: 1024)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                window.withUnsafeBufferPointer { samples in
                    samples.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: 1024) { packed in
                        vDSP_ctoz(packed, 2, &split, 1, 1024)
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, 11, FFTDirection(FFT_FORWARD))
                power.withUnsafeMutableBufferPointer { output in vDSP_zvmags(&split, 1, output.baseAddress!, 1, 1024) }
            }
        }
        let binWidth = sampleRate / 2048
        func energy(_ lower: Double, _ upper: Double) -> Double {
            let first = max(1, Int(lower / binWidth)), last = min(1023, Int(upper / binWidth))
            guard first < last else { return 0 }
            return power[first...last].reduce(0) { $0 + Double($1) }
        }
        let low = energy(180, 700), middle = energy(700, 1800), high = energy(1800, min(5200, sampleRate * 0.46))
        let total = low + middle + high
        guard total > 1e-12 else { return 0 }
        // Low/mid spectral dominance approximates rounded vowels; high-band consonants pull the mouth back toward neutral.
        return max(-1, min(1, ((low + middle * 0.55) / total - 0.52) * 2.7))
    }

    func stopPlayback() {
        playbackPaused = false
        meter?.cancel()
        meter = nil
        let wasActive = player != nil || streamActive
        resetStream()
        player?.stop()
        player = nil
        if opening != 0 { opening = 0 }
        if mouthForm != 0 { mouthForm = 0 }
        analysisFile = nil; analysisBuffer = nil
        if let url = analysisURL { try? FileManager.default.removeItem(at: url) }
        analysisURL = nil
        if let setup = fftSetup { vDSP_destroy_fftsetup(setup) }
        fftSetup = nil; analysisPosition = 0; analysisCount = 0
        if playing { playing = false }
        if wasActive { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }


    // MARK: - Streaming playback

    /// True from the first streamed sample until the utterance has fully played (or was stopped).
    var isStreaming: Bool { streamActive }

    /// Starts a streamed utterance. Call `appendStream` as audio arrives and `finishStream` when no more will come.
    func beginStream() throws {
        stopPlayback()
        guard !recording && !finalizing else { throw AppError.message("正在录音，请先结束录音。") }
        let session = AVAudioSession.sharedInstance()
        LaunchGuard.mark("流式播放：设置音频会话")
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        if !streamAttached {
            LaunchGuard.mark("流式播放：连接音频引擎（输出 \(Int(session.sampleRate)) Hz）")
            streamEngine.attach(streamNode)
            streamEngine.connect(streamNode, to: streamEngine.mainMixerNode, format: Self.streamFormat)
            streamAttached = true
        }
        if configObserver == nil {
            // Switching the audio session (e.g. right after the microphone in a call) can make iOS stop the
            // engine a moment after it started. That used to cut her off halfway; now playback resumes.
            configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                    object: streamEngine, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.recoverStream() }
            }
        }
        LaunchGuard.mark("流式播放：启动音频引擎")
        streamEngine.prepare()
        do { try streamEngine.start() } catch {
            LaunchGuard.mark("流式播放：音频引擎启动失败 \(error.localizedDescription)")
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        streamNode.play()
        streamToken = UUID()
        streamGeneration += 1
        streamActive = true
        streamFinished = false
        streamPending = 0
        streamLeftover = nil
        streamChunks = []
        streamScheduledEnd = 0
        streamTimeOffset = 0
        streamPosition = 0
        streamLow = 0
        streamRestarts = 0
        playing = true
        let token = streamToken
        meter = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.updateStreamMeter(token) == true else { return }
                try? await Task.sleep(nanoseconds: 16_666_666)
            }
        }
    }

    func appendStream(_ pcm: Data) {
        guard streamActive, !pcm.isEmpty else { return }
        var bytes = [UInt8]()
        bytes.reserveCapacity(pcm.count + 1)
        if let left = streamLeftover { bytes.append(left); streamLeftover = nil }
        bytes.append(contentsOf: pcm)
        if bytes.count % 2 == 1 { streamLeftover = bytes.removeLast() }
        let frames = bytes.count / 2
        guard frames > 0 else { return }
        var samples = [Float](repeating: 0, count: frames)
        for index in 0..<frames {
            let value = Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8)
            samples[index] = Float(value) / 32768
        }
        let start = max(currentStreamSample(), streamScheduledEnd)
        let chunk = analyzeStream(samples, start: start)
        streamChunks.append(chunk)
        streamScheduledEnd = chunk.end
        schedule(samples)
    }

    private func schedule(_ samples: [Float]) {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: Self.streamFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for index in 0..<samples.count { channel[index] = samples[index] }
        streamPending += 1
        let token = streamToken, generation = streamGeneration
        streamNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.streamBufferPlayed(token, generation: generation) }
        }
    }

    /// No more audio will be appended; `playing` turns off once the queued audio has been heard.
    func finishStream() {
        guard streamActive else { return }
        streamFinished = true
        if streamPending == 0 { endStream() }
    }

    private func streamBufferPlayed(_ token: UUID, generation: Int) {
        guard token == streamToken, generation == streamGeneration, streamActive else { return }
        streamPending = max(0, streamPending - 1)
        if streamFinished && streamPending == 0 { endStream() }
    }

    private func currentStreamSample() -> Int64 {
        guard streamEngine.isRunning, let nodeTime = streamNode.lastRenderTime,
              let time = streamNode.playerTime(forNodeTime: nodeTime) else { return max(streamPosition, streamScheduledEnd) }
        return streamTimeOffset + time.sampleTime
    }

    /// Restarts the engine where playback stopped and re-queues everything not heard yet.
    @discardableResult
    private func recoverStream() -> Bool {
        guard streamActive else { return false }
        guard streamRestarts < 6 else { endStream(); return false }
        streamRestarts += 1
        let position = streamPosition
        streamGeneration += 1                 // ignore completion callbacks of the old queue
        streamNode.stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            if !streamEngine.isRunning { streamEngine.prepare(); try streamEngine.start() }
        } catch {
            endStream()
            return false
        }
        streamNode.play()
        streamTimeOffset = position
        streamPending = 0
        var cursor = position
        var kept: [StreamChunk] = []
        for chunk in streamChunks where chunk.end > position {
            let skip = Int(max(0, position - chunk.start))
            let rest = Array(chunk.samples[skip...])
            let moved = analyzeStream(rest, start: cursor)
            schedule(rest)
            cursor = moved.end
            kept.append(moved)
        }
        streamChunks = kept
        streamScheduledEnd = cursor
        if streamFinished && streamPending == 0 { endStream() }
        return true
    }

    /// Mouth envelope precomputed per 1/60 s: RMS for opening, low-band ratio for the vowel shape.
    private func analyzeStream(_ samples: [Float], start: Int64) -> StreamChunk {
        var levels: [Float] = [], forms: [Float] = []
        levels.reserveCapacity(samples.count / Self.streamHop + 1); forms.reserveCapacity(samples.count / Self.streamHop + 1)
        var low = streamLow
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + Self.streamHop)
            var total: Float = 0, lowEnergy: Float = 0
            for i in index..<end {
                let x = samples[i]
                low += 0.21 * (x - low)
                total += x * x
                lowEnergy += low * low
            }
            levels.append((total / Float(end - index)).squareRoot())
            forms.append(total > 1e-7 ? max(-1, min(1, (lowEnergy / total - 0.55) * 2.6)) : 0)
            index = end
        }
        streamLow = low
        return StreamChunk(start: start, samples: samples, levels: levels, forms: forms)
    }

    private func updateStreamMeter(_ token: UUID) -> Bool {
        guard token == streamToken, streamActive else { return false }
        if !streamEngine.isRunning {
            // Stopped by iOS (route / session change): continue instead of ending the sentence early.
            return recoverStream() && token == streamToken
        }
        let now = currentStreamSample()
        streamPosition = now
        var level: Float = 0, form: Float = 0
        if let chunk = streamChunks.last(where: { $0.start <= now }) {
            let frame = Int((now - chunk.start) / Int64(Self.streamHop))
            if frame >= 0, frame < chunk.levels.count { level = chunk.levels[frame]; form = chunk.forms[frame] }
        }
        // Forget audio that finished playing more than two seconds ago.
        if let first = streamChunks.first, first.end < now - 48_000 { streamChunks.removeFirst() }
        let target = level < 0.006 ? 0 : min(1, Double(level) * 3.2)
        let newOpening = abs(target - opening) < 0.018 ? target : 0.35 * opening + 0.65 * target
        let newForm = abs(Double(form) - mouthForm) < 0.025 ? Double(form) : 0.5 * mouthForm + 0.5 * Double(form)
        if opening != newOpening { opening = newOpening }
        if mouthForm != newForm { mouthForm = newForm }
        // Safety net if a completion callback is lost.
        if streamFinished && now > streamScheduledEnd + 12_000 { endStream(); return false }
        return true
    }

    private func resetStream() {
        guard streamActive || streamEngine.isRunning else { return }
        streamToken = UUID()
        streamGeneration += 1
        streamActive = false
        streamFinished = false
        streamPending = 0
        streamChunks = []
        streamLeftover = nil
        streamNode.stop()
        streamEngine.stop()
    }

    private func endStream() {
        guard streamActive else { return }
        meter?.cancel()
        meter = nil
        resetStream()
        if opening != 0 { opening = 0 }
        if mouthForm != 0 { mouthForm = 0 }
        if playing { playing = false }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func startRecording(automaticallyFinish: Bool = false, completion: @escaping (String) -> Void) async throws {
        LaunchGuard.mark("开始录音 / 语音识别")
        guard !recording && !finalizing else { return }
        let id = UUID()
        recordingID = id
        stopPlayback()
        problem = nil
        automaticFinish = automaticallyFinish
        let speechAllowed = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        let microphoneAllowed = await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard recordingID == id else { return }
        guard speechAllowed && microphoneAllowed else { throw AppError.message("请允许使用麦克风和语音识别。") }
        guard let recognizer = recognizer, recognizer.isAvailable else { throw AppError.message("语音识别暂时不可用。") }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw AppError.message("麦克风没有可用的音频输入。")
        }
        let bufferRequest = SFSpeechAudioBufferRecognitionRequest()
        bufferRequest.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { bufferRequest.requiresOnDeviceRecognition = true }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in bufferRequest.append(buffer) }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        transcript = ""
        request = bufferRequest
        completed = completion
        recording = true
        recognition = recognizer.recognitionTask(with: bufferRequest) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard let self = self, self.recordingID == id else { return }
                if let text = text, self.transcript != text {
                    self.transcript = text
                    if self.automaticFinish, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.silenceDeadline?.cancel()
                        self.silenceDeadline = Task { [weak self] in
                            try? await Task.sleep(nanoseconds: 1_000_000_000)
                            if !Task.isCancelled, self?.recordingID == id { self?.finishRecording() }
                        }
                    }
                }
                if let error = error, self.transcript.isEmpty { self.problem = error.localizedDescription }
                if final { self.completeRecording(deliver: true) }
            }
        }
        finishDeadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 55_000_000_000)
            if !Task.isCancelled, self?.recordingID == id { self?.finishRecording() }
        }
    }

    func finishRecording() {
        guard recording else { return }
        silenceDeadline?.cancel()
        silenceDeadline = nil
        endInput()
        finalizing = true
        finishDeadline?.cancel()
        finishDeadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            if !Task.isCancelled { self?.completeRecording(deliver: true) }
        }
    }

    func cancelRecording() { completeRecording(deliver: false) }

    private func endInput() {
        guard recording else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        recording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func completeRecording(deliver: Bool) {
        let callback = completed
        recordingID = UUID()
        endInput()
        completed = nil
        finalizing = false
        recognition?.cancel()
        recognition = nil
        request = nil
        finishDeadline?.cancel()
        finishDeadline = nil
        silenceDeadline?.cancel()
        silenceDeadline = nil
        if deliver {
            let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { if problem == nil { problem = "没有识别到语音，请再试一次。" } }
            else { callback?(text) }
        }
        transcript = ""
    }
}
