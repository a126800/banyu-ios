import Foundation

enum FolderSync {
    static func connect(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: "syncFolderBookmark")
        UserDefaults.standard.set(url.lastPathComponent, forKey: "syncFolderName")
    }
    static func exchange(_ archive: SyncArchive, password: String, device: String) throws -> SyncArchive {
        guard let bookmark = UserDefaults.standard.data(forKey: "syncFolderBookmark") else { throw AppError.message("请先选择同步文件夹。") }
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        if stale { try connect(folder) }
        let files = FileManager.default
        let urls = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey])
            .filter { $0.lastPathComponent.hasPrefix("companion-") && $0.pathExtension == "pcsync" }
        guard urls.count <= 100 else { throw AppError.message("同步设备文件过多，请使用专用同步文件夹。") }
        var merged = archive
        for url in urls {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey])
            guard info.isSymbolicLink != true, (info.fileSize ?? 0) < 60_000_000 else { throw AppError.message("同步文件不受支持。") }
            var issue: NSError?, result: Result<Data, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &issue) { location in
                result = Result { try Data(contentsOf: location) }
            }
            if let issue = issue { throw issue }
            guard let result = result else { throw AppError.message("云端文件还没有准备好，请稍后重试。") }
            try merged.merge(SyncEncryption.open(result.get(), password: password))
        }
        let data = try SyncEncryption.seal(merged, password: password)
        guard data.count < 60_000_000, merged.records.count <= 100_000 else { throw AppError.message("同步数据已超过容量上限。") }
        let destination = folder.appendingPathComponent("companion-" + device + ".pcsync")
        var issue: NSError?, writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &issue) { location in
            do { try data.write(to: location, options: .atomic) } catch { writeError = error }
        }
        if let issue = issue { throw issue }; if let writeError = writeError { throw writeError }
        return merged
    }
}
