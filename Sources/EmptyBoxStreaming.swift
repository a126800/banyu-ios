import Foundation

@MainActor protocol EBStreamingModelServing {
    func streamReply(_ context: EBContext, settings: Settings, preview: @escaping @MainActor (String) -> Void) async throws -> EBReply
}
extension EBModelService: EBStreamingModelServing {
    func streamReply(_ context: EBContext, settings: Settings, preview: @escaping @MainActor (String) -> Void) async throws -> EBReply {
        let recent = Array(context.messages.suffix(36))
        var messages: [[String: Any]] = [["role":"system", "content":context.prompt]]
        for message in recent {
            let text = message.speakerID.map { "[\($0.rawValue)] " + message.chinese } ?? "[用户] " + message.chinese
            if let pictures = message.images, !pictures.isEmpty {
                var parts: [[String:Any]] = [["type":"text","text":text]]
                for image in pictures {
                    guard let data = MediaLibrary.data(for:image) else { throw AppError.message("图片文件缺失，请重新添加。") }
                    parts.append(["type":"image_url","image_url":["url":"data:image/jpeg;base64," + data.base64EncodedString()]])
                }
                messages.append(["role":"user","content":parts])
            } else { messages.append(["role":message.speakerID == context.character.id ? "assistant" : "user","content":text]) }
        }
        if context.entrance { messages.append(["role":"user","content":"你刚入场，只看到两人正在交谈。自然说一句入场台词。"]) }
        let raw: String
        if recent.contains(where: { !($0.images ?? []).isEmpty }) {
            raw = try await Services.emptyBoxVision(settings:settings,messages:messages)
        } else if !context.useStreaming {
            raw = try await Services.emptyBoxCompletion(settings:settings,messages:messages)
        } else {
            let textMessages = messages.compactMap { value -> [String:String]? in
                guard let role=value["role"] as? String, let content=value["content"] as? String else { return nil }
                return ["role":role,"content":content]
            }
            // Do not secretly charge a second completion if a server rejects streaming.
            raw = try await Services.streamReply(settings:settings,messages:textMessages,onPreview: { text in
                preview(EBText.dialogue(text,names:[context.character.displayName]))
            },field:"chinese")
        }
        let content = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        var reply: EBReply
        if let begin=content.firstIndex(of:"{"), let end=content.lastIndex(of:"}"), begin <= end,
           let decoded=try? JSONDecoder().decode(EBReply.self,from:Data(content[begin...end].utf8)) { reply=decoded }
        else if content.hasPrefix("{") || content.hasPrefix("```") { throw AppError.message("角色回复格式异常，请重试。") }
        else { reply=EBReply(chinese:content) }
        reply.chinese=EBText.dialogue(reply.chinese,names:[context.character.displayName])
        guard !reply.chinese.isEmpty else { throw AppError.message("角色没有返回可显示的中文。") }
        return reply
    }
}
enum EBTranslationValidation {
    static func accepts(_ text: String) -> Bool {
        if text.range(of:#"[ぁ-ゖァ-ヺ]"#,options:.regularExpression) != nil { return true }
        return ["了解。","了解！","了解","承知。","承知","感謝。","同感。","本当？","本当。","大丈夫。","無理。","当然。","約束。"].contains(text.trimmingCharacters(in:.whitespacesAndNewlines))
    }
}
