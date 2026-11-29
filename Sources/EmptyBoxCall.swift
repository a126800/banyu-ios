import SwiftUI

@MainActor struct EBVoiceInput: View {
    @ObservedObject var store: EBStore
    @ObservedObject var voice: Voice
    var settings: Settings
    @Environment(\.companionTheme) private var theme
    @State private var task: Task<Void, Never>?

    var body: some View {
        Button {
            if voice.recording { voice.finishRecording() }
            else {
                store.stopVoice(); EBMusic.shared.pauseForVoice()
                let sid = store.session.id
                task = Task {
                    do {
                        try await voice.startRecording { text in
                            guard store.session.id == sid else { return }
                            store.setDraft(text); EBMusic.shared.resumeAfterVoice()
                        }
                    } catch { store.problem = "语音输入未启动：" + error.localizedDescription; EBMusic.shared.resumeAfterVoice() }
                }
            }
        } label: {
            Image(systemName: voice.recording ? "stop.circle.fill" : "mic.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(voice.recording ? .white : theme.accent)
                .frame(width: 36, height: 36)
                .background(voice.recording ? AnyShapeStyle(theme.danger) : AnyShapeStyle(theme.accent.opacity(0.12)), in: Circle())
        }
        .buttonStyle(PressableStyle())
        .disabled(store.generating)
        .accessibilityLabel(voice.recording ? "完成语音输入" : "语音输入")
        .onDisappear { task?.cancel(); voice.cancelRecording() }
    }
}

@MainActor struct EBCallScreen: View {
    @ObservedObject var store: EBStore
    @ObservedObject var voice: Voice
    var settings: Settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.companionTheme) private var theme
    @State private var active = false
    @State private var automatic = true
    @State private var starting = false
    @State private var status = "点接通开始轮流语音聊天"
    @State private var polling: Task<Void, Never>?
    @State private var lastStart = Date.distantPast

    private var callState: String { voice.recording ? "listening" : active && !voice.recording ? "idle" : "idle" }

    private func listen() async {
        guard active, !starting, !voice.recording, !voice.finalizing, !store.generating, !store.audioBusy, store.problem == nil else { return }
        guard store.character(store.selected).voice.enabled, store.character(store.selected).voice.ready else {
            status = "请先在角色卡开启并配置日语配音；仍可使用普通语音输入与中文聊天。"; active = false; return
        }
        starting = true; let sid = store.session.id
        defer { starting = false }
        store.stopVoice(); EBMusic.shared.pauseForVoice()
        do {
            status = "我在听…"
            try await voice.startRecording(automaticallyFinish: automatic) { text in
                guard active, store.session.id == sid else { return }
                let draft = store.session.draft
                store.setDraft(text); store.send(settings: settings); store.setDraft(draft)
                status = "正在回答…"; lastStart = Date()
            }
        } catch { status = error.localizedDescription; active = false }
    }

