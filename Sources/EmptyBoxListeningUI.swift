import SwiftUI
import UniformTypeIdentifiers

@MainActor struct EBListeningScreen: View {
    @ObservedObject var store: EBStore
    var settings: Settings
    @ObservedObject private var music = EBMusic.shared
    @State private var note = ""
    @State private var start = Date()
    @State private var played = 0.0
    @State private var progressTime = 0.0
    @Environment(\.companionTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                EBHoloTitle(text: "和" + store.character(store.selected).displayName + "一起听", size: 22)

                ZStack {
                    if let path = music.current?.cover, let url = MediaLibrary.file(path) {
                        EBSceneBackground(url: url)
                    } else {
                        LinearGradient(colors: [theme.softAccent, theme.background], startPoint: .top, endPoint: .bottom)
                        Image(systemName: "opticaldisc.fill").font(.system(size: 72)).foregroundColor(theme.accent)
                    }
                }
                .frame(width: 190, height: 190).clipShape(Circle())
                .energyBorder(95, active: music.playing).flowingBorder(95, active: !music.playing, lineWidth: 1.4)
                    .shadow(color: theme.glow.opacity(0.22), radius: 14)

                if music.current != nil {
                    Button {
                        FilePicker.present([.image]) { url in
                            guard let url else { return }
                            Task { do { let data = try await Task.detached { try Data(contentsOf: url) }.value; try music.setCover(data) } catch { music.issue = "封面导入失败。" } }
                        }
                    } label: { EBActionLabel(title: "设置歌曲封面", symbol: "photo", prominent: false) }.buttonStyle(PressableStyle())
                }

                Text(music.current?.title ?? "导入你想分享的歌").font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundColor(theme.text)

                if music.duration > 0 {
                    VStack(spacing: 4) {
                        Slider(value: Binding(get: { progressTime }, set: music.seek), in: 0...max(1, music.duration)).tint(theme.accent)
                        Text("\(Int(progressTime)/60):\(String(format: "%02d", Int(progressTime)%60)) / \(Int(music.duration)/60):\(String(format: "%02d", Int(music.duration)%60))")
                            .font(.system(size: 12, design: .monospaced)).foregroundColor(theme.secondary)
                    }
                }

                HStack(spacing: 30) {
                    transportButton("backward.end.fill") { store.stopVoice(); music.next(-1) }
                    Button { store.stopVoice(); music.toggle() } label: {
                        Image(systemName: music.playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 54)).foregroundStyle(theme.accentGradient)
                    }.buttonStyle(PressableStyle())
                    transportButton("forward.end.fill") { store.stopVoice(); music.next() }
                }

                VStack(spacing: 10) {
                    EBToggleRow(title: "单曲循环", isOn: $music.repeating)
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.wave.1.fill").font(.system(size: 12)).foregroundColor(theme.secondary)
                        Slider(value: $music.volume, in: 0...1).tint(theme.accent)
                        Image(systemName: "speaker.wave.3.fill").font(.system(size: 12)).foregroundColor(theme.secondary)
                    }
                }
                .padding(14).glass(18)

                PrimaryButton(title: "导入本地歌曲", symbol: "square.and.arrow.down") {
                    FilePicker.present([.audio]) { url in guard let url else { return }; Task { await music.importTracks([url]) } }
                }.accessibilityIdentifier("eb-import-song")

                if let issue = music.issue { Text(issue).font(.system(size: 12)).foregroundColor(theme.danger) }

                if !music.tracks.isEmpty {
                    EBGroup(title: "播放列表", highlighted: music.playing) {
                        VStack(spacing: 6) {
                            ForEach(Array(music.tracks.enumerated()), id: \.element.id) { index, track in
                                EBReveal(delay: Double(index % 8) * 0.035) {
                                HStack {
                                    Button { store.stopVoice(); music.select(track) } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: music.selected == track.id ? "waveform" : "music.note")
                                                .font(.system(size: 13)).foregroundColor(theme.accent)
                                            Text(track.title).font(.system(size: 14, design: .rounded)).foregroundColor(theme.text).lineLimit(1)
                                        }
                                    }.buttonStyle(.plain)
                                    Spacer()
                                    Button { music.remove(track.id) } label: {
                                        Image(systemName: "trash").font(.system(size: 13)).foregroundColor(theme.danger)
                                    }.buttonStyle(.plain)
                                }
                                .padding(.horizontal, 10).frame(minHeight: 40)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                                }
                            }
                        }
                    }
                }

                EBEditorField(title: "想一起聊的感受", text: $note, minHeight: 60)
                PrimaryButton(title: "和他聊这首歌", symbol: "bubble.left.and.text.bubble.right.fill") {
                    let draft = store.session.draft
                    store.setDraft("我们正在一起听《" + (music.current?.title ?? "我选择的歌") + "》。" + note + " 请仅根据曲名和我的感受回应，不假装听到未提供的歌词或音频。")
                    store.send(settings: settings); store.setDraft(draft); note = ""
                }.disabled(store.generating || music.current == nil)

                if let m = store.session.messages.last(where: { $0.speakerID != nil }) {
                    Text(m.chinese).font(.system(size: 14)).foregroundColor(theme.text)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glass(18)
                }

                Text("音乐仅在前台播放；返回聊天可用小播放器控制。角色发声、录音会先暂停音乐，避免抢播。")
                    .font(.system(size: 12)).foregroundColor(theme.secondary).multilineTextAlignment(.center)
            }.padding(16)
        }
        .ebScreenChrome()
        .navigationTitle("")
        .toolbar { ToolbarItem(placement: .principal) { EBHoloTitle(text: "一起听歌", size: 17) } }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            progressTime = music.time; if music.playing { played += 1 }
        }
        .onDisappear {
            if played > 0 {
                let role = store.selected.rawValue, seconds = played
                store.updateExperience { $0.listeningSeconds[role, default: 0] += seconds }
                store.addJournal(title: "一起听歌", text: "一起听了\(Int(seconds)/60)分钟。" + (music.current?.title ?? ""), kind: "本次播放计时")
            }
        }
    }

    private func transportButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundColor(theme.text)
                .frame(width: 44, height: 44).background(theme.surface.opacity(theme == .night ? 0.4 : 0.7), in: Circle())
        }.buttonStyle(PressableStyle())
    }
}

