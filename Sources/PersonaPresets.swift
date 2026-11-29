import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Model

/// One saved personality. The character stays the same; only how she thinks and talks changes.
struct PersonaPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var profile: String
    var name: String
    var greeting: String
    var updatedAt = Date()

    static let profileLimit = 12_000

    func validated() throws -> PersonaPreset {
        var result = self
        result.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        result.profile = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        result.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.greeting = greeting.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.title.isEmpty else { throw AppError.message("给这套人设起个标题吧。") }
        guard result.title.count <= 30 else { throw AppError.message("人设标题最多 30 个字。") }
        guard !result.profile.isEmpty else { throw AppError.message("写一点她的性格再保存吧。") }
        guard result.profile.count <= Self.profileLimit else { throw AppError.message("性格最多 \(Self.profileLimit) 字。") }
        guard !result.name.isEmpty, result.name.count <= 40 else { throw AppError.message("称呼需为 1–40 个字。") }
        guard result.greeting.count <= 2_000 else { throw AppError.message("开场白最多 2000 字。") }
        result.updatedAt = Date()
        return result
    }

    /// First meaningful line, used as a preview on cards.
    var preview: String {
        profile.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.prefix(2).joined(separator: " ")
    }
}

// MARK: - Character card import (SillyTavern / TavernAI JSON or PNG, or plain text)

enum CharacterCard {
    struct Imported {
        var title: String?
        var profile: String
        var greeting: String?
        var truncated = false
    }

