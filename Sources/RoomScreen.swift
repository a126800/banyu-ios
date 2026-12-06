import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@MainActor
struct ChatScreen: View {
    @ObservedObject var chat: ChatStore
    @ObservedObject var voice: Voice
    @Environment(\.companionTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appearanceTheme") private var storedTheme = AppTheme.night.rawValue
    /// Read so the room redraws with the new style right after 流畅模式 is switched.
    @AppStorage(Perf.smoothKey) private var smoothMode = true
    @FocusState private var typing: Bool
    @State private var draft = ""
    @State private var sheet: Panel?
    @State private var emptyBox = false
    @State private var emptyBoxRole: EBRole?
    @State private var pendingChatRole: EBRole?
    @State private var showTriad = false
    @State private var pendingTriad = false
    @State private var chatting = false
    @State private var showMemories = false
    @State private var reaction: AvatarReaction?
    @State private var attachments: [MessageImage] = []
    @State private var selectedSticker: StickerLibrary.Item?
    @State private var importingPhotos = false
    @State private var imagePreview: MessageImage?
    @State private var lastActivity = Date()
    @State private var bubble = ""
    @State private var bubbleID = UUID()
    @State private var bubbleSticker: StickerLibrary.Item?
    @AppStorage("stickerHintDismissed") private var stickerHintDismissed = false
    @State private var makingStickers = false
    @State private var voiceMode = false
    @State private var voiceStarting = false
    @ObservedObject private var stickers = StickerStore.shared
    private enum Panel: String, Identifiable {
        case roles, call, settings, companion, photoPicker, stickers, album, albumPicker
        var id: String { rawValue }
    }

    private var roomLayout: some View {
        GeometryReader { layout in
            let compact = typing || layout.size.height < 470
            let bottomInset: Double = chatting ? 88 : 161
            ZStack(alignment: .bottom) {
                Group {
                    if smoothMode {
                        // A static room must not subscribe to every microphone/mouth sample.
                        StageBackdrop(companion: chat.companion, state: avatarState, level: 0, animated: false,
                                      closeUp: chatting, floorFromBottom: CGFloat(bottomInset) + layout.safeAreaInsets.bottom + 14)
                    } else {
                        LipSync(voice.lips) { level, _ in
                            StageBackdrop(companion: chat.companion, state: avatarState, level: level, animated: stageAnimated && !chat.splashing,
                                          closeUp: chatting, floorFromBottom: CGFloat(bottomInset) + layout.safeAreaInsets.bottom + 14)
                        }
                    }
                }.ignoresSafeArea()
                LipSync(voice.lips) { level, form in
                AvatarStage(companion: chat.appearance(for: chat.companion), modelID: chat.avatarModelID(for: chat.companion), mouthLevel: level, mouthForm: form,
                            expression: chat.expression,
                            animated: stageAnimated, closeUp: chatting,
                            topInset: chatting ? 58 : 73, bottomInset: bottomInset, reaction: reaction,
                            state: avatarState, showsBackdrop: false,
                            onInteraction: { zone in chat.touch(zone: zone, voice: voice) })
                }
                    // The stage keeps its full-screen size when the keyboard opens, so she never shrinks;
                    // the keyboard simply covers her lower body. Hit testing is off so taps belong to the composer.
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    .id(chat.companion).opacity(1).allowsHitTesting(!compact)
                VStack(spacing: 0) {
                    header.padding(.horizontal, 16).padding(.top, 8)
                    SafeModeBanner().padding(.horizontal, 16).padding(.top, 8)
                    if !compact {
                        roomCaption.padding(.horizontal, 20).padding(.top, 10)
                    }
                    Spacer(minLength: 0).allowsHitTesting(false)
                    if chatting {
                        // While typing, keep the message list short so her face stays visible above it.
                        conversation.frame(height: compact ? max(140, min(260, layout.size.height * 0.36))
                                                           : max(170, layout.size.height * 0.31))
                            .background(LinearGradient(colors: [theme.background.opacity(0), theme.background.opacity(0.28), theme.background.opacity(0.5)],
                                                       startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
                        errorBanner
                        if !stickers.builtinReady && !stickerHintDismissed && !compact { stickerHint }
                        composer.padding(.horizontal, 12).padding(.bottom, 10)
                    } else {
                        if !voiceMode {
                            if chat.companion.embeddedRole != nil {
                                // Reserve the lower room slot; never overlay a character's face.
                                speechBubble
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16).padding(.bottom, 16)
                            } else {
                                greeting.padding(.horizontal, 24).padding(.bottom, 20)
                            }
                        }
                        errorBanner
                        Group {
                            if voiceMode { voiceDock } else { roomDock }
                        }
                        .padding(.horizontal, 16).padding(.bottom, 12)
                    }
                }
                if makingStickers {
                    StickerAutoMaker(name: chat.name(chat.companion)) {
                        withAnimation { makingStickers = false }
                        Task {
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            if !emptyBox, !showTriad, scenePhase == .active, sheet == nil { chat.greetIfNeeded(voice: voice) }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .padding(.bottom, 120)
                }
                if !compact {
                    if chat.companion.embeddedRole == nil {
                        speechBubble
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(.top, 118).padding(.leading, 16).padding(.trailing, 84)
                    }
                    sideRail
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, chatting ? 128 : 196).padding(.trailing, 14)
                }
            }.frame(maxWidth: 660).frame(maxWidth: .infinity)
        }
        .foregroundColor(theme.text).background(theme.background.ignoresSafeArea()).tint(theme.accent)
    }

    // Bound generic metadata work at the presentation seam on iOS 16.
    private var roomPresentations: AnyView {
        // Keep one stable presentation host. Embedded chat is ordinary screen navigation,
        // never a second modal competing with the role/settings sheet on iOS 16.
        AnyView(ZStack {
            if showTriad {
                TriadScreen(chat: chat, voice: voice, onExit: { showTriad = false }, onVoiceSettings: { sheet = .settings })
                    .modifier(CompanionThemeScope())
            } else if emptyBox, let role = emptyBoxRole {
                EmptyBoxScreen(chat: chat, voice: voice, focusRole: role, returnToRoom: closeEmbeddedChat)
                    .modifier(CompanionThemeScope())
            } else {
                roomLayout
            }
        }
        .sheet(item: $sheet, onDismiss: roomPanelDismissed) { panel in
            Group {
                switch panel {
                case .roles: RoleScreen(chat: chat, voice: voice)
                case .call: CallScreen(chat: chat, voice: voice)
                case .settings: SettingsScreen(chat: chat, voice: voice)
                case .companion:
                    if let role = chat.companion.embeddedRole {
                        RoomCompanionMenu(roleName: chat.name(chat.companion), showsContinue: true, onContinue: { pendingChatRole = role; sheet = nil }, onTriad: { pendingTriad = true; sheet = nil })
                    } else { RoomCompanionMenu(roleName: chat.name(chat.companion), showsContinue: false, onContinue: {}, onTriad: { pendingTriad = true; sheet = nil }) }
                case .photoPicker, .albumPicker:
                    ChatPhotoPicker(limit: panel == .photoPicker ? max(1, 6 - attachments.count) : 6) { items in
                        let role = chat.companion
                        sheet = nil
                        Task { await addPhotos(items, toAlbum: panel == .albumPicker, role: role) }
                    }
                case .stickers: stickerPicker
                case .album: albumPanel
                }
            }.modifier(CompanionThemeScope())
        }
        .sheet(isPresented: $showMemories) {
            NavigationView { MemoryManager(chat: chat, role: chat.companion)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showMemories = false } } }
            }.navigationViewStyle(.stack).modifier(CompanionThemeScope())
        }
        )
    }

