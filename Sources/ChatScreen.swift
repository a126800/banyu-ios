import SwiftUI

@MainActor
struct RoleScreen: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var chat: ChatStore
    @ObservedObject var voice: Voice
    private var selected: Companion { chat.companion }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("ROLE PROFILE").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(2)
                            .foregroundColor(theme.accent)
                        Spacer()
                        Menu {
                            ForEach(chat.roles) { role in
                                Button { chat.choose(role, voice: voice) } label: {
                                    Label(chat.name(role), systemImage: role == selected ? "checkmark" : role.symbol)
                                }
                                .accessibilityIdentifier("select-companion-" + role.id)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(chat.name(selected))
                                Image(systemName: "chevron.up.chevron.down")
                            }.padding(.horizontal, 10).padding(.vertical, 8)
                        }
                        .accessibilityLabel("选择角色")
                        .accessibilityValue(selected.id)
                        .accessibilityIdentifier("role-selector")
                        .glass(16)
                    }
                    AvatarStage(companion: chat.appearance(for: selected), modelID: chat.avatarModelID(for: selected), bottomInset: 40)
                        .id(selected).frame(height: 330)
                        .accessibilityIdentifier("role-preview-" + selected.id)
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .flowingBorder(26, lineWidth: 1)
                        .shadow(color: theme.glow.opacity(0.25), radius: 18)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(chat.name(selected)).font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(theme.titleGradient)
                        Text(chat.persona(for: selected).subtitle).font(.subheadline).foregroundColor(theme.secondary)
                        Text(chat.persona(for: selected).profile).font(.body).lineSpacing(4)
                    }
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading).glass(22)
                    VStack(spacing: 0) {
                        NavigationLink(destination: PersonaLibraryView(chat: chat, role: selected)) {
                            row("theatermasks", "人设 · " + (chat.activePreset(for: selected)?.title ?? "选择性格"))
                        }
                        divider
                        NavigationLink(destination: MemoryManager(chat: chat, role: selected)) { row("brain.head.profile", "记忆管理") }
                    }
                    .glass(22)
                    if selected.embeddedRole != nil {
                        Text("立绘来自《Empty Box：空盒子》角色卡，可在陪伴聊天页的角色卡中更换或导入。")
                            .font(.footnote).foregroundColor(theme.secondary)
                    } else if chat.appearance(for: selected) != .deepseekChan {
                        Text("当前为原创替代立绘，并非 NariYume 网站原版模型。").font(.footnote).foregroundColor(theme.secondary)
                    }
                    if chat.appearance(for: selected) == .deepseekChan && selected.embeddedRole == nil {
                        Text("原画及拆分：神宫凉子\nLive2D 建模：霓虹猫_NeonNeko")
                            .font(.footnote).foregroundColor(theme.secondary)
                    }
                }.padding(16)
            }
            .background(theme.background.ignoresSafeArea())
            .tint(theme.accent)
            .safeAreaInset(edge: .bottom) {
                Button {
                    Haptics.tap(.medium)
                    chat.choose(selected, voice: voice)
                    dismiss()
                } label: {
                    Text("和 \(chat.name(selected)) 聊天").font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundColor(.white).frame(maxWidth: .infinity, minHeight: 52)
                        .background(theme.accentGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shimmer()
                        .shadow(color: theme.glow.opacity(0.45), radius: 14, x: 0, y: 4)
                }.buttonStyle(PressableStyle()).accessibilityIdentifier("confirm-companion").padding(16)
                    .frame(maxWidth: .infinity).background(.ultraThinMaterial)
            }
            .navigationTitle("角色详情").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }.navigationViewStyle(.stack).preferredColorScheme(theme.colorScheme)
    }

    private func row(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundColor(theme.accent)
                .frame(width: 30, height: 30).background(theme.softAccent, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(title).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(theme.text)
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(theme.secondary)
        }
        .padding(.horizontal, 14).frame(minHeight: 52).contentShape(Rectangle())
    }

    private var divider: some View {
        Rectangle().fill(theme.hairline.opacity(0.6)).frame(height: 0.5).padding(.leading, 56)
    }
}

