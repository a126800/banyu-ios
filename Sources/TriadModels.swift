import Foundation
import Combine
import SwiftUI
import UIKit

enum TriadIntensity: String, Codable, CaseIterable, Identifiable, Equatable {
    case daily, mildJealousy, rivalry
    var id: String { rawValue }
    var title: String { switch self { case .daily: return "日常"; case .mildJealousy: return "微醋"; case .rivalry: return "修罗场" } }
    var prompt: String { switch self { case .daily: return "轻松聊天。"; case .mildJealousy: return "轻微吃醋与争宠，保持自然。"; case .rivalry: return "更明显交锋，但保持人设且不攻击用户。" } }
}
enum TriadVoiceState: String, Codable { case notReady, translating, synthesizing, playing, complete, failed, interrupted }
struct TriadMessage: Codable, Identifiable, Equatable {
    var id = UUID(); var sessionID: UUID; var speakerID: EBRole?; var chinese: String
    var emotion = "normal"; var createdAt = Date(); var voiceState: TriadVoiceState?
    var japanese: String?; var voiceError: String?; var interrupted = false
}
struct TriadSession: Codable, Identifiable {
    var id = UUID(); var scene = "四个人一起待在休息室"; var intensity = TriadIntensity.mildJealousy
    var messages: [TriadMessage] = []; var draft = ""; var createdAt = Date()
}
struct TriadArchive: Codable { var sessions: [TriadSession] = []; var activeID: UUID? }
private struct TriadReply: Decodable { let roleID: String; let chinese: String; let emotion: String }

actor TriadDisk {
    static let shared = TriadDisk()
    private var revision: UInt64 = 0
    func currentRevision() -> UInt64 { revision }
    private static var file: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PocketCompanion/triad-v1.json") }
    func load() throws -> TriadArchive { guard FileManager.default.fileExists(atPath: Self.file.path) else { return TriadArchive() }; return try JSONDecoder().decode(TriadArchive.self, from: Data(contentsOf: Self.file)) }
    func write(_ value: TriadArchive, revision next: UInt64) throws { guard next > revision else { return }; try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true); try JSONEncoder().encode(value).write(to: Self.file, options: [.atomic, .completeFileProtectionUnlessOpen]); revision = next }
}

