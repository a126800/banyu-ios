import Foundation

enum ModelLibrary {
    struct Info: Codable, Equatable {
        let title: String
        let fileCount: Int
        let byteCount: Int64
    }
    private static let maximumBytes: Int64 = 700_000_000
    private static let maximumFiles = 5_000

    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Models", isDirectory: true)
    }

    static func modelFile(for role: Companion) -> URL? {
        let directory = root.appendingPathComponent(role.id, isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]),
              let file = enumerator.allObjects.compactMap({ $0 as? URL }).first(where: { $0.lastPathComponent.hasSuffix(".model3.json") }) else { return nil }
        return file
    }
    static func modelFilename(for role: Companion) -> String? { modelFile(for: role)?.lastPathComponent }

    static func info(for role: Companion) -> Info? {
        guard let model = modelFile(for: role) else { return nil }
        let folder = root.appendingPathComponent(role.id, isDirectory: true)
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])?.allObjects as? [URL]) ?? []
        let bytes = files.reduce(Int64(0)) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return Info(title: model.deletingLastPathComponent().lastPathComponent, fileCount: files.count, byteCount: bytes)
    }

    @discardableResult
    static func install(_ source: URL, for role: Companion) throws -> Info {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        let work = root.appendingPathComponent(".install-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: work) }
        try manager.copyItem(at: source, to: work)
        var total: Int64 = 0, count = 0
        guard let enumerator = manager.enumerator(at: work, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey], options: [.skipsHiddenFiles]) else {
            throw AppError.message("无法读取角色模型文件夹。")
        }
        var models: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isSymbolicLink != true else { throw AppError.message("模型文件夹包含不支持的链接文件。") }
            guard values.isRegularFile == true else { continue }
            count += 1; total += Int64(values.fileSize ?? 0)
            guard count <= maximumFiles, total <= maximumBytes else { throw AppError.message("Live2D 模型最多 5000 个文件、700 MB。") }
            if url.lastPathComponent.hasSuffix(".model3.json") { models.append(url) }
        }
        guard models.count == 1 else { throw AppError.message(models.isEmpty ? "文件夹内没有 .model3.json 模型文件。" : "文件夹内有多个模型，请只选择包含一个模型的文件夹。") }
        let model = models[0]
        let base = model.deletingLastPathComponent().standardizedFileURL
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: model)) as? [String: Any]
        guard let references = object?["FileReferences"] as? [String: Any],
              let moc = references["Moc"] as? String, !moc.isEmpty,
              let textures = references["Textures"] as? [String], !textures.isEmpty else {
            throw AppError.message("模型清单缺少 moc3 或纹理引用。")
        }
        var required = [moc] + textures
        for key in ["Physics", "Pose", "DisplayInfo", "UserData"] {
            if let path = references[key] as? String, !path.isEmpty { required.append(path) }
        }
        if let motions = references["Motions"] as? [String: [[String: Any]]] {
            for entries in motions.values { for entry in entries { if let file = entry["File"] as? String { required.append(file) } } }
        }
        if let expressions = references["Expressions"] as? [[String: Any]] {
            for entry in expressions { if let file = entry["File"] as? String { required.append(file) } }
        }
        for relative in required {
            guard !relative.hasPrefix("/"), !relative.contains("\\"),
                  !relative.split(separator: "/").contains("..") else { throw AppError.message("模型清单含越界资源路径。") }
            let asset = base.appendingPathComponent(relative).standardizedFileURL
            guard asset.path.hasPrefix(base.path + "/"), manager.fileExists(atPath: asset.path) else {
                throw AppError.message("模型缺少资源文件：\(relative)")
            }
        }
        let info = Info(title: base.lastPathComponent, fileCount: count, byteCount: total)
        let destination = root.appendingPathComponent(role.id, isDirectory: true)
        let old = root.appendingPathComponent(".old-" + UUID().uuidString, isDirectory: true)
        let hadOld = manager.fileExists(atPath: destination.path)
        if hadOld { try manager.moveItem(at: destination, to: old) }
        do {
            try manager.moveItem(at: base, to: destination)
            try? manager.removeItem(at: old)
        } catch {
            if hadOld { try? manager.moveItem(at: old, to: destination) }
            throw error
        }
        return info
    }

    static func remove(_ role: Companion) throws {
        let directory = root.appendingPathComponent(role.id, isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }
}
