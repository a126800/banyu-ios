import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct EBCharacterEditor: View {
    @ObservedObject var store: EBStore
    let role: EBRole
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionTheme) private var theme
    @State private var value: EBCharacter
    @State private var key = ""
    @State private var notice: String?
    @State private var editing: EBPersona?
    @State private var importing = false

    init(store: EBStore, role: EBRole) { self.store = store; self.role = role; _value = State(initialValue: store.character(role)) }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    EBReveal(delay: 0) { identityCard }
                    EBReveal(delay: 0.05) { personaCard }
                    EBReveal(delay: 0.10) { voiceSection }
                    EBReveal(delay: 0.15) { artSection }
                    EBReveal(delay: 0.20) { memoryCard }
                    if let notice {
                        Text(notice).font(.system(size: 13, weight: .medium, design: .rounded)).foregroundColor(.orange)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading).glass(16)
                    }
                }.padding(16)
            }
            .ebScreenChrome()
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .principal) { EBHoloTitle(text: value.displayName, size: 17) }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { persist(); if notice == nil { dismiss() } } }
            }
        }
        .navigationViewStyle(.stack)
        .onChange(of: value.voice.provider) { provider in
            store.stopVoice(); key = ""
            if provider == .minimax {
                do { value.voice = try EBMiniMax.binding(for: role, preserving: value.voice) }
                catch { notice = "读取固定音色失败。" }
            }
        }
        .onDisappear { store.stopVoice() }
        .sheet(item: $editing) { preset in
            EBPersonaEditor(value: preset) { updated in
                if let i = value.presets.firstIndex(where: { $0.id == updated.id }) { value.presets[i] = updated } else { value.presets.append(updated) }
                value.activePreset = updated.id; persist()
            }.modifier(CompanionThemeScope())
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
            do {
                let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                let imported = try EBAssetImport.copy(url, role: role)
                value.art = imported; persist()
            } catch { notice = "立绘导入失败。文件夹至少需 normal-closed.png，开口图可选。" }
        }
    }

    private var identityCard: some View {
        EBGroup(title: "角色卡 · \(role.rawValue)", highlighted: true) {
            EBTextField(title: "显示名称", text: $value.displayName)
            EBEditorField(title: "原设资料（留空的内容不编造）", text: $value.canon, minHeight: 100)
            Text(value.source).font(.system(size: 12)).foregroundColor(theme.secondary)
            if role == .load { Text("L 与 Load 共用同一个角色 ID、声线与私聊。").font(.system(size: 12)).foregroundColor(theme.secondary) }
        }
    }

    private var personaCard: some View {
        EBGroup(title: "自定义人设 · 保存后下次回复生效") {
            Button { editing = EBPersona() } label: { EBActionLabel(title: "新增方案", symbol: "plus", prominent: true) }
                .buttonStyle(PressableStyle()).accessibilityIdentifier("eb-new-persona")
            VStack(spacing: 8) {
                ForEach(Array(value.presets.enumerated()), id: \.element.id) { index, preset in
                    EBReveal(delay: Double(index % 6) * 0.04) {
                    HStack(spacing: 10) {
                        Button { editing = preset } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(preset.title).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundColor(theme.text)
                                Text(preset.tone.isEmpty ? "编辑性格、关系与称呼" : preset.tone).font(.system(size: 12)).foregroundColor(theme.secondary).lineLimit(1)
                            }
                        }.buttonStyle(.plain)
                        Spacer(minLength: 4)
                        Button { value.activePreset = preset.id; persist() } label: {
                            EBActionLabel(title: value.activePreset == preset.id ? "使用中" : "启用", symbol: "checkmark", prominent: value.activePreset == preset.id)
                        }.buttonStyle(PressableStyle())
                    }
                    .padding(.horizontal, 12).frame(minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                    }
                }
            }
            Button { value.activePreset = nil; value.canon = role.canon; persist() } label: {
                EBActionLabel(title: "恢复原设（保留自定义方案和聊天）", symbol: "arrow.counterclockwise", prominent: false)
            }.buttonStyle(PressableStyle())
            Text("启用方案优先于原设；不会删除会话、记忆或摘要。").font(.system(size: 12)).foregroundColor(theme.secondary)
        }
    }

    private var voiceSection: some View {
        EBGroup(title: "日语配音 · \(value.voice.status)") {
            EBToggleRow(title: "开启该角色配音", isOn: Binding(get: { value.voice.enabled }, set: { enabled in value.voice.enabled = enabled; persist() }))
                .accessibilityIdentifier("eb-voice-enabled")
            if value.voice.provider != .minimax {
                pickerRow("声线类型", selection: $value.voice.kind) {
                    Text("原声未配置").tag(EBVoiceBinding.Kind.unconfigured)
                    Text("我提供的授权原声").tag(EBVoiceBinding.Kind.original)
                    Text("非游戏原声 · 日语音色").tag(EBVoiceBinding.Kind.alternative)
                }
            }
            pickerRow("语音接口", selection: $value.voice.provider) {
                Text("MiniMax · 接入包固定音色").tag(EBVoiceBinding.Provider.minimax)
                Text("自定义合成接口").tag(EBVoiceBinding.Provider.custom)
                Text("沿用火山引擎").tag(EBVoiceBinding.Provider.volcano)
                Text("沿用 Breeze").tag(EBVoiceBinding.Provider.breeze)
            }
            if value.voice.provider == .minimax {
                Text("固定映射：" + role.rawValue + " → " + role.miniMaxPreset.rawValue).font(.system(size: 12)).foregroundColor(theme.secondary)
                Text(value.voice.voiceID).font(.system(size: 12, design: .monospaced)).foregroundColor(theme.secondary).accessibilityIdentifier("eb-minimax-voiceid")
                if let configuration = try? VoiceConfiguration.bundled(), let preset = configuration.characters[role.miniMaxPreset.rawValue] {
                    Text("\(configuration.model) · speed \(preset.speed, specifier: "%.2f") · vol \(preset.vol) · pitch \(preset.pitch)")
                        .font(.system(size: 12)).foregroundColor(theme.secondary)
                    Text("Japanese · MP3 · \(configuration.audio_setting.sample_rate) Hz · \(configuration.audio_setting.bitrate) bit/s · 单声道")
                        .font(.system(size: 12)).foregroundColor(theme.secondary)
                }
                EBTextField(title: "账户区域 HTTPS 合成地址", text: $value.voice.endpoint, keyboard: .URL)
                EBSecureField(title: "我的 MiniMax Key（空白保留已有）", text: $key).accessibilityIdentifier("eb-minimax-key")
                Text(Secrets.read(EBMiniMax.keyAccount).isEmpty ? "未配置个人 Key" : "个人 Key 已保存在钥匙串").font(.system(size: 12)).foregroundColor(theme.secondary)
                Text(store.previewState.isEmpty ? "日语试听就绪" : store.previewState).font(.system(size: 12)).foregroundColor(theme.secondary).accessibilityIdentifier("eb-preview-status")
                HStack(spacing: 10) {
                    Button { persist(); if notice == nil { store.preview(role) } } label: { EBActionLabel(title: "当前人物试听", symbol: "play.circle", prominent: true) }
                        .buttonStyle(PressableStyle()).disabled(!value.voice.enabled).accessibilityIdentifier("eb-voice-preview")
                    Button { store.stopVoice() } label: { EBActionLabel(title: "停止", symbol: "stop.circle", prominent: false) }
                        .buttonStyle(PressableStyle()).accessibilityIdentifier("eb-voice-stop")
                }
                Text("个人 BYOK 模式，三角色共用你自己的 Key。模型、音色、速度和音频格式仅从接入包 config/voices.json 读取；不会静默替换。试听不调用翻译服务。")
                    .font(.system(size: 12)).foregroundColor(theme.secondary)
            } else {
                EBTextField(title: "该角色独立 voiceID", text: $value.voice.voiceID)
                EBToggleRow(title: "此接口与声线支持合成新的日语台词", isOn: $value.voice.supportsJapaneseSynthesis)
                if value.voice.provider == .custom {
                    EBTextField(title: "完整 HTTPS 合成地址", text: $value.voice.endpoint, keyboard: .URL)
                    EBTextField(title: "模型 ID（接口需要时填写）", text: $value.voice.model)
                    EBSecureField(title: "更新此角色接口密钥（空白保留已有）", text: $key)
                } else {
                    Text("沿用原 App 已存储的服务密钥，不修改原有 API 设置。").font(.system(size: 12)).foregroundColor(theme.secondary)
                }
            }
            Text("游戏录音与新台词合成是两类资源。本版本未找到可合成的原声资源；只有你主动选用时才使用非游戏原声音色。")
                .font(.system(size: 12)).foregroundColor(theme.secondary)
        }
    }

    private var artSection: some View {
        EBGroup(title: "立绘与音量口型", highlighted: true) {
            EBPortraitFrame(cornerRadius: 18, energy: true) { EBPortrait(character: value, open: false, emotion: "normal") }
                .frame(height: 180).frame(maxWidth: .infinity)
            EBTextField(title: "闭口图片文件名", text: $value.art.closed)
            EBTextField(title: "开口图片文件名（可留空）", text: $value.art.open)
            EBToggleRow(title: "使用情绪差分", isOn: $value.art.useEmotions)
            HStack(spacing: 10) {
                Button { importing = true } label: { EBActionLabel(title: "导入我提供的立绘文件夹", symbol: "folder.badge.plus", prominent: false) }
                    .buttonStyle(PressableStyle())
                Button { value.art = EBArt(); persist() } label: { EBActionLabel(title: "恢复本次提取的立绘", symbol: "arrow.counterclockwise", prominent: false) }
                    .buttonStyle(PressableStyle())
            }
            Text("默认使用游戏 PNG 开/闭口差分。音频有时间轴时优先同步，否则按实际播放音量开口。只有闭口图片时保持静态，不伪造口型。情绪文件名：happy/angry/sad/shy-closed.png 与对应 -open.png。导入文件夹可包含 portrait.json 指定 closed/open。")
                .font(.system(size: 12)).foregroundColor(theme.secondary)
            if value.art.open.isEmpty { Text("缺少开口素材：当前为静态立绘。").foregroundColor(.orange).font(.system(size: 12)) }
        }
    }

    private var memoryCard: some View {
        EBGroup(title: "记忆与摘要（当前会话可见范围）") {
            NavigationLink(destination: EBMemoryScreen(store: store)) { EBRow(symbol: "brain.head.profile", title: "编辑、固定或遗忘记忆") }
                .buttonStyle(PressableStyle())
            Text(store.context(for: role).summary.isEmpty ? "暂无该角色在场时的摘要" : store.context(for: role).summary)
                .font(.system(size: 14)).foregroundColor(theme.text)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(store.context(for: role).memories, id: \.self) { Text($0).font(.system(size: 12)).foregroundColor(theme.secondary) }
            }
            Text("当前仅显示可由该角色得知的内容。跨会话记忆默认关闭。").font(.system(size: 12)).foregroundColor(theme.secondary)
        }
    }

    @ViewBuilder private func pickerRow<Selection: Hashable, Content: View>(_ title: String, selection: Binding<Selection>, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title).font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(theme.text)
            Spacer()
            Picker(title, selection: selection) { content() }.pickerStyle(.menu).tint(theme.accent).labelsHidden()
        }
        .padding(.horizontal, 12).frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
    }

    private func persist() {
        notice = nil
        guard !value.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { notice = "显示名称不能为空。"; return }
        if value.voice.provider == .minimax {
            do {
                try EBMiniMax.validateEndpoint(value.voice.endpoint)
                UserDefaults.standard.set(value.voice.endpoint, forKey: EBMiniMax.endpointPreference)
                value.voice = try EBMiniMax.binding(for: role, preserving: value.voice)
            } catch { notice = "请填写有效的 HTTPS 合成地址。"; return }
        }
        if value.voice.provider != .minimax && value.voice.kind != .unconfigured {
            let conflict = store.archive.characters.contains { $0.id != role && $0.voice.ready && $0.voice.provider == value.voice.provider && $0.voice.voiceID == value.voice.voiceID && ($0.voice.provider != .custom || $0.voice.endpoint == value.voice.endpoint) }
            guard !conflict else { notice = "请为三个角色分别配置独立 voiceID。"; return }
        }
        do {
            if !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { try Secrets.save(value.voice.provider == .minimax ? EBMiniMax.keyAccount : "emptybox.voice." + role.rawValue, value: key); key = "" }
            store.updateCharacter(value)
        } catch { notice = "密钥保存失败，配置尚未应用。" }
    }
}

