import SwiftUI
import PhotosUI

@MainActor struct TriadScreen: View {
    @ObservedObject var chat: ChatStore
    @ObservedObject var voice: Voice
    let onExit: () -> Void
    let onVoiceSettings: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @StateObject private var store: TriadStore
    @StateObject private var backgrounds = TriadBackgroundLibrary()
    @ObservedObject private var orientation = TriadOrientationState.shared
    @State private var panel: Panel?
    @State private var photoPicker = false
    @State private var pendingPhoto: PHPickerResult?
    @State private var importing = false
    @State private var importTask: Task<Void, Never>?
    @State private var importID = UUID()
    private let lavender = Color(red: 0.82, green: 0.73, blue: 0.97)
    private let ink = Color(red: 0.10, green: 0.07, blue: 0.16)
    private enum Panel { case backgrounds, settings, history }
    private var latest: TriadMessage? { store.session.messages.last }
    private var visibleSpeaker: EBRole? { store.liveSpeaker ?? latest?.speakerID }

    init(chat: ChatStore, voice: Voice, onExit: @escaping () -> Void, onVoiceSettings: @escaping () -> Void) {
        self.chat = chat; self.voice = voice; self.onExit = onExit; self.onVoiceSettings = onVoiceSettings
        _store = StateObject(wrappedValue: TriadStore(roles: chat.emptyBoxStore(voice: voice), voice: voice, settings: chat.settings))
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                TriadBackgroundImage(background: backgrounds.current).ignoresSafeArea()
                VStack(spacing: 0) {
                    header(compact: focused).padding(.top, 4).padding(.bottom, 4)
                    stage.frame(maxHeight: .infinity).clipped()
                    dialogueDock(compact: focused)
                        .padding(.bottom, 4)
                }
                .padding(.horizontal, 10)
                if let panel { panelOverlay(panel, size: geometry.size) }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .background(TriadOrientationAnchor().allowsHitTesting(false))
        .foregroundColor(.white).tint(lavender)
        .onAppear { chat.cancel(); chat.emptyBoxStore(voice: voice).suspend(); TriadOrientation.request(.landscape) }
        .onDisappear { stopForDeparture(); TriadOrientation.request(.portrait) }
        .onChange(of: phase) { value in
            if value == .active { TriadOrientation.request(.landscape) }
            else { stopForDeparture() }
        }
        .onChange(of: focused) { store.typing($0) }
        .onChange(of: store.session.draft) { _ in if focused { store.typing(true) } }
        .sheet(isPresented: $photoPicker, onDismiss: importPendingPhoto) {
            EBPortraitPhotoPicker { result in pendingPhoto = result; photoPicker = false }
                .ignoresSafeArea()
        }
        .accessibilityIdentifier("triad-stage")
    }

