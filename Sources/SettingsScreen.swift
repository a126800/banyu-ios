import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct SettingsScreen: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var chat: ChatStore
    let voice: Voice
    @State private var deepSeekKey = Secrets.read("deepSeek")
    @State private var relayKey = Secrets.read("relay")
    @State private var mimoKey = Secrets.read("mimo")
    @State private var volcanoKey = Secrets.read("volcano")
    @State private var breezeKey = Secrets.read("breeze")
    @State private var selectedRole: Companion = .deepseekChan
    @State private var panel: SettingsPanel?
    @State private var importRole: Companion = .deepseekChan
    @State private var voiceItems: [VoiceSamples.Item] = []
    @State private var pendingVoice: URL?
    @State private var editingVoice: VoiceSamples.Item?
    @State private var voiceName = ""
    @State private var deletingVoice: VoiceSamples.Item?
    @State private var confirmingVoiceRemoval = false
    @State private var avatarInfo: ModelLibrary.Info?
    @State private var sampleStatus: String?
    @State private var converting = false
    @State private var previewing = false
    @State private var removingAvatar = false
    @StateObject private var sampleVoice = Voice()
    @State private var previewTask: Task<Void, Never>?
    @State private var testing = false
    @State private var testingVoice = false
    @State private var notice: String?
    @State private var textStatus: InlineStatus?
    @State private var voiceStatus: InlineStatus?
    @State private var personaStatus: InlineStatus?
    @State private var modelIDs: [String] = []
    @State private var modelStatus: String?
    @State private var loadingModels = false
    @State private var manualModel = false
    @State private var modelSearch = ""
    @State private var refresh = 0
    @State private var characterRevision = 0

    private enum SettingsPanel: String, Identifiable {
        case models, naming, avatarFolder
        var id: String { rawValue }
    }

    private struct ModelLookup: Equatable {
        let provider: Settings.Provider
        let url: String
        let key: String
        let refresh: Int
    }

    private var lookup: ModelLookup {
        ModelLookup(provider: chat.settings.provider, url: chat.settings.url.trimmingCharacters(in: .whitespacesAndNewlines),
                    key: (chat.settings.provider == .deepSeek ? deepSeekKey : relayKey)
                        .trimmingCharacters(in: .whitespacesAndNewlines), refresh: refresh)
    }

    private var selectedModel: Binding<String> {
        chat.settings.provider == .deepSeek ? $chat.settings.deepSeekModel : $chat.settings.relayModel
    }

    /// Anything that changes what "保存并测试" would test clears the previous result.
    private var connectionSignature: String {
        [chat.settings.provider.rawValue, chat.settings.relayURL, deepSeekKey, relayKey, chat.settings.model].joined(separator: "|")
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    overviewCard
                    characterCards
                    if selectedRole.embeddedRole == nil { personaCard }
                    appearanceCard
                    modelCard
                    if let role = selectedRole.embeddedRole {
                        EBSettingsVoiceEntry(store: chat.emptyBoxStore(voice: voice), chat: chat, role: role)
                        if chat.emptyBoxStore(voice: voice).character(role).voice.provider == .mimo { sampleCard.id(characterRevision) }
                    } else {
                        voiceCard
                        if voiceProvider == .mimo { sampleCard } else { cloudSampleCard }
                    }
                    avatarCard
                    companionCard
                    bridgeCard
                    dataCard
                    diagnosticsCard
                    Text("伴屿 · 原画及拆分：神宫凉子 · Live2D 建模：霓虹猫_NeonNeko")
                        .font(.caption2).foregroundColor(theme.secondary.opacity(0.8))
                        .multilineTextAlignment(.center).padding(.top, 4).padding(.bottom, 20)
                }
                .padding(.horizontal, 16).padding(.top, 10)
                .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: textStatus)
                .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: voiceStatus)
            }
            .background(theme.background.ignoresSafeArea())
            .overlay(alignment: .top) { toast }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .tint(theme.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { hideKeyboard() }
                }
            }
            .onAppear { selectedRole = chat.companion; voiceItems = VoiceSamples.list(selectedRole); avatarInfo = ModelLibrary.info(for: selectedRole) }
            .onChange(of: selectedRole) { role in
                chat.choose(role, voice: voice)
                previewTask?.cancel()
                sampleVoice.stopPlayback()
                voiceItems = VoiceSamples.list(role)
                avatarInfo = ModelLibrary.info(for: role)
                sampleStatus = nil
                personaStatus = nil
            }
            .onReceive(chat.emptyBoxStore(voice: voice).objectWillChange) { _ in characterRevision += 1 }
            .onChange(of: connectionSignature) { _ in if !testing { textStatus = nil } }
            .onChange(of: mimoKey) { _ in if !testingVoice { voiceStatus = nil } }
            .onChange(of: volcanoKey) { _ in if !testingVoice { voiceStatus = nil } }
            .onChange(of: breezeKey) { _ in if !testingVoice { voiceStatus = nil } }
            .task(id: lookup) { [lookup = lookup] in await loadModels(lookup) }
        }.navigationViewStyle(.stack).preferredColorScheme(theme.colorScheme)
        .sheet(item: $panel, onDismiss: {
            modelSearch = ""
            // Closing the name sheet without saving drops the picked file.
            pendingVoice = nil
            editingVoice = nil
        }) { selected in
            switch selected {
            case .models: modelPicker
            case .naming:
                NameEntrySheet(title: editingVoice == nil ? "命名音色" : "重命名音色", initial: voiceName,
                               message: editingVoice == nil ? "保存后会自动选中这个音色。" : nil) { name in
                    voiceName = name
                    saveVoiceName()
                }
                .modifier(CompanionThemeScope())
            case .avatarFolder:
                AvatarFolderPicker { url in
                    panel = nil
                    if let url = url { importAvatar(url, for: importRole) }
                }
            }
        }
        .onDisappear { previewTask?.cancel(); sampleVoice.stopPlayback() }
        .confirmationDialog("删除这个音色？", isPresented: $confirmingVoiceRemoval, titleVisibility: .visible) {
            Button("删除", role: .destructive) { deleteVoice() }
            Button("取消", role: .cancel) { deletingVoice = nil }
        }
    }

    // MARK: - Toast

    @ViewBuilder private var toast: some View {
        if let notice {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill").foregroundColor(theme.accent)
                Text(notice).font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { withAnimation { self.notice = nil } } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(theme.secondary)
                        .frame(width: 32, height: 32)
                }.accessibilityLabel("关闭提示")
            }
            .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 6)
            .glass(18, glow: true)
            .padding(.horizontal, 16).padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: notice) {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                withAnimation(.easeOut(duration: 0.3)) { self.notice = nil }
            }
        }
    }

    // MARK: - Overview

    private var overviewCard: some View {
        let textReady = !lookup.key.isEmpty && !chat.settings.model.isEmpty
        let voiceReady = !voiceKeyValue.isEmpty
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                AvatarOrb(symbol: selectedRole.symbol)
                VStack(alignment: .leading, spacing: 4) {
                    Text(chat.name(selectedRole)).font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(chat.activePreset(for: selectedRole).map { "当前人设 · \($0.title)" } ?? chat.persona(for: selectedRole).subtitle)
                        .font(.system(size: 13, weight: .medium, design: .rounded)).foregroundColor(theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if chat.roles.count > 1 {
                    Menu {
                        ForEach(chat.roles) { role in
                            Button { selectedRole = role } label: {
                                Label(chat.name(role), systemImage: role == selectedRole ? "checkmark" : role.symbol)
                            }
                            .accessibilityIdentifier("settings-select-companion-" + role.id)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("切换角色").font(.system(size: 12, weight: .semibold, design: .rounded))
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7).glass(14)
                    }
                    .accessibilityIdentifier("settings-role-selector")
                    .accessibilityValue(selectedRole.id)
                    .disabled(converting || previewing)
                }
            }
            HStack(spacing: 8) {
                statusChip("文字模型", ready: textReady)
                statusChip("语音", ready: voiceReady)
                statusChip(voiceProvider.shortTitle + " · " + chat.voiceLabel(for: selectedRole), ready: true, neutral: true)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .glass(24)
    }

    private func statusChip(_ title: String, ready: Bool, neutral: Bool = false) -> some View {
        let color = neutral ? theme.accent2 : ready ? Color(red: 0.2, green: 0.78, blue: 0.47) : Color.orange
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(neutral ? title : title + (ready ? " 已就绪" : " 未配置"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
        }
        .foregroundColor(theme.text)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(Capsule().fill(color.opacity(0.13)))
    }

    private var characterCards: some View {
        SettingsCard(title: "角色卡管理", symbol: "person.crop.rectangle.stack", caption: "人设、称呼、配音和立绘统一管理；各角色独立保存") {
            ForEach(chat.roles) { role in
                if let embedded = role.embeddedRole {
                    EBSettingsCharacterLink(store: chat.emptyBoxStore(voice: voice), chat: chat, role: embedded)
                } else {
                    NavigationLink(destination: PersonaLibraryView(chat: chat, role: role)) {
                        EBRow(symbol: "person.crop.rectangle", title: chat.name(role) + " · 人设与角色卡")
                    }.accessibilityIdentifier("settings-character-" + role.id)
                }
            }
        }
    }

    // MARK: - Persona

    private var personaCard: some View {
        SettingsCard(title: "人设", symbol: "theatermasks.fill", caption: "勾选哪套就用哪套，切换不会清空聊天记录") {
            VStack(spacing: 8) {
                ForEach(chat.presets.prefix(4)) { preset in
                    let active = chat.isActive(preset.id, for: selectedRole)
                    HStack(spacing: 10) {
                        Button { activatePreset(preset) } label: {
                            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(active ? AnyShapeStyle(theme.accentGradient) : AnyShapeStyle(theme.secondary.opacity(0.6)))
                                .frame(width: 40, height: 40).contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(active ? "正在使用「\(preset.title)」" : "使用「\(preset.title)」")
                        NavigationLink(destination: PersonaPresetEditor(chat: chat, role: selectedRole, preset: preset)) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.title).font(.system(size: 15, weight: .semibold, design: .rounded))
                                        .foregroundColor(theme.text).lineLimit(1)
                                    Text(preset.preview).font(.system(size: 12)).foregroundColor(theme.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundColor(theme.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.trailing, 12).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(active ? theme.softAccent : theme.surface.opacity(theme == .night ? 0.35 : 0.6)))
                }
            }
            if let personaStatus { InlineStatusView(status: personaStatus) }
            HStack(spacing: 10) {
                NavigationLink(destination: PersonaPresetEditor(chat: chat, role: selectedRole, preset: nil)) {
                    actionLabel("新建人设", symbol: "plus", prominent: true)
                }
                .buttonStyle(PressableStyle()).accessibilityIdentifier("add-persona")
                NavigationLink(destination: PersonaLibraryView(chat: chat, role: selectedRole)) {
                    actionLabel(chat.presets.count > 4 ? "全部 \(chat.presets.count) 套" : "管理人设", symbol: "square.grid.2x2", prominent: false)
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    private func activatePreset(_ preset: PersonaPreset) {
        guard !chat.isActive(preset.id, for: selectedRole) else { return }
        do {
            try chat.activatePreset(preset.id, for: selectedRole)
            Haptics.tap(.medium)
            withAnimation { personaStatus = .ok("已切换为「\(preset.title)」") }
        } catch {
            withAnimation { personaStatus = .failed(error.localizedDescription) }
        }
    }

    // MARK: - Appearance

    @AppStorage(Splash.enabledKey) private var splashEnabled = true
    @AppStorage(Splash.soundKey) private var splashSound = true
    @AppStorage(Perf.smoothKey) private var smoothMode = true

    private var appearanceCard: some View {
        SettingsCard(title: "外观主题", symbol: "paintpalette.fill", caption: "关闭软件后也会保留选择") {
            ThemeSelector()
            ToggleRow(title: "流畅模式", subtitle: "推荐开启：背景静态、关闭装饰循环和实时模糊，Live2D 30 帧，优先响应操作",
                      isOn: $smoothMode)
            ToggleRow(title: "开屏动画", subtitle: "每次打开 App 播放「伴屿欢迎你的使用！」，轻点可跳过", isOn: $splashEnabled)
            if splashEnabled {
                ToggleRow(title: "开屏声音", subtitle: "手机静音时不会出声", isOn: $splashSound)
            }
        }
    }

    // MARK: - Text model

    private var modelCard: some View {
        SettingsCard(title: "文字模型", symbol: "cpu", caption: "负责她说什么") {
            Picker("服务商", selection: $chat.settings.provider) {
                ForEach(Settings.Provider.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if chat.settings.provider == .deepSeek {
                InputField(title: "DeepSeek API Key", text: $deepSeekKey, placeholder: "sk-…", secure: true)
            } else {
                InputField(title: "接口地址（HTTPS Base URL）", text: $chat.settings.relayURL, placeholder: "https://example.com/v1", keyboard: .URL)
                InputField(title: "中转站 API Key", text: $relayKey, placeholder: "sk-…", secure: true)
            }
            Button { panel = .models } label: {
                SettingsRow(symbol: "sparkles", title: "模型",
                            value: chat.settings.model.isEmpty ? "选择模型" : chat.settings.model,
                            busy: loadingModels)
            }
            .buttonStyle(PressableStyle())
            if let modelStatus = modelStatus {
                Text(modelStatus).font(.caption).foregroundColor(theme.secondary)
            }
            HStack(spacing: 14) {
                Button { refresh += 1 } label: { Label("刷新模型列表", systemImage: "arrow.clockwise") }
                    .disabled(loadingModels || lookup.url.isEmpty || lookup.key.isEmpty)
                Button(manualModel ? "收起手动填写" : "手动填写模型 ID") { withAnimation { manualModel.toggle() } }
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: .medium, design: .rounded))
            if manualModel {
                InputField(title: "模型 ID", text: selectedModel, placeholder: "例如 deepseek-chat")
            }
            if chat.settings.provider == .relay {
                DisclosureGroup {
                    VStack(spacing: 12) {
                        InputField(title: "视觉模型 ID（发图片用）", text: Binding(get: { chat.settings.visionModel ?? "" }, set: { chat.settings.visionModel = $0 }))
                        InputField(title: "图片生成模型 ID", text: Binding(get: { chat.settings.imageModel ?? "" }, set: { chat.settings.imageModel = $0 }))
                    }.padding(.top, 10)
                } label: {
                    Text("图片相关（可选）").font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                }
            }
            PrimaryButton(title: testing ? "正在测试…" : "保存并测试连接", symbol: "bolt.horizontal.circle.fill", busy: testing) {
                testConnection()
            }
            .disabled(testing)
            if let textStatus { InlineStatusView(status: textStatus) }
        }
    }

    // MARK: - Diagnostics

    @State private var logCopied = false
    @State private var sharingLog = false
    @State private var safeNext = false

    private var diagnosticsCard: some View {
        SettingsCard(title: "启动日志与安全模式", symbol: "stethoscope", caption: "白屏、闪退时用") {
            Text("每次打开 App 都会记录启动步骤；闪退或卡住时会记下原因。也可以在「文件」App →「我的 iPhone」→「伴屿」里找到「伴屿-启动日志.txt」。")
                .font(.caption).foregroundColor(theme.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { UIPasteboard.general.string = LaunchGuard.logText(); logCopied = true } label: {
                    actionLabel(logCopied ? "已复制" : "复制启动日志", symbol: logCopied ? "checkmark" : "doc.on.doc", prominent: false)
                }
                .buttonStyle(PressableStyle())
                Button { sharingLog = true } label: { actionLabel("分享日志文件", symbol: "square.and.arrow.up", prominent: false) }
                    .buttonStyle(PressableStyle())
            }
            ToggleRow(title: "下次用安全模式启动", subtitle: "关掉 Live2D 动画、自动打招呼和流式语音，只生效一次",
                      isOn: Binding(get: { safeNext }, set: { safeNext = $0; LaunchGuard.setSafeModeNextLaunch($0) }))
            if LaunchGuard.safeMode {
                InlineStatusView(status: .working("当前是安全模式。正常退出 App 再打开会恢复正常（如果上次启动成功）。"))
            }
        }
        .sheet(isPresented: $sharingLog) { LogShareSheet() }
    }

    // MARK: - Voice

    private var voiceProvider: VoiceProvider { chat.settings.voiceProvider ?? .mimo }

    private var providerBinding: Binding<VoiceProvider> {
        Binding(get: { voiceProvider }, set: { value in
            previewTask?.cancel()
            sampleVoice.stopPlayback()
            voiceStatus = nil
            sampleStatus = nil
            chat.settings.voiceProvider = value
        })
    }

    private var voiceKey: Binding<String> {
        switch voiceProvider {
        case .mimo: return $mimoKey
        case .volcano: return $volcanoKey
        case .breeze: return $breezeKey
        }
    }

    private var voiceKeyValue: String { voiceKey.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var voiceCard: some View {
        SettingsCard(title: "语音回复", symbol: "waveform", caption: voiceProvider.caption) {
            VStack(alignment: .leading, spacing: 6) {
                Text("语音服务").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary)
                Picker("语音服务", selection: providerBinding) {
                    ForEach(VoiceProvider.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(previewing || converting || testingVoice)
                .accessibilityIdentifier("voice-provider")
            }
            InputField(title: "\(voiceProvider.title) API Key", text: voiceKey, placeholder: voiceProvider.keyPlaceholder, secure: true)
            if let hint = voiceProvider.keyHint {
                Text(hint).font(.caption).foregroundColor(theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ToggleRow(title: "自动播放回复", subtitle: "她回复时直接念出来", isOn: $chat.settings.autoVoice)
            ToggleRow(title: "兼容播放模式", subtitle: LaunchGuard.safeMode ? "安全模式下已自动开启" : "整段生成完再播放；说话时闪退、没声音可以打开",
                      isOn: Binding(get: { chat.compatAudio }, set: { chat.settings.compatAudio = $0 }))
                .disabled(LaunchGuard.safeMode)
            HStack(spacing: 10) {
                PrimaryButton(title: testingVoice ? "测试中…" : "保存并测试", symbol: "checkmark.seal.fill", busy: testingVoice) {
                    testVoice()
                }
                .disabled(testingVoice || voiceKeyValue.isEmpty)
                Button {
                    if sampleVoice.playing { sampleVoice.stopPlayback() }
                    else if voiceProvider == .mimo { previewSpeech(sample: nil) }
                    else { previewCloud() }
                } label: {
                    actionLabel(sampleVoice.playing ? "停止" : "试听", symbol: sampleVoice.playing ? "stop.fill" : "play.fill", prominent: false)
                        .frame(width: 104)
                }
                .buttonStyle(PressableStyle())
                .disabled(previewing || converting || voiceKeyValue.isEmpty)
            }
            if voiceProvider != .mimo {
                HStack(spacing: 6) {
                    Image(systemName: "person.wave.2").font(.system(size: 12, weight: .semibold)).foregroundColor(theme.accent)
                    Text("当前音色：" + chat.voiceLabel(for: selectedRole)).font(.caption).foregroundColor(theme.secondary).lineLimit(1)
                }
            }
            if let voiceStatus { InlineStatusView(status: voiceStatus) }
        }
    }

    // MARK: - Cloud voices (火山引擎 / Breeze Blue)

    private var cloudSampleCard: some View {
        SettingsCard(title: "音色与克隆", symbol: "person.wave.2.fill", caption: "\(voiceProvider.title) · 可保存多个克隆音色，点选使用") {
            CloudVoicePanel(chat: chat, player: sampleVoice, provider: voiceProvider, role: selectedRole,
                            key: voiceKey.wrappedValue,
                            saveKey: { [provider = voiceProvider, value = voiceKey.wrappedValue] in _ = try? Secrets.save(provider.keyName, value: value) })
                .id(voiceProvider.rawValue + "|" + selectedRole.id)
        }
    }

    // MARK: - Clone voices

    private var sampleCard: some View {
        let active = chat.selectedVoice(for: selectedRole)
        let hasSample = !voiceItems.isEmpty
        return SettingsCard(title: "克隆音色", symbol: "person.wave.2.fill", caption: "用一段录音复刻声音 · 建议 5–15 秒清晰人声") {
            ToggleRow(title: "使用克隆音色", subtitle: hasSample ? "关闭后使用默认音色" : "先添加一个声音样本",
                      isOn: Binding(get: {
                          if let role = selectedRole.embeddedRole { return chat.emptyBoxStore(voice: voice).character(role).voice.voiceID != "default" }
                          return chat.settings.cloneRoles.contains(selectedRole)
                      }, set: { enabled in
                          if enabled { chat.settings.cloneRoles.insert(selectedRole) }
                          else { chat.settings.cloneRoles.remove(selectedRole) }
                          if let role = selectedRole.embeddedRole {
                              let store = chat.emptyBoxStore(voice: voice)
                              var character = store.character(role)
                              if character.voice.provider == .mimo {
                                  character.voice.voiceID = enabled ? (active?.id ?? "default") : "default"
                                  store.stopVoice(); store.updateCharacter(character)
                              }
                          }
                      }))
                .disabled(!hasSample || converting || previewing)
            if hasSample {
                VStack(spacing: 6) {
                    ForEach(voiceItems) { item in
                        let selected = item.id == active?.id
                        HStack(spacing: 10) {
                            Button {
                                chat.selectVoice(item, for: selectedRole)
                                chat.settings.cloneRoles.insert(selectedRole)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20))
                                        .foregroundColor(selected ? theme.accent : theme.secondary.opacity(0.6))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                                        Text(String(format: "%.1f 秒", item.seconds)).font(.caption).foregroundColor(theme.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Menu {
                                Button { previewSpeech(sample: VoiceSamples.file(item, for: selectedRole)) } label: { Label("试听", systemImage: "play") }
                                Button { pendingVoice = nil; editingVoice = item; voiceName = item.name; panel = .naming } label: { Label("重命名", systemImage: "pencil") }
                                Button(role: .destructive) { deletingVoice = item; confirmingVoiceRemoval = true } label: { Label("删除", systemImage: "trash") }
                            } label: {
                                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold)).foregroundColor(theme.secondary)
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("\(item.name) 的更多操作")
                        }
                        .padding(.leading, 12).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(selected ? theme.softAccent : theme.surface.opacity(theme == .night ? 0.35 : 0.6)))
                        .disabled(converting || previewing)
                    }
                }
            }
            Button {
                sampleStatus = nil
                sampleVoice.stopPlayback()
                importRole = selectedRole
                let role = selectedRole
                FilePicker.present([.audio]) { url in
                    if let url { importSample(url, for: role) }
                }
            } label: {
                actionLabel("添加克隆音色", symbol: "waveform.badge.plus", prominent: !hasSample)
            }
            .buttonStyle(PressableStyle())
            .disabled(converting || previewing).accessibilityIdentifier("select-voice-sample")
            if converting { InlineStatusView(status: .working("正在转换声音样本…")) }
            if previewing { InlineStatusView(status: .working("语音生成中…")) }
            if let sampleStatus = sampleStatus { Text(sampleStatus).font(.caption).foregroundColor(theme.secondary) }
            if let problem = sampleVoice.problem { InlineStatusView(status: .failed(problem)) }
            Text("支持 M4A、WAV、MP3、AAC、CAF。上传时会自动裁掉首尾静音，只发送约 12 秒，速度更快。")
                .font(.caption).foregroundColor(theme.secondary)
        }
    }

    // MARK: - Avatar

    private var avatarCard: some View {
        SettingsCard(title: "角色形象", symbol: "figure.stand", caption: "Live2D 全身模型") {
            if let info = avatarInfo {
                SettingsRow(symbol: "person.crop.rectangle.stack.fill", title: info.title, value: "\(info.fileCount) 个文件", tint: .green)
                HStack(spacing: 10) {
                    Button { importRole = selectedRole; panel = .avatarFolder } label: {
                        actionLabel("更换模型", symbol: "arrow.triangle.2.circlepath", prominent: false)
                    }
                    .buttonStyle(PressableStyle()).disabled(converting)
                    Button { removingAvatar = true } label: {
                        actionLabel("删除模型", symbol: "trash", prominent: false, destructive: true)
                    }
                    .buttonStyle(PressableStyle()).disabled(converting)
                }
                .confirmationDialog("删除 \(chat.name(selectedRole)) 的导入模型？", isPresented: $removingAvatar, titleVisibility: .visible) {
                    Button("删除模型", role: .destructive) {
                        run { try chat.removeAvatar(for: selectedRole); avatarInfo = nil }
                    }
                }
            } else if selectedRole == .deepseekChan {
                SettingsRow(symbol: "checkmark.seal.fill", title: "已内置全身 Live2D", value: "大肥鱼", tint: .green)
            } else {
                Text("导入该角色的 Live2D 文件夹后，将使用全身模型、眨眼、物理和触摸动作。文件夹需包含唯一的 .model3.json 及其纹理和动作文件。")
                    .font(.caption).foregroundColor(theme.secondary)
                Button { importRole = selectedRole; panel = .avatarFolder } label: {
                    actionLabel("导入 Live2D 文件夹", symbol: "folder.badge.plus", prominent: true)
                }
                .buttonStyle(PressableStyle()).disabled(converting).accessibilityIdentifier("import-live2d-model")
            }
            if converting { InlineStatusView(status: .working("正在校验并复制模型…")) }
        }
    }

    // MARK: - Companion behaviour & memory

    private var companionCard: some View {
        let count = chat.conversation(for: selectedRole).memories.count
        return SettingsCard(title: "陪伴与记忆", symbol: "heart.text.square.fill", caption: "她记得什么、会不会主动找你") {
            ToggleRow(title: "角色主动聊天", subtitle: "回到 App 时打招呼，安静一会儿会找你说话",
                      isOn: Binding(get: { chat.settings.proactive ?? true }, set: { chat.settings.proactive = $0 }))
            ToggleRow(title: "自动提取记忆", subtitle: "从聊天里记住你提到的重要小事", isOn: $chat.settings.autoMemory)
            NavigationLink(destination: MemoryManager(chat: chat, role: selectedRole)) {
                SettingsRow(symbol: "brain.head.profile", title: "记忆管理", value: count == 0 ? "暂无" : "\(count) 条", chevron: true)
            }
            .buttonStyle(PressableStyle()).accessibilityIdentifier("manage-memories")
            NavigationLink(destination: StickerPanel(chat: chat).navigationTitle("表情包").navigationBarTitleDisplayMode(.inline)) {
                SettingsRow(symbol: "face.smiling.inverse", title: "表情包",
                            value: stickerSummary, chevron: true)
            }
            .buttonStyle(PressableStyle()).accessibilityIdentifier("manage-stickers")
        }
    }

    private var stickerSummary: String {
        let every = chat.settings.stickerEvery ?? 3
        let count = StickerStore.shared.items.count
        let pace = every == 0 ? "不发" : every == 1 ? "每轮" : "每 \(every) 轮"
        return count == 0 ? "未生成 · \(pace)" : "\(count) 张 · \(pace)"
    }

    private var bridgeCard: some View {
        let on = chat.settings.dshEnabled == true
        let configured = !(chat.settings.dshURL ?? "").isEmpty && !Secrets.read(DSHBridge.tokenKey).isEmpty
        return SettingsCard(title: "电脑桥接 · DSH", symbol: "desktopcomputer", caption: "把任务交给电脑上的 DeepSeek Harness") {
            NavigationLink(destination: DSHSettingsView(chat: chat, role: selectedRole)) {
                SettingsRow(symbol: on ? "bolt.horizontal.circle.fill" : "link", title: "DSH 连接",
                            value: on ? "DSH 模式已开启" : configured ? "已配置 · 未开启" : "未配置",
                            tint: on ? Color(red: 0.2, green: 0.78, blue: 0.47) : nil, chevron: true)
            }
            .buttonStyle(PressableStyle()).accessibilityIdentifier("open-dsh")
        }
    }

    private var dataCard: some View {
        SettingsCard(title: "数据", symbol: "externaldrive.fill.badge.icloud", caption: nil) {
            NavigationLink(destination: SyncSettings(chat: chat)) {
                SettingsRow(symbol: "icloud", title: "跨设备同步", value: "", chevron: true)
            }
            .buttonStyle(PressableStyle())
        }
    }

    // MARK: - Small building blocks

    private func actionLabel(_ title: String, symbol: String, prominent: Bool, destructive: Bool = false) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
            Text(title).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1)
        }
        .foregroundColor(prominent ? .white : destructive ? theme.danger : theme.accent)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background {
            if prominent {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.accentGradient)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill((destructive ? theme.danger : theme.accent).opacity(0.1))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke((destructive ? theme.danger : theme.accent).opacity(0.3), lineWidth: 0.8))
            }
        }
        .contentShape(Rectangle())
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // MARK: - Model list

    private var modelPicker: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 10) {
                let matching = modelSearch.isEmpty ? modelIDs : modelIDs.filter { $0.localizedCaseInsensitiveContains(modelSearch) }
                if matching.isEmpty {
                    if loadingModels { ProgressView("正在检测模型…") }
                    else { Text(modelStatus ?? (modelIDs.isEmpty ? "填写地址和 API Key 后会自动检测模型。" : "没有匹配的模型。"))
                            .font(.system(size: 13)).foregroundColor(theme.secondary).padding(.top, 20) }
                }
                ForEach(matching, id: \.self) { id in
                    Button {
                        run {
                            try Secrets.save(lookup.provider.rawValue, value: lookup.key)
                            selectedModel.wrappedValue = id
                            manualModel = false
                            panel = nil
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Text(id).font(.system(size: 14, design: .rounded)).foregroundColor(theme.text).lineLimit(1)
                            Spacer()
                            if id == chat.settings.model { Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundColor(theme.accent) }
                        }
                        .padding(.horizontal, 14).frame(minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                    }.buttonStyle(PressableStyle())
                }
                EBSecondaryButton(title: "手动填写模型 ID", symbol: "pencil") { manualModel = true; panel = nil }
                }.padding(16)
            }
            .ebScreenChrome()
            .searchable(text: $modelSearch, prompt: "搜索模型")
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .principal) { EBHoloTitle(text: "选择模型", size: 16) }
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { panel = nil } }
            }
        }.navigationViewStyle(.stack).tint(theme.accent)
    }

    private func loadModels(_ context: ModelLookup) async {
        guard context == lookup, !Task.isCancelled else { return }
        modelIDs = []
        modelStatus = nil
        loadingModels = false
        guard !context.url.isEmpty, !context.key.isEmpty else { return }
        let settings = chat.settings
        loadingModels = true
        defer { if context == lookup && !Task.isCancelled { loadingModels = false } }
        do {
            try await Task.sleep(nanoseconds: 650_000_000)
            let found = try await Services.models(settings: settings, key: context.key)
            guard context == lookup, !Task.isCancelled else { return }
            modelIDs = found
            if found.isEmpty { modelStatus = "此密钥下没有可用模型。" }
        } catch {
            guard context == lookup, !Task.isCancelled else { return }
            modelStatus = error.localizedDescription
        }
    }

    // MARK: - Actions

    private func importAvatar(_ url: URL, for role: Companion) {
        converting = true
        Task {
            defer { converting = false }
            do {
                _ = try await chat.installAvatar(url, for: role)
                if selectedRole == role { avatarInfo = ModelLibrary.info(for: role) }
                notice = "\(chat.name(role)) 的 Live2D 已安装。"
            } catch { notice = error.localizedDescription }
        }
    }

    private func importSample(_ url: URL, for role: Companion) {
        editingVoice = nil
        pendingVoice = url
        importRole = role
        voiceName = String(url.deletingPathExtension().lastPathComponent.prefix(40))
        // Give the Files picker time to finish its own dismissal before the name sheet slides up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { panel = .naming }
    }

    private func saveVoiceName() {
        let name = voiceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let editing = editingVoice, source = pendingVoice
        let role = source == nil ? selectedRole : importRole
        editingVoice = nil; pendingVoice = nil
        panel = nil
        guard !name.isEmpty else { sampleStatus = "请输入音色名称。"; return }
        if let editing {
            run { _ = try VoiceSamples.rename(editing, to: name, for: role); voiceItems = VoiceSamples.list(role) }
        } else if let source {
            converting = true
            Task {
                defer { converting = false }
                do {
                    _ = VoiceSamples.list(role) // Retain a previous one-sample installation before creating its library.
                    let item = try await Task.detached(priority: .userInitiated) { try VoiceSamples.add(source, name: name, for: role) }.value
                    chat.selectVoice(item, for: role)
                    chat.settings.cloneRoles.insert(role)
                    if selectedRole == role { voiceItems = VoiceSamples.list(role) }
                    sampleStatus = "已保存并选中「\(item.name)」。"
                } catch { sampleStatus = error.localizedDescription }
            }
        }
    }

    private func deleteVoice() {
        guard let item = deletingVoice else { return }
        deletingVoice = nil
        run {
            sampleVoice.stopPlayback()
            let wasCurrent = chat.selectedVoice(for: selectedRole)?.id == item.id
            try VoiceSamples.remove(item, for: selectedRole)
            voiceItems = VoiceSamples.list(selectedRole)
            if wasCurrent { chat.selectVoice(voiceItems.first, for: selectedRole) }
            sampleStatus = "已删除「\(item.name)」。"
        }
    }

    private func previewSpeech(sample: URL?) {
        let role = selectedRole
        guard !mimoKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            sampleStatus = "请先在上方填写 MiMo API Key。"; return
        }
        previewing = true
        sampleStatus = sample == nil ? "语音生成中…" : "语音生成中…"
        previewTask = Task {
            defer { previewing = false }
            do {
                try Secrets.save("mimo", value: mimoKey)
                let audio = try await Services.speech("你好，我是\(chat.name(role))。你能听到我吗？", role: chat.appearance(for: role), sample: sample, key: mimoKey)
                try Task.checkCancellation()
                try sampleVoice.play(audio)
                sampleStatus = sample == nil ? "正在播放默认音色。" : "正在播放克隆音色。"
            } catch {
                if !Task.isCancelled { sampleStatus = error.localizedDescription }
            }
        }
    }

    private func run(_ action: () throws -> Void) {
        do { try action() } catch { notice = error.localizedDescription }
    }

    private func testConnection() {
        hideKeyboard()
        let settings = chat.settings
        let key = (settings.provider == .deepSeek ? deepSeekKey : relayKey).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { textStatus = .failed("请先填写 API Key。"); Haptics.notify(.error); return }
        if settings.provider == .relay, settings.relayURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            textStatus = .failed("请先填写中转站接口地址。"); Haptics.notify(.error); return
        }
        guard !settings.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            textStatus = .failed("请先选择或填写模型 ID。"); Haptics.notify(.error); return
        }
        testing = true
        textStatus = .working("正在连接 \(settings.provider.title)…")
        Task {
            defer { testing = false }
            let started = Date()
            do {
                try Secrets.save(settings.provider.rawValue, value: key)
                try await Services.test(settings)
                let elapsed = Date().timeIntervalSince(started)
                textStatus = .ok("连接成功 · \(settings.model) · 响应 \(String(format: "%.1f", elapsed)) 秒。密钥已保存。")
                Haptics.notify(.success)
            } catch {
                textStatus = .failed("连接失败：" + error.localizedDescription)
                Haptics.notify(.error)
            }
        }
    }

    private func testVoice() {
        hideKeyboard()
        let provider = voiceProvider
        let key = voiceKeyValue
        guard !key.isEmpty else { voiceStatus = .failed("请先填写 \(provider.title) API Key。"); return }
        let role = selectedRole
        let target = chat.cloudTarget(for: role, provider: provider)
        testingVoice = true
        voiceStatus = .working("正在连接 \(provider.title) 语音…")
        Task {
            defer { testingVoice = false }
            let started = Date()
            do {
                try Secrets.save(provider.keyName, value: key)
                if provider == .mimo {
                    _ = try await Services.speech("嗯。", role: chat.appearance(for: role), sample: nil, key: key)
                } else {
                    _ = try await CloudTTS.synthesize("嗯，你好。", target: target, key: key)
                }
                let elapsed = Date().timeIntervalSince(started)
                voiceStatus = .ok("语音服务正常 · 合成用时 \(String(format: "%.1f", elapsed)) 秒。密钥已保存。")
                Haptics.notify(.success)
            } catch {
                voiceStatus = .failed("语音测试失败：" + error.localizedDescription)
                Haptics.notify(.error)
            }
        }
    }

    /// Plays a line with the voice currently chosen for this role on Volcano / Breeze.
    private func previewCloud() {
        let provider = voiceProvider, role = selectedRole, key = voiceKeyValue
        guard !key.isEmpty else { voiceStatus = .failed("请先填写 \(provider.title) API Key。"); return }
        let target = chat.cloudTarget(for: role, provider: provider)
        let label = chat.voiceLabel(for: role)
        previewTask?.cancel()
        previewing = true
        voiceStatus = .working("语音生成中…")
        previewTask = Task {
            defer { previewing = false }
            do {
                try Secrets.save(provider.keyName, value: key)
                let audio = try await CloudTTS.synthesize("你好，我是\(chat.name(role))。你能听到我吗？", target: target, emotion: "happy", key: key)
                try Task.checkCancellation()
                try sampleVoice.play(audio)
                voiceStatus = .ok("正在试听：\(label)")
            } catch {
                if !Task.isCancelled { voiceStatus = .failed(error.localizedDescription) }
            }
        }
    }
}

