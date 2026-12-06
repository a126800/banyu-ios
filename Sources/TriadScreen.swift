import SwiftUI

@MainActor struct TriadScreen: View {
    @ObservedObject var chat: ChatStore
    @ObservedObject var voice: Voice
    let onExit: () -> Void
    let onVoiceSettings: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.companionTheme) private var theme
    @FocusState private var focused: Bool
    @StateObject private var store: TriadStore

    init(chat: ChatStore, voice: Voice, onExit: @escaping () -> Void, onVoiceSettings: @escaping () -> Void) {
        self.chat = chat; self.voice = voice; self.onExit = onExit; self.onVoiceSettings = onVoiceSettings
        _store = StateObject(wrappedValue: TriadStore(roles: chat.emptyBoxStore(voice: voice), voice: voice, settings: chat.settings))
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 5) {
                header
                sceneBar
                portraits(height: max(105, geometry.size.height * (focused ? 0.31 : 0.43)))
                messages.frame(minHeight: 42, maxHeight: .infinity)
                controls
                if !store.status.isEmpty { Text(store.status).font(.system(size: 10)).foregroundColor(theme.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading) }
                composer
            }
            .padding(.horizontal, max(12, geometry.safeAreaInsets.leading + 8))
            .padding(.top, 5).padding(.bottom, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundColor(theme.text).background(theme.background.ignoresSafeArea())
        }
        .onAppear { TriadOrientation.request(.landscape) }
        .onDisappear { store.leave(); voice.stopPlayback(); TriadOrientation.request(.portrait) }
        .onChange(of: phase) { value in
            if value == .active { TriadOrientation.request(.landscape) }
            else { store.leave(); voice.stopPlayback(); TriadOrientation.request(.portrait) }
        }
        .onChange(of: focused) { value in store.typing(value) }
        .onChange(of: store.session.messages.count) { _ in focused = false }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: exit) { Label("返回", systemImage: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                .accessibilityIdentifier("triad-exit")
            Spacer()
            Text("三人修罗场").font(.system(size: 16, weight: .bold, design: .rounded))
            Spacer()
            Menu {
                Button { store.newSession() } label: { Label("新开一场", systemImage: "plus") }
                Button { exitToVoiceSettings() } label: { Label("语音回复设置", systemImage: "waveform") }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 18)) }
        }
        .frame(height: 34)
    }

    private var sceneBar: some View {
        HStack(spacing: 8) {
            TextField("开场话题", text: Binding(get: { store.session.scene }, set: store.setScene))
                .font(.system(size: 12)).textFieldStyle(.roundedBorder).frame(maxWidth: 270)
            Menu {
                ForEach(TriadIntensity.allCases) { value in Button(value.title) { store.setIntensity(value) } }
            } label: { Label(store.session.intensity.title, systemImage: "slider.horizontal.3").font(.system(size: 12, weight: .semibold)) }
            Menu {
                ForEach([3, 6, 9, 12], id: \.self) { count in Button("每批 \(count) 轮") { store.batchLimit = count } }
            } label: { Text("每批 \(store.batchLimit) 轮").font(.system(size: 11)) }
            Button("新开一场") { store.newSession() }.font(.system(size: 11))
        }
    }

    private func portraits(height: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(TriadStore.roster) { role in
                let character = store.character(role)
                VStack(spacing: 2) {
                    Group {
                        if store.liveSpeaker == role && voice.playing {
                            LipSync(voice.lips) { level, _ in
                                EBPortrait(character: character, open: level > 0.16, emotion: store.session.messages.last?.emotion ?? "normal")
                            }
                        } else {
                            EBPortrait(character: character, open: false, emotion: "normal")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    Text(character.displayName).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                }
                .frame(maxWidth: .infinity).frame(height: height)
                .opacity(store.liveSpeaker == nil || store.liveSpeaker == role ? 1 : 0.78)
                .accessibilityIdentifier("triad-portrait-" + role.rawValue)
            }
        }
        .padding(.horizontal, 12).background(theme.surface.opacity(0.24)).clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(store.session.messages) { message in
                        HStack(alignment: .top, spacing: 6) {
                            Text(message.speakerID.map { store.character($0).displayName } ?? "我")
                                .font(.system(size: 11, weight: .bold)).foregroundColor(theme.accent).frame(width: 48, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(message.chinese).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                                if message.interrupted { Text("已中断").font(.system(size: 10)).foregroundColor(theme.secondary) }
                                if let error = message.voiceError { HStack { Text(error).font(.system(size: 10)); Button("重试配音") { store.retryVoice(message.id) }.font(.system(size: 10)) } }
                                else if message.voiceState == .notReady { Text("配音未就绪").font(.system(size: 9)).foregroundColor(theme.secondary) }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4).background(theme.surface.opacity(0.3)).clipShape(RoundedRectangle(cornerRadius: 9)).id(message.id)
                    }
                    if !store.activity.isEmpty { HStack { ProgressView().scaleEffect(0.7); Text(store.activity).font(.system(size: 10)).foregroundColor(theme.secondary) } }
                }
            }
            .onChange(of: store.session.messages.count) { _ in if let id = store.session.messages.last?.id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } } }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Menu {
                Button("全部") { store.target = nil }
                ForEach(TriadStore.roster) { role in Button(store.character(role).displayName) { store.target = role } }
            } label: { Text(store.target.map { "主要回应：" + store.character($0).displayName } ?? "全部").font(.system(size: 11, weight: .medium)) }
            Spacer()
            if store.autoRunning { Button("暂停") { store.pause() } }
            else if store.autoPaused { Button("继续") { store.resume() } }
            else if store.ended { Text("本场已结束") }
            else { Button("开始自动对话") { focused = false; store.start() } }
            Button("结束本场") { store.end() }.foregroundColor(theme.danger)
        }
        .font(.system(size: 11, weight: .semibold)).buttonStyle(.bordered)
        .overlay(alignment: .leading) { if let role = store.liveSpeaker { Text(store.character(role).displayName + "正在说话").font(.system(size: 9)).offset(y: -18) } }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextEditor(text: Binding(get: { store.session.draft }, set: store.setDraft)).disabled(store.ended)
                .focused($focused).frame(minHeight: 34, maxHeight: 68)
                .padding(.horizontal, 5).padding(.vertical, 2).background(theme.surface.opacity(0.45)).clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("triad-composer")
            Button { focused = false; store.send() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 29)).foregroundColor(theme.accent) }
                .disabled(store.ended || store.session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityLabel("发送")
        }
        .frame(minHeight: 38, maxHeight: 74)
    }

    private func exit() { store.leave(); voice.stopPlayback(); TriadOrientation.request(.portrait); onExit() }
    private func exitToVoiceSettings() { exit(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: onVoiceSettings) }
}