    private func stop() {
        active = false; polling?.cancel(); polling = nil; voice.cancelRecording(); store.stopVoice()
        EBMusic.shared.resumeAfterVoice(); status = "通话已结束"
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    EBPortraitFrame(cornerRadius: 26, energy: true) {
                        EBAnimatedPortrait(character: store.character(store.selected), state: store.playback,
                                           speaking: store.speakingRole == store.selected, emotion: store.subtitle?.emotion ?? "normal")
                    }.frame(maxHeight: 320)
                    captionCard
                    EBToggleRow(title: "自动轮流说话", isOn: $automatic)
                    Text("中文语音识别 → 中文回复 → 当前角色日语配音；不是系统电话或全双工通话。配音关闭时保留中文字幕。")
                        .font(.system(size: 12)).foregroundColor(theme.secondary).multilineTextAlignment(.center)
                    controls
                }
                .padding(18)
            }
            .ebScreenChrome()
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .principal) { EBHoloTitle(text: "陪伴通话", size: 17) }
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { stop(); dismiss() } }
            }
        }
        .navigationViewStyle(.stack)
        .onDisappear { stop() }
        .onChange(of: phase) { if $0 != .active { stop() } }
    }

    private var header: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                PulseDot(color: AvatarMood.color(voice.recording ? "listening" : "idle", theme: theme), period: active ? 1.1 : 2.2)
                Text("VOICE LINK · 三角色通话").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.2).foregroundColor(theme.secondary)
            }
            EBHoloTitle(text: store.character(store.selected).displayName, size: 24)
        }
    }

    private var captionCard: some View {
        VStack(spacing: 10) {
            Text(status).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundColor(theme.text).multilineTextAlignment(.center)
            if !voice.transcript.isEmpty {
                Text(voice.transcript).font(.system(size: 13)).foregroundColor(theme.secondary).multilineTextAlignment(.center)
            }
            if let message = store.subtitle {
                Text(message.chinese).font(.system(size: 14)).foregroundColor(theme.text).multilineTextAlignment(.center).textSelection(.enabled)
            }
            if let error = store.problem { Text(error).font(.system(size: 12)).foregroundColor(theme.danger) }
        }
        .padding(16).frame(maxWidth: .infinity).glass(24)
        .energyBorder(24, active: active).techCorners(length: 14, active: active)
    }

    private var controls: some View {
        HStack(spacing: 26) {
            if active {
                callButton(voice.recording ? "checkmark.circle.fill" : "mic.fill", title: voice.recording ? "说完了" : "轮到我说",
                           tint: .white, fill: theme.accent) {
                    if voice.recording { voice.finishRecording() } else { Task { await listen() } }
                }
            }
            callButton(active ? "phone.down.fill" : "phone.fill", title: active ? "挂断" : "接通", tint: .white,
                       fill: active ? theme.danger : nil, gradient: active ? nil : theme.accentGradient) {
                if active { stop() } else {
                    active = true
                    polling = Task {
                        await listen()
                        while !Task.isCancelled, active {
                            try? await Task.sleep(nanoseconds: 300_000_000)
                            guard phase == .active else { stop(); return }
                            if automatic, Date().timeIntervalSince(lastStart) > 1.2, voice.problem == nil, store.problem == nil { await listen() }
                        }
                    }
                }
            }
        }
    }

    private func callButton(_ symbol: String, title: String, tint: Color, fill: Color? = nil, gradient: LinearGradient? = nil, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundColor(tint)
                .frame(width: 58, height: 58)
                .background {
                    if let gradient { Circle().fill(gradient) } else { Circle().fill(fill ?? theme.accent) }
                }
                .overlay(Circle().stroke(Color.white.opacity(0.15), lineWidth: 0.8))
                .shadow(color: (fill ?? theme.accent).opacity(0.45), radius: 10)
        }
        .buttonStyle(PressableStyle()).accessibilityLabel(title)
    }
}

@MainActor struct EBMusicMini: View {
    @ObservedObject private var music = EBMusic.shared
    @Environment(\.companionTheme) private var theme
    var open: () -> Void
    var beforePlay: () -> Void = {}

    var body: some View {
        if let song = music.current {
            HStack(spacing: 10) {
                Button(action: open) {
                    HStack(spacing: 8) {
                        Image(systemName: "headphones").font(.system(size: 13, weight: .semibold)).foregroundColor(theme.accent)
                        Text(song.title).font(.system(size: 13, weight: .medium, design: .rounded)).foregroundColor(theme.text).lineLimit(1)
                    }
                }.buttonStyle(.plain)
                Spacer(minLength: 4)
                Button { beforePlay(); music.toggle() } label: {
                    Image(systemName: music.playing ? "pause.fill" : "play.fill").font(.system(size: 13, weight: .semibold)).foregroundColor(theme.accent)
                }.buttonStyle(.plain)
                Button { music.stop() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundColor(theme.secondary)
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .glass(16)
            .padding(.horizontal, 12)
            .accessibilityIdentifier("eb-music-mini")
        }
    }
}
