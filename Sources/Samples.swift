import AVFoundation
import Foundation

enum Samples {
    struct Info: Codable {
        let name: String
        let seconds: Double
    }

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceSamples", isDirectory: true)
    }

    static func find(_ role: Companion, in directory: URL? = nil) -> URL? {
        let base = directory ?? folder
        return ["wav", "mp3"].map { base.appendingPathComponent(role.id).appendingPathExtension($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func info(for role: Companion) -> Info? {
        guard let url = find(role) else { return nil }
        let metadata = folder.appendingPathComponent(role.id + ".json")
        if let data = try? Data(contentsOf: metadata),
           let saved = try? JSONDecoder().decode(Info.self, from: data) { return saved }
        guard let audio = try? AVAudioFile(forReading: url), audio.processingFormat.sampleRate > 0 else { return nil }
        return Info(name: url.lastPathComponent, seconds: Double(audio.length) / audio.processingFormat.sampleRate)
    }

    @discardableResult
    static func save(_ source: URL, for role: Companion, in directory: URL? = nil) throws -> Info {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (1...50_000_000).contains(size) else {
            throw AppError.message("请选择小于 50 MB 的音频样本。")
        }
        let input: AVAudioFile
        do { input = try AVAudioFile(forReading: source) }
        catch { throw AppError.message("无法读取这个录音。请选择 M4A、WAV、MP3、AAC 或 CAF 音频。") }
        let rate = input.processingFormat.sampleRate
        let duration = rate > 0 ? Double(input.length) / rate : 0
        guard (1...120).contains(duration) else {
            throw AppError.message("请选择 1–120 秒的声音样本，建议使用 3–30 秒清晰人声。")
        }
        guard let target = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
              let converter = AVAudioConverter(from: input.processingFormat, to: target),
              let readBuffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 8192),
              let writeBuffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 8192) else {
            throw AppError.message("这个样本无法转换为兼容的语音格式。")
        }
        let files = FileManager.default
        let base = directory ?? folder
        try files.createDirectory(at: base, withIntermediateDirectories: true)
        let temporary = base.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        defer { try? files.removeItem(at: temporary) }
        let storage: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        var converted: AVAudioFile?
        do { converted = try AVAudioFile(forWriting: temporary, settings: storage) }
        catch { throw AppError.message("无法创建 WAV 文件：\(error.localizedDescription)") }
        var readFailure: Error?
        var ended = false
        while !ended {
            try Task.checkCancellation()
            var conversionError: NSError?
            let status = converter.convert(to: writeBuffer, error: &conversionError) { count, state in
                do {
                    let remaining = input.length - input.framePosition
                    guard remaining > 0 else { state.pointee = .endOfStream; return nil }
                    let frames = min(count, readBuffer.frameCapacity, AVAudioFrameCount(min(remaining, 8192)))
                    try input.read(into: readBuffer, frameCount: frames)
                    guard readBuffer.frameLength > 0 else { state.pointee = .endOfStream; return nil }
                    state.pointee = .haveData
                    return readBuffer
                } catch {
                    readFailure = error
                    state.pointee = .endOfStream
                    return nil
                }
            }
            if let readFailure = readFailure { throw AppError.message("读取声音样本失败：\(readFailure.localizedDescription)") }
            if let conversionError = conversionError { throw AppError.message("转换声音失败：\(conversionError.localizedDescription)") }
            if writeBuffer.frameLength > 0 {
                do { try converted?.write(from: writeBuffer) }
                catch { throw AppError.message("写入声音样本失败：\(error.localizedDescription)") }
            }
            switch status {
            case .endOfStream: ended = true
            case .error: throw AppError.message("转换失败，请重新选择声音样本。")
            case .haveData, .inputRanDry: break
            @unknown default: throw AppError.message("未识别的音频转换结果。")
            }
        }
        converted = nil
        let verified = try AVAudioFile(forReading: temporary)
        guard verified.length > 0,
              (try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) < 7_499_000 else {
            throw AppError.message("转换后的样本无效或过大。")
        }
        let destination = base.appendingPathComponent(role.id).appendingPathExtension("wav")
        try Data(contentsOf: temporary).write(to: destination, options: .atomic)
        let metadata = Info(name: source.lastPathComponent, seconds: duration)
        try JSONEncoder().encode(metadata).write(to: base.appendingPathComponent(role.id + ".json"), options: .atomic)
        let legacy = base.appendingPathComponent(role.id + ".mp3")
        if files.fileExists(atPath: legacy.path) { try files.removeItem(at: legacy) }
        return metadata
    }

    static func remove(_ role: Companion, in directory: URL? = nil) throws {
        let base = directory ?? folder
        for suffix in ["wav", "mp3", "json"] {
            let url = base.appendingPathComponent(role.id).appendingPathExtension(suffix)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }
}
