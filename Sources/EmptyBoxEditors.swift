import SwiftUI
import UniformTypeIdentifiers
import PhotosUI

@MainActor
struct EBCharacterEditor: View {
    @ObservedObject var store: EBStore
    @State private var role: EBRole
    var chat: ChatStore? = nil
    var voiceFirst = false
    var includeVoice = false
    @StateObject private var previewVoice = Voice()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionTheme) private var theme
    @State private var value: EBCharacter
    @State private var key = ""
    @State private var notice: String?
    @State private var panel: EditorPanel?
    @State private var importing = false
    @State private var pendingPhoto: PendingPhoto?
    @State private var importingPhoto = false
    @State private var photoTask: Task<Void, Never>?
    @State private var artStatus: String?

    private enum EditorPanel: Identifiable {
        case persona(EBPersona), photo(EBPortraitPhotoSlot)
        var id: String {
            switch self { case .persona(let value): return "persona-" + value.id.uuidString; case .photo(let slot): return "photo-" + slot.rawValue }
        }
    }
    private struct PendingPhoto { let result: PHPickerResult; let slot: EBPortraitPhotoSlot }

    init(store: EBStore, role: EBRole, chat: ChatStore? = nil, voiceFirst: Bool = false, includeVoice: Bool? = nil) {
        self.store = store; _role = State(initialValue: role); self.chat = chat; self.voiceFirst = voiceFirst; self.includeVoice = includeVoice ?? voiceFirst
        _value = State(initialValue: store.character(role))
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    if includeVoice {
                        voiceSection
                    } else {
                        identityCard
                        personaCard
                        artSection
                        memoryCard
                    }
                    if let notice {
                        Text(notice).font(.system(size: 13, weight: .medium, design: .rounded)).foregroundColor(.orange)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading).glass(16)
                    }
                }.padding(16)
            }
            .ebScreenChrome()
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { photoTask?.cancel(); dismiss() }.accessibilityIdentifier("eb-editor-close") }
                ToolbarItem(placement: .principal) {
                    if includeVoice {
                        Menu {
                            ForEach(EBRole.allCases) { next in
                                Button(store.character(next).displayName) {
                                    persist()
                                    guard notice == nil else { return }
                                    store.stopVoice(); previewVoice.stopPlayback(); key = ""
                                    role = next; value = store.character(next)
                                }.accessibilityIdentifier("voice-settings-role-" + next.rawValue)
                            }
                        } label: { Label(value.displayName + " · 音色", systemImage: "chevron.down") }
                        .accessibilityIdentifier("voice-settings-role-selector")
                    } else { EBHoloTitle(text: value.displayName, size: 17) }
                }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { persist(); if notice == nil { dismiss() } }.disabled(importingPhoto).accessibilityIdentifier("eb-editor-save") }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear { if includeVoice && (value.voice.provider == .breeze || value.voice.provider == .mimo) { value.voice.language = .chinese } }
        .onDisappear { store.stopVoice(); previewVoice.stopPlayback(); photoTask?.cancel() }
        .interactiveDismissDisabled(importingPhoto)
        .sheet(item: $panel, onDismiss: importSelectedPhoto) { item in
            switch item {
            case .persona(let preset):
                EBPersonaEditor(value: preset) { updated in
                    if let i = value.presets.firstIndex(where: { $0.id == updated.id }) { value.presets[i] = updated } else { value.presets.append(updated) }
                    value.activePreset = updated.id; persist()
                }.modifier(CompanionThemeScope())
            case .photo(let slot):
                EBPortraitPhotoPicker { result in
                    pendingPhoto = result.map { PendingPhoto(result: $0, slot: slot) }
                    panel = nil
                }.ignoresSafeArea()
            }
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
            Button { panel = .persona(EBPersona()) } label: { EBActionLabel(title: "新增方案", symbol: "plus", prominent: true) }
                .buttonStyle(PressableStyle()).accessibilityIdentifier("eb-new-persona")
            VStack(spacing: 8) {
                ForEach(Array(value.presets.enumerated()), id: \.element.id) { index, preset in
                    EBReveal(delay: Double(index % 6) * 0.04) {
                    HStack(spacing: 10) {
                        Button { panel = .persona(preset) } label: {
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
        EBGroup(title: "语音回复 · \(value.voice.status)") {
            Text("三角色共用语音平台、密钥和配音开关；上方切换人物后可分别选择音色。")
                .font(.system(size: 12)).foregroundColor(theme.secondary)
            EBToggleRow(title: "开启三个角色的配音", isOn: Binding(get: { value.voice.enabled }, set: { enabled in
                store.setSharedVoiceEnabled(enabled); value.voice.enabled = enabled
            }))
                .accessibilityIdentifier("eb-voice-enabled")
            if value.voice.provider == .custom {
                pickerRow("声线类型", selection: $value.voice.kind) {
                    Text("原声未配置").tag(EBVoiceBinding.Kind.unconfigured)
                    Text("我提供的授权原声").tag(EBVoiceBinding.Kind.original)
                    Text("非游戏原声 · 日语音色").tag(EBVoiceBinding.Kind.alternative)
                }
            }
            pickerRow("语音接口", selection: Binding(get: { value.voice.provider }, set: switchProvider)) {
                Text("MiniMax · 固定日语音色").tag(EBVoiceBinding.Provider.minimax)
                Text("小米 MiMo").tag(EBVoiceBinding.Provider.mimo)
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
                pickerRow("MiniMax 账户来源", selection: Binding(get: { EBMiniMax.Region.identify(value.voice.endpoint) }, set: { region in
                    if region != .custom { value.voice.endpoint = region.endpoint }
                    store.stopVoice()
                })) {
                    ForEach(EBMiniMax.Region.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                EBTextField(title: "账户对应的 HTTPS 合成地址", text: $value.voice.endpoint, keyboard: .URL)
                Text("国内与国际平台密钥分别匹配对应接口；不自动切换区域，也不自动重发请求。")
                    .font(.system(size: 12)).foregroundColor(theme.secondary)
                EBSecureField(title: "我的 MiniMax Key（空白保留已有）", text: $key).accessibilityIdentifier("eb-minimax-key")
                Text(Secrets.read(EBMiniMax.keyAccount).isEmpty ? "未配置个人 Key" : "Key 已保存 · 尚不代表服务端验证通过").font(.system(size: 12)).foregroundColor(theme.secondary)
                Text(store.previewState.isEmpty ? "日语试听就绪" : store.previewState).font(.system(size: 12)).foregroundColor(theme.secondary).accessibilityIdentifier("eb-preview-status")
                HStack(spacing: 10) {
                    Button { persist(); if notice == nil { store.preview(role) } } label: { EBActionLabel(title: "当前人物试听", symbol: "play.circle", prominent: true) }
                        .buttonStyle(PressableStyle()).disabled(!value.voice.enabled).accessibilityIdentifier("eb-voice-preview")
                    Button { store.stopVoice() } label: { EBActionLabel(title: "停止", symbol: "stop.circle", prominent: false) }
                        .buttonStyle(PressableStyle()).accessibilityIdentifier("eb-voice-stop")
                }
                Text("三角色共用你自己的 MiniMax 开放平台 Key。1004 表示鉴权失败，1008 表示余额不足；使用下方试听可实际验证账号。默认使用官方日语音色，非游戏原声。")
                    .font(.system(size: 12)).foregroundColor(theme.secondary)
            } else {
                languagePicker
                if value.voice.provider == .custom {
                    EBTextField(title: "该角色独立 voiceID", text: $value.voice.voiceID)
                    EBTextField(title: "完整 HTTPS 合成地址", text: $value.voice.endpoint, keyboard: .URL)
                    EBTextField(title: "模型 ID（接口需要时填写）", text: $value.voice.model)
                    EBSecureField(title: "更新此角色接口密钥（空白保留已有）", text: $key)
                } else {
                    sharedProviderControls
                }
                Text(store.previewState.isEmpty ? "保存后可试听当前角色" : store.previewState)
                    .font(.system(size: 12)).foregroundColor(theme.secondary).accessibilityIdentifier("eb-preview-status")
                HStack(spacing: 10) {
                    Button { persist(); if notice == nil { store.preview(role) } } label: { EBActionLabel(title: "保存并试听", symbol: "play.circle", prominent: true) }
                        .buttonStyle(PressableStyle()).disabled(!value.voice.enabled).accessibilityIdentifier("eb-voice-preview")
                    Button { store.stopVoice(); previewVoice.stopPlayback() } label: { EBActionLabel(title: "停止", symbol: "stop.circle", prominent: false) }
                        .buttonStyle(PressableStyle()).accessibilityIdentifier("eb-voice-stop")
                }
            }
            Text("游戏录音与新台词合成是两类资源。本版本未找到可合成的原声资源；只有你主动选用时才使用非游戏原声音色。")
                .font(.system(size: 12)).foregroundColor(theme.secondary)
        }
    }

    private var keyAccount: String {
        switch value.voice.provider {
        case .minimax: return EBMiniMax.keyAccount
        case .mimo: return "mimo"
        case .volcano: return "volcano"
        case .breeze: return "breeze"
        case .custom: return "emptybox.voice." + role.rawValue
        }
    }
    private var cloudProvider: VoiceProvider? {
        switch value.voice.provider { case .volcano: return .volcano; case .breeze: return .breeze; default: return nil }
    }
    private var languagePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            if value.voice.provider == .breeze || value.voice.provider == .mimo {
                Text("中文配音 · 直接朗读回复，省去日语翻译等待")
                    .font(.system(size: 12)).foregroundColor(theme.secondary)
            } else {
                pickerRow("配音语言", selection: Binding(get: { value.voice.spokenLanguage }, set: { value.voice.language = $0; store.stopVoice() })) {
                    ForEach(EBVoiceBinding.Language.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if value.voice.spokenLanguage == .japanese {
                    EBToggleRow(title: "已确认此声线支持日语合成", isOn: $value.voice.supportsJapaneseSynthesis)
                }
            }
        }.accessibilityIdentifier("eb-voice-language")
    }
    @ViewBuilder private var sharedProviderControls: some View {
        EBSecureField(title: "\(value.voice.providerTitle) Key（空白沿用设置中的密钥）", text: $key)
            .accessibilityIdentifier("eb-shared-voice-key")
        Text(Secrets.read(keyAccount).isEmpty ? "尚未保存该平台 Key" : "已保存该平台 Key · 与其他角色共用")
            .font(.system(size: 12)).foregroundColor(theme.secondary)
        if value.voice.provider == .mimo {
            pickerRow("此角色的音色", selection: $value.voice.voiceID) {
                Text("MiMo 默认音色").tag("default")
                ForEach(VoiceSamples.list(Companion(rawValue: role.rawValue))) { item in Text(item.name).tag(item.id) }
            }
            Text("使用此角色已导入的 MiMo 克隆样本；可在设置中导入新样本。")
                .font(.system(size: 12)).foregroundColor(theme.secondary)
        } else if let provider = cloudProvider, let chat {
            CloudVoicePanel(chat: chat, player: previewVoice, provider: provider, role: Companion(rawValue: role.rawValue),
                key: key.isEmpty ? Secrets.read(keyAccount) : key,
                saveKey: { if !key.isEmpty { do { try Secrets.save(keyAccount, value: key) } catch { notice = "密钥保存失败，请重试。" } } },
                selection: $value.voice.voiceID).id(provider.rawValue)
        } else {
            EBTextField(title: "此角色音色 ID", text: $value.voice.voiceID)
        }
    }
    private func switchProvider(_ provider: EBVoiceBinding.Provider) {
        notice = nil; previewVoice.stopPlayback(); key = ""
        do {
            try store.useSharedVoiceProvider(provider, chat: chat)
            value.voice = store.character(role).voice
        } catch { notice = error.localizedDescription }
    }

    private var artSection: some View {
        EBGroup(title: "立绘与音量口型", highlighted: true) {
            EBPortraitFrame(cornerRadius: 18, energy: true) { EBPortrait(character: value, open: false, emotion: "normal") }
                .frame(height: 180).frame(maxWidth: .infinity)
                .overlay { if importingPhoto { ProgressView("正在导入立绘…").padding(12).glass(14) } }
            Button { notice = nil; panel = .photo(.closed) } label: {
                EBActionLabel(title: "从相册选主立绘", symbol: "photo.badge.plus", prominent: true)
            }.buttonStyle(PressableStyle()).disabled(importingPhoto).accessibilityIdentifier("eb-pick-portrait")
            Button { notice = nil; panel = .photo(.open) } label: {
                EBActionLabel(title: "从相册选开口图（可选）", symbol: "photo.on.rectangle", prominent: false)
            }.buttonStyle(PressableStyle()).disabled(importingPhoto).accessibilityIdentifier("eb-pick-portrait-open")
            if !value.art.open.isEmpty {
                Button { value.art.open = ""; value.art.useEmotions = false; persist(); artStatus = "已改为静态立绘。" } label: {
                    EBActionLabel(title: "移除开口图，使用静态立绘", symbol: "xmark.circle", prominent: false)
                }.buttonStyle(PressableStyle()).disabled(importingPhoto).accessibilityIdentifier("eb-remove-portrait-open")
            }
            if let artStatus { Text(artStatus).font(.system(size: 12)).foregroundColor(theme.secondary) }
            Text("可直接选择手机相册中的图片，导入后保存在 App 内。只选主立绘时静态显示；再选开口图后才会切换口型。建议使用透明背景的 PNG，普通照片也能导入。")
                .font(.system(size: 12)).foregroundColor(theme.secondary)
            EBTextField(title: "闭口图片文件名", text: $value.art.closed)
            EBTextField(title: "开口图片文件名（可留空）", text: $value.art.open)
            EBToggleRow(title: "使用情绪差分", isOn: $value.art.useEmotions)
            HStack(spacing: 10) {
                Button { importing = true } label: { EBActionLabel(title: "从文件夹导入", symbol: "folder.badge.plus", prominent: false) }
                    .buttonStyle(PressableStyle()).disabled(importingPhoto).accessibilityIdentifier("eb-import-portrait-folder")
                Button { value.art = EBArt(); persist(); artStatus = "已恢复默认立绘。" } label: { EBActionLabel(title: "恢复默认立绘", symbol: "arrow.counterclockwise", prominent: false) }
                    .buttonStyle(PressableStyle()).disabled(importingPhoto).accessibilityIdentifier("eb-reset-portrait")
            }
            Text("相册图片自动缩放至最长边不超过 2048 像素，保留比例和透明区域。文件夹仍支持 portrait.json 及 happy/angry/sad/shy 情绪差分。")
                .font(.system(size: 12)).foregroundColor(theme.secondary)
            if value.art.open.isEmpty { Text("当前为静态立绘；开口图可选，不影响聊天和配音。").foregroundColor(theme.secondary).font(.system(size: 12)) }
        }
    }

    private func importSelectedPhoto() {
        guard let pending = pendingPhoto else { return }
        pendingPhoto = nil; notice = nil; artStatus = nil; importingPhoto = true
        let original = value.art, targetRole = role
        photoTask = Task { @MainActor in
            defer { importingPhoto = false; photoTask = nil }
            var unapplied: EBArt?
            do {
                let source = try await EBPortraitPhotoPicker.sourceFile(pending.result)
                defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
                try Task.checkCancellation()
                let imported = try await Task.detached(priority: .userInitiated) {
                    try EBPortraitPhotoImport.copy(source, role: targetRole, slot: pending.slot, preserving: original)
                }.value
                unapplied = imported
                try Task.checkCancellation()
                guard store.ready else { throw AppError.message("会话尚未读取完成，请稍后重新选择图片。") }
                // Update only the artwork: preserve newer voice/persona changes and unsaved form text.
                var character = store.character(targetRole)
                character.art = imported
                store.updateCharacter(character)
                value.art = imported
                unapplied = nil
                artStatus = pending.slot == .closed ? "主立绘已更新；可选开口图。" : "开口图已更新。"
            } catch is CancellationError {
                if let unapplied { EBPortraitPhotoImport.discard(unapplied, role: targetRole) }
            } catch {
                if let unapplied { EBPortraitPhotoImport.discard(unapplied, role: targetRole) }
                notice = error.localizedDescription
            }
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
                .accessibilityIdentifier(title == "语音接口" ? "eb-voice-provider" : title)
                .accessibilityValue(String(describing: selection.wrappedValue))
        }
        .padding(.horizontal, 12).frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
    }

    private func persist() {
        notice = nil
        if !includeVoice {
            guard !value.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { notice = "显示名称不能为空。"; return }
            // Editing a persona must neither validate nor overwrite unrelated voice settings.
            value.voice = store.character(role).voice
            store.updateCharacter(value)
            return
        }
        do {
            if value.voice.provider == .minimax {
                try EBMiniMax.validateEndpoint(value.voice.endpoint)
                UserDefaults.standard.set(value.voice.endpoint, forKey: EBMiniMax.endpointPreference)
                value.voice = try EBMiniMax.binding(for: role, preserving: value.voice)
            }
            if !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let credential = value.voice.provider == .minimax ? try MiniMaxCredential.normalize(key) : key.trimmingCharacters(in: .whitespacesAndNewlines)
                try Secrets.save(keyAccount, value: credential); key = ""
            }
            var remembered = value.voice.providerVoiceIDs ?? [:]
            remembered[value.voice.provider.rawValue] = value.voice.voiceID
            value.voice.providerVoiceIDs = remembered
            var character = store.character(role)
            character.voice = value.voice
            store.updateCharacter(character)
        } catch { notice = error.localizedDescription }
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
    var chat: ChatStore? = nil
    var voice: Voice? = nil
    @State private var allSettings = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionTheme) private var theme

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    if chat != nil && voice != nil {
                        Button { allSettings = true } label: { EBRow(symbol: "person.crop.rectangle.stack", title: "全部角色卡与语音设置") }
                            .accessibilityIdentifier("eb-open-all-settings")
                    }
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
        .sheet(isPresented: $allSettings) { if let chat, let voice { SettingsScreen(chat: chat, voice: voice).modifier(CompanionThemeScope()) } }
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
