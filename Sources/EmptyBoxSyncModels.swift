import Foundation

struct EBSyncRecord: Codable {
    var key: String
    var modified: Date
    var device: String
    var body: Data?
}
struct EBSyncArchive: Codable {
    var version = 1
    var records: [String: EBSyncRecord] = [:]
    mutating func put<T: Encodable>(_ value: T, key: String, device: String) throws {
        let encoder=JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let body=try encoder.encode(value)
        guard records[key]?.body != body else { return }
        records[key]=EBSyncRecord(key:key,modified:max(Date(),(records[key]?.modified ?? .distantPast).addingTimeInterval(0.000001)),device:device,body:body)
    }
    mutating func merge(_ other: EBSyncArchive) throws {
        guard other.version==1, other.records.count<=100_000 else { throw AppError.message("空盒子同步格式或容量不受支持。") }
        for (key,r) in other.records {
            let parts=key.split(separator:"/")
            guard key==r.key, parts.count==2, ["character","session","message","memory","journal","look","settings"].contains(String(parts[0])),
                  !parts[1].contains(".."), UUID(uuidString:r.device) != nil,
                  r.modified.timeIntervalSinceNow<86_400, (r.body?.count ?? 0)<2_000_000 else { throw AppError.message("空盒子同步记录无效。") }
            if let old=records[key], old.modified>r.modified || (old.modified==r.modified && old.device>=r.device) { continue }
            records[key]=r
        }
    }
}