@MainActor
struct EBPersonaEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionTheme) private var theme
    @State var value: EBPersona
    var save: (EBPersona) -> Void

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    EBReveal(delay: 0) { EBGroup(title: "方案", highlighted: true) { EBTextField(title: "方案名称", text: $value.title) } }
                    EBReveal(delay: 0.04) { EBGroup(title: "性格") { EBEditorField(text: $value.personality, minHeight: 65) } }
                    EBReveal(delay: 0.08) { EBGroup(title: "对我的称呼") { EBEditorField(text: $value.address, minHeight: 65) } }
                    EBReveal(delay: 0.12) { EBGroup(title: "关系") { EBEditorField(text: $value.relationship, minHeight: 65) } }
                    EBReveal(delay: 0.16) { EBGroup(title: "语气") { EBEditorField(text: $value.tone, minHeight: 65) } }
                    EBReveal(delay: 0.20) { EBGroup(title: "回复长短") { EBEditorField(text: $value.length, minHeight: 65) } }
                    EBReveal(delay: 0.24) { EBGroup(title: "禁用表达") { EBEditorField(text: $value.forbidden, minHeight: 65) } }
                    EBReveal(delay: 0.28) { EBGroup(title: "示例台词") { EBEditorField(text: $value.examples, minHeight: 65) } }
                }.padding(16)
            }
            .ebScreenChrome()
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .principal) { EBHoloTitle(text: "人设编辑", size: 16) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存并启用") { save(value); dismiss() }
                        .disabled(value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("eb-save-persona")
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

@MainActor
struct EBOptionsEditor: View {
    @ObservedObject var store: EBStore
    var modelSettings: Settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionTheme) private var theme

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    EBReveal(delay: 0) { EBGroup(title: "Load 闯入", highlighted: true) {
                        EBToggleRow(title: "允许 Load 闯入", isOn: option(\.allowIntrusions)).accessibilityIdentifier("eb-allow-intrusion")
                        HStack {
                            Text("频率").font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                            Spacer()
                            Picker("频率", selection: option(\.frequency)) {
                                ForEach(EBFrequency.allCases, id: \.self) { Text($0.title).tag($0) }
                            }.pickerStyle(.menu).tint(theme.accent).labelsHidden()
                        }
                        .padding(.horizontal, 12).frame(minHeight: 46)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                        EBToggleRow(title: "本次请勿打扰", isOn: Binding(get: { store.session.doNotDisturb }, set: store.setDND))
                        #if DEBUG
                        Button { store.forceIntrusion(settings: modelSettings); dismiss() } label: {
                            EBActionLabel(title: "强制触发一次闯入", symbol: "bolt.fill", prominent: false)
                        }.buttonStyle(PressableStyle()).disabled(store.selected == .load || store.loadPresent)
                        #endif
                        Text("持续轮数与亲近互动积累倾向，每隔至少三轮评估；闯入后进入全局冷却。冷却、已在场、关闭开关和请勿打扰时均不会重复触发。")
                            .font(.system(size: 12)).foregroundColor(theme.secondary)
                    } }
                    EBReveal(delay: 0.05) { EBGroup(title: "场景") { EBEditorField(text: Binding(get: { store.session.scene }, set: store.setScene), minHeight: 70) } }
                    EBReveal(delay: 0.10) { EBGroup(title: "记忆可见性") {
                        EBToggleRow(title: "明确开启跨会话记忆", isOn: option(\.crossSessionMemory))
                        Text("开启后允许角色使用其他会话的记忆与摘要；默认关闭。关闭时 Load 入场只知道你正在与另一位角色交谈，不能引用此前私聊。")
                            .font(.system(size: 12)).foregroundColor(theme.secondary)
                    } }
                    EBReveal(delay: 0.15) { EBGroup(title: "中文 → 日语专名表（可编辑）") {
                        EBEditorField(text: option(\.glossary), minHeight: 120)
                        Text("默认日文汉字写法仅用于转写，不代表已核验官方日语读音；请按你的专名表修订。")
                            .font(.system(size: 12)).foregroundColor(theme.secondary)
                    } }
                    EBReveal(delay: 0.20) { EBGroup(title: "生成与配音") {
                        Text("文字与翻译沿用原 App 的文字模型 API、模型 ID 与钥匙串密钥。中文是消息和字幕的唯一来源，翻译与配音失败时只需重试配音。")
                            .font(.system(size: 13)).foregroundColor(theme.secondary)
                    } }
                }.padding(16)
            }
            .ebScreenChrome()
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .principal) { EBHoloTitle(text: "空盒子设置", size: 16) }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { store.save(); dismiss() } }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func option<T>(_ path: WritableKeyPath<EBOptions, T>) -> Binding<T> {
        Binding(get: { store.archive.options[keyPath: path] }, set: { value in var options = store.archive.options; options[keyPath: path] = value; store.updateOptions(options) })
    }
}

