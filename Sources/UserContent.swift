import Foundation

struct Persona: Codable, Equatable {
    var name: String
    var subtitle: String
    var profile: String
    var greeting: String
    var appearance: Companion

    init(for role: Companion) {
        name = role.name
        subtitle = role.subtitle
        profile = role.profile
        greeting = role.greeting
        appearance = Companion.allCases.contains(role) ? role : .deepseekChan
    }

    func validated(for role: Companion) throws -> Persona {
        var result = self
        result.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.subtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        result.profile = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        result.greeting = greeting.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.name.isEmpty, !result.profile.isEmpty, !result.greeting.isEmpty else {
            throw AppError.message("请填写名字、人设和开场白。")
        }
        guard result.name.count <= 40, result.subtitle.count <= 160,
              result.profile.count <= 12_000, result.greeting.count <= 2_000 else {
            throw AppError.message("名字最多 40 字，简介 160 字，人设 12000 字，开场白 2000 字。")
        }
        result.appearance = .deepseekChan
        return result
    }
}

extension Conversation {
    static let manualMemoryBudget = 12_000

    mutating func putMemory(id: UUID? = nil, text: String) throws {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw AppError.message("请填写要记住的内容。") }
        guard value.count <= 2_000 else { throw AppError.message("每条记忆最多 2000 字。") }
        if let id = id, !memories.contains(where: { $0.id == id }) {
            throw AppError.message("这条记忆已不存在，请重新打开。")
        }
        guard !memories.contains(where: { $0.id != id && $0.text == value }) else {
            throw AppError.message("已经记住这条内容了。")
        }
        let total = memories.filter { $0.manual && $0.id != id }.reduce(0) { $0 + $1.text.count }
        guard total + value.count <= Self.manualMemoryBudget else {
            throw AppError.message("手动记忆总计最多 12000 字，请先精简已有内容。")
        }
        if let index = memories.firstIndex(where: { $0.id == id }) {
            memories[index] = Memory(id: memories[index].id, text: value, manual: true)
        } else {
            memories.append(Memory(text: value, manual: true))
        }
    }

    mutating func addAutomaticMemories(_ candidates: [String]) {
        for candidate in candidates.prefix(5) {
            let text = String(candidate.trimmingCharacters(in: .whitespacesAndNewlines).prefix(250))
            if !text.isEmpty, !memories.contains(where: { $0.text == text }) {
                memories.append(Memory(text: text))
            }
        }
        // Automatic retention must never discard facts entered or edited by the user.
        let retained = Set(memories.filter { !$0.manual }.suffix(250).map(\.id))
        memories.removeAll { !$0.manual && !retained.contains($0.id) }
    }

    var memoryContext: String {
        let manual = memories.filter(\.manual)
        let automatic = memories.filter { !$0.manual }.suffix(24)
        return (manual.map { "[用户手动记忆] " + $0.text }
                + automatic.map { "[历史记忆] " + $0.text }).joined(separator: "\n")
    }
}
