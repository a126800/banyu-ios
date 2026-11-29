import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct EmptyBoxScreen: View {
    @ObservedObject var chat: ChatStore
    @StateObject private var store: EBStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.companionTheme) private var theme
    let voice: Voice
    /// When set, this screen opens scoped to one Empty Box character — reached the same way as
    /// chatting with 大肥鱼 (pick them as your companion, tap "和她聊聊"), not through a separate
    /// "Empty Box" entry point. The role-switcher pills are hidden and the title becomes their name.
    var focusRole: EBRole? = nil
    /// Jumps straight into the three-character voice call once the store is ready.
    var startInCall: Bool = false
    var returnToRoom: (() -> Void)? = nil
    @State private var companionHub = false
    @State private var call = false
    @State private var showTranscript = false
    @State private var search = ""
    @State private var onlyBookmarks = false
    @State private var expandedSubtitle = false
    @State private var editedMessage: EBMessage?
    @AppStorage("eb-immersive") private var immersive = false
    @State private var settings = false
    @State private var editing: EBRole?
    @FocusState private var typing: Bool
    init(chat: ChatStore, voice: Voice, focusRole: EBRole? = nil, startInCall: Bool = false, returnToRoom: (() -> Void)? = nil) {
        self.chat = chat; self.voice = voice; self.focusRole = focusRole; self.startInCall = startInCall; self.returnToRoom = returnToRoom
        // StateObject owns construction. Eager setup during View.init would stop the shared Voice on redraw.
        _store = StateObject(wrappedValue: Self.makeStore(chat: chat, voice: voice))
    }
    private static func makeStore(chat: ChatStore, voice: Voice) -> EBStore {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--emptybox-flow-smoke") {
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("eb-smoke-" + UUID().uuidString + ".json")
            let fixture = EBStore(player: EBPlayer(voice), model: EBDebugModel(), synth: EBDebugSynth(), file: temporary)
            fixture.select(.zuojian)
            for role in EBRole.allCases {
                var character = fixture.character(role); character.voice.enabled = true; character.voice.kind = .alternative
                character.voice.voiceID = "debug-tone-" + role.rawValue; character.voice.supportsJapaneseSynthesis = true
                fixture.updateCharacter(character)
            }
            return fixture
        }
        #endif
        return chat.emptyBoxStore(voice: voice)
    }
    var body: some View {
        NavigationView {
            // The stage is given a flexible frame and everything else fixed height, so SwiftUI
            // naturally hands it all remaining space — full-bleed, VN-style, instead of the old
            // fixed small box with a long scrolling transcript always competing for height.
            VStack(spacing: 0) {
                header
                if focusRole == nil && !immersive { rolePicker.padding(.horizontal, 14).padding(.top, 8) }
                stage.frame(minHeight: 170, maxHeight: .infinity)
                if !immersive { stageControls }
                if let message = store.subtitle { subtitleCard(message) }
                if store.loadPresent { intrusionActions }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--emptybox-flow-smoke") {
                    HStack {
                        Button("测试闯入") { store.forceIntrusion(settings: chat.settings) }.accessibilityIdentifier("eb-force-test")
                        Text(store.speakingRole?.rawValue ?? "silent").accessibilityIdentifier("eb-active-speaker")
                        EBMouthDebug(state: store.playback)
                    }.font(.caption)
                }
                #endif
                if store.generating {
                    VStack(alignment: .leading, spacing: 6) {
                        if !store.liveChinese.isEmpty { Text(store.liveChinese).font(.system(size: 14)).foregroundColor(theme.text).textSelection(.enabled).accessibilityIdentifier("eb-streaming") }
                        HStack(spacing: 8) {
                            TypingDots()
                            Text(store.entering ? "角色正在走近…" : "正在回复…").font(.system(size: 12)).foregroundColor(theme.secondary)
                            Spacer(minLength: 0)
                            Button { store.suspend() } label: { EBActionLabel(title: "停止", symbol: "stop.fill", prominent: false) }.buttonStyle(PressableStyle())
                        }
                    }.padding(.horizontal, 14).padding(.vertical, 8)
                }
                if let error = store.problem {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundColor(theme.danger)
                        Text(error).font(.system(size: 12)).foregroundColor(theme.danger)
                        Spacer()
                        if store.canRetryReply() { Button { store.retryReply(settings: chat.settings) } label: { EBActionLabel(title: "重试回复", symbol: "arrow.clockwise", prominent: false) }.buttonStyle(PressableStyle()) }
                        Button { store.problem = nil } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(theme.secondary) }
                    }.padding(.horizontal, 14).padding(.vertical, 6)
                }
                if let error = store.storageProblem {
                    HStack(spacing: 8) {
                        Text(error).font(.system(size: 12)).foregroundColor(theme.danger)
                        Button { store.save() } label: { EBActionLabel(title: "重试保存", symbol: "arrow.clockwise", prominent: false) }.buttonStyle(PressableStyle())
                    }.padding(.horizontal, 14)
                }
                if !store.pendingImages.isEmpty { pendingImagesBar }
                quickReplyChips
                EBMusicMini(open: { companionHub = true }, beforePlay: { store.stopVoice(); voice.cancelRecording() })
                composer
            }
            .ebScreenChrome()
            .navigationBarHidden(true)
        }.navigationViewStyle(.stack).disabled(!store.ready).overlay { if !store.ready { ProgressView("正在读取会话…") } }
        .sheet(isPresented: $companionHub) { EBCompanionHub(store: store, chat: chat, voice: voice).modifier(CompanionThemeScope()) }
        .sheet(isPresented: $call) { EBCallScreen(store: store, voice: voice, settings: chat.settings).modifier(CompanionThemeScope()) }
        .sheet(isPresented: $showTranscript) { transcriptSheet }
        .sheet(item: $editedMessage) { message in NameEntrySheet(title: "编辑台词", label: "中文原文", initial: message.chinese, message: "保存后清除此条译文与音频缓存，并使自动摘要失效。", limit: 4000) { store.editMessage(message.id, text: $0) }.modifier(CompanionThemeScope()) }
        .sheet(item: $editing) { role in EBCharacterEditor(store: store, role: role, chat: chat).modifier(CompanionThemeScope()) }
        .sheet(isPresented: $settings) { EBOptionsEditor(store: store, modelSettings: chat.settings, chat: chat, voice: voice).modifier(CompanionThemeScope()) }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: store.loadPresent)
        .onDisappear { store.suspend(); voice.cancelRecording() }
        .onChange(of: phase) { if $0 != .active { store.suspend(); voice.cancelRecording(); EBMusic.shared.pause() } }
        .onChange(of: store.selected) { _ in voice.cancelRecording(); EBMusic.shared.pause() }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in if phase == .active, store.session.draft.isEmpty, !typing, !companionHub, !settings, !call, editing == nil { store.requestCare(settings: chat.settings) } }
        .onChange(of: store.loadPresent) { present in if !present { store.continueOwner() } }
        .onChange(of: store.ready) { value in
            if value, let focusRole, store.selected != focusRole { store.select(focusRole) }
            if value, startInCall { call = true }
            #if DEBUG
            if value, ProcessInfo.processInfo.arguments.contains("--emptybox-ui-smoke") { store.select(.zuojian) }
            #endif
        }
        .onAppear {
            if store.ready, let focusRole, store.selected != focusRole { store.select(focusRole) }
            if store.ready, startInCall { call = true }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--emptybox-ui-smoke") { store.select(.zuojian) }
            #endif
        }
    }

    // MARK: - Header (reference-style: circular glass buttons, centered name + live scene/time)

    private var sceneLabel: String {
        let first = store.session.scene.split(whereSeparator: { "；;。.".contains($0) }).first.map(String.init) ?? store.session.scene
        let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(10))
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { store.suspend(); if let returnToRoom { returnToRoom() } else { dismiss() } } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundColor(theme.text)
                    .frame(width: 38, height: 38).glass(19)
            }.buttonStyle(PressableStyle()).accessibilityLabel("返回").accessibilityIdentifier("eb-return-room")
            Spacer(minLength: 4)
            VStack(spacing: 2) {
                EBHoloTitle(text: focusRole != nil ? store.character(store.selected).displayName : "伴屿 · 空盒子", size: 17)
                if !sceneLabel.isEmpty {
                    TimelineView(.periodic(from: .now, by: 30)) { timeline in
                        Text(sceneLabel + " · " + timeline.date.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 11, weight: .medium, design: .rounded)).foregroundColor(theme.secondary)
                    }
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Button { showTranscript = true } label: {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 15, weight: .medium)).foregroundColor(theme.text)
                        .frame(width: 38, height: 38).glass(19)
                }.buttonStyle(PressableStyle()).accessibilityLabel("会话记录").accessibilityIdentifier("eb-history")
                Button { companionHub = true } label: {
                    Image(systemName: "person.2.fill").font(.system(size: 14, weight: .medium)).foregroundColor(theme.text)
                        .frame(width: 38, height: 38).glass(19)
                }.buttonStyle(PressableStyle()).accessibilityIdentifier("eb-hub").accessibilityLabel("陪伴")
                Button { settings = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 14, weight: .medium)).foregroundColor(theme.text)
                        .frame(width: 38, height: 38).glass(19)
                }.buttonStyle(PressableStyle()).accessibilityIdentifier("eb-menu").accessibilityLabel("设置")
            }
        }.padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 6)
    }

    private var rolePicker: some View {
        EBRoleSwitcher(roles: EBRole.allCases, selected: store.selected, label: { store.character($0).displayName }) { role in
            Haptics.tap(); store.select(role)
        }.accessibilityIdentifier("eb-role-picker")
    }
    private var stage: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                theme.background
                // The character art is a tight, narrow full-body cutout (no backdrop of its own);
                // without something behind it, the space beside a standing figure in a wide frame
                // reads as a bug rather than a room. An imported scene image takes over when set;
                // otherwise this ambient field fills it so the figure looks placed, not stranded.
                // Wrapped in a parallax layer that drifts opposite the character's own tilt lean,
                // so the backdrop reads as sitting behind her instead of pasted to the same plane.
                EBParallaxLayer(depth: -7) {
                    ZStack {
                        EBAuroraField(intensity: 0.75)
                        if let path = store.experience.backgrounds?[store.selected.rawValue], let url = MediaLibrary.file(path) { EBSceneBackground(url: url).opacity(0.8) }
                    }
                }
                // Emotion-reactive floating particles behind her, matching whatever she's currently
                // feeling — the detail that most separates a static illustration from a "living" one.
                EBEmotionAura(emotion: store.subtitle?.emotion ?? "normal", intensity: 0.8)
                if let subtitle = store.subtitle {
                    EBArrivalPulse(trigger: subtitle.id, color: EBEmotionPalette.tint(subtitle.emotion ?? "normal", theme: theme))
                        .frame(maxHeight: .infinity, alignment: .center)
                        .offset(y: -geo.size.height * 0.18)
                }
                HStack(alignment: .bottom, spacing: 0) {
                    portrait(store.selected).frame(width: store.loadPresent ? geo.size.width * 0.53 : geo.size.width)
                    if store.loadPresent { portrait(store.guestRole ?? .load).frame(width: geo.size.width * 0.47).transition(.move(edge: .trailing).combined(with: .opacity)).accessibilityIdentifier("eb-load-stage") }
                }
                .id(store.selected)
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97)), removal: .opacity))
                // A faint "someone just spoke" push-in: the whole stage nudges forward a hair when
                // a line starts, settling back once it's not the newest — a cheap camera cue that
                // reads as life without animating anything per-frame.
                .scaleEffect(reduceMotion ? 1 : (store.speakingRole != nil ? 1.012 : 1), anchor: .bottom)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: store.speakingRole)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: store.selected)
                LinearGradient(colors: [.clear, theme.background.opacity(0.55)], startPoint: .center, endPoint: .bottom).allowsHitTesting(false)
            }.clipped()
        }
        .contentShape(Rectangle())
        .onTapGesture { if focusRole != nil { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { immersive.toggle() } } }
        .accessibilityElement(children: .contain)
        .techCorners(length: 20, active: true)
    }
    private func portrait(_ role: EBRole) -> some View {
        let character = store.character(role)
        return EBAnimatedPortrait(character: character, state: store.playback, speaking: store.speakingRole == role, emotion: store.speakingRole == role ? store.subtitle?.emotion ?? "normal" : "normal")
    }
    private var stageControls: some View {
        HStack(spacing: 10) {
            Button { editing = store.selected } label: { EBActionLabel(title: "角色卡", symbol: "person.text.rectangle", prominent: false) }
                .buttonStyle(PressableStyle()).accessibilityIdentifier("eb-card")
            Spacer(minLength: 0)
            Button { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { immersive.toggle() } } label: {
                EBActionLabel(title: "沉浸", symbol: "arrow.up.left.and.arrow.down.right", prominent: false)
            }.buttonStyle(PressableStyle())
            Button { call = true } label: { EBActionLabel(title: "", symbol: "phone.fill", prominent: true) }
                .buttonStyle(PressableStyle()).accessibilityLabel("三角色通话").accessibilityIdentifier("eb-call")
            if store.activeMessageID != nil {
                Button { store.togglePause() } label: { EBActionLabel(title: "", symbol: store.paused ? "play.fill" : "pause.fill", prominent: false) }
                    .buttonStyle(PressableStyle()).accessibilityLabel(store.paused ? "继续播放" : "暂停配音")
            }
            if store.audioBusy {
                Button { store.stopVoice() } label: { EBActionLabel(title: "", symbol: "stop.fill", prominent: false, destructive: true) }
                    .buttonStyle(PressableStyle()).accessibilityLabel("停止配音")
            }
        }.padding(.horizontal, 14).padding(.vertical, 6)
    }
    private func subtitleCard(_ message: EBMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(message.speakerID.map { store.character($0).displayName } ?? "我")
                    .font(.system(size: 13, weight: .bold, design: .rounded)).foregroundColor(theme.accent)
                Spacer(minLength: 8)
                Button { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expandedSubtitle.toggle() } } label: {
                    Image(systemName: expandedSubtitle ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundColor(theme.secondary)
                }.accessibilityLabel(expandedSubtitle ? "收起" : "展开")
            }
            // Typed out like she's actually saying it, not pasted in whole — only for her lines;
            // the user's own just-sent text appears instantly since they already watched themselves type it.
            Group {
                if message.speakerID != nil {
                    EBTypewriterText(text: message.chinese, id: message.id, size: 16)
                } else {
                    Text(message.chinese).font(.system(size: 16)).foregroundColor(theme.text)
                }
            }
            .multilineTextAlignment(.leading).lineLimit(expandedSubtitle ? nil : 3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .onTapGesture { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expandedSubtitle.toggle() } }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glass(20)
        .techCorners(length: 10, lineWidth: 1.2, active: true)
        .padding(.horizontal, 14).padding(.top, 4)
        .accessibilityIdentifier("eb-subtitle")
    }
    private var intrusionActions: some View {
        VStack(spacing: 6) {
            Text("\(store.character(store.guestRole ?? .load).displayName) 在场 · 原会话保留").font(.system(size: 12)).foregroundColor(theme.secondary)
            ViewThatFitsCompat {
                HStack(spacing: 8) {
                    Button { store.respondToLoad(); typing = true } label: { EBActionLabel(title: "回应" + store.character(store.guestRole ?? .load).displayName, symbol: "arrowshape.turn.up.left.fill", prominent: true) }
                        .buttonStyle(PressableStyle()).accessibilityIdentifier("eb-respond-load")
                    Spacer(minLength: 0)
                    Button { store.continueOwner() } label: { EBActionLabel(title: "继续和\(store.character(store.selected).displayName)聊", symbol: "arrow.uturn.left", prominent: false) }
                        .buttonStyle(PressableStyle()).accessibilityIdentifier("eb-continue")
                    Spacer(minLength: 0)
                    Button { store.dismissLoad() } label: { EBActionLabel(title: "请" + store.character(store.guestRole ?? .load).displayName + "先离开", symbol: "arrow.right.circle", prominent: false, destructive: true) }
                        .buttonStyle(PressableStyle()).accessibilityIdentifier("eb-dismiss-load")
                }
            }
            .disabled(store.entering)
        }
        .padding(10).glass(16, glow: true).energyBorder(16, active: true)
        .padding(.horizontal, 14).padding(.top, 2)
    }

    // MARK: - Quick-reply chips (model-suggested, reference-style)

    /// The latest line from whoever is speaking in the current audience, so suggestions
    /// disappear once the user has replied or the floor changes.
    private var latestSuggestions: [String] {
        guard store.session.draft.isEmpty, !store.generating, !store.entering,
              let last = store.session.messages.last, last.speakerID != nil,
              let suggestions = last.suggestions, !suggestions.isEmpty else { return [] }
        return suggestions
    }

    @ViewBuilder private var quickReplyChips: some View {
        if !latestSuggestions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(latestSuggestions.enumerated()), id: \.offset) { index, text in
                        EBReveal(delay: Double(index) * 0.04) {
                            Button {
                                Haptics.tap()
                                store.setDraft(text); store.send(settings: chat.settings)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 10, weight: .semibold)).foregroundColor(theme.accent)
                                    Text(text).font(.system(size: 13, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                                }
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(Capsule().fill(theme.surface.opacity(theme == .night ? 0.55 : 0.88)))
                                .overlay(Capsule().stroke(theme.accent.opacity(0.35), lineWidth: 0.8))
                                .shadow(color: theme.glow.opacity(0.18), radius: 6, y: 2)
                            }.buttonStyle(PressableStyle())
                        }
                    }
                }.padding(.horizontal, 14)
            }.padding(.bottom, 2)
        }
    }

    private var pendingImagesBar: some View {
        HStack {
            Text("待发送图片 \(store.pendingImages.count) 张").font(.system(size: 12)).foregroundColor(theme.secondary)
            Button("移除") { store.pendingImages = [] }.font(.system(size: 12, weight: .semibold))
            Spacer()
        }.padding(.horizontal, 14)
    }

    // MARK: - Transcript (reference keeps only the latest line on screen; full history lives here)

    private var transcriptSheet: some View {
        NavigationView {
            VStack(spacing: 0) {
                searchBar
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if store.session.messages.isEmpty {
                                Text("与\(store.character(store.selected).displayName)开始一段中文对话。人设与配音可在角色卡中设置。")
                                    .font(.system(size: 14)).foregroundColor(theme.secondary).padding()
                            }
                            let filtered = store.session.messages.filter { (!onlyBookmarks || $0.bookmarked == true) && (search.isEmpty || $0.chinese.localizedCaseInsensitiveContains(search)) }
                            ForEach(Array(filtered.enumerated()), id: \.element.id) { index, message in
                                EBReveal(delay: Double(index % 6) * 0.045) { messageRow(message) }
                                    .id(message.id)
                            }
                        }.padding(.horizontal, 14).padding(.vertical, 8)
                    }.accessibilityIdentifier("eb-transcript")
                    .onAppear { if let id = store.session.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
                }
            }
            .ebScreenChrome()
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .principal) { EBHoloTitle(text: "会话记录", size: 16) }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { showTranscript = false } }
            }
        }.navigationViewStyle(.stack).modifier(CompanionThemeScope())
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundColor(theme.secondary)
                TextField("搜索当前会话", text: $search).font(.system(size: 14)).foregroundColor(theme.text)
            }
            .padding(.horizontal, 12).frame(minHeight: 38)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
            Button { onlyBookmarks.toggle() } label: {
                Image(systemName: onlyBookmarks ? "star.fill" : "star").font(.system(size: 14, weight: .semibold))
                    .foregroundColor(onlyBookmarks ? .white : theme.secondary)
                    .frame(width: 38, height: 38)
                    .background(onlyBookmarks ? AnyShapeStyle(theme.accentGradient) : AnyShapeStyle(theme.surface.opacity(theme == .night ? 0.4 : 0.7)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }.buttonStyle(PressableStyle()).accessibilityLabel("收藏")
        }.padding(.horizontal, 14).padding(.vertical, 10).accessibilityIdentifier("eb-search")
    }
    /// A proper two-party chat bubble: right-aligned glow bubble for "我", left-aligned bubble
    /// for the character, using the same `clearBubble` shape the main 大肥鱼 chat uses — so turns
    /// read as a conversation instead of a uniform list of same-shaped blocks.
    private func messageRow(_ message: EBMessage) -> some View {
        let mine = message.speakerID == nil
        return HStack(alignment: .bottom, spacing: 0) {
            if mine { Spacer(minLength: 36) }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text((message.speakerID.map { store.character($0).displayName } ?? "我") + (message.interjection ? " · 插话" : ""))
                        .font(.system(size: 11, weight: .bold, design: .rounded)).foregroundColor(mine ? theme.secondary : theme.accent)
                    if message.bookmarked == true { Image(systemName: "star.fill").font(.system(size: 10)).foregroundColor(theme.accent2) }
                }
                if let images = message.images {
                    ForEach(images, id: \.path) { image in
                        if let data = MediaLibrary.data(for: image), let bitmap = UIImage(data: data) {
                            Image(uiImage: bitmap).resizable().scaledToFit().frame(maxHeight: 180).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        } else { Label("图片未在本机，请重新导入", systemImage: "photo").font(.caption).foregroundColor(theme.secondary) }
                    }
                }
                Text(message.chinese).font(.system(size: 15)).foregroundColor(theme.text).textSelection(.enabled).accessibilityIdentifier("eb-message-" + message.id.uuidString)
                if let role = message.speakerID {
                    HStack(spacing: 8) {
                        Text(voiceStatus(message, role: role)).font(.system(size: 11)).foregroundColor(theme.secondary)
                        Spacer(minLength: 8)
                        Button { store.replay(message.id, settings: chat.settings) } label: {
                            Text(message.voiceStatus == .failed ? "重试配音" : "重播").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundColor(theme.accent)
                        }.disabled(!store.character(role).voice.enabled)
                    }
                }
            }
            .padding(12)
            .clearBubble(mine: mine, radius: 18)
            .frame(maxWidth: 300, alignment: .leading)
            .contextMenu {
                Button(message.bookmarked == true ? "取消收藏" : "收藏") { store.bookmark(message.id) }
                Button("复制") { UIPasteboard.general.string = message.chinese }
                Button("编辑") { editedMessage = message }
                Button("从这里分支") { store.branch(at: message.id) }
                Button("存入共同日记") { store.addJournal(title: "收藏台词", text: message.chinese, source: message.id, kind: "消息摘录") }
                Button("删除", role: .destructive) { store.deleteMessage(message.id) }
            }
            if !mine { Spacer(minLength: 36) }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
    private func voiceStatus(_ message: EBMessage, role: EBRole) -> String {
        switch message.voiceStatus {
        case .disabled: return "配音关闭"; case .unconfigured: return "原声未配置"; case .queued: return "等待配音"
        case .translating: return "正在译为日语"; case .synthesizing: return "正在合成日语"; case .playing: return "正在朗读日语"
        case .paused: return "已暂停 · 口型关闭"
        case .failed: return message.voiceError ?? "配音失败，中文已保留"; case .stopped: return "播放已停止"
        case .complete: return store.character(role).voice.status
        }
    }
    private var composer: some View {
        VStack(spacing: 6) {
            Rectangle().fill(LinearGradient(colors: [theme.accent.opacity(0), theme.accent.opacity(0.55), theme.accent2.opacity(0.4), theme.accent.opacity(0)],
                                            startPoint: .leading, endPoint: .trailing))
                .frame(height: 1).shadow(color: theme.glow.opacity(0.5), radius: 4)
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button { pickImage() } label: { Label("添加图片", systemImage: "photo") }
                    Button { editing = store.selected } label: { Label("角色卡", systemImage: "person.text.rectangle") }
                } label: {
                    Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundColor(theme.accent)
                        .frame(width: 36, height: 36).background(theme.accent.opacity(0.12), in: Circle())
                }.accessibilityLabel("更多")
                ZStack(alignment: .topLeading) {
                    if store.session.draft.isEmpty {
                        Text("发给" + store.character(store.nextRole).displayName).font(.system(size: 14)).foregroundColor(theme.secondary)
                            .padding(.top, 9).padding(.leading, 5).allowsHitTesting(false)
                    }
                    TextEditor(text: Binding(get: { store.session.draft }, set: store.setDraft))
                        .font(.system(size: 15)).foregroundColor(theme.text)
                        .frame(minHeight: 36, maxHeight: 85).opacity(store.session.draft.isEmpty ? 0.9 : 1)
                        .focused($typing).accessibilityIdentifier("eb-composer")
                }
                .frame(height: store.session.draft.contains("\n") || store.session.draft.count > 25 ? 76 : 36)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.5 : 0.85)))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(theme.hairline.opacity(0.7), lineWidth: 0.8))
                EBVoiceInput(store: store, voice: voice, settings: chat.settings)
                Button { store.send(settings: chat.settings); typing = false } label: {
                    Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        .frame(width: 36, height: 36).background(theme.accentGradient, in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 0.8))
                        .shadow(color: theme.glow.opacity(0.4), radius: 8)
                }
                .buttonStyle(PressableStyle())
                .disabled(store.generating || store.entering || (store.session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.pendingImages.isEmpty))
                .accessibilityLabel("发送").accessibilityIdentifier("eb-send")
            }
        }.padding(.horizontal, 12).padding(.vertical, 8).background(.ultraThinMaterial)
    }

    private func pickImage() {
        FilePicker.present([.image]) { url in
            guard let url else { return }
            Task { do { let data = try await Task.detached { try Data(contentsOf: url) }.value; let image = try MediaLibrary.saveImage(data); store.pendingImages = Array((store.pendingImages + [image]).suffix(3)) } catch { store.problem = "图片导入失败，请重试。" } }
        }
    }
}

// iOS 15 wrapper keeps this layout compatible with the host deployment target.
private struct ViewThatFitsCompat<Content: View>: View { let content: Content; init(@ViewBuilder content: () -> Content) { self.content = content() }; var body: some View { content } }
