import Foundation

enum EBRole: String, Codable, CaseIterable, Identifiable {
    case load, zuojian, linchuang
    var id: String { rawValue }
    static func resolve(_ name: String) -> EBRole? {
        switch name.lowercased() { case "l", "load": return .load; case "左见", "zuojian": return .zuojian; case "林创", "linchuang": return .linchuang; default: return nil }
    }
    var name: String { switch self { case .load: return "L（Load）"; case .zuojian: return "左见"; case .linchuang: return "林创" } }
    var canon: String {
        switch self {
        case .load: return "《Empty Box：空盒子》中的 Load，L 是同一人的别名。校园中以班长 L 身份引导转学生，在相应剧情又以学生会会长身份出现。剧本中具有管理员身份，重视用户的关注；在相关分支会因用户接近他人表现出嫉妒与不安。不得把游戏中的权限视为读取本 App 私聊的许可。"
        case .zuojian: return "《Empty Box：空盒子》中的左见。在已核验片段中参与乐队，在学校附近的小酒馆练习，舞台上弹吉他、唱歌。说话较直接，关心用户，也会有害羞的反应。未核验的家世、年龄与具体关系留空，由用户补充。不要把 Load 或林创的经历借给左见。"
        case .linchuang: return "《Empty Box：空盒子》中的林创。在已核验片段中会照看小鸟，有美术展事务；面对用户会感到莫名熟悉，也困惑自己为何记得其名字。说话带思索与犹豫。未核验的家世、年龄与关系留空，由用户补充。不要把 Load 或左见的经历借给林创。"
        }
    }
    var source: String {
        switch self {
        case .load: return "game_system.rpyc；story/0loop/day1.rpyc；story/3linchuang/0-1.rpyc（静态提取核验）"
        case .zuojian: return "game_system.rpyc；story/2zuojian/1.rpyc（乐队与舞台片段）"
        case .linchuang: return "game_system.rpyc；story/3linchuang/1.rpyc（小鸟、名字与美术展片段）"
        }
    }
}

struct EBPersona: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = "我的方案"
    var personality = ""
    var address = ""
    var relationship = ""
    var tone = ""
    var length = "自然、简短，优先一至三句"
    var forbidden = ""
    var examples = ""
    var prompt: String {
        "性格：\(personality)\n对用户称呼：\(address)\n关系：\(relationship)\n语气：\(tone)\n回复长短：\(length)\n禁用表达：\(forbidden)\n示例台词：\(examples)"
    }
}