// MARK: - Settings components

struct SettingsCard<Content: View>: View {
    @Environment(\.companionTheme) private var theme
    let title: String
    let symbol: String
    let caption: String?
    let content: Content

    init(title: String, symbol: String, caption: String?, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.caption = caption
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 30, height: 30)
                    .background(theme.accentGradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17, weight: .bold, design: .rounded)).foregroundColor(theme.text)
                    if let caption {
                        Text(caption).font(.system(size: 12)).foregroundColor(theme.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(22)
    }
}

struct InputField: View {
    @Environment(\.companionTheme) private var theme
    let title: String
    @Binding var text: String
    var placeholder = ""
    var secure = false
    var keyboard: UIKeyboardType = .default
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary)
            HStack(spacing: 8) {
                Group {
                    if secure && !revealed {
                        SecureField(placeholder, text: $text)
                    } else {
                        TextField(placeholder, text: $text)
                    }
                }
                .font(.system(size: 15, design: secure && revealed ? .monospaced : .default))
                .foregroundColor(theme.text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                if secure {
                    Button { revealed.toggle() } label: {
                        Image(systemName: revealed ? "eye.slash" : "eye").font(.system(size: 14)).foregroundColor(theme.secondary)
                            .frame(width: 32, height: 32)
                    }
                    .accessibilityLabel(revealed ? "隐藏密钥" : "显示密钥")
                }
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundColor(theme.secondary.opacity(0.6))
                            .frame(width: 28, height: 32)
                    }
                    .accessibilityLabel("清空\(title)")
                }
            }
            .padding(.leading, 14).padding(.trailing, 6)
            .frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.surface.opacity(theme == .night ? 0.55 : 0.92)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.hairline.opacity(0.8), lineWidth: 0.8))
        }
    }
}