@MainActor
struct CallScreen: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var chat: ChatStore
    @ObservedObject var voice: Voice
    @State private var automatic = true
    @State private var active = false
    @State private var starting = false
    @State private var showSettings = false
    @State private var replaying = false
    @State private var replayTask: Task<Void, Never>?
    @State private var startedAt = Date()

    var body: some View {
        let role = chat.companion
        GeometryReader { layout in
            ZStack {
                LipSync(voice.lips) { level, _ in
                    StageBackdrop(companion: role, state: callState, level: level, animated: true,
                                  floorFromBottom: 250 + layout.safeAreaInsets.bottom + 14)
                }
                    .ignoresSafeArea()
                LipSync(voice.lips) { level, form in
                AvatarStage(companion: chat.appearance(for: role), modelID: chat.avatarModelID(for: role), mouthLevel: level, mouthForm: form,
                            expression: chat.expression, topInset: 112, bottomInset: 250,
                            state: callState, showsBackdrop: false,
                            onInteraction: { zone in chat.touch(zone: zone, voice: voice) })
                }
                VStack(spacing: 12) {
                    callHeader(role)
                    Spacer(minLength: 0)
                    captionCard(role)
                    controls
                }
                .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 12)
            }
        }
        .foregroundColor(theme.text).background(theme.background.ignoresSafeArea()).tint(theme.accent)
            .preferredColorScheme(theme.colorScheme)
            .onAppear { active = true; startedAt = Date(); chat.warmUp(); resumeListening() }
            .onChange(of: voice.playing) { playing in if !playing { resumeListening() } }
            .onChange(of: chat.pending) { pending in if !pending { resumeListening() } }
            .onChange(of: replaying) { busy in if !busy { resumeListening() } }
            .sheet(isPresented: $showSettings, onDismiss: settingsClosed) { SettingsScreen(chat: chat, voice: voice).modifier(CompanionThemeScope()) }
            .onChange(of: showSettings) { visible in if visible { voice.cancelRecording(); voice.stopPlayback(); chat.cancel() } }
            .onDisappear { active = false; replayTask?.cancel(); voice.cancelRecording(); voice.stopPlayback(); chat.cancel() }
    }

    private var callState: String {
        voice.recording ? "listening" : voice.playing ? "speaking" : chat.pending ? "thinking" : "idle"
    }

    private func callHeader(_ role: Companion) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                PulseDot(color: AvatarMood.color(callState, theme: theme), period: callState == "idle" ? 2.2 : 1.1)
                Text("VOICE LINK · 语音通话").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.2)
                    .foregroundColor(theme.secondary)
            }
            Text(chat.name(role)).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(theme.titleGradient)
            TimelineView(.periodic(from: startedAt, by: 1)) { timeline in
                Text(Self.clock(timeline.date.timeIntervalSince(startedAt)))
                    .font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundColor(theme.secondary)
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 10)
        .glass(24)
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func captionCard(_ role: Companion) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                LipSync(voice.lips) { level, _ in
                    WaveformBars(level: voice.recording ? 0.6 : level, active: voice.recording || voice.playing,
                                 color: AvatarMood.color(callState, theme: theme), count: 6, height: 16)
                }
                Text(status).font(.system(size: 15, weight: .semibold, design: .rounded)).multilineTextAlignment(.center)
            }
            if !voice.transcript.isEmpty {
                Text(voice.transcript).font(.subheadline).foregroundColor(theme.secondary).lineLimit(2).multilineTextAlignment(.center)
            }
            // Voice call: she is heard, not subtitled. Only the replay button stays.
            if let reply = chat.conversation(for: role).messages.last(where: { $0.role == .assistant && !$0.text.isEmpty }) {
                Button(replaying ? "语音生成中…" : "重播上一句") { replay(reply.text) }
                    .font(.footnote.weight(.semibold))
                    .disabled(chat.pending || starting || voice.recording || voice.finalizing || replaying)
            }
            HStack(spacing: 12) {
                Toggle("自动接话", isOn: $automatic).toggleStyle(SwitchToggleStyle(tint: theme.accent))
                    .font(.footnote.weight(.medium)).fixedSize()
                    .onChange(of: automatic) { enabled in
                        if enabled { resumeListening() }
                        else { voice.cancelRecording() }
                    }
                if chat.error != nil || voice.problem != nil || !chat.voiceReady {
                    Button("检查语音设置") { showSettings = true }.font(.footnote.weight(.semibold))
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity)
        .glass(24)
    }

    private var controls: some View {
        HStack(spacing: 26) {
            callButton(voice.playing ? "speaker.slash.fill" : "speaker.wave.2.fill", title: "停止语音",
                       tint: theme.text, fill: theme.softAccent) { automatic = false; voice.stopPlayback() }
                .disabled(!voice.playing).opacity(voice.playing ? 1 : 0.4)
            Button {
                Haptics.tap(.medium)
                if voice.recording { voice.finishRecording() }
                else { beginListening() }
            } label: {
                MicOrb(recording: voice.recording, busy: chat.pending || voice.finalizing || starting)
            }
            .buttonStyle(PressableStyle())
            .disabled(chat.pending || voice.finalizing || starting || replaying)
            .accessibilityLabel(voice.recording ? "结束并发送" : "开始讲话")
            callButton("phone.down.fill", title: "挂断", tint: .white, fill: theme.danger) { dismiss() }
        }
    }

    private func callButton(_ symbol: String, title: String, tint: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundColor(tint)
                .frame(width: 58, height: 58)
                .background(Circle().fill(fill))
                .overlay(Circle().stroke(Color.white.opacity(0.15), lineWidth: 0.8))
                .shadow(color: fill.opacity(0.45), radius: 10)
        }
        .buttonStyle(PressableStyle()).accessibilityLabel(title)
    }

    private var status: String {
        if let error = voice.problem ?? chat.error { return error }
        if voice.recording { return "正在听你说" }
        if voice.playing { return "\(chat.name(chat.companion)) 正在说话" }
        if voice.finalizing { return "正在转写" }
        if chat.pending { return chat.activity }
        if starting { return "正在打开麦克风" }
        if !chat.voiceReady { return "请先在设置中保存\(chat.voiceProvider.title) API Key" }
        return automatic ? "等待你开口" : "点麦克风开始，说完再点一次发送"
    }

    private func resumeListening() {
        guard active, automatic, !showSettings, !starting, !replaying, !chat.pending,
              !voice.playing, !voice.recording, !voice.finalizing, chat.error == nil, voice.problem == nil,
              chat.voiceReady else { return }
        beginListening()
    }

    private func settingsClosed() {
        chat.error = nil
        voice.problem = nil
        resumeListening()
    }

    private func beginListening() {
        guard active, !starting else { return }
        guard chat.voiceReady else {
            chat.error = "请先保存\(chat.voiceProvider.title) API Key；DeepSeek 或中转站文字密钥不会自动用于语音。"; return
        }
        starting = true
        chat.error = nil
        voice.problem = nil
        Task {
            defer { starting = false }
            guard active, !showSettings else { return }
            do {
                try await voice.startRecording(automaticallyFinish: automatic) {
                    guard active, !showSettings else { return }
                    chat.send($0, voice: voice, readAloud: true)
                }
            } catch { voice.problem = error.localizedDescription }
        }
    }

    private func replay(_ text: String) {
        let role = chat.companion
        replaying = true
        chat.error = nil; voice.problem = nil
        replayTask = Task {
            defer { replaying = false }
            do {
                guard chat.companion == role else { return }
                try await chat.speak(text, voice: voice)
            } catch { if !Task.isCancelled { voice.problem = error.localizedDescription } }
        }
    }
}
