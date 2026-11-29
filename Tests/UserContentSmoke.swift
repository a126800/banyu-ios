import Foundation

@main
enum UserContentSmoke {
    static func main() throws {
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        let legacyRole = try decoder.decode(Companion.self, from: Data("\"deepseekChan\"".utf8))
        precondition(legacyRole == .deepseekChan)
        let legacy = Data("{\"id\":\"017D200F-8892-45E4-8D23-DFA5582B6647\",\"text\":\"old fact\"}".utf8)
        let old = try decoder.decode(Memory.self, from: legacy)
        precondition(!old.manual)
        var conversation = Conversation(memories: [old])
        try conversation.putMemory(text: "  我的称呼是小林  ")
        let id = conversation.memories.last!.id
        for i in 0..<270 { conversation.addAutomaticMemories(["fact-\(i)"]) }
        precondition(conversation.memories.contains { $0.id == id && $0.manual })
        precondition(conversation.memories.filter { !$0.manual }.count == 250)
        try conversation.putMemory(id: id, text: "我的称呼是林林")
        precondition(conversation.memoryContext.contains("我的称呼是林林"))
        let restored = try decoder.decode(Conversation.self, from: encoder.encode(conversation))
        precondition(restored.memories.contains { $0.id == id && $0.manual })
        let role = Companion(rawValue: "custom-test")
        var persona = Persona(for: role)
        persona.name = "我的伙伴"; persona.profile = "说话直率，喜欢做饭。"
        let checked = try persona.validated(for: role)
        var settings = Settings(); settings.autoMemory = false
        let messages = Services.replyMessages(for: role, persona: checked, conversation: restored, settings: settings)
        precondition(messages[0]["content"]!.contains("我的伙伴"))
        precondition(messages[0]["content"]!.contains("我的称呼是林林"))
        precondition(messages[0]["content"]!.contains("有主见"))
        precondition(messages[0]["content"]!.contains("2–4 句"))
        precondition(messages[0]["content"]!.contains("不要为了反驳而反驳"))
        precondition(messages[0]["content"]!.contains("当前角色设定如下"))
        precondition(messages[0]["content"]!.contains("不要写旁白、舞台指示"))
        precondition(messages[0]["content"]!.contains("设定优先级高于历史对话"))
        precondition(!messages[0]["content"]!.contains("会用语气词（呀、嘛、诶"))
        let dshPrompt = Services.dshMessage("今天有点累", persona: checked)
        precondition(dshPrompt.contains("我的伙伴"))
        precondition(dshPrompt.contains("说话直率，喜欢做饭。"))
        precondition(dshPrompt.contains("不要自称“本鱼”"))
        precondition(dshPrompt.contains("今天有点累"))
        var distinct = checked
        distinct.name = "沈知遥"
        distinct.subtitle = "山野植物研究者"
        distinct.profile = "冷静、寡言，习惯用准确的观察表达关心。"
        let distinctPrompt = Services.replyMessages(for: role, persona: distinct, conversation: restored, settings: settings)[0]["content"]!
        precondition(distinctPrompt.contains("你是「沈知遥」"))
        precondition(distinctPrompt.contains("冷静、寡言"))
        precondition(distinctPrompt.contains("不要自称“本鱼”"))
        precondition(Services.cleanNarration("我歪了歪头，露出一副疑惑的表情。原来你是新来的呀！") == "原来你是新来的呀！")
        print("PASS: legacy decoding, manual memories retained/edited/persisted, custom persona and memories reach prompt even with auto extraction off")
    }
}