private struct EBSecureField: View {
    @Environment(\.companionTheme) private var theme
    var title: String = ""
    @Binding var text: String
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !title.isEmpty { Text(title).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary) }
            HStack(spacing: 8) {
                Group { if revealed { TextField("", text: $text) } else { SecureField("", text: $text) } }
                    .font(.system(size: 15, design: revealed ? .monospaced : .default)).foregroundColor(theme.text)
                    .textInputAutocapitalization(.never).disableAutocorrection(true)
                Button { revealed.toggle() } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye").font(.system(size: 14)).foregroundColor(theme.secondary).frame(width: 32, height: 32)
                }.accessibilityLabel(revealed ? "隐藏密钥" : "显示密钥")
            }
            .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.55 : 0.92)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.hairline.opacity(0.8), lineWidth: 0.8))
        }
    }
}

enum EBAssetImport {
    static func copy(_ source: URL, role: EBRole) throws -> EBArt {
        let fm = FileManager.default
        let id = role.rawValue + "-" + UUID().uuidString
        let parent = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("EmptyBox/Art", isDirectory: true)
        let destination = parent.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        do {
            let files = try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            var size = 0
            for file in files where ["png", "jpg", "jpeg", "webp"].contains(file.pathExtension.lowercased()) {
                let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                size += values.fileSize ?? 0; guard size <= 100 * 1024 * 1024 else { throw AppError.message("立绘超过 100 MB。") }
                try fm.copyItem(at: file, to: destination.appendingPathComponent(file.lastPathComponent))
            }
            struct Manifest: Decodable { var closed: String; var open: String? }
            let manifest = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("portrait.json")))
            let closed = manifest?.closed ?? "normal-closed.png"
            let opened = manifest?.open ?? "normal-open.png"
            guard closed == URL(fileURLWithPath: closed).lastPathComponent,
                  opened == URL(fileURLWithPath: opened).lastPathComponent,
                  fm.fileExists(atPath: destination.appendingPathComponent(closed).path),
                  UIImage(contentsOfFile: destination.appendingPathComponent(closed).path) != nil else { throw AppError.message("缺少可读取的闭口立绘。") }
            var art = EBArt(); art.importedFolder = id; art.closed = closed
            art.open = fm.fileExists(atPath: destination.appendingPathComponent(opened).path) ? opened : ""
            return art
        } catch { try? fm.removeItem(at: destination); throw error }
    }
}
private extension View { func autocorrectionDisabledCompat() -> some View { self.disableAutocorrection(true) } }
