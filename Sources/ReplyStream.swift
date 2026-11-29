import Foundation

enum ReplyStream {
    struct Event: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { let content: String? }
            let delta: Delta?
            let finish_reason: String?
        }
        struct Failure: Decodable { let message: String? }
        let choices: [Choice]?
        let error: Failure?
    }

    /// Decode the visible prefix of the first JSON string field without showing half a JSON document.
    static func preview(_ raw: String, field: String = "text") -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("{") || text.hasPrefix("```") {
            guard let field = text.range(of: "\"" + NSRegularExpression.escapedPattern(for: field) + "\"\\s*:\\s*\"", options: .regularExpression) else { return "" }
            let tail = text[field.upperBound...]
            var encoded = "\"", plain = ""
            var escaped = false
            for char in tail {
                if char == "\"", !escaped { break }
                encoded.append(char)
                if !escaped, char != "\\" { plain.append(char) }
                if escaped { escaped = false } else { escaped = char == "\\" }
            }
            // The final chunk may currently end inside an escape, such as a Unicode sequence.
            for _ in 0..<13 {
                guard encoded.count > 1 else { return "" }
                if let decoded = try? JSONDecoder().decode(String.self, from: Data((encoded + "\"").utf8)) { return decoded }
                encoded.removeLast()
            }
            return plain
        }
        return text.hasPrefix("`") ? "" : text
    }

    /// Reads the emotion field as soon as the model has written it (the prompt asks for it first).
    static func emotion(_ raw: String) -> String? {
        guard let range = raw.range(of: #""emotion"\s*:\s*"[A-Za-z]+""#, options: .regularExpression) else { return nil }
        let match = raw[range]
        guard let colon = match.firstIndex(of: ":") else { return nil }
        let value = match[match.index(after: colon)...]
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\""))
        return value.isEmpty ? nil : value.lowercased()
    }
}

/// Splits streamed reply text into speakable chunks. The first chunk is one short sentence so audio can start
/// almost immediately; later chunks are larger so cloned-voice requests (which re-upload the reference) stay few.
struct SpeechChunker {
    private(set) var consumed = 0
    private(set) var emitted = 0
    var firstLimit = 24
    /// Minimum speakable characters for the first piece (cloned voices sound off on very short clips).
    var firstMinimum = 2
    var laterMinimum = 28
    var laterLimit = 72

    private static let hard: Set<Character> = ["。", "！", "？", "!", "?", "…", "～", "~", "\n", "；", ";"]
    private static let closers: Set<Character> = ["”", "\"", "」", "』", "）", ")", "】", "’"]
    private static let soft: Set<Character> = ["，", ",", "、", "："]

    init() {}

    static func speakable<S: StringProtocol>(_ text: S) -> Int {
        text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
    }

    private func lastSoft(_ chars: ArraySlice<Character>, from lower: Int, upTo upper: Int) -> Int? {
        guard upper > lower else { return nil }
        let base = chars.startIndex
        for index in stride(from: min(upper, chars.count) - 1, through: lower, by: -1)
        where Self.soft.contains(chars[base + index]) { return index + 1 }
        return nil
    }

    mutating func take(_ text: String, final: Bool) -> [String] {
        let chars = Array(text)
        var output: [String] = []
        while consumed < chars.count {
            let tail = chars[consumed...]
            let base = tail.startIndex
            var bounds: [Int] = []
            var index = 0
            while index < tail.count {
                if Self.hard.contains(tail[base + index]) {
                    var end = index + 1
                    while end < tail.count, Self.hard.contains(tail[base + end]) || Self.closers.contains(tail[base + end]) { end += 1 }
                    bounds.append(end)
                    index = end
                } else { index += 1 }
            }
            let first = emitted == 0 && output.isEmpty
            var cut: Int?
            if first {
                cut = bounds.first { Self.speakable(String(tail[base..<(base + $0)])) >= firstMinimum }
                if cut == nil, tail.count >= max(firstLimit, firstMinimum * 3) { cut = lastSoft(tail, from: 6, upTo: tail.count) }
            } else {
                let within = bounds.filter { $0 <= laterLimit }
                if let last = within.last, final || last >= laterMinimum || bounds.count > within.count {
                    cut = last
                } else if let next = bounds.first, next > laterLimit {
                    cut = next
                } else if tail.count > laterLimit + 20 {
                    cut = lastSoft(tail, from: 16, upTo: laterLimit + 20)
                }
            }
            if cut == nil, final { cut = tail.count }
            guard let end = cut, end > 0 else { break }
            let piece = String(tail[base..<(base + end)]).trimmingCharacters(in: .whitespacesAndNewlines)
            consumed += end
            if Self.speakable(piece) > 0 { output.append(piece) }
        }
        emitted += output.count
        return output
    }
}
