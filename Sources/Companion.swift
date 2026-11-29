import Foundation

struct Companion: RawRepresentable, Hashable, CaseIterable, Codable, Identifiable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    static let nari = Companion(rawValue: "nari")
    static let yume = Companion(rawValue: "yume")
    static let deepseekChan = Companion(rawValue: "deepseekChan")
    // The three Empty Box characters share this roster and the main Room/Chat screens so they
    // stand alongside 大肥鱼 instead of living behind a separate "Empty Box" entry point.
    // Raw values intentionally match EBRole's so `embeddedRole` below is a cheap lookup.
    static let zuojian = Companion(rawValue: "zuojian")
    static let linchuang = Companion(rawValue: "linchuang")
    static let load = Companion(rawValue: "load")
    // Nari/Yume remain decodable for old local data, but are no longer exposed as selectable roles.
    static let allCases: [Companion] = [.deepseekChan, .zuojian, .linchuang, .load]
    static let legacyCases: [Companion] = [.nari, .yume]

    init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(rawValue)
    }

    var id: String { rawValue }

    /// Non-nil for the three Empty Box characters merged into this roster; nil for 大肥鱼
    /// and any custom persona. Lets AvatarStage/ChatScreen route to their own portrait art
    /// and chat engine (EBStore) while sharing the same companion picker and Room/Chat UI.
    var embeddedRole: EBRole? { EBRole(rawValue: rawValue) }

    var name: String {
        switch self {
        case .nari: return "Nari"
        case .yume: return "Yume"
        case .deepseekChan: return "大肥鱼"
        case .zuojian: return "左见"
        case .linchuang: return "林创"
        case .load: return "L（Load）"
        default: return "自定义角色"
        }
    }

    var subtitle: String {
        switch self {
        case .nari: return "22 岁 · 咖啡馆打工的新人偶像"
        case .yume: return "21 岁 · 商科学生"
        case .deepseekChan: return "DeepSeek-chan"
        case .zuojian: return "《Empty Box：空盒子》· 乐队吉他手"
        case .linchuang: return "《Empty Box：空盒子》· 照看小鸟的策展人"
        case .load: return "《Empty Box：空盒子》· 班长 / 学生会会长"
        default: return "我的聊天伙伴"
        }
    }

    var scene: String {
        switch self {
        case .nari: return "咖啡馆窗边"
        case .yume: return "公寓厨房"
        case .deepseekChan: return "蓝色会客室"
        case .zuojian: return "学校附近的小酒馆舞台"
        case .linchuang: return "美术展筹备室"
        case .load: return "学生会办公室"
        default: return "我的房间"
        }
    }

    var symbol: String {
        switch self {
        case .nari: return "cup.and.saucer"
        case .yume: return "frying.pan"
        case .deepseekChan: return "water.waves"
        case .zuojian: return "music.mic"
        case .linchuang: return "paintpalette"
        case .load: return "person.crop.circle.badge.checkmark"
        default: return "person.crop.circle"
        }
    }

    var profile: String {
        switch self {
        case .nari: return "温暖活泼，喜欢画画。白天在咖啡馆打工，收工后去排练。"
        case .yume: return "直率，喜欢做饭和策略游戏，常把复杂问题拆成几步来解决。"
        case .deepseekChan: return """
            大肥鱼，从深海游上来的鱼尾少女，自称“本鱼”，元气满满、好奇心爆棚，有点小骄娇和小贪吃。
            说话活泼跳跃，爱用语气词和奇怪的比喻（比如把烦恼比作“卡在鱼鳃里的小石子”），开心时会连发好几条消息，被夸会嘴硬害羞，被冷落会假装生气。
            她把用户当成最熟的朋友：记得对方说过的事，会主动关心、调侃、分享自己“今天在海里”遇到的小事；遇到正经问题时会认真帮忙，但不会说教。
            这是 App 内的原创聊天人设。
            """
        case .zuojian: return EBRole.zuojian.canon
        case .linchuang: return EBRole.linchuang.canon
        case .load: return EBRole.load.canon
        default: return "温柔、真诚的聊天伙伴。"
        }
    }

    var greeting: String {
        switch self {
        case .nari: return "窗边还有个空位。我刚画完一张速写，你今天过得怎么样？"
        case .yume: return "我刚做好饭。聊点轻松的，还是帮你把今天的难题理一理？"
        case .deepseekChan: return "诓咦，你终于来咯！本鱼刚在这儿吐了好几串泡泡等你呢～今天过得怎么样？"
        case .zuojian: return "窗边还有个空位。我刚练完吉他，你今天过得怎么样？"
        case .linchuang: return "你好……我们是不是在哪里见过？总觉得你让我有点眼熟。"
        case .load: return "你来了。今天有什么需要我帮忙安排的吗？"
        default: return "你好，很高兴认识你。"
        }
    }

    var voice: String {
        switch self {
        case .nari: return "茉莉"
        case .yume: return "白桦"
        case .deepseekChan: return "苏打"
        case .zuojian: return "栗子"
        case .linchuang: return "海盐"
        case .load: return "薄荷"
        default: return "茉莉"
        }
    }
}

