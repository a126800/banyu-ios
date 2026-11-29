import Foundation
import Combine

actor EBArchiveDisk {
    static let shared = EBArchiveDisk()
    private var revisions: [String: UInt64] = [:]
    private(set) var writeCount = 0
    static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EmptyBox/sessions-v1.json")
    }
    func load(_ file: URL) throws -> EBArchive {
        guard FileManager.default.fileExists(atPath: file.path) else { return EBArchive() }
        do { return try JSONDecoder().decode(EBArchive.self, from: Data(contentsOf: file)) }
        catch {
            let backup = file.appendingPathExtension("backup")
            guard let value = try? JSONDecoder().decode(EBArchive.self, from: Data(contentsOf: backup)) else { throw error }
            return value
        }
    }
    /// Serialized encoding, backup and writes never run on the main actor. A late older task cannot overwrite newer state.
    func write(_ archive: EBArchive, to file: URL, revision: UInt64) throws {
        guard revision > (revisions[file.path] ?? 0) else { return }
        let data = try JSONEncoder().encode(archive)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let previous = try? Data(contentsOf: file), (try? JSONDecoder().decode(EBArchive.self, from: previous)) != nil {
            try previous.write(to: file.appendingPathExtension("backup"), options: .atomic)
        }
        try data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
        revisions[file.path] = revision; writeCount += 1
    }
    func audioSize(_ folder: URL) -> Int {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    func pruneAudio(_ folder: URL, limit: Int, keep: Set<String> = []) throws -> Int {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey,.contentModificationDateKey])) ?? []
        var used = audioSize(folder)
        for file in files.sorted(by: { ((try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast) < ((try? $1.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }) where !keep.contains(file.lastPathComponent) && used > limit {
            let size = (try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
            try fm.removeItem(at:file); used -= size
        }
        return max(0,used)
    }
}
extension Notification.Name {
    static let ebFlush = Notification.Name("EBFlushArchive")
    static let ebArchiveChanged = Notification.Name("EBArchiveChanged")
}
@MainActor final class EBPlaybackState: ObservableObject {
    @Published var opening = 0.0
}
