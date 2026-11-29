import Foundation
import CryptoKit
import CommonCrypto
import Security

struct SyncRecord: Codable {
    enum Kind: String, Codable { case persona, message, memory }
    var key: String
    var role: String
    var kind: Kind
    var created: Date
    var modified: Date
    var device: String
    var body: Data?
}

struct SyncArchive: Codable {
    var version = 1
    var records: [String: SyncRecord] = [:]
    var emptyBox: EBSyncArchive?

    mutating func capture(personas: [String: Persona], conversations: [String: Conversation], device: String,
                          previouslySeen: Set<String>) throws {
        let start = Date().addingTimeInterval(-1)
        var present = Set<String>()
        for (role, persona) in personas {
            try put(persona, kind: .persona, role: role, id: "profile", device: device)
            present.insert("persona/\(role)/profile")
        }
        for (role, conversation) in conversations {
            for (index, message) in conversation.messages.enumerated() {
                let id = message.id.uuidString
                try put(message, kind: .message, role: role, id: id, device: device,
                        created: start.addingTimeInterval(Double(index) * 0.000001))
                present.insert("message/\(role)/\(id)")
            }
            for memory in conversation.memories {
                let id = memory.id.uuidString
                try put(memory, kind: .memory, role: role, id: id, device: device)
                present.insert("memory/\(role)/\(id)")
            }
        }
        for key in previouslySeen where !present.contains(key) {
            guard var old = records[key], old.body != nil else { continue }
            old.body = nil; old.modified = Date(); old.device = device; records[key] = old
        }
    }

    mutating func put<T: Encodable>(_ value: T?, kind: SyncRecord.Kind, role: String, id: String, device: String, created: Date? = nil) throws {
        let key = kind.rawValue + "/" + role + "/" + id
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let body = try value.map { try encoder.encode($0) }
        if let old = records[key], old.body == body { return }
        let now = max(Date(), (records[key]?.modified ?? .distantPast).addingTimeInterval(0.001))
        records[key] = SyncRecord(key: key, role: role, kind: kind, created: records[key]?.created ?? created ?? now,
                                  modified: now, device: device, body: body)
    }

    mutating func merge(_ other: SyncArchive) throws {
        guard other.version == 1, other.records.count <= 100_000 else { throw AppError.message("同步文件版本或大小不受支持。") }
        if let incoming=other.emptyBox { var eb=emptyBox ?? EBSyncArchive();try eb.merge(incoming);emptyBox=eb }
        for (key, record) in other.records {
            let tokens = key.split(separator: "/", omittingEmptySubsequences: false)
            let validRole = Companion.allCases.contains(Companion(rawValue: record.role)) ||
                Companion.legacyCases.contains(Companion(rawValue: record.role)) ||
                (record.role.hasPrefix("custom-") && UUID(uuidString: String(record.role.dropFirst(7))) != nil)
            guard validRole, key == record.key, tokens.count == 3, tokens[0] == record.kind.rawValue, tokens[1] == record.role,
                  UUID(uuidString: record.device) != nil,
                  (record.kind == .persona ? tokens[2] == "profile" : UUID(uuidString: String(tokens[2])) != nil),
                  record.modified.timeIntervalSinceNow < 86_400, (record.body?.count ?? 0) < 2_000_000 else {
                throw AppError.message("同步文件包含无效记录。")
            }
            if let body = record.body {
                switch record.kind {
                case .persona: _ = try JSONDecoder().decode(Persona.self, from: body).validated(for: Companion(rawValue: record.role))
                case .message:
                    let value = try JSONDecoder().decode(Message.self, from: body)
                    guard value.id.uuidString == tokens[2] else { throw AppError.message("消息编号不匹配。") }
                case .memory:
                    let value = try JSONDecoder().decode(Memory.self, from: body)
                    guard value.id.uuidString == tokens[2] else { throw AppError.message("记忆编号不匹配。") }
                }
            }
            if let old = records[key] {
                if record.modified < old.modified || (record.modified == old.modified && record.device <= old.device) { continue }
            }
            records[key] = record
        }
    }

    func materialized() throws -> (personas: [String: Persona], conversations: [String: Conversation]) {
        var personas: [String: Persona] = [:], conversations: [String: Conversation] = [:]
        for record in records.values.sorted(by: { $0.created == $1.created ? $0.key < $1.key : $0.created < $1.created }) {
            guard let data = record.body else { continue }
            switch record.kind {
            case .persona: personas[record.role] = try JSONDecoder().decode(Persona.self, from: data)
            case .message: conversations[record.role, default: Conversation()].messages.append(try JSONDecoder().decode(Message.self, from: data))
            case .memory: conversations[record.role, default: Conversation()].memories.append(try JSONDecoder().decode(Memory.self, from: data))
            }
        }
        return (personas, conversations)
    }
}

enum SyncEncryption {
    struct Envelope: Codable { let version: Int; let salt: Data; let sealed: Data }
    private static func key(_ password: String, salt: Data) throws -> SymmetricKey {
        guard password.count >= 8, salt.count == 16 else { throw AppError.message("同步口令至少 8 个字符。") }
        let bytes = Array(password.utf8), saltBytes = Array(salt)
        var derived = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeBytes { pass in saltBytes.withUnsafeBytes { salt in derived.withUnsafeMutableBufferPointer { output in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass.baseAddress?.assumingMemoryBound(to: Int8.self), bytes.count,
                                salt.baseAddress?.assumingMemoryBound(to: UInt8.self), saltBytes.count,
                                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 210_000, output.baseAddress, output.count)
        }}}
        guard status == kCCSuccess else { throw AppError.message("同步加密失败。") }
        return SymmetricKey(data: derived)
    }
    static func seal(_ archive: SyncArchive, password: String) throws -> Data {
        var salt = Data(count: 16)
        let random = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard random == errSecSuccess else { throw AppError.message("无法生成同步密钥。") }
        let box = try AES.GCM.seal(JSONEncoder().encode(archive), using: key(password, salt: salt))
        guard let combined = box.combined else { throw AppError.message("同步加密失败。") }
        return try JSONEncoder().encode(Envelope(version: 1, salt: salt, sealed: combined))
    }
    static func open(_ data: Data, password: String) throws -> SyncArchive {
        guard data.count < 60_000_000 else { throw AppError.message("同步文件过大。") }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard envelope.version == 1 else { throw AppError.message("同步文件版本不受支持。") }
        do {
            let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed), using: key(password, salt: envelope.salt))
            let archive = try JSONDecoder().decode(SyncArchive.self, from: plain)
            var validated = SyncArchive(); try validated.merge(archive); return validated
        } catch { throw AppError.message("同步口令不一致，或文件尚未完整下载。原有数据已保留。") }
    }
}