    private var observedRoom: AnyView {
        AnyView(roomPresentations
        .onChange(of: scenePhase) { phase in
            if phase == .background { voiceMode = false; chat.cancel(); voice.stopPlayback(); voice.cancelRecording(); chat.flushPendingWrites() }
            if phase == .active {
                LaunchGuard.mark("回到前台")
                lastActivity = Date()
                guard !LaunchGuard.safeMode, !showTriad else { return }
                chat.warmUp()
                Task {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if !emptyBox, !showTriad, scenePhase == .active, sheet == nil { chat.greetIfNeeded(voice: voice) }
                }
            }
        }
        .onChange(of: chat.greetingToken) { _ in if !showTriad { react("wave") } }
        .onChange(of: voice.playing) { playing in if !playing && !pendingTriad && !showTriad { resumeVoice() } }
        .onChange(of: chat.pending) { pending in if !pending && !pendingTriad && !showTriad { resumeVoice() } }
        .onChange(of: sheet) { panel in if panel != nil { voice.cancelRecording() } else if !pendingTriad && !showTriad { resumeVoice() } }
        .onChange(of: typing) { focused in if focused { chat.warmUp() } }
        .onChange(of: chat.conversation(for: chat.companion).messages.last?.id) { _ in showLatestBubble() }
        .onChange(of: draft) { _ in lastActivity = Date() }
        .onChange(of: chat.companion) { role in
            clearDraftMedia(); lastActivity = Date()
            bubble = ""; bubbleSticker = nil
            showLatestBubble()
            // Switching to one of the merged Empty Box characters while the inline chat is open would
            // show their (unused) empty ChatStore thread; send them to their own chat screen instead.
            if let embedded = role.embeddedRole, chatting || pendingChatRole != nil {
                chatting = false
                // Selection changes while a sheet/menu is still on screen. Wait for its
                // real dismissal callback rather than racing UIKit with a timer/onChange.
                if sheet != nil { pendingChatRole = embedded }
                else { openEmbeddedChat(embedded) }
            } else if role.embeddedRole == nil {
                pendingChatRole = nil
            }
        }
        .sheet(item: $imagePreview) { photo in
            NavigationView {
                VStack {
                    if let data = MediaLibrary.data(for: photo), let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit().padding()
                    } else { Text("图片在本机不可用") }
                }.navigationTitle("图片").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { imagePreview = nil } } }
            }.navigationViewStyle(.stack)
        }
        )
    }

    var body: some View {
        AnyView(observedRoom
        .task(id: chat.settings.proactive != false) {
            guard chat.settings.proactive != false else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                if !emptyBox, !showTriad, !LaunchGuard.safeMode, scenePhase == .active, !typing, sheet == nil, imagePreview == nil, !showMemories,
                   !importingPhotos, attachments.isEmpty, selectedSticker == nil, draft.isEmpty,
                   Date().timeIntervalSince(lastActivity) >= 75 {
                    chat.nudge(voice: voice)
                }
            }
        }
        .onAppear {
            LaunchGuard.mark("房间界面出现")
            LaunchGuard.interfaceReady()
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--chat-capture") { chatting = true }
            if ProcessInfo.processInfo.arguments.contains("--theme-ui-smoke") { showLatestBubble(); return }
            #endif
            // Safe mode: nothing starts on its own (no greeting, no sticker shoot, no prefetch).
            if LaunchGuard.safeMode { LaunchGuard.mark("安全模式：跳过自动打招呼、表情包拍摄和 Live2D"); return }
            chat.warmUp()
            // Opening animation on screen: start once it is gone.
            if !chat.splashing { startRoom() }
        }
        .onChange(of: chat.splashing) { showing in
            if !showing, !LaunchGuard.safeMode { startRoom() }
        }
        )
    }

    /// First things she does in the room: shoot the sticker pack once, or wave and say hi.
    private func startRoom() {
        do {
            // The built-in sticker studio is a second Live2D renderer, not a room startup dependency.
            if chat.companion.embeddedRole != nil || Perf.smooth {
                showLatestBubble()
                return
            }
            if !stickers.builtinReady {
                // First run: take her sticker photos once (the stage pauses for ~15 s), then she says hi.
                Task {
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    if !showTriad, scenePhase == .active, sheet == nil, !stickers.builtinReady { withAnimation { makingStickers = true } }
                    else if !emptyBox, !showTriad, scenePhase == .active, sheet == nil { chat.greetIfNeeded(voice: voice) }
                }
                return
            }
            Task {
                // Let the model rise in and wave first, then she says hi.
                try? await Task.sleep(nanoseconds: chat.splashing ? 2_400_000_000 : 1_200_000_000)
                if !emptyBox, !showTriad, scenePhase == .active, sheet == nil { chat.greetIfNeeded(voice: voice) }
            }
        }
    }

    // MARK: - State

    private var stageAnimated: Bool { !LaunchGuard.safeMode && sheet == nil && !showMemories && scenePhase == .active && !makingStickers }

    private var avatarState: String {
        if voice.recording { return "listening" }
        if voice.playing { return "speaking" }
        if chat.pending { return "thinking" }
        if typing { return "typing" }
        return "idle"
    }

    // MARK: - Speech bubble (room mode)

    /// Text of her latest turn: the streamed reply while it is being written, then the saved bubbles.
    private var bubbleText: String { chat.replyPreview.isEmpty ? bubble : chat.replyPreview }

    /// Voice conversation and touch reactions are heard, not read: no caption over her face.
    private var captionsMuted: Bool { voiceMode || chat.quietTurn }

    @ViewBuilder private var speechBubble: some View {
        if !chatting, !captionsMuted, !bubbleText.isEmpty {
            Button { changeChat(true) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        PulseDot(color: AvatarMood.color(avatarState, theme: theme), period: 1.1)
                        Text(chat.name(chat.companion)).font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundColor(theme.secondary)
                        if voice.playing {
                            LipSync(voice.lips) { level, _ in WaveformBars(level: level, active: true, color: theme.accent, count: 4, height: 10) }
                        }
                    }
                    if !bubbleText.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(bubbleText)
                            .font(.system(size: 15, weight: .medium, design: .rounded)).lineSpacing(4)
                            .foregroundColor(theme.text)
                            .multilineTextAlignment(.leading).lineLimit(chat.companion.embeddedRole == nil ? 6 : 3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let bubbleSticker, chat.replyPreview.isEmpty {
                        StickerImage(item: bubbleSticker, size: 96)
                    }
                }
                .padding(.horizontal, 15).padding(.vertical, 12)
                .frame(maxWidth: chat.companion.embeddedRole == nil ? 260 : .infinity, alignment: .leading)
                .clearBubble(mine: false, glow: voice.playing)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("\(chat.name(chat.companion)) 说：\(bubbleText)")
            .accessibilityIdentifier("room-subtitle")
            .transition(.asymmetric(insertion: .scale(scale: 0.8, anchor: .bottomLeading).combined(with: .opacity),
                                    removal: .opacity))
            .task(id: bubbleID) {
                do {
                    try await Task.sleep(nanoseconds: 9_000_000_000)
                    while voice.playing || chat.pending {
                        try await Task.sleep(nanoseconds: 500_000_000)
                    }
                    try await Task.sleep(nanoseconds: 2_500_000_000)
                    try Task.checkCancellation()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { bubble = "" }
                } catch is CancellationError {
                    // Switching roles or opening chat cancels this lifetime. Never spin on cancelled sleeps.
                    return
                } catch { return }
            }
        }
    }

    private var stickerHint: some View {
        HStack(spacing: 10) {
            Button { typing = false; sheet = .stickers } label: {
                HStack(spacing: 8) {
                    Image(systemName: "face.smiling.inverse").foregroundColor(theme.accent)
                    Text("\(chat.name(chat.companion))的表情包还没拍，点这里生成").font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundColor(theme.text)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundColor(theme.secondary)
                }
            }
            .buttonStyle(PressableStyle())
            Spacer(minLength: 0)
            Button { stickerHintDismissed = true } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(theme.secondary).frame(width: 32, height: 32)
            }
            .accessibilityLabel("不再提示")
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
        .glass(16)
        .padding(.horizontal, 14).padding(.bottom, 6)
    }

    private func showLatestBubble() {
        let messages = chat.conversation(for: chat.companion).messages
        // Never queue a voice-only line, or it would pop up later when captions come back.
        if captionsMuted { bubble = ""; bubbleSticker = nil; return }
        guard let last = messages.last, last.role == .assistant else { return }
        var turn: [String] = []
        var sticker: StickerLibrary.Item?
        for message in messages.reversed() {
            guard message.role == .assistant, turn.count < 3 else { break }
            if !message.text.isEmpty { turn.insert(message.text, at: 0) }
            if sticker == nil { sticker = StickerLibrary.item(message.stickerID) }
        }
        let text = turn.joined(separator: "\n")
        guard !text.isEmpty || sticker != nil else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.72)) {
            bubble = text.isEmpty ? " " : text
            bubbleSticker = sticker
            bubbleID = UUID()
        }
    }


    private var greetingLine: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<11: return "早安，今天也一起加油吧。"
        case 11..<14: return "午安～记得好好吃饭哦。"
        case 14..<18: return "下午好，想和我聊点什么？"
        case 18..<23: return "晚上好，今天辛苦啦。"
        default: return "这么晚还没睡呀？我陪你。"
        }
    }

    // MARK: - Header & HUD

    private var header: some View {
        HStack(spacing: 10) {
            Button { sheet = .roles } label: {
                HStack(spacing: 10) {
                    AvatarOrb(symbol: chat.companion.symbol, state: avatarState)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(chat.name(chat.companion)).font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundColor(theme.secondary)
                        }
                        statusLine
                    }
                }
                .padding(.leading, 4).padding(.trailing, 16).padding(.vertical, 4)
                .frame(minHeight: 44)
                .glass(26)
            }.buttonStyle(PressableStyle()).accessibilityLabel("切换角色").accessibilityValue(chat.companion.id).accessibilityIdentifier("choose-role")
            Spacer(minLength: 4)
            roundButton("person.2.fill", label: "陪伴", id: "open-emptybox") { sheet = .companion }.glass(22)
            roundButton("gearshape", label: "设置", id: "open-settings") { sheet = .settings }
                .glass(22)
        }
    }

    private var statusLine: some View {
        HStack(spacing: 5) {
            PulseDot(color: AvatarMood.color(avatarState, theme: theme), period: avatarState == "idle" ? 2.2 : 1.1)
            Text(AvatarMood.label(avatarState))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(theme.secondary)
            if avatarState == "speaking" || avatarState == "listening" {
                LipSync(voice.lips) { level, _ in WaveformBars(level: avatarState == "listening" ? 0.55 : level, active: true,
                             color: AvatarMood.color(avatarState, theme: theme), count: 4, height: 10) }
            }
        }
    }

    private var roomCaption: some View {
        HStack(spacing: 8) {
            if chatting {
                Button { changeChat(false) } label: {
                    Label("返回房间", systemImage: "chevron.left").font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 12).frame(minHeight: 32).glass(16)
                }
                .buttonStyle(PressableStyle()).frame(minHeight: 44).accessibilityIdentifier("return-room")
                Spacer()
                let current = chat.conversation(for: chat.companion)
                hudChip("heart.fill", "\(current.relationship) · 记忆 \(current.memories.count)")
            } else {
                if chat.settings.dshEnabled == true {
                    hudChip("desktopcomputer", "DSH 模式 · 电脑桥接")
                } else {
                    hudChip(theme.symbol, theme == .day ? "LINK · 白昼模式" : "LINK · 夜航模式")
                }
                Spacer(minLength: 4)
                Text(theme.title)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(theme.accent)
                    .accessibilityIdentifier("current-theme-name")
            }
        }.foregroundColor(theme.secondary).allowsHitTesting(chatting)
    }

    private func hudChip(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundColor(theme.accent)
            Text(text).font(.system(size: 11, weight: .medium, design: .monospaced))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .glass(14)
    }

    private var greeting: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("— \(chat.name(chat.companion)) 已上线 —")
                .font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(1.5)
                .foregroundColor(theme.accent)
            Text("你来啦。\n" + greetingLine)
                .font(.system(size: 22, weight: .semibold, design: .rounded)).lineSpacing(6)
                .foregroundStyle(theme.titleGradient)
                .shimmer()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(false)
    }

    private var sideRail: some View {
        VStack(spacing: 4) {
            roundButton(theme.opposite.symbol, label: "切换到" + theme.opposite.title, id: "quick-theme-toggle") {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { storedTheme = theme.opposite.rawValue }
            }
            railDivider
            roundButton("hand.wave", label: "向她挥手", id: "avatar-wave") { react("wave") }
            if !chatting {
                roundButton("hand.point.up.left", label: "请她指给我看", id: "avatar-point") { react("point") }
            }
            roundButton("heart", label: "让她开心", id: "avatar-happy") { react("happy") }
            if !chatting {
                roundButton("sparkles", label: "让她害羞", id: "avatar-shy") { react("shy") }
            }
            railDivider
            roundButton("brain.head.profile", label: "记忆管理", id: "room-memory") { showMemories = true }
        }
        .padding(5)
        .glass(27)
    }

    private var railDivider: some View {
        Capsule().fill(theme.hairline.opacity(0.7)).frame(width: 18, height: 1).padding(.vertical, 2)
    }

    private var roomDock: some View {
        HStack(spacing: 8) {
            dockTab("house.fill", "房间", active: true)
            Button { Haptics.tap(.medium); primaryChatAction() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles").font(.system(size: 15, weight: .semibold))
                    Text("和她聊聊").font(.system(size: 16, weight: .semibold, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(theme.accentGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shimmer()
                .shadow(color: theme.glow.opacity(0.45), radius: 14, x: 0, y: 4)
            }
            .buttonStyle(PressableStyle()).accessibilityIdentifier("open-chat")
            // Voice mode uses ChatStore's own text-model + TTS pipeline, which doesn't apply to the
            // three Empty Box characters (they use EBStore's Japanese-dub pipeline instead, reachable
            // via their own 通话 button inside the Empty Box chat).
            if chat.companion.embeddedRole == nil {
                Button { Haptics.tap(.medium); startVoiceMode() } label: { dockTab("mic.fill", "语音", active: false) }
                    .buttonStyle(PressableStyle()).accessibilityIdentifier("open-voice")
            }
        }
        .padding(8)
        .glass(28)
        .flowingBorder(28, lineWidth: 1)
    }

    // MARK: - Voice conversation (talk to her right here, hands-free)

    private var voiceCaption: String {
        if let problem = voice.problem { return problem }
        if voice.recording { return voice.transcript.isEmpty ? "我在听，说吧～" : voice.transcript }
        if voice.finalizing { return "听清楚了…" }
        if voice.playing { return "\(chat.name(chat.companion))正在说 · 点麦克风可以打断她" }
        if chat.pending { return chat.activity.isEmpty ? "她在想…" : chat.activity }
        if voiceStarting { return "正在打开麦克风…" }
        return "点麦克风开始说话"
    }

    private var voiceDock: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                LipSync(voice.lips) { level, _ in WaveformBars(level: voice.recording ? 0.6 : level, active: voice.recording || voice.playing,
                             color: AvatarMood.color(avatarState, theme: theme), count: 5, height: 14) }
                Text(voiceCaption)
                    .font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                    .multilineTextAlignment(.center).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .animation(nil, value: voiceCaption)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .padding(.horizontal, 12).padding(.top, 10)
            HStack(spacing: 0) {
                voiceSideButton("xmark", "结束", id: "voice-exit") { stopVoiceMode() }
                Spacer(minLength: 0)
                Button { Haptics.tap(.medium); voiceOrbTapped() } label: {
                    MicOrb(recording: voice.recording, busy: chat.pending || voice.finalizing || voiceStarting)
                        .scaleEffect(0.82).frame(width: 112, height: 112)
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(voice.recording ? "说完了，发送" : voice.playing ? "打断她，换我说" : "开始说话")
                .accessibilityIdentifier("voice-orb")
                Spacer(minLength: 0)
                voiceSideButton("phone.fill", "通话", id: "open-call") { stopVoiceMode(); sheet = .call }
            }
            .padding(.horizontal, 14).padding(.bottom, 6)
        }
        .glass(28, glow: voice.recording)
        .flowingBorder(28, active: voice.recording || voice.playing, lineWidth: 1.2)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func voiceSideButton(_ symbol: String, _ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(theme.softAccent))
                Text(title).font(.system(size: 10, weight: .medium, design: .rounded))
            }
            .foregroundColor(theme.accent)
            .frame(width: 66)
        }
        .buttonStyle(PressableStyle()).accessibilityLabel(title).accessibilityIdentifier(id)
    }

    private func startVoiceMode() {
        guard chat.voiceReady else {
            chat.error = "语音对话需要先在设置里保存\(chat.voiceProvider.title) API Key，她才能开口说话。"
            sheet = .settings
            return
        }
        typing = false
        chat.error = nil; voice.problem = nil
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) { voiceMode = true; chatting = false; bubble = "" }
        listen()
    }

    private func stopVoiceMode() {
        voice.cancelRecording()
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) { voiceMode = false }
    }

    private func voiceOrbTapped() {
        voice.problem = nil; chat.error = nil
        if voice.recording { voice.finishRecording(); return }
        if voice.playing || chat.pending {
            // Barge in: stop her and listen right away.
            chat.cancel()
            voice.stopPlayback()
        }
        listen()
    }

    /// After she finishes talking, listen again automatically (hands-free loop).
    private func resumeVoice() {
        guard !emptyBox, voiceMode else { return }
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard chat.error == nil, voice.problem == nil else { return }
            listen()
        }
    }

    private func listen() {
        guard !emptyBox, voiceMode, !voiceStarting, !chat.pending, !voice.playing, !voice.recording, !voice.finalizing,
              sheet == nil, scenePhase == .active else { return }
        voiceStarting = true
        Task {
            defer { voiceStarting = false }
            do {
                try await voice.startRecording(automaticallyFinish: true) { text in
                    guard !emptyBox, voiceMode else { return }
                    lastActivity = Date()
                    chat.send(text, voice: voice, readAloud: true)
                }
            } catch {
                voice.problem = error.localizedDescription
            }
        }
    }

    private func dockTab(_ symbol: String, _ title: String, active: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
            Text(title).font(.system(size: 10, weight: .medium, design: .rounded))
        }
        .foregroundColor(active ? theme.accent : theme.secondary)
        .frame(width: 66, height: 52)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(active ? theme.softAccent : Color.clear))
        .contentShape(Rectangle())
    }

    // MARK: - Conversation

    private var conversation: some View {
        let entries = chat.conversation(for: chat.companion).messages
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(entries) { message in
                        messageRow(message)
                            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                    }
                    if !chat.replyPreview.isEmpty {
                        HStack(alignment: .bottom, spacing: 2) {
                            Text(chat.replyPreview).font(.system(size: 15)).lineSpacing(5)
                            if MotionPolicy.decorative { TypingCaret(color: theme.accent) }
                        }
                        .padding(.horizontal, 15).padding(.vertical, 11).foregroundColor(theme.text)
                        .clearBubble(mine: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else if chat.pending {
                        HStack(spacing: 10) {
                            TypingDots()
                            Text(chat.activity).font(.system(size: 12, weight: .medium, design: .rounded))
                        }
                        .foregroundColor(theme.secondary)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .clearBubble(mine: false, radius: 18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Color.clear.frame(height: 1).id("latest")
                }
                .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 14)
                .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82), value: entries.count)
            }
            .onAppear { proxy.scrollTo("latest", anchor: .bottom) }
            .onChange(of: entries.last?.id) { _ in proxy.scrollTo("latest", anchor: .bottom) }
            .onChange(of: chat.replyPreview) { _ in proxy.scrollTo("latest", anchor: .bottom) }
        }
    }

    @ViewBuilder private func messageRow(_ message: Message) -> some View {
        let mine = message.role == .user
        VStack(alignment: mine ? .trailing : .leading, spacing: 5) {
            if !mine {
                HStack(spacing: 6) {
                    Circle().fill(theme.accentGradient).frame(width: 6, height: 6)
                    Text(message.emotion == "dsh" ? "DSH · 电脑" : chat.name(chat.companion))
                    if voice.playing { LipSync(voice.lips) { level, _ in WaveformBars(level: level, active: true, color: theme.accent, count: 3, height: 9) } }
                }
                .font(.system(size: 11, weight: .medium, design: .rounded)).foregroundColor(theme.secondary).padding(.horizontal, 4)
            }
            if !message.text.isEmpty {
                if mine {
                    Text(message.text).font(.system(size: 15)).lineSpacing(5)
                        .padding(.horizontal, 15).padding(.vertical, 11).textSelection(.enabled)
                        .foregroundColor(theme.text)
                        .clearBubble(mine: true)
                } else {
                    Text(message.text).font(.system(size: 15)).lineSpacing(5)
                        .padding(.horizontal, 15).padding(.vertical, 11).textSelection(.enabled)
                        .foregroundColor(theme.text)
                        .clearBubble(mine: false)
                }
            }
            ForEach(message.images) { photo in
                Button { imagePreview = photo } label: { thumbnail(photo, size: 144) }
                    .buttonStyle(.plain).accessibilityLabel("查看聊天图片")
            }
            if let sticker = StickerLibrary.item(message.stickerID) {
                StickerImage(item: sticker, size: 124)
                    .transition(.scale(scale: 0.6, anchor: mine ? .bottomTrailing : .bottomLeading).combined(with: .opacity))
            }
            if message.audioFile != nil {
                Button {
                    if voice.playing { voice.stopPlayback() }
                    else { do { try chat.replay(message, voice: voice) } catch { voice.problem = error.localizedDescription } }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white).frame(width: 26, height: 26)
                            .background(theme.accentGradient, in: Circle())
                        WaveformBars(level: 0.3, active: false, color: theme.accent, count: 8, height: 12)
                        Text("\(Int((message.audioDuration ?? 0).rounded(.up)))″")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                    }
                    .frame(minHeight: 40).padding(.horizontal, 10)
                    .clearBubble(mine: message.role == .user, radius: 16)
                }
                .buttonStyle(PressableStyle()).disabled(chat.pending || voice.recording || voice.finalizing)
                .accessibilityLabel("语音 \(Int((message.audioDuration ?? 0).rounded(.up))) 秒")
            }
        }
        .padding(mine ? .leading : .trailing, 35)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading).id(message.id)
    }

    @ViewBuilder private var errorBanner: some View {
        if let error = chat.error ?? voice.problem {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(theme.danger)
                Text(error).font(.footnote).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button { chat.error = nil; voice.problem = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .accessibilityLabel("关闭提示")
            }
            .padding(.leading, 14)
            .foregroundColor(theme.text)
            .glass(16)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(theme.danger.opacity(0.45), lineWidth: 1))
            .padding(.horizontal, 14).padding(.bottom, 6)
        }
    }

    private var composer: some View {
        VStack(spacing: 4) {
        if !attachments.isEmpty || selectedSticker != nil || importingPhotos { draftMedia }
        HStack(spacing: 2) {
            Menu {
                Button { typing = false; sheet = .photoPicker } label: { Label("发送相册图片", systemImage: "photo") }
                    .disabled(attachments.count >= 6 || importingPhotos)
                Button { typing = false; sheet = .stickers } label: { Label("\(chat.name(chat.companion))的表情", systemImage: "face.smiling") }
                Button { typing = false; sheet = .album } label: { Label("角色相册", systemImage: "photo.on.rectangle.angled") }
                if chat.settings.provider == .relay, !(chat.settings.imageModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button { send(generateImage: true) } label: { Label("生成图片", systemImage: "sparkles") }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
                }
            } label: { Image(systemName: "plus.circle").font(.system(size: 19)).frame(width: 44, height: 44) }
                .accessibilityLabel("添加附件").accessibilityIdentifier("chat-attachments")
                .disabled(chat.pending || voice.recording || voice.finalizing)
            Button {
                typing = false
                if voice.recording { voice.finishRecording() }
                else { Task { do { try await voice.startRecording { draft = $0 } } catch { voice.problem = error.localizedDescription } } }
            } label: {
                Image(systemName: voice.recording ? "stop.circle.fill" : "mic").font(.system(size: 18))
                    .foregroundColor(voice.recording ? theme.listening : theme.accent)
                    .frame(width: 44, height: 44)
            }
                .disabled(voice.finalizing || chat.pending).accessibilityLabel(voice.recording ? "结束录音" : "语音输入")
            TextField(chat.settings.dshEnabled == true ? "交给 DSH 的任务…" : "说点什么，她在听…", text: $draft).font(.system(size: 15)).focused($typing)
                .foregroundColor(theme.text)
                .submitLabel(.send).onSubmit { send() }.accessibilityIdentifier("chat-input")
            if voice.playing {
                Button { voice.stopPlayback() } label: { Image(systemName: "speaker.slash").frame(width: 44, height: 44) }.accessibilityLabel("停止播放")
            } else if chat.pending {
                Button { chat.cancel() } label: { Image(systemName: "stop.circle").font(.system(size: 19)).frame(width: 44, height: 44) }.accessibilityLabel("停止回复")
            } else {
                Button { Haptics.tap(); send() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .background(theme.accentGradient, in: Circle())
                        .shadow(color: theme.glow.opacity(hasDraft ? 0.55 : 0), radius: 8)
                        .opacity(hasDraft ? 1 : 0.45)
                        .frame(width: 44, height: 44)
                }.buttonStyle(PressableStyle()).accessibilityLabel("发送").disabled(!hasDraft || importingPhotos || voice.recording || voice.finalizing)
            }
        }
        }.buttonStyle(.plain).foregroundColor(theme.accent).padding(5)
            .glass(26)
            .flowingBorder(26, active: typing || voice.recording, lineWidth: 1.2)
    }

    private func roundButton(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                .foregroundStyle(theme.accent)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }.buttonStyle(PressableStyle()).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private func react(_ kind: String) {
        reaction = AvatarReaction(kind: kind)
    }

    private func changeChat(_ open: Bool) {
        if open, let role = chat.companion.embeddedRole { openEmbeddedChat(role); return }
        if !open { typing = false; voice.cancelRecording() }
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) { chatting = open }
    }

    /// The Room's primary "和她聊聊" action: 大肥鱼/custom personas use the regular inline chat;
    /// the three merged Empty Box characters open their own (now-unified-looking) chat screen,
    /// since their conversation, memory, and voice all live in EBStore, not ChatStore.
    private func primaryChatAction() {
        if let role = chat.companion.embeddedRole { openEmbeddedChat(role) }
        else { changeChat(true) }
    }

    private func openEmbeddedChat(_ role: EBRole) {
        guard !emptyBox else { return }
        if sheet != nil { pendingChatRole = role; return }
        typing = false; voiceMode = false; chatting = false
        chat.cancel(); voice.stopPlayback(); voice.cancelRecording()
        emptyBoxRole = role; emptyBox = true
        LaunchGuard.mark("进入角色聊天：" + role.rawValue)
    }

    private func closeEmbeddedChat() {
        chat.emptyBoxStore(voice: voice).suspend()
        voice.cancelRecording()
        emptyBox = false; emptyBoxRole = nil; pendingChatRole = nil
        lastActivity = Date()
        LaunchGuard.mark("返回角色房间")
    }

    private func roomPanelDismissed() {
        if pendingTriad {
            pendingTriad = false; typing = false; voiceMode = false; chat.cancel(); voice.cancelRecording(); voice.stopPlayback()
            TriadOrientation.request(.landscape)
            showTriad = true; return
        }
        if let role = pendingChatRole {
            pendingChatRole = nil
            guard chat.companion.embeddedRole == role, scenePhase == .active else { return }
            openEmbeddedChat(role)
        } else { resumeVoice() }
    }

    private var hasDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty || selectedSticker != nil
    }

    private func send(generateImage: Bool = false) {
        guard hasDraft, !importingPhotos, !chat.pending, !voice.recording, !voice.finalizing else { return }
        guard chat.send(draft, voice: voice, images: attachments, stickerID: selectedSticker?.id,
                        allowImageGeneration: generateImage) else { return }
        attachments = []; selectedSticker = nil; draft = ""; typing = false; lastActivity = Date()
    }

    private func clearDraftMedia() {
        for photo in attachments { MediaLibrary.remove(photo) }
        attachments = []; selectedSticker = nil
    }

    private func addPhotos(_ items: [PHPickerResult], toAlbum: Bool, role: Companion) async {
        guard !items.isEmpty else { return }
        importingPhotos = true
        defer { importingPhotos = false }
        var photos: [MessageImage] = []
        for result in items {
            do { photos.append(try MediaLibrary.saveImage(try await ChatPhotoPicker.data(result))) }
            catch { chat.error = error.localizedDescription }
        }
        if toAlbum { chat.addAlbumPhotos(photos, for: role); sheet = .album }
        else if chat.companion == role { attachments += photos }
        else { for photo in photos { MediaLibrary.remove(photo) } }
        lastActivity = Date()
    }

    @ViewBuilder private func thumbnail(_ photo: MessageImage, size: CGFloat) -> some View {
        if let data = MediaLibrary.data(for: photo), let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: size, height: size).clipped().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            Image(systemName: "photo").frame(width: size, height: size)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var draftMedia: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                ForEach(attachments) { photo in
                    thumbnail(photo, size: 48).overlay(alignment: .topTrailing) {
                        Button {
                            attachments.removeAll { $0.id == photo.id }; MediaLibrary.remove(photo)
                        } label: { Image(systemName: "xmark.circle.fill").frame(width: 32, height: 32) }
                            .accessibilityLabel("移除图片")
                    }
                }
                if let sticker = selectedSticker {
                    StickerImage(item: sticker, size: 48).overlay(alignment: .topTrailing) {
                        Button { selectedSticker = nil } label: { Image(systemName: "xmark.circle.fill").frame(width: 32, height: 32) }
                            .accessibilityLabel("移除表情")
                    }
                }
                if importingPhotos { ProgressView().frame(width: 48, height: 48) }
            }.padding(4)
        }
    }

    private var stickerPicker: some View {
        NavigationView {
            StickerPanel(chat: chat) { sticker in selectedSticker = sticker; sheet = nil }
                .navigationTitle("表情").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { sheet = nil } } }
        }.navigationViewStyle(.stack)
    }

    private var albumPanel: some View {
        NavigationView {
            ScrollView {
                let photos = chat.album(for: chat.companion)
                if photos.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle.angled").font(.system(size: 32, weight: .medium)).foregroundColor(theme.accent)
                        Text("还没有相册图片，点右上角添加。").font(.system(size: 13)).foregroundColor(theme.secondary)
                    }.padding(.top, 60)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 130), spacing: 10)], spacing: 10) {
                        ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                            EBReveal(delay: Double(index % 9) * 0.03) {
                                thumbnail(photo, size: 110)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.hairline.opacity(0.6), lineWidth: 0.8))
                                    .overlay(alignment: .topTrailing) {
                                        Button { chat.removeAlbumPhoto(photo, for: chat.companion) } label: {
                                            Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundColor(.white)
                                                .background(Circle().fill(Color.black.opacity(0.35)))
                                        }.padding(5).accessibilityLabel("删除图片")
                                    }
                            }
                        }
                    }.padding(16)
                }
            }
            .ebScreenChrome()
            .navigationTitle("")
                .toolbar {
                    ToolbarItem(placement: .principal) { EBHoloTitle(text: "角色相册", size: 16) }
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { sheet = nil } }
                    ToolbarItem(placement: .primaryAction) { Button { sheet = .albumPicker } label: {
                        Image(systemName: "plus").accessibilityLabel("添加相册图片")
                    } }
                }
        }.navigationViewStyle(.stack)
    }
}

private struct ChatPhotoPicker: UIViewControllerRepresentable {
    let limit: Int
    let selected: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = limit
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(selected: selected) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let selected: ([PHPickerResult]) -> Void
        init(selected: @escaping ([PHPickerResult]) -> Void) { self.selected = selected }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) { selected(results) }
    }

    static func data(_ result: PHPickerResult) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let provider = result.itemProvider
            guard let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else {
                continuation.resume(throwing: AppError.message("没有找到可导入的图片格式。")); return
            }
            provider.loadDataRepresentation(forTypeIdentifier: type) { data, error in
                if let data { continuation.resume(returning: data) }
                else { continuation.resume(throwing: error ?? AppError.message("无法读取相册图片。")) }
            }
        }
    }
}

/// Blinking cursor shown at the end of a streaming reply.
private struct TypingCaret: View {
    let color: Color
    var body: some View {
        TimelineView(.periodic(from: Date(), by: 0.5)) { timeline in
            let on = Int(timeline.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            Capsule().fill(color).frame(width: 2, height: 16).opacity(on ? 1 : 0.15)
        }
        .accessibilityHidden(true)
    }
}

/// Small downward tail under the room speech bubble.
private struct BubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.maxY), control: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}