struct EBVoiceBinding: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case unconfigured, original, alternative }
    enum Provider: String, Codable, CaseIterable { case volcano, breeze, custom, minimax, mimo }
    var enabled = false
    var kind = Kind.unconfigured
    var provider = Provider.custom
    var voiceID = ""
    var endpoint = ""
    var model = ""
    enum Language: String, Codable, CaseIterable {
        case chinese = "zh", japanese = "ja"
        var title: String { self == .chinese ? "中文" : "日语" }
    }
    // Optional fields preserve older archives and the existing Japanese dub setup.
    var language: Language?
    var providerVoiceIDs: [String: String]?
    var spokenLanguage: Language { provider == .minimax ? .japanese : (language ?? .japanese) }
    var configurationSignature: String?
    var supportsJapaneseSynthesis = false
    var providerTitle: String {
        switch provider {
        case .minimax: return "MiniMax"
        case .mimo: return "小米 MiMo"
        case .volcano: return "火山引擎"
        case .breeze: return "Breeze Blue"
        case .custom: return "自定义接口"
        }
    }
    var status: String { kind == .unconfigured ? "未配置音色" : providerTitle + " · " + spokenLanguage.title + " · " + (kind == .original ? "授权原声" : "非游戏原声") }
    var ready: Bool {
        kind != .unconfigured && (spokenLanguage == .chinese || supportsJapaneseSynthesis) &&
        (provider == .breeze || !voiceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

struct EBArt: Codable, Equatable {
    var closed = "normal-closed.png"
    var open = "normal-open.png"
    var emotion = ""
    var importedFolder: String?
    var useEmotions = true
}

struct EBCharacter: Codable, Identifiable {
    var id: EBRole
    var displayName: String
    var canon: String
    var source: String
    var presets: [EBPersona] = []
    var activePreset: UUID?
    var voice = EBVoiceBinding()
    var art = EBArt()
    init(_ role: EBRole) { id = role; displayName = role.name; canon = role.canon; source = role.source }
    var persona: EBPersona? { presets.first { $0.id == activePreset } }
    var prompt: String {
        "角色：\(displayName)，稳定 ID：\(id.rawValue)。\n已核验原设：\(canon)\n未给出的背景保持未知，不得编造为原设。\n当前自定义方案（与原设冲突时优先，以此为准）：\n\(persona?.prompt ?? "未启用")"
    }
}

enum EBVoiceStatus: String, Codable { case disabled, unconfigured, queued, translating, synthesizing, playing, paused, complete, stopped, failed }
struct EBMouthCue: Codable, Equatable { var time: Double; var opening: Double }
struct EBMessage: Codable, Identifiable {
    var id = UUID()
    var sessionID: UUID
    var speakerID: EBRole?
    var chinese: String
    var audience: Set<EBRole>
    var created = Date()
    var interjection = false
    var emotion = "normal"
    var japanese: String?
    var voiceStatus = EBVoiceStatus.disabled
    var voiceError: String?
    var voiceBinding: EBVoiceBinding?
    var personaPrompt: String?
    var audioFile: String?
    var timeline: [EBMouthCue]?
    var speechSegments: [EBSpeechSegment]?
    var images: [MessageImage]?
    var bookmarked: Bool?
    var suggestions: [String]?
    var modified: Date?
}
struct EBMemory: Codable, Identifiable {
    var id = UUID()
    var owner: EBRole
    var text: String
    var visibleTo: Set<EBRole>
    var sourceMessageID: UUID?
    var created: Date?
    var pinned: Bool?
    var modified: Date?
}
struct EBSummary: Codable { var text: String; var throughMessageID: UUID }
struct EBSession: Codable, Identifiable {
    var id = UUID()
    var owner: EBRole
    var messages: [EBMessage] = []
    var memories: [EBMemory] = []
    var summaries: [EBRole.RawValue: EBSummary] = [:]
    var draft = ""
    var scene = "两人正在交谈；具体地点与关系由用户设定。"
    var lastVisibleID: UUID?
    var doNotDisturb = false
    var title: String?
    var branchOf: UUID?
    var created: Date?
    var suppressAutomaticMemory: Bool?
    var tendency = EBIntrusionState()
    // Presence ends when the user changes sessions or leaves the screen.
    func visible(to role: EBRole) -> [EBMessage] { messages.filter { $0.audience.contains(role) } }
}
enum EBFrequency: String, Codable, CaseIterable {
    case low, medium, high
    var title: String { switch self { case .low: return "偶尔"; case .medium: return "适中"; case .high: return "较频繁" } }
    var threshold: Double { switch self { case .low: return 12; case .medium: return 8; case .high: return 5 } }
    var cooldown: TimeInterval { switch self { case .low: return 900; case .medium: return 480; case .high: return 180 } }
}
struct EBOptions: Codable {
    var allowIntrusions = true
    var frequency = EBFrequency.medium
    var crossSessionMemory = false
    var nextIntrusionAt = Date.distantPast
    var glossary = "L = Load\nLoad = Load\n左见 = 左見\n林创 = 林創"
}
struct EBIntrusionState: Codable {
    var rounds = 0
    var tendency = 0.0
    var lastEvaluationRound = 0
    mutating func observe(_ text: String) {
        rounds += 1
        let warmth = ["喜欢你","抱抱","亲爱","只想和你","想你","宝贝","靠近"].filter { text.contains($0) }.count
        tendency = min(24, tendency * 0.92 + 0.8 + Double(min(3, warmth)) * 1.5)
    }
    mutating func decide(owner: EBRole, present: Bool, options: EBOptions, dnd: Bool, now: Date, random: () -> Double, force: Bool = false) -> Bool {
        guard owner != .load, !present, options.allowIntrusions, !dnd, now >= options.nextIntrusionAt else { return false }
        if force { return true }
        guard rounds >= 3, rounds - lastEvaluationRound >= 3, tendency >= options.frequency.threshold else { return false }
        lastEvaluationRound = rounds
        return random() < min(0.85, 0.25 + tendency / 32)
    }
}
struct EBArchive: Codable {
    var version = 1
    var characters = EBRole.allCases.map(EBCharacter.init)
    var sessions = EBRole.allCases.map { EBSession(owner: $0) }
    var options = EBOptions()
    var selected = EBRole.load
    var selectedSessionID: UUID?
    var experiences: EBExperiences?
    var sync: EBSyncArchive?
}

struct EBReply: Decodable { var chinese: String; var emotion: String?; var memory: String?; var summary: String?; var suggestions: [String]? }
struct EBContext {
    var character: EBCharacter
    var sessionID: UUID
    var scene: String
    var messages: [EBMessage]
    var memories: [String]
    var summary: String
    var entrance = false
    var useStreaming = true
    var suppressMemory = false
    var prompt: String {
        character.prompt + "\n场景：" + scene + "\n相关记忆：" + memories.joined(separator: "；") + "\n你在场时的会话摘要：" + summary +
        "\n只扮演当前说话者。只知道所给的可见消息；未知的私聊不得猜测引用。先生成自然中文台词，仅输出 JSON：{\"chinese\":\"仅说出口的中文\",\"emotion\":\"normal/happy/angry/sad/shy\",\"memory\":\"可选、明确得知的事实\",\"summary\":\"可选，仅概括你在场时知道的内容\",\"suggestions\":[\"可选，最多3条，站在用户角度可能接的短句，每条不超过12字\"]}。" +
        "不要动作、旁白、说话者标签或界面文字。" +
        (suppressMemory ? "\n本轮禁用自动记忆和摘要，不返回memory或summary字段。" : "") +
        (entrance ? "\n你刚刚来到现场，只看到用户正在与另一位角色交谈，不知道此前私聊。结合当前人设自然插话，不复用固定台词。" : "")
    }
}

enum EBText {
    static func dialogue(_ input: String, names: [String]) -> String {
        var s = input.replacingOccurrences(of: #"(?s)\*[^*]*\*|（[^）]*）|\([^)]*\)|【[^】]*】|\[[^\]]*\]|<[^>]*>"#, with: "", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for name in names + ["L", "Load", "左见", "林创", "旁白"] {
            for delimiter in ["：", ":"] where s.hasPrefix(name + delimiter) { s = String(s.dropFirst(name.count + delimiter.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return s
    }
}