@MainActor final class TriadStore: ObservableObject {
    static let roster: [EBRole] = [.zuojian, .linchuang, .load]
    @Published private(set) var session = TriadSession()
    @Published private(set) var ready = false
    @Published private(set) var generating = false
    @Published private(set) var autoRunning = false
    @Published private(set) var autoPaused = false
    @Published private(set) var ended = false
    @Published private(set) var liveSpeaker: EBRole?
    @Published private(set) var activity = ""
    @Published var target: EBRole?
    @Published var status = ""
    @Published var batchLimit = 6
    private var saveToken = UUID()
    private var canSave = true
    func character(_ role: EBRole) -> EBCharacter { roles.character(role) }
    private var archive = TriadArchive(), token = UUID(), task: Task<Void, Never>?
    private var preferred: EBRole?, previous: EBRole?, repliesLeft = 0
    private var revision: UInt64 = 0
    private let roles: EBStore, voice: Voice, settings: Settings
    private let model = EBModelService(), synth = EBVoiceService()
    init(roles: EBStore, voice: Voice, settings: Settings) {
        self.roles = roles; self.voice = voice; self.settings = settings
        Task { [weak self] in
            guard let self else { return }
            do { let saved = try await TriadDisk.shared.load(); self.revision = await TriadDisk.shared.currentRevision(); self.archive = saved; if let id = saved.activeID, let item = saved.sessions.first(where: { $0.id == id }) { self.session = item } }
            catch { self.canSave = false; self.status = "修罗场存档读取失败；原文件保留。" }
            self.ready = true
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--triad-stage-smoke") {
                self.session = TriadSession()
                self.session.messages = [TriadMessage(sessionID: self.session.id, speakerID: .zuojian, chinese: "来了？这里还有位置，坐近一点也没关系。", emotion: "shy")]
                self.liveSpeaker = .zuojian
            }
            #endif
        }
    }
    func setScene(_ value: String) { session.scene = String(value.prefix(120)); save() }
    func setIntensity(_ value: TriadIntensity) { session.intensity = value; save() }
    func setDraft(_ value: String) { session.draft = value; save() }
    func typing(_ value: Bool) { if value && autoRunning { pause(interrupted: true) } }
    func newSession() { cancel(mark: false); ended = false; session = TriadSession(); archive.sessions.append(session); archive.activeID = session.id; save() }
    func send() {
        let text = session.draft.trimmingCharacters(in: .whitespacesAndNewlines); guard ready, !ended, !text.isEmpty else { return }
        cancel(mark: true); autoRunning = false; session.messages.append(TriadMessage(sessionID: session.id, speakerID: nil, chinese: text)); session.draft = ""; preferred = target; target = nil; repliesLeft = 3; save(); run(automatic: false)
    }
    func start() { guard ready, !ended, !generating else { return }; cancel(mark: true); autoRunning = true; autoPaused = false; repliesLeft = 0; run(automatic: true) }
    func pause(interrupted: Bool = false) { guard generating || autoRunning else { return }; autoRunning = false; autoPaused = true; cancel(mark: interrupted) }
    func resume() { start() }
    func end() { cancel(mark: true); autoRunning = false; autoPaused = false; ended = true; status = "本场已结束；新开一场后可继续对话。" }
    func leave() { cancel(mark: true); autoRunning = false; autoPaused = false }
    func retryVoice(_ id: UUID) {
        guard task == nil, let i = session.messages.firstIndex(where: { $0.id == id }), let role = session.messages[i].speakerID else { return }
        let current = UUID(); token = current; let sid = session.id
        task = Task { [weak self] in guard let self else { return }; await self.speak(i, role, current, sid); if self.token == current { self.task = nil } }
    }
    private func run(automatic: Bool) {
        guard task == nil else { return }
        let current = UUID(), sid = session.id; token = current; generating = true
        task = Task { [weak self] in
            guard let self else { return }; var turns = 0; let cap = automatic ? max(1, min(12, self.batchLimit)) : 3
            while !Task.isCancelled && self.token == current && self.session.id == sid && turns < cap {
                if turns > 0 { try? await Task.sleep(nanoseconds: 1_300_000_000); guard self.token == current, self.session.id == sid else { break } }
                let role = self.nextRole(turns == 0 ? self.preferred : nil); self.preferred = nil; self.liveSpeaker = role; self.activity = self.roles.character(role).displayName + "正在回复…"
                do {
                    let value = try await self.reply(role, current, sid); try Task.checkCancellation()
                    guard self.token == current, self.session.id == sid, value.roleID == role.rawValue else { throw AppError.message("角色 ID 与本轮不符。") }
                    let names = EBRole.allCases.map { self.roles.character($0).displayName }
                    let text = EBText.dialogue(value.chinese, names: names).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty, text.count < 2000, !text.hasPrefix("用户："), !text.hasPrefix("[用户]") else { throw AppError.message("台词格式无效。") }
                    let c = self.roles.character(role), speaksJapanese = c.voice.enabled && c.voice.ready && c.voice.spokenLanguage == .japanese
                    let message = TriadMessage(sessionID: sid, speakerID: role, chinese: text, emotion: value.emotion, voiceState: speaksJapanese ? .translating : .notReady)
                    self.session.messages.append(message); self.previous = role; self.save(); turns += 1
                    if speaksJapanese, let index = self.session.messages.firstIndex(where: { $0.id == message.id }) { await self.speak(index, role, current, sid) }
                    else { self.status = "配音未就绪；文字互动可继续，请检查设置 → 语音回复。" }
                    if !automatic { self.repliesLeft -= 1; if self.repliesLeft == 0 { break } }
                } catch is CancellationError { break } catch { if self.token == current { self.status = error.localizedDescription }; break }
            }
            if self.token == current { self.generating = false; self.liveSpeaker = nil; self.activity = ""; self.task = nil; if automatic { self.autoRunning = false; self.autoPaused = false; self.status = "本批自动对话完成。" } }
        }
    }
    private func nextRole(_ forced: EBRole?) -> EBRole {
        if let forced { return forced }; let roles = Self.roster
        let counts = Dictionary(grouping: session.messages.suffix(6).compactMap(\.speakerID), by: { $0 }).mapValues(\.count)
        return roles.filter { $0 != previous }.min { counts[$0, default: 0] < counts[$1, default: 0] } ?? roles[0]
    }
    private func reply(_ role: EBRole, _ current: UUID, _ sid: UUID) async throws -> TriadReply {
        let character = roles.character(role)
        let history = session.messages.suffix(36).map { item in item.speakerID.map { "[\($0.rawValue)] \(item.chinese)" } ?? "[用户] \(item.chinese)" }.joined(separator: "\n")
        let prompt = character.prompt + "\n公开场景：" + session.scene + "。互动强度：" + session.intensity.title + "（" + session.intensity.prompt + "）。只知道本场公开消息，不得引用私聊；回应他人，不机械自我介绍；不替用户编造台词、动作或承诺，不无故辱骂。仅输出 JSON：{\"roleID\":\"" + role.rawValue + "\",\"chinese\":\"一至三句中文\",\"emotion\":\"normal/happy/angry/sad/shy\"}。\n" + history
        let raw = try await Services.emptyBoxCompletion(settings: settings, messages: [["role":"system","content":prompt],["role":"user","content":"接续公共对话，只说当前角色的一条台词。"]])
        try Task.checkCancellation(); guard token == current, session.id == sid else { throw CancellationError() }
        let body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let a = body.firstIndex(of: "{"), let b = body.lastIndex(of: "}"), let data = String(body[a...b]).data(using: .utf8), let value = try? JSONDecoder().decode(TriadReply.self, from: data), EBRole(rawValue: value.roleID) != nil, ["normal","happy","angry","sad","shy"].contains(value.emotion), !value.chinese.isEmpty else { throw AppError.message("群聊 JSON 损坏或包含未知角色 ID。") }
        return value
    }
    private func speak(_ index: Int, _ role: EBRole, _ current: UUID, _ sid: UUID) async {
        guard token == current, session.id == sid, session.messages.indices.contains(index) else { return }
        let character = roles.character(role), binding = character.voice
        guard binding.enabled && binding.ready && binding.spokenLanguage == .japanese else { session.messages[index].voiceState = .notReady; save(); return }
        do {
            let japanese: String
            if let saved = session.messages[index].japanese { japanese = saved }
            else { session.messages[index].voiceState = .translating; save(); japanese = try await model.translate(session.messages[index].chinese, character: character, persona: character.prompt, emotion: session.messages[index].emotion, glossary: roles.archive.options.glossary, settings: settings); try Task.checkCancellation(); guard token == current, session.id == sid else { throw CancellationError() }; session.messages[index].japanese = japanese }
            session.messages[index].voiceState = .synthesizing; save()
            let audio = try await synth.synthesize(japanese, binding: binding, speaker: role, emotion: session.messages[index].emotion).audio
            try Task.checkCancellation(); guard token == current, session.id == sid else { throw CancellationError() }
            session.messages[index].voiceState = .playing; liveSpeaker = role; save(); try voice.play(audio)
            while voice.playing { try Task.checkCancellation(); guard token == current, session.id == sid else { throw CancellationError() }; try await Task.sleep(nanoseconds: 40_000_000) }
            if token == current { session.messages[index].voiceState = .complete; save() }
        } catch is CancellationError { }
        catch { if token == current { session.messages[index].voiceState = .failed; session.messages[index].voiceError = error.localizedDescription; status = "日语配音失败；中文保留，可重试此条。"; save() } }
    }
    private func cancel(mark: Bool) {
        token = UUID(); task?.cancel(); task = nil; generating = false; liveSpeaker = nil; voice.stopPlayback()
        if mark, let index = session.messages.indices.last, session.messages[index].speakerID != nil, [.translating,.synthesizing,.playing].contains(session.messages[index].voiceState ?? .notReady) { session.messages[index].voiceState = .interrupted; session.messages[index].interrupted = true; status = "未完成任务已中断；迟到结果已作废。" }
        save()
    }
    private func save() {
        guard canSave else { return }
        if let index = archive.sessions.firstIndex(where: { $0.id == session.id }) { archive.sessions[index] = session }
        else { archive.sessions.append(session) }
        archive.activeID = session.id; revision &+= 1; let snapshot = archive, writeRevision = revision, writeID = UUID(); saveToken = writeID
        Task { [weak self] in do { try await TriadDisk.shared.write(snapshot, revision: writeRevision) } catch { await MainActor.run { if self?.saveToken == writeID { self?.status = "本场保存失败；内存消息仍保留。" } } } }
    }
}

@MainActor enum TriadOrientation {
    static func request(_ mask: UIInterfaceOrientationMask) {
        PocketOrientationDelegate.allowed = mask
        guard #available(iOS 16.0, *) else { return }
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.forEach { $0.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in } }
    }
}