    static let contentTypes: [UTType] = {
        var types: [UTType] = [.json, .png, .plainText, .utf8PlainText, .utf16PlainText, .text]
        for ext in ["md", "txt"] { if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) } }
        // Some apps (WeChat / QQ / cloud drives) tag .txt files oddly; still let them be picked.
        types.append(.data)
        return types
    }()

    /// Reads a card and resolves its name and template fields for the new persona.
    static func load(_ url: URL, characterName: String) throws -> Imported {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= 30_000_000 else { throw AppError.message("人格卡文件太大了。") }
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()
        if ext == "png" || data.starts(with: [137, 80, 78, 71]) {
            guard let json = pngCharacterJSON(data) else { throw AppError.message("这张图片里没有找到人格卡数据。") }
            return try fromJSON(json, characterName: characterName)
        }
        if ext == "json" || data.first == UInt8(ascii: "{") {
            if let card = try? fromJSON(data, characterName: characterName) { return card }
        }
        guard let text = decodeText(data) else {
            throw AppError.message("无法识别这个文件的文字编码。请用「UTF-8」重新保存这个 TXT（记事本：另存为 → 编码选 UTF-8），或选择 JSON / PNG 人格卡。")
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError.message("这个文件是空的。")
        }
        if text.first == "{", let card = try? fromJSON(Data(text.utf8), characterName: characterName) { return card }
        return finish(Imported(title: nil, profile: text, greeting: nil), cardName: nil, characterName: characterName)
    }

    /// TXT made on Windows is often GBK (ANSI), not UTF-8. Try UTF-8 → UTF-16 (with BOM) → GB18030 → Big5.
    static func decodeText(_ data: Data) -> String? {
        func clean(_ value: String) -> String? {
            let text = value.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n")
            // Reject results full of replacement / control characters (wrong encoding guess).
            let allowed: Set<Unicode.Scalar> = ["\n", "\r", "\t"]
            let replacement: Unicode.Scalar = "\u{FFFD}"
            let bad = text.unicodeScalars.filter { $0 == replacement || ($0.value < 0x20 && !allowed.contains($0)) }.count
            return bad * 50 > max(text.unicodeScalars.count, 1) ? nil : text
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16).flatMap(clean)
        }
        if let text = String(data: data, encoding: .utf8), let value = clean(text) { return value }
        for raw in [CFStringEncodings.GB_18030_2000, .big5_HKSCS_1999, .big5] {
            let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(raw.rawValue)))
            if let text = String(data: data, encoding: encoding), let value = clean(text) { return value }
        }
        return nil
    }

    private static func fromJSON(_ data: Data, characterName: String) throws -> Imported {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppError.message("人格卡格式不正确。")
        }
        let root = (object["data"] as? [String: Any]) ?? object
        func field(_ keys: String...) -> String {
            for key in keys {
                if let value = root[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return value.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            return ""
        }
        let cardName = field("name", "char_name")
        var parts: [String] = []
        let description = field("description", "char_persona", "persona", "profile")
        if !description.isEmpty { parts.append(description) }
        let personality = field("personality")
        if !personality.isEmpty { parts.append("性格：" + personality) }
        let scenario = field("scenario", "world_scenario")
        if !scenario.isEmpty { parts.append("背景：" + scenario) }
        let examples = field("mes_example", "example_dialogue")
        if !examples.isEmpty { parts.append("说话示例：\n" + String(examples.prefix(2_000))) }
        guard !parts.isEmpty else { throw AppError.message("人格卡里没有找到性格描述。") }
        let greeting = field("first_mes", "greeting")
        return finish(Imported(title: cardName.isEmpty ? nil : cardName, profile: parts.joined(separator: "\n\n"),
                               greeting: greeting.isEmpty ? nil : greeting),
                      cardName: cardName, characterName: characterName)
    }

    private static func finish(_ card: Imported, cardName: String?, characterName: String) -> Imported {
        var result = card
        func rewrite(_ text: String) -> String {
            var value = text
            let importedName = cardName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = (importedName?.isEmpty == false ? importedName : nil) ?? characterName
            for token in ["{{char}}", "{{Char}}", "<BOT>", "<bot>"] { value = value.replacingOccurrences(of: token, with: resolvedName) }
            for token in ["{{user}}", "{{User}}", "<USER>", "<user>"] { value = value.replacingOccurrences(of: token, with: "你") }
            if let cardName, cardName.count >= 2, cardName != resolvedName {
                value = value.replacingOccurrences(of: cardName, with: resolvedName)
            }
            return value
        }
        result.profile = rewrite(card.profile).trimmingCharacters(in: .whitespacesAndNewlines)
        result.greeting = card.greeting.map(rewrite)
        if result.profile.count > PersonaPreset.profileLimit {
            result.profile = String(result.profile.prefix(PersonaPreset.profileLimit))
            result.truncated = true
        }
        return result
    }

    /// Character JSON stored in a PNG tEXt/iTXt chunk named "chara" (v2) or "ccv3" (v3), base64-encoded.
    static func pngCharacterJSON(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 8, bytes[0..<8].elementsEqual([137, 80, 78, 71, 13, 10, 26, 10]) else { return nil }
        var offset = 8
        var found: [String: String] = [:]
        while offset + 8 <= bytes.count {
            let length = Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            let type = String(decoding: bytes[(offset + 4)..<(offset + 8)], as: UTF8.self)
            let start = offset + 8
            guard length >= 0, start + length <= bytes.count else { break }
            let chunk = Array(bytes[start..<(start + length)])
            if type == "tEXt", let zero = chunk.firstIndex(of: 0) {
                let keyword = String(decoding: chunk[..<zero], as: UTF8.self).lowercased()
                found[keyword] = String(decoding: chunk[(zero + 1)...], as: UTF8.self)
            } else if type == "iTXt", let zero = chunk.firstIndex(of: 0), zero + 2 < chunk.count, chunk[zero + 1] == 0 {
                let keyword = String(decoding: chunk[..<zero], as: UTF8.self).lowercased()
                var rest = Array(chunk[(zero + 3)...])
                for _ in 0..<2 { if let next = rest.firstIndex(of: 0) { rest = Array(rest[(next + 1)...]) } }
                found[keyword] = String(decoding: rest, as: UTF8.self)
            }
            if type == "IEND" { break }
            offset = start + length + 4
        }
        for key in ["ccv3", "chara"] {
            guard let text = found[key]?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
            if let decoded = Data(base64Encoded: text, options: .ignoreUnknownCharacters) { return decoded }
            if text.hasPrefix("{") { return Data(text.utf8) }
        }
        return nil
    }
}

// MARK: - Shared inline status (used by settings and persona screens)

struct InlineStatus: Equatable {
    enum Kind { case progress, success, failure }
    var kind: Kind
    var text: String

    static func working(_ text: String) -> InlineStatus { InlineStatus(kind: .progress, text: text) }
    static func ok(_ text: String) -> InlineStatus { InlineStatus(kind: .success, text: text) }
    static func failed(_ text: String) -> InlineStatus { InlineStatus(kind: .failure, text: text) }
}

