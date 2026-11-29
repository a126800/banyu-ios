import AVFoundation
import Foundation

@main
enum VoiceSampleSmoke {
    static func main() throws {
        setbuf(stdout, nil)
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("voice-smoke-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let library = root.appendingPathComponent("samples")
        let source = root.appendingPathComponent("memo.m4a")
        let inputFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let data = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: 88_200)!
        data.frameLength = 88_200
        for channel in 0..<2 {
            for frame in 0..<Int(data.frameLength) {
                data.floatChannelData![channel][frame] = Float(sin(Double(frame) * 2 * .pi * 220 / 44_100) * 0.2)
            }
        }
        print("CHECK create M4A")
        var output: AVAudioFile? = try AVAudioFile(forWriting: source, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128_000
        ])
        try output?.write(from: data)
        output = nil
        let inspection = try AVAudioFile(forReading: source)
        print("CHECK AAC frames", inspection.length, "rate", inspection.processingFormat.sampleRate)
        print("CHECK import M4A")
        let info = try Samples.save(source, for: .deepseekChan, in: library)
        print("CHECK read converted WAV")
        guard let url = Samples.find(.deepseekChan, in: library) else { fatalError("No stored sample") }
        let audio = try AVAudioFile(forReading: url)
        precondition(audio.processingFormat.sampleRate == 24_000)
        precondition(audio.processingFormat.channelCount == 1)
        precondition(abs(Double(audio.length) / 24_000 - 2) < 0.2)
        precondition(info.name == "memo.m4a")
        precondition(files.fileExists(atPath: source.path))
        let before = try Data(contentsOf: url)
        print("CHECK replace existing sample")
        _ = try Samples.save(source, for: .deepseekChan, in: library)
        precondition(Samples.find(.nari, in: library) == nil)
        let broken = root.appendingPathComponent("broken.m4a")
        try Data("broken audio".utf8).write(to: broken)
        print("CHECK reject invalid sample")
        do {
            _ = try Samples.save(broken, for: .deepseekChan, in: library)
            fatalError("Invalid audio was accepted")
        } catch {
            let preserved = try Data(contentsOf: url)
            precondition(preserved == before)
        }
        try Samples.remove(.deepseekChan, in: library)
        precondition(Samples.find(.deepseekChan, in: library) == nil)
        let first = try VoiceSamples.add(source, name: "普通话", for: .deepseekChan, in: library)
        let second = try VoiceSamples.add(source, name: "晚安", for: .deepseekChan, in: library)
        precondition(first.id != second.id && VoiceSamples.list(.deepseekChan, in: library).count == 2)
        let renamed = try VoiceSamples.rename(first, to: "轻声", for: .deepseekChan, in: library)
        precondition(renamed.id == first.id && VoiceSamples.list(.deepseekChan, in: library).contains(renamed))
        try VoiceSamples.remove(renamed, for: .deepseekChan, in: library)
        precondition(VoiceSamples.list(.deepseekChan, in: library) == [second])
        precondition(files.fileExists(atPath: VoiceSamples.file(second, for: .deepseekChan, in: library).path))
        print("PASS: M4A conversion, invalid input preservation, multiple named voices, rename, isolated deletion")
    }
}
