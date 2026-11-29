import Foundation

enum APICompatibility {
    static func base(_ value: String) throws -> URL {
        guard var parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw AppError.message("请输入有效的 HTTPS Base URL。")
        }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        for suffix in ["/chat/completions", "/models"] where path.hasSuffix(suffix) { path.removeLast(suffix.count); break }
        parts.percentEncodedPath = path
        guard let url = parts.url else { throw AppError.message("接口地址无效。") }
        return url
    }

    static func bases(_ value: String, relay: Bool) throws -> [URL] {
        let root = try base(value)
        guard relay else { return [root] }
        if root.lastPathComponent == "v1" { return [root] }
        return [root.appendingPathComponent("v1"), root]
    }

    static func modelIDs(_ data: Data) throws -> [String] {
        let object = try JSONSerialization.jsonObject(with: data)
        let dictionary = object as? [String: Any]
        let entries = (dictionary?["data"] as? [Any]) ?? (dictionary?["models"] as? [Any]) ?? (object as? [Any])
        guard let entries = entries else { throw AppError.message("模型列表格式不兼容，可手动填写模型 ID。") }
        let ids = entries.compactMap { item -> String? in
            if let string = item as? String { return string }
            let entry = item as? [String: Any]
            return entry?["id"] as? String ?? entry?["name"] as? String
        }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return Set(ids).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