struct ToggleRow: View {
    @Environment(\.companionTheme) private var theme
    let title: String
    let subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundColor(theme.secondary) }
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: theme.accent))
    }
}

private struct SettingsRow: View {
    @Environment(\.companionTheme) private var theme
    let symbol: String
    let title: String
    let value: String
    var tint: Color? = nil
    var chevron = true
    var busy = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundColor(tint ?? theme.accent)
                .frame(width: 30, height: 30)
                .background((tint ?? theme.accent).opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(title).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(theme.text).lineLimit(1)
            Spacer(minLength: 8)
            if busy { ProgressView().scaleEffect(0.8) }
            Text(value).font(.system(size: 13)).foregroundColor(theme.secondary).lineLimit(1).truncationMode(.middle)
            if chevron { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundColor(theme.secondary) }
        }
        .padding(.horizontal, 12).frame(minHeight: 52)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
        .contentShape(Rectangle())
    }
}

struct PrimaryButton: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.isEnabled) private var enabled
    let title: String
    let symbol: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(.white).scaleEffect(0.85) } else { Image(systemName: symbol).font(.system(size: 15, weight: .semibold)) }
                Text(title).font(.system(size: 15, weight: .semibold, design: .rounded)).lineLimit(1)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(theme.accentGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .shadow(color: theme.glow.opacity(enabled ? 0.35 : 0), radius: 10, x: 0, y: 4)
            .opacity(enabled || busy ? 1 : 0.5)
        }
        .buttonStyle(PressableStyle())
    }
}

struct AudioSamplePicker: UIViewControllerRepresentable {
    let completion: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.audio], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) { }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (URL?) -> Void
        init(completion: @escaping (URL?) -> Void) { self.completion = completion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            completion(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion(nil) }
    }
}

private struct AvatarFolderPicker: UIViewControllerRepresentable {
    let completion: (URL?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) { }
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (URL?) -> Void
        init(completion: @escaping (URL?) -> Void) { self.completion = completion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { completion(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion(nil) }
    }
}