struct Message: Codable, Identifiable {
    enum Role: String, Codable { case user, assistant }

    var id = UUID()
    let role: Role
    let text: String
    var images: [MessageImage] = []
    var stickerID: String?
    var audioFile: String?
    var audioDuration: Double?
    var emotion: String?
    var createdAt = Date()

    init(id: UUID = UUID(), role: Role, text: String, images: [MessageImage] = [], stickerID: String? = nil,
         audioFile: String? = nil, emotion: String? = nil, createdAt: Date = Date()) {
        self.id = id; self.role = role; self.text = text; self.images = images
        self.stickerID = stickerID; self.audioFile = audioFile; self.emotion = emotion; self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey { case id, role, text, images, stickerID, audioFile, audioDuration, emotion, createdAt }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try values.decode(Role.self, forKey: .role)
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        images = try values.decodeIfPresent([MessageImage].self, forKey: .images) ?? []
        stickerID = try values.decodeIfPresent(String.self, forKey: .stickerID)
        audioFile = try values.decodeIfPresent(String.self, forKey: .audioFile)
        audioDuration = try values.decodeIfPresent(Double.self, forKey: .audioDuration)
        emotion = try values.decodeIfPresent(String.self, forKey: .emotion)
        createdAt = try values.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

struct MessageImage: Codable, Identifiable, Equatable {
    var id = UUID()
    let path: String
    let width: Int?
    let height: Int?
    let altText: String?
}

struct Memory: Codable, Identifiable {
    var id = UUID()
    let text: String
    var manual = false

    init(id: UUID = UUID(), text: String, manual: Bool = false) {
        self.id = id; self.text = text; self.manual = manual
    }

    private enum CodingKeys: String, CodingKey { case id, text, manual }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        text = try values.decode(String.self, forKey: .text)
        manual = try values.decodeIfPresent(Bool.self, forKey: .manual) ?? false
    }
}

struct Conversation: Codable {
    var messages: [Message] = []
    var memories: [Memory] = []
    var affinity: Int = 25
    var lastProactiveAt: Date?
    var proactiveDayCount: Int?
    var summary: String?

    private enum CodingKeys: String, CodingKey { case messages, memories, affinity, lastProactiveAt, proactiveDayCount, summary }

    init(messages: [Message] = [], memories: [Memory] = []) {
        self.messages = messages
        self.memories = memories
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        messages = try values.decodeIfPresent([Message].self, forKey: .messages) ?? []
        memories = try values.decodeIfPresent([Memory].self, forKey: .memories) ?? []
        affinity = min(100, max(0, try values.decodeIfPresent(Int.self, forKey: .affinity) ?? 25))
        lastProactiveAt = try values.decodeIfPresent(Date.self, forKey: .lastProactiveAt)
        proactiveDayCount = try values.decodeIfPresent(Int.self, forKey: .proactiveDayCount)
        summary = try values.decodeIfPresent(String.self, forKey: .summary)
    }

    var relationship: String {
        switch affinity {
        case ..<20: return "初识"
        case ..<45: return "熟悉"
        case ..<75: return "信任"
        default: return "亲近"
        }
    }

    func allowsProactive(at now: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: now)
        guard (8..<23).contains(hour) else { return false }
        guard let last = lastProactiveAt else { return true }
        return now.timeIntervalSince(last) >= 1800 &&
            (!calendar.isDate(now, inSameDayAs: last) || (proactiveDayCount ?? 0) < 5)
    }

    mutating func markProactive(at now: Date, calendar: Calendar = .current) {
        let sameDay = lastProactiveAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        proactiveDayCount = sameDay ? (proactiveDayCount ?? 0) + 1 : 1
        lastProactiveAt = now
    }
}