struct InlineStatusView: View {
    @Environment(\.companionTheme) private var theme
    let status: InlineStatus

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                switch status.kind {
                case .progress: ProgressView().scaleEffect(0.85)
                case .success: Image(systemName: "checkmark.circle.fill").foregroundColor(Color(red: 0.2, green: 0.78, blue: 0.47))
                case .failure: Image(systemName: "xmark.octagon.fill").foregroundColor(theme.danger)
                }
            }
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 20, height: 20)
            Text(status.text)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundColor(status.kind == .failure ? theme.danger : theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(tint.opacity(0.35), lineWidth: 0.8))
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch status.kind {
        case .progress: return theme.accent
        case .success: return Color(red: 0.2, green: 0.78, blue: 0.47)
        case .failure: return theme.danger
        }
    }
}

// MARK: - Library: all personas, tick the one to use

@MainActor
struct PersonaLibraryView: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var chat: ChatStore
    let role: Companion
    @State private var status: InlineStatus?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("创建不同身份的聊天角色。")
                        .font(.system(size: 30, weight: .heavy, design: .rounded)).lineSpacing(4)
                        .foregroundStyle(theme.titleGradient)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("切换后，名字、自称、角色设定和开场白都会一起生效。聊天记录与记忆保留，头像沿用当前模型。")
                        .font(.subheadline).foregroundColor(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 6).padding(.bottom, 4)
                if let status { InlineStatusView(status: status) }
                ForEach(chat.presets) { preset in
                    PersonaPresetRow(chat: chat, role: role, preset: preset) { activate(preset) }
                }
                NavigationLink(destination: PersonaPresetEditor(chat: chat, role: role, preset: nil)) {
                    HStack(spacing: 10) {
                        Image(systemName: "plus").font(.system(size: 15, weight: .bold))
                        Text("新建一套人设").font(.system(size: 15, weight: .semibold, design: .rounded))
                    }
                    .foregroundColor(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(theme.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("add-persona")
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
        }
        .background(theme.background.ignoresSafeArea())
        .navigationTitle("人设").navigationBarTitleDisplayMode(.inline)
        .tint(theme.accent)
    }

    private func activate(_ preset: PersonaPreset) {
        guard !chat.isActive(preset.id, for: role) else { return }
        do {
            try chat.activatePreset(preset.id, for: role)
            Haptics.tap(.medium)
            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
                status = .ok("已切换为「\(preset.name)」。名字、身份和说话方式已更新；头像沿用当前模型。")
            }
        } catch {
            withAnimation { status = .failed(error.localizedDescription) }
        }
    }
}

private struct PersonaPresetRow: View {
    @Environment(\.companionTheme) private var theme
    @ObservedObject var chat: ChatStore
    let role: Companion
    let preset: PersonaPreset
    let activate: () -> Void

    var body: some View {
        let active = chat.isActive(preset.id, for: role)
        HStack(alignment: .center, spacing: 12) {
            Button(action: activate) {
                ZStack {
                    Circle().stroke(active ? Color.clear : theme.secondary.opacity(0.5), lineWidth: 1.5)
                    if active {
                        Circle().fill(theme.accentGradient)
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundColor(.white)
                    }
                }
                .frame(width: 26, height: 26)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(active ? "正在使用「\(preset.title)」" : "使用「\(preset.title)」")
            NavigationLink(destination: PersonaPresetEditor(chat: chat, role: role, preset: preset)) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(preset.title).font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundColor(theme.text).lineLimit(1)
                            if active {
                                Text("使用中").font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundColor(.white).padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(theme.accentGradient, in: Capsule())
                            }
                        }
                        Text(preset.preview).font(.system(size: 13)).foregroundColor(theme.secondary)
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(theme.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑「\(preset.title)」")
        }
        .padding(.leading, 4).padding(.trailing, 16).padding(.vertical, 10)
        .glass(20, glow: active)
        .flowingBorder(20, active: active, lineWidth: 1)
    }
}

// MARK: - Editor

@MainActor
struct PersonaPresetEditor: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var chat: ChatStore
    let role: Companion
    let existing: PersonaPreset?
    @State private var title: String
    @State private var profile: String
    @State private var name: String
    @State private var greeting: String
    @State private var useNow = true
    @State private var showMore = false
    @State private var confirmingDelete = false
    @State private var confirmingReset = false
    @State private var status: InlineStatus?
    @State private var importStatus: InlineStatus?
    @FocusState private var focused: Field?

    private enum Field { case title, profile, name, greeting }