    private func header(compact: Bool) -> some View {
        HStack(spacing: 7) {
            Button(action: exit) { Image(systemName: "chevron.left").frame(width: 32, height: 32) }
                .background(ink.opacity(0.72)).clipShape(Circle()).accessibilityLabel("返回房间").accessibilityIdentifier("triad-exit")
            if !compact {
                VStack(alignment: .leading, spacing: 1) {
                    Text("三人修罗场").font(.system(size: 17, weight: .semibold, design: .rounded))
                    Text(backgrounds.current.title + " · " + store.session.intensity.title)
                        .font(.system(size: 10)).foregroundColor(.white.opacity(0.8))
                }
                .padding(.horizontal, 10).padding(.vertical, 4).background(ink.opacity(0.65)).clipShape(RoundedRectangle(cornerRadius: 9))
            }
            Spacer(minLength: 8)
            if orientation.failure != nil {
                Button("重试横屏") { orientation.retry() }
                    .font(.system(size: 11)).accessibilityIdentifier("triad-retry-orientation")
            }
            if !compact {
                stageButton("历史", symbol: "clock.arrow.circlepath") { open(.history) }.accessibilityIdentifier("triad-history")
                stageButton("背景", symbol: "photo") { open(.backgrounds) }.accessibilityIdentifier("triad-background-picker")
                stageButton("场景", symbol: "slider.horizontal.3") { open(.settings) }.accessibilityIdentifier("triad-options")
            } else if let role = visibleSpeaker {
                Text(store.character(role).displayName).font(.system(size: 11, weight: .semibold)).foregroundColor(lavender)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(ink.opacity(0.8)).clipShape(Capsule())
            }
            Button("结束") { focused = false; store.end() }.font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 12).frame(height: 32).background(ink.opacity(0.72)).clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var stage: some View {
        GeometryReader { geometry in
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(TriadStore.roster) { role in
                    let character = store.character(role)
                    VStack(spacing: 0) {
                        TriadStagePortrait(character: character, lips: voice.lips,
                                           speaking: store.liveSpeaker == role,
                                           playing: voice.playing,
                                           emotion: latest?.speakerID == role ? latest?.emotion ?? "normal" : "normal")
                            .frame(height: max(110, geometry.size.height * 1.52))
                            .frame(height: max(40, geometry.size.height - 24), alignment: .top).clipped()
                        Text(character.displayName).font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 12).frame(height: 21)
                            .background(ink.opacity(0.57)).clipShape(Capsule())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }

    private func dialogueDock(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            HStack(spacing: 8) {
                Text(latest?.speakerID.map { store.character($0).displayName } ?? (latest == nil ? "四个人 · 同一场对话" : "我"))
                    .font(.system(size: compact ? 11 : 13, weight: .semibold)).foregroundColor(lavender)
                    .accessibilityIdentifier("triad-current-speaker")
                if latest?.interrupted == true { Text("已中断").font(.system(size: 9)).foregroundColor(lavender.opacity(0.8)) }
                Spacer(minLength: 3)
                if !compact { autoControl }
            }
            ScrollView {
                Text(latest?.chinese ?? "四个人都在这里。和他们说说话，或开始一批自动对话。")
                    .font(.system(size: compact ? 12 : 15)).lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(height: compact ? 22 : 41)
            if !compact, let message = latest, message.voiceError != nil || message.voiceState == .notReady || message.voiceState == .interrupted {
                HStack(spacing: 8) {
                    Text(message.voiceError ?? (message.voiceState == .notReady ? "配音未就绪，文字仍可使用" : "本条配音已中断"))
                        .font(.system(size: 10)).lineLimit(1).foregroundColor(.white.opacity(0.75))
                    Button("重试配音") { store.retryVoice(message.id) }.font(.system(size: 10)).disabled(store.generating)
                    if message.voiceState == .notReady { Button("语音设置", action: exitToVoiceSettings).font(.system(size: 10)) }
                }
            }
            HStack(spacing: 5) {
                ForEach(0..<4, id: \.self) { index in
                    let role: EBRole? = index == 0 ? nil : TriadStore.roster[index - 1]
                    Button { store.target = role } label: {
                        Text(role.map { store.character($0).displayName } ?? "全部")
                            .font(.system(size: 10, weight: store.target == role ? .semibold : .regular))
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(store.target == role ? lavender.opacity(0.32) : Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(lavender.opacity(store.target == role ? 0.8 : 0.15), lineWidth: 0.7))
                    }
                }
                Spacer(minLength: 3)
                if compact { autoControl }
                else if store.generating { Text(voice.playing ? "日语配音中" : store.activity).font(.system(size: 10)).foregroundColor(.white.opacity(0.7)).lineLimit(1) }
            }
            HStack(spacing: 7) {
                ZStack(alignment: .leading) {
                    if store.session.draft.isEmpty { Text(store.ended ? "本场已结束，请新开一场" : "想对他们说什么……")
                        .foregroundColor(.white.opacity(0.48)).padding(.leading, 10).allowsHitTesting(false) }
                    TextField("", text: Binding(get: { store.session.draft }, set: store.setDraft))
                        .focused($focused).disabled(store.ended || !store.ready).padding(.horizontal, 10)
                        .submitLabel(.send).onSubmit(send).accessibilityLabel("公共聊天输入框").accessibilityIdentifier("triad-composer")
                }
                .font(.system(size: 13)).frame(height: 34).background(Color.white.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(lavender.opacity(0.23), lineWidth: 0.7))
                Button(action: send) { Text("发送").font(.system(size: 12, weight: .semibold)).foregroundColor(ink)
                    .frame(width: 58, height: 34).background(lavender).clipShape(RoundedRectangle(cornerRadius: 7)) }
                    .disabled(store.ended || !store.ready || store.session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("triad-send")
            }
            if !compact, !store.status.isEmpty { Text(store.status).font(.system(size: 9)).foregroundColor(.white.opacity(0.7)).lineLimit(1) }
        }
        .padding(.horizontal, 12).padding(.vertical, compact ? 6 : 9)
        .background(ink.opacity(0.88)).clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(lavender.opacity(0.36), lineWidth: 0.8))
        .accessibilityIdentifier("triad-dialogue-dock")
    }

    @ViewBuilder private var autoControl: some View {
        if store.ended { Button("新开一场") { store.newSession() } }
        else if store.autoRunning { Button { store.pause(interrupted: true) } label: { Label("暂停", systemImage: "pause.fill") } }
        else if store.autoPaused { Button { focused = false; store.resume() } label: { Label("继续", systemImage: "play.fill") } }
        else { Button { focused = false; store.start() } label: { Label("开始自动对话", systemImage: "play.fill") }.disabled(store.generating || !store.ready) }
    }

    private func stageButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 11).frame(height: 32).background(ink.opacity(0.72)).clipShape(RoundedRectangle(cornerRadius: 8)) }
    }
    private func open(_ value: Panel) { focused = false; store.pause(interrupted: true); panel = value }
    private func panelOverlay(_ value: Panel, size: CGSize) -> some View {
        ZStack {
            ink.opacity(0.45).ignoresSafeArea().onTapGesture { panel = nil }
            VStack(spacing: 10) {
                HStack {
                    Text(value == .backgrounds ? "切换背景" : value == .history ? "本场记录" : "场景与互动").font(.system(size: 17, weight: .semibold))
                    Spacer()
                    Button { panel = nil } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 23)) }.accessibilityLabel("关闭面板")
                }
                if value == .backgrounds { backgroundPanel }
                else if value == .history { historyPanel }
                else { settingsPanel }
            }
            .padding(16).frame(width: min(650, size.width - 30), height: max(140, size.height - 28))
            .background(ink.opacity(0.97)).clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(lavender.opacity(0.4), lineWidth: 1))
        }
        .accessibilityIdentifier("triad-overlay")
    }
    private var backgroundPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("只更换画面，不改变聊天、人设或音色。下次进入仍保留你的选择。")
                .font(.system(size: 11)).foregroundColor(.white.opacity(0.65))
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(backgrounds.all) { item in
                        Button {
                            backgrounds.select(item); panel = nil
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                TriadBackgroundImage(background: item, thumbnail: true).aspectRatio(16.0 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(backgrounds.current.id == item.id ? lavender : .clear, lineWidth: 2))
                                HStack { Text(item.title).font(.system(size: 11)); Spacer(); if backgrounds.current.id == item.id { Image(systemName: "checkmark.circle.fill").foregroundColor(lavender) } }
                            }
                        }.accessibilityIdentifier("triad-select-background-" + item.id)
                    }
                }
            }
            Button { photoPicker = true } label: { Label(importing ? "正在导入…" : "从相册添加背景", systemImage: "photo.badge.plus") }
                .font(.system(size: 12, weight: .semibold)).disabled(importing).accessibilityIdentifier("triad-import-background")
        }
    }
    private var historyPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(store.session.messages) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack { Text(item.speakerID.map { store.character($0).displayName } ?? "我").foregroundColor(lavender)
                                if item.interrupted { Text("已中断").foregroundColor(.white.opacity(0.5)) }
                                Spacer()
                                if item.speakerID != nil { Button("重试配音") { store.retryVoice(item.id) }.disabled(store.generating) }
                            }.font(.system(size: 11, weight: .semibold))
                            Text(item.chinese).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            Divider().background(lavender.opacity(0.2))
                        }.id(item.id)
                    }
                }
            }
            .onAppear { if let id = latest?.id { proxy.scrollTo(id, anchor: .bottom) } }
        }
    }
    private var settingsPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("开场话题").font(.system(size: 12, weight: .semibold)).foregroundColor(lavender)
                TextField("四个人一起待在休息室", text: Binding(get: { store.session.scene }, set: store.setScene))
                    .font(.system(size: 14)).padding(10).background(Color.white.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 7))
                Picker("互动强度", selection: Binding(get: { store.session.intensity }, set: store.setIntensity)) {
                    ForEach(TriadIntensity.allCases) { value in Text(value.title).tag(value) }
                }.pickerStyle(.segmented)
                HStack { Text("自动对话轮数"); Spacer(); Picker("每批轮数", selection: $store.batchLimit) { ForEach([3, 6, 9, 12], id: \.self) { Text("每批 \($0) 轮").tag($0) } }.pickerStyle(.menu) }.font(.system(size: 13))
                HStack(spacing: 24) {
                    Button("新开一场") { store.newSession(); panel = nil }
                    Button("统一语音回复设置", action: exitToVoiceSettings)
                }.font(.system(size: 13, weight: .semibold))
                Text("淡紫色光晕仅提示当前发言者；没有开口图的角色仍保持静态。")
                    .font(.system(size: 11)).foregroundColor(.white.opacity(0.65))
            }
        }
    }
    private func importPendingPhoto() {
        guard let photo = pendingPhoto else { return }; pendingPhoto = nil
        importing = true; let current = UUID(); importID = current
        importTask = Task { @MainActor in
            defer { if importID == current { importing = false; importTask = nil } }
            do {
                let source = try await EBPortraitPhotoPicker.sourceFile(photo)
                defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
                try Task.checkCancellation()
                let item = try await Task.detached(priority: .userInitiated) { try TriadBackgroundFiles.importImage(source) }.value
                try Task.checkCancellation(); guard importID == current else { return }
                backgrounds.add(item); panel = nil
            } catch is CancellationError { }
            catch { if importID == current { store.status = "背景导入失败：" + error.localizedDescription; panel = nil } }
        }
    }
    private func send() { focused = false; store.send() }
    private func stopForDeparture() { importID = UUID(); importTask?.cancel(); importTask = nil; importing = false; store.leave(); voice.stopPlayback() }
    private func exit() { focused = false; stopForDeparture(); TriadOrientation.request(.portrait); onExit() }
    private func exitToVoiceSettings() { exit(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: onVoiceSettings) }
}
