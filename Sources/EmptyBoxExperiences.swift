import Foundation

struct EBExperiences: Codable {
    var journal: [EBJournalEntry] = []
    var looks: [EBLook] = []
    var activeLooks: [String: UUID] = [:]
    var reminders: [EBReminder] = []
    var careEnabled: Set<EBRole> = []
    var careDailyLimit = 2
    var quietStart = 22
    var quietEnd = 8
    var careDates: [String: [Date]] = [:]
    var listeningSeconds: [String: Double] = [:]
    var sleepSeconds: [String: Double] = [:]
    var focusSeconds: [String: Double] = [:]
    var backgrounds: [String:String]?
    var showRecent = true
    var audioBudgetMB = 200
    var useStreaming: Bool?
    var requestCounts: [String: Int] = [:]
}
struct EBJournalEntry: Codable, Identifiable {
    var id = UUID()
    var role: EBRole
    var title: String
    var text: String
    var date = Date()
    var sourceMessageID: UUID?
    var kind = "手动记录"
}
struct EBLook: Codable, Identifiable {
    var id = UUID()
    var role: EBRole
    var title: String
    var scene: String
    var art: EBArt
    var background: String?
}
struct EBReminder: Codable, Identifiable {
    var id = UUID()
    var role: EBRole
    var title: String
    var body: String
    var date: Date
}
enum EBCarePolicy {
    static func allows(role: EBRole, options: EBExperiences, now: Date, calendar: Calendar = .current) -> Bool {
        guard options.careEnabled.contains(role) else { return false }
        let hour = calendar.component(.hour, from: now)
        let quiet = options.quietStart < options.quietEnd
            ? (options.quietStart..<options.quietEnd).contains(hour)
            : hour >= options.quietStart || hour < options.quietEnd
        guard !quiet else { return false }
        let dates = options.careDates[role.rawValue] ?? []
        guard dates.filter({ calendar.isDate($0, inSameDayAs: now) }).count < options.careDailyLimit else { return false }
        return now.timeIntervalSince(dates.max() ?? .distantPast) >= 3_600
    }
}
struct EBRequestMetric: Identifiable {
    var id = UUID()
    var stage: String
    var seconds: Double
    var success: Bool
    var date = Date()
}

struct EBSpeechSegment: Codable, Identifiable {
    var id = UUID()
    var chinese: String
    var japanese: String?
    var audioFile: String?
    var timeline: [EBMouthCue]?
}
enum EBSentenceSplitter {
    static func split(_ text: String) -> [String] {
        guard text.count > 32 else {return [text]}
        var parts: [String] = [], current = ""
        for c in text {
            current.append(c)
            if "。！？!?\n".contains(c),current.count >= 8,parts.count < 3 {parts.append(current);current=""}
        }
        if !current.isEmpty {parts.append(current)}
        if parts.count > 1,parts.last!.count < 6 {let tail=parts.removeLast();parts[parts.count-1]+=tail}
        return parts.isEmpty ? [text]:parts
    }
}