    init(chat: ChatStore, role: Companion, preset: PersonaPreset?) {
        self.chat = chat
        self.role = role
        self.existing = preset
        let current = chat.persona(for: role)
        _title = State(initialValue: preset?.title ?? "")
        _profile = State(initialValue: preset?.profile ?? "")
        _name = State(initialValue: preset?.name ?? current.name)
        _greeting = State(initialValue: preset?.greeting ?? current.greeting)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("设置角色身份与表达方式。")
                        .font(.system(size: 30, weight: .heavy, design: .rounded)).lineSpacing(4)
                        .foregroundStyle(theme.titleGradient)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("名字和设定会随人设一起切换；头像沿用当前 Live2D 模型。")
                        .font(.subheadline).foregroundColor(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)

                if let status { InlineStatusView(status: status) }

                VStack(alignment: .leading, spacing: 8) {
                    label("角色名字 / 自称")
                    TextField("例如：林间向导", text: $name)
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .focused($focused, equals: .name)
                        .submitLabel(.next).onSubmit { focused = .profile }
                        .padding(.horizontal, 14).frame(minHeight: 48)
                        .background(fieldBackground)
                        .accessibilityIdentifier("persona-name")
                }
                .padding(16).glass(22)

                VStack(alignment: .leading, spacing: 8) {
                    label("人设标题")
                    TextField("例如：夜航员 / 温柔学姐 / 毒舌损友", text: $title)
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .focused($focused, equals: .title)
                        .submitLabel(.next).onSubmit { focused = .profile }
                        .padding(.horizontal, 14).frame(minHeight: 48)
                        .background(fieldBackground)
                        .accessibilityIdentifier("persona-title")
                }
                .padding(16).glass(22)

                VStack(alignment: .leading, spacing: 8) {
                    label("\(displayName)的身份与设定")
                    Text("写清身份、性格、说话方式和边界。没有写进设定的旧角色口吻不会沿用（最多 \(PersonaPreset.profileLimit) 字）")
                        .font(.caption).foregroundColor(theme.secondary)
                    ZStack(alignment: .topLeading) {
                        if profile.isEmpty {
                            Text(placeholder).font(.system(size: 16)).lineSpacing(6)
                                .foregroundColor(theme.secondary.opacity(0.6))
                                .padding(.horizontal, 18).padding(.vertical, 18)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $profile)
                            .font(.system(size: 16)).lineSpacing(6)
                            .foregroundColor(theme.text)
                            .focused($focused, equals: .profile)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .frame(minHeight: 240)
                            .accessibilityLabel("角色性格").accessibilityIdentifier("persona-profile")
                    }
                    .background(fieldBackground)
                    HStack {
                        Spacer()
                        Text("\(profile.count) / \(PersonaPreset.profileLimit)")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundColor(profile.count > PersonaPreset.profileLimit ? theme.danger : theme.secondary)
                    }
                }
                .padding(16).glass(22)

                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) { showMore.toggle() }
                    } label: {
                        HStack {
                            label("开场白（可选）")
                            Spacer()
                            Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                                .foregroundColor(theme.secondary).rotationEffect(.degrees(showMore ? 180 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if showMore {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("只在全新对话的第一句使用").font(.caption).foregroundColor(theme.secondary)
                            TextEditor(text: $greeting)
                                .font(.system(size: 15)).foregroundColor(theme.text)
                                .focused($focused, equals: .greeting)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .frame(minHeight: 90).background(fieldBackground)
                        }
                        if existing == nil {
                            Toggle("保存后立即使用", isOn: $useNow).toggleStyle(SwitchToggleStyle(tint: theme.accent))
                                .font(.system(size: 15, weight: .medium, design: .rounded))
                        }
                    }
                }
                .padding(16).glass(22)

                HStack(spacing: 12) {
                    Button { save() } label: {
                        Text("保存设定").font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundColor(.white).frame(maxWidth: .infinity, minHeight: 54)
                            .background(theme.accentGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .shadow(color: theme.glow.opacity(0.4), radius: 12, x: 0, y: 4)
                    }
                    .buttonStyle(PressableStyle()).accessibilityIdentifier("save-persona")
                    Button { confirmingReset = true } label: {
                        Text("恢复默认").font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundColor(theme.text).frame(maxWidth: .infinity, minHeight: 54)
                            .glass(20)
                    }
                    .buttonStyle(PressableStyle())
                }
                Button { FilePicker.present(CharacterCard.contentTypes) { url in if let url { importCard(url) } } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.down")
                        Text("导入角色卡（替换名字与设定）")
                    }
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundColor(theme.text).frame(maxWidth: .infinity, minHeight: 54)
                    .glass(20)
                }
                .buttonStyle(PressableStyle())
                if let importStatus { InlineStatusView(status: importStatus) }
                Text("支持 SillyTavern / TavernAI 的 JSON 或 PNG 人格卡，也可以导入 TXT、MD 文本（UTF-8 或 GBK 都行）。")
                    .font(.caption).foregroundColor(theme.secondary).frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                if let existing, chat.presets.count > 1 {
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        Text("删除「\(existing.title)」").font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundColor(theme.danger).frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .background(theme.background.ignoresSafeArea())
        .navigationTitle("\(displayName)的设定").navigationBarTitleDisplayMode(.inline)
        .tint(theme.accent)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.font(.body.weight(.semibold)) }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focused = nil }.accessibilityIdentifier("persona-keyboard-done")
            }
        }
        .onAppear { UITextView.appearance().backgroundColor = .clear }
        // UIKit picker in copy mode: SwiftUI's fileImporter on iOS 15 sometimes never calls back inside a pushed
        // settings page, and copy mode also downloads iCloud / cloud-drive files before handing them over.

        .confirmationDialog("恢复成默认性格？", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("恢复默认") { resetToDefault() }
            Button("取消", role: .cancel) {}
        } message: { Text("只会替换这个页面里的内容，点「保存设定」后才生效。") }
        .confirmationDialog("删除这套人设？", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { delete() }
            Button("取消", role: .cancel) {}
        }
    }

    private var displayName: String {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? chat.name(role) : value
    }

    private var placeholder: String {
            "你是\(displayName)。\n写下你的身份、经历、性格和与用户的关系。\n写下你习惯的说话方式，以及不希望被误解的边界。\n只按这套设定回应，不沿用其他角色的口头禅。"
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(theme.surface.opacity(theme == .night ? 0.55 : 0.92))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(theme.hairline.opacity(0.8), lineWidth: 0.8))
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .semibold, design: .rounded)).tracking(0.5).foregroundColor(theme.secondary)
    }

    private func save() {
        focused = nil
        var value = existing ?? PersonaPreset(title: "", profile: "", name: "", greeting: "")
        value.title = title
        value.profile = profile
        value.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? chat.name(role) : name
        value.greeting = greeting
        do {
            let activate = existing == nil ? useNow : false
            _ = try chat.savePreset(value, activateFor: activate ? role : nil)
            Haptics.notify(.success)
            dismiss()
        } catch {
            Haptics.notify(.error)
            withAnimation { status = .failed(error.localizedDescription) }
        }
    }

    private func resetToDefault() {
        let builtin = Persona(for: Companion.allCases.contains(role) ? role : .deepseekChan)
        profile = builtin.profile
        name = builtin.name
        greeting = builtin.greeting
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = "默认 · 元气本鱼" }
            withAnimation { status = .ok("已填入默认角色，点「保存设定」生效。") }
    }

    private func importCard(_ url: URL) {
        focused = nil
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let card = try CharacterCard.load(url, characterName: displayName)
            profile = card.profile
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let cardTitle = card.title {
                title = String(cardTitle.prefix(30))
            }
            if let importedName = card.title?.trimmingCharacters(in: .whitespacesAndNewlines), !importedName.isEmpty {
                name = String(importedName.prefix(40))
            }
            var message = "已导入角色设定（\(card.profile.count) 字）\(card.title == nil ? "" : "和角色名字")。头像仍使用当前模型。"
            if card.truncated { message += "内容过长，已截取前 \(PersonaPreset.profileLimit) 字。" }
            if let cardGreeting = card.greeting, !cardGreeting.isEmpty {
                greeting = String(cardGreeting.prefix(2_000))
                message += "开场白也一起导入了，可在「更多」里查看。"
            }
            Haptics.notify(.success)
            withAnimation { status = .ok(message); importStatus = .ok(message + "往上滑可以看到导入的内容，点「保存设定」生效。") }
        } catch {
            Haptics.notify(.error)
            withAnimation { status = .failed(error.localizedDescription); importStatus = .failed(error.localizedDescription) }
        }
    }

    private func delete() {
        guard let existing else { return }
        do {
            try chat.deletePreset(existing.id)
            dismiss()
        } catch {
            withAnimation { status = .failed(error.localizedDescription) }
        }
    }
}
