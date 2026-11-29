import SwiftUI
import UniformTypeIdentifiers

@MainActor struct EBCompanionHub: View {
    @ObservedObject var store: EBStore
    @ObservedObject var chat: ChatStore
    let voice: Voice
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionTheme) private var theme

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    EBReveal(delay: 0) { statsCard }
                    EBReveal(delay: 0.05) { continueCard }
                    EBReveal(delay: 0.10) { dailyCard }
                    EBReveal(delay: 0.15) { recordsCard }
                    EBReveal(delay: 0.20) { inviteCard }
                    EBReveal(delay: 0.25) { dataCard }
                }
                .padding(16)
            }
            .ebScreenChrome()
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .principal) { EBHoloTitle(text: "伴屿 · 陪伴", size: 17) }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var statsCard: some View {
        let role = store.selected.rawValue
        let listening = Int((store.experience.listeningSeconds[role] ?? 0) / 60)
        let focus = Int((store.experience.focusSeconds[role] ?? 0) / 60)
        let sleep = Int((store.experience.sleepSeconds[role] ?? 0) / 60)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                EBEyebrow(text: "陪伴统计 · " + store.character(store.selected).displayName)
                Spacer(minLength: 0)
                EBLiveDot()
            }
            HStack(spacing: 10) {
                EBStatTile(symbol: "headphones", value: "\(listening)", label: "一起听歌(分)")
                EBStatTile(symbol: "timer", value: "\(focus)", label: "专注陪伴(分)")
                EBStatTile(symbol: "moon.stars.fill", value: "\(sleep)", label: "睡前陪伴(分)")
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).glass(22)
    }

    private var continueCard: some View {
        EBGroup(title: "继续陪伴", highlighted: true) {
            EBRoleSwitcher(roles: EBRole.allCases, selected: store.selected, label: { store.character($0).displayName }) { role in
                Haptics.tap(); store.select(role); dismiss()
            }
            if store.experience.showRecent, let message = store.session.messages.last {
                Text(message.chinese).lineLimit(2).font(.system(size: 13)).foregroundColor(theme.secondary)
                    .padding(.horizontal, 2)
            }
            ToggleRow(title: "显示最近台词", subtitle: "切回时在这里预览上一句",
                      isOn: Binding(get: { store.experience.showRecent }, set: { v in store.updateExperience { $0.showRecent = v } }))
        }
    }

    private var dailyCard: some View {
        EBGroup(title: "日常陪伴") {
            VStack(spacing: 8) {
                NavigationLink(destination: EBListeningScreen(store: store, settings: chat.settings)) {
                    EBRow(symbol: "headphones", title: "一起听歌")
                }.buttonStyle(PressableStyle()).accessibilityIdentifier("eb-listening-entry")
                NavigationLink(destination: EBTimerScreen(store: store, mode: .sleep)) {
                    EBRow(symbol: "moon.stars.fill", title: "睡前陪伴")
                }.buttonStyle(PressableStyle()).accessibilityIdentifier("eb-sleep-entry")
                NavigationLink(destination: EBTimerScreen(store: store, mode: .focus)) {
                    EBRow(symbol: "timer", title: "专注陪伴")
                }.buttonStyle(PressableStyle()).accessibilityIdentifier("eb-focus-entry")
                NavigationLink(destination: EBCareScreen(store: store, settings: chat.settings)) {
                    EBRow(symbol: "bell.fill", title: "主动关心与提醒")
                }.buttonStyle(PressableStyle())
            }
        }
    }

    private var recordsCard: some View {
        EBGroup(title: "我们的记录") {
            VStack(spacing: 8) {
                NavigationLink(destination: EBMemoryScreen(store: store)) {
                    EBRow(symbol: "brain.head.profile", title: "记忆管理")
                }.buttonStyle(PressableStyle()).accessibilityIdentifier("eb-memory-entry")
                NavigationLink(destination: EBJournalScreen(store: store)) {
                    EBRow(symbol: "book.fill", title: "关系时间线与共同日记")
                }.buttonStyle(PressableStyle())
                NavigationLink(destination: EBSessionsScreen(store: store)) {
                    EBRow(symbol: "bubble.left.and.bubble.right.fill", title: "会话与分支")
                }.buttonStyle(PressableStyle())
                NavigationLink(destination: EBWardrobeScreen(store: store)) {
                    EBRow(symbol: "photo.on.rectangle.angled", title: "场景衣柜")
                }.buttonStyle(PressableStyle())
            }
        }
    }

    private var inviteCard: some View {
        EBGroup(title: "邀请同场", caption: "受邀角色只知道入场时的情境及之后在场交流；发言仍按队列播放。") {
            HStack(spacing: 8) {
                ForEach(EBRole.allCases.filter { $0 != store.selected }) { role in
                    Button {
                        store.requestGuest(role, settings: chat.settings); dismiss()
                    } label: {
                        EBActionLabel(title: "邀请" + store.character(role).displayName, symbol: "person.badge.plus", prominent: true)
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(store.loadPresent || store.generating)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var dataCard: some View {
        EBGroup(title: "数据与连接") {
            VStack(spacing: 8) {
                NavigationLink(destination: SyncSettings(chat: chat)) {
                    EBRow(symbol: "arrow.triangle.2.circlepath", title: "加密备份与同步")
                }.buttonStyle(PressableStyle())
                NavigationLink(destination: EBDiagnosticsScreen(store: store, settings: chat.settings)) {
                    EBRow(symbol: "checkmark.shield.fill", title: "配置自检与缓存")
                }.buttonStyle(PressableStyle())
            }
        }
    }
}

@MainActor struct EBSessionsScreen: View {
    @ObservedObject var store: EBStore
    @Environment(\.companionTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                EBGroup(title: "会话与分支") {
                    VStack(spacing: 8) {
                        let sessions = store.archive.sessions.filter { $0.owner == store.selected }
                        if sessions.isEmpty {
                            Text("还没有会话。").font(.system(size: 13)).foregroundColor(theme.secondary)
                        }
                        ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                            EBReveal(delay: Double(index % 6) * 0.05) {
                                Button { store.openSession(session.id) } label: {
                                    HStack(spacing: 12) {
                                        EBIconChip(symbol: session.branchOf == nil ? "bubble.left.and.bubble.right.fill" : "arrow.triangle.branch", tint: theme.accent)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(session.title ?? "默认会话").font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                                            Text("\(session.messages.count) 条消息" + (session.branchOf == nil ? "" : " · 分支"))
                                                .font(.system(size: 12)).foregroundColor(theme.secondary)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundColor(theme.secondary)
                                    }
                                    .padding(.horizontal, 12).frame(minHeight: 52)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                                    .contentShape(Rectangle())
                                }.buttonStyle(PressableStyle())
                            }
                        }
                    }
                }
            }.padding(16)
        }
        .ebScreenChrome()
        .navigationTitle("")
        .toolbar { ToolbarItem(placement: .principal) { EBHoloTitle(text: "会话与分支", size: 16) } }
    }
}

@MainActor struct EBWardrobeScreen: View {
    @ObservedObject var store: EBStore
    @Environment(\.companionTheme) private var theme
    @State private var title = ""
    @State private var issue: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                EBGroup(title: "当前场景", highlighted: true) {
                    EBTextField(title: "方案名称", text: $title, placeholder: "给这个场景起个名字")
                    EBEditorField(title: "场景描述", text: Binding(get: { store.session.scene }, set: store.setScene), minHeight: 90)
                    HStack(spacing: 10) {
                        Button {
                            FilePicker.present([.image]) { url in
                                guard let url else { return }
                                Task {
                                    do {
                                        let data = try await Task.detached { try Data(contentsOf: url) }.value
                                        let image = try MediaLibrary.saveImage(data)
                                        let role = store.selected.rawValue
                                        store.updateExperience { if $0.backgrounds == nil { $0.backgrounds = [:] }; $0.backgrounds?[role] = image.path }
                                    } catch { issue = "背景导入失败。" }
                                }
                            }
                        } label: { EBActionLabel(title: "导入当前场景背景", symbol: "photo.badge.plus", prominent: false) }
                        .buttonStyle(PressableStyle())
                        Button {
                            let role = store.selected.rawValue
                            store.updateExperience { $0.backgrounds?[role] = nil }
                        } label: { EBActionLabel(title: "清除背景", symbol: "xmark", prominent: false, destructive: true) }
                        .buttonStyle(PressableStyle())
                    }
                    if let issue { Text(issue).font(.system(size: 12)).foregroundColor(theme.danger) }
                    PrimaryButton(title: "保存当前立绘与场景方案", symbol: "tray.and.arrow.down.fill") { store.saveLook(title: title); title = "" }
                    Text("立绘在角色卡中导入；当前方案保存已有素材映射，不从APK复制图片。")
                        .font(.system(size: 12)).foregroundColor(theme.secondary)
                }
                EBGroup(title: "已保存 · " + store.character(store.selected).displayName) {
                    let looks = store.experience.looks.filter { $0.role == store.selected }
                    if looks.isEmpty {
                        Text("还没有保存的场景方案。").font(.system(size: 13)).foregroundColor(theme.secondary)
                    }
                    VStack(spacing: 10) {
                        ForEach(Array(looks.enumerated()), id: \.element.id) { index, look in
                            EBReveal(delay: Double(index % 6) * 0.05) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(look.title).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundColor(theme.text)
                                    Text(look.scene).font(.system(size: 12)).foregroundColor(theme.secondary).lineLimit(2)
                                    HStack(spacing: 10) {
                                        Button { store.applyLook(look) } label: { EBActionLabel(title: "使用", symbol: "checkmark", prominent: true) }
                                            .buttonStyle(PressableStyle())
                                        Spacer(minLength: 0)
                                        Button { store.updateExperience { $0.looks.removeAll { $0.id == look.id } } } label: {
                                            EBActionLabel(title: "删除", symbol: "trash", prominent: false, destructive: true)
                                        }.buttonStyle(PressableStyle())
                                    }
                                }
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                            }
                        }
                    }
                }
            }.padding(16)
        }
        .ebScreenChrome()
        .navigationTitle("")
        .toolbar { ToolbarItem(placement: .principal) { EBHoloTitle(text: "场景衣柜", size: 16) } }
    }
}