@MainActor struct EBTimerScreen: View {
    @ObservedObject var store: EBStore
    let mode: EBTimerMode
    @StateObject private var timer = EBCompanionTimer()
    @State private var minutes = 25
    @State private var dim = false
    @State private var issue: String?
    @State private var reminderID: UUID?
    @State private var notificationTask: Task<Void, Never>?
    @State private var notify = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.companionTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                EBHoloTitle(text: mode.rawValue, size: 24)

                EBPortraitFrame(cornerRadius: 24, energy: timer.running) {
                    EBPortrait(character: store.character(store.selected), open: false, emotion: "normal")
                }.frame(maxHeight: 280)

                Text("\(Int(timer.remaining)/60):\(String(format: "%02d", Int(timer.remaining)%60))")
                    .font(.system(size: 50, weight: .light, design: .rounded)).monospacedDigit().foregroundColor(theme.text)
                    .accessibilityIdentifier("eb-timer-value")

                if !timer.running {
                    VStack(spacing: 10) {
                        EBToggleRow(title: "到时发送通知", isOn: $notify)
                        Stepper("\(minutes) 分钟", value: $minutes, in: 1...180).font(.system(size: 14, design: .rounded)).foregroundColor(theme.text)
                    }.padding(14).glass(18)
                }

                if timer.completed {
                    Text(mode == .focus ? "这一段专注完成了。" : "晚安，计时已结束。")
                        .font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundColor(theme.text)
                }

                HStack(spacing: 14) {
                    if timer.running {
                        Button { timer.togglePause() } label: { EBActionLabel(title: timer.paused ? "继续" : "暂停", symbol: timer.paused ? "play.fill" : "pause.fill", prominent: true) }
                            .buttonStyle(PressableStyle()).accessibilityIdentifier("eb-timer-pause")
                        Button { timer.cancel(); if let reminderID { EBNotifications.remove(reminderID) }; EBMusic.shared.stop() } label: {
                            EBActionLabel(title: "结束", symbol: "stop.fill", prominent: false, destructive: true)
                        }.buttonStyle(PressableStyle()).accessibilityIdentifier("eb-timer-stop")
                    } else {
                        PrimaryButton(title: "开始陪伴", symbol: "play.fill") {
                            timer.start(minutes: minutes) { seconds in
                                let role = store.selected.rawValue
                                store.updateExperience { if mode == .focus { $0.focusSeconds[role, default: 0] += seconds } else { $0.sleepSeconds[role, default: 0] += seconds } }
                                store.addJournal(title: mode.rawValue, text: "完成了\(Int(seconds)/60)分钟陪伴计时。", kind: "计时完成")
                                if mode == .sleep { Task { await EBMusic.shared.fadeAndStop() } }
                            }
                        }.accessibilityIdentifier("eb-timer-start")
                    }
                }

                if mode == .sleep {
                    EBToggleRow(title: "柔暗界面", isOn: $dim)
                    Text("这是陪伴计时，不采集睡眠。离开页面结束本次计时，退后台会停止音乐。")
                        .font(.system(size: 12)).foregroundColor(theme.secondary).multilineTextAlignment(.center)
                } else {
                    Text("自愿专注，可随时暂停和结束，不锁定其他应用。")
                        .font(.system(size: 12)).foregroundColor(theme.secondary).multilineTextAlignment(.center)
                }
                if let issue { Text(issue).font(.system(size: 12)).foregroundColor(theme.secondary) }
            }.padding(24)
        }
        .brightness(dim ? -0.35 : 0)
        .ebScreenChrome()
        .navigationTitle("")
        .onChange(of: timer.deadline) { deadline in
            notificationTask?.cancel(); if let reminderID { EBNotifications.remove(reminderID) }
            guard notify, let deadline else { return }
            let reminder = EBReminder(role: store.selected, title: "伴屿 · " + mode.rawValue,
                                       body: mode == .focus ? "这一段专注结束了，休息一下。" : "睡前陪伴计时已结束，晚安。", date: deadline)
            reminderID = reminder.id
            notificationTask = Task { do { try await EBNotifications.schedule(reminder) } catch is CancellationError {} catch { issue = "计时正常；通知未开启时只在页面内提示。" } }
        }
        .onAppear { minutes = mode == .sleep ? 30 : 25 }
        .onDisappear { notificationTask?.cancel(); timer.cancel(); if let reminderID { EBNotifications.remove(reminderID) } }
        .onChange(of: phase) { if $0 == .active { timer.update() } else { EBMusic.shared.pause() } }
    }
}
