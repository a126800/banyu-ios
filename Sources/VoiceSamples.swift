import Foundation

enum VoiceSamples {
    struct Item: Codable, Identifiable, Equatable {
        let id: String
        var name: String
        let seconds: Double
    }
    private static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceSamples", isDirectory: true)
    }
    private static func directory(_ role: Companion, in root: URL? = nil) -> URL {
        (root ?? self.root).appendingPathComponent(role.id, isDirectory: true)
    }
    static func file(_ item: Item, for role: Companion, in root: URL? = nil) -> URL {
        directory(role, in: root).appendingPathComponent(item.id).appendingPathExtension("wav")
    }
    static func list(_ role: Companion, in location: URL? = nil) -> [Item] {
        let folder = directory(role, in: location)
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            return files.filter { $0.pathExtension == "json" }.compactMap { url in
                guard let data = try? Data(contentsOf: url),
                      let item = try? JSONDecoder().decode(Item.self, from: data),
                      UUID(uuidString: item.id) != nil,
                      fm.fileExists(atPath: file(item, for: role, in: location).path) else { return nil }
                return item
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        // Keep the old single sample and its original name; create a library copy on first use.
        if location == nil, let old = Samples.find(role), let info = Samples.info(for: role),
           let made = try? migrate(old, name: info.name, seconds: info.seconds, role: role) { return [made] }
        return []
    }

    @discardableResult
    static func add(_ source: URL, name: String? = nil, for role: Companion, in location: URL? = nil) throws -> Item {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("voice-import-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let converted = try Samples.save(source, for: role, in: scratch)
        let title = try cleanName(name ?? URL(fileURLWithPath: converted.name).deletingPathExtension().lastPathComponent)
        return try storeConverted(scratch.appendingPathComponent(role.id).appendingPathExtension("wav"),
                                  name: title, seconds: converted.seconds, role: role, in: location)
    }

    private static func migrate(_ old: URL, name: String, seconds: Double, role: Companion) throws -> Item {
        let title = (try? cleanName(URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent)) ?? role.name + " 原有音色"
        if old.pathExtension.lowercased() != "wav" { return try add(old, name: title, for: role) }
        return try storeConverted(old, name: title, seconds: seconds, role: role)
    }

    private static func storeConverted(_ source: URL, name: String, seconds: Double, role: Companion, in location: URL? = nil) throws -> Item {
        let folder = directory(role, in: location)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let item = Item(id: UUID().uuidString.lowercased(), name: name, seconds: seconds)
        let data = try Data(contentsOf: source)
        try data.write(to: file(item, for: role, in: location), options: .atomic)
        do { try JSONEncoder().encode(item).write(to: folder.appendingPathComponent(item.id).appendingPathExtension("json"), options: .atomic) }
        catch { try? FileManager.default.removeItem(at: file(item, for: role, in: location)); throw error }
        return item
    }

    static func rename(_ item: Item, to name: String, for role: Companion, in location: URL? = nil) throws -> Item {
        guard FileManager.default.fileExists(atPath: file(item, for: role, in: location).path) else { throw AppError.message("这个音色样本已不存在。") }
        let updated = Item(id: item.id, name: try cleanName(name), seconds: item.seconds)
        try JSONEncoder().encode(updated).write(to: directory(role, in: location).appendingPathComponent(item.id).appendingPathExtension("json"), options: .atomic)
        return updated
    }

    static func remove(_ item: Item, for role: Companion, in location: URL? = nil) throws {
        let fm = FileManager.default
        for url in [file(item, for: role, in: location), directory(role, in: location).appendingPathComponent(item.id).appendingPathExtension("json")] {
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        }
    }

    private static func cleanName(_ value: String) throws -> String {
        let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty, result.count <= 40 else { throw AppError.message("音色名称需为 1–40 个字符。") }
        return result
    }
}
