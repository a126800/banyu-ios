import SwiftUI

@MainActor struct EBCareScreen: View {
    @ObservedObject var store: EBStore
    var settings: Settings
    @Environment(\.companionTheme) private var theme
    @State private var title = "晚安约定"
    @State private var text = "该休息了，今晚也辛苦了。"
    @State private var date = Date().addingTimeInterval(3600)
    @State private var issue: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                EBReveal(delay: 0) { EBGroup(title: "前台主动关心", highlighted: true,
                        caption: "页面打开且闲暇时才生成，每角色至少间隔1小时。安静时段、输入中或请勿打扰不会打断；不承诺后台准点联网生成。") {
                    VStack(spacing: 8) {
                        ForEach(EBRole.allCases) { role in
                            EBToggleRow(title: store.character(role).displayName, isOn: Binding(
                                get: { store.experience.careEnabled.contains(role) },
                                set: { v in store.updateExperience { if v { $0.careEnabled.insert(role) } else { $0.careEnabled.remove(role) } } }))
                        }
                    }
                    Stepper("每天最多\(store.experience.careDailyLimit)次/角色",
                            value: Binding(get: { store.experience.careDailyLimit }, set: { v in store.updateExperience { $0.careDailyLimit = v } }), in: 1...5)
                        .font(.system(size: 14, design: .rounded)).foregroundColor(theme.text)
                    Stepper("安静时段从\(store.experience.quietStart)时",
                            value: Binding(get: { store.experience.quietStart }, set: { v in store.updateExperience { $0.quietStart = v } }), in: 0...23)
                        .font(.system(size: 14, design: .rounded)).foregroundColor(theme.text)
                    Stepper("安静时段到\(store.experience.quietEnd)时",
                            value: Binding(get: { store.experience.quietEnd }, set: { v in store.updateExperience { $0.quietEnd = v } }), in: 0...23)
                        .font(.system(size: 14, design: .rounded)).foregroundColor(theme.text)
                } }
                EBReveal(delay: 0.06) {
                EBGroup(title: "预约提醒 / 纪念日") {
                    EBTextField(title: "标题", text: $title)
                    EBTextField(title: "提醒内容", text: $text)
                    DatePicker("时间", selection: $date, in: Date()...)
                        .font(.system(size: 14, design: .rounded)).foregroundColor(theme.text)
                    PrimaryButton(title: "保存提醒", symbol: "bell.badge.fill") {
                        let reminder = EBReminder(role: store.selected, title: store.character(store.selected).displayName + " · " + title, body: text, date: date)
                        Task {
                            do { try await EBNotifications.schedule(reminder); store.updateExperience { $0.reminders.append(reminder) }; issue = "已预约" }
                            catch { issue = error.localizedDescription }
                        }
                    }
                    .disabled(title.isEmpty || text.isEmpty)
                    if let issue { Text(issue).font(.system(size: 12)).foregroundColor(theme.secondary) }
                    Text("通知使用你填写的文案，不会在后台偷偷请求模型或配音。").font(.system(size: 12)).foregroundColor(theme.secondary)
                } }
                EBReveal(delay: 0.12) {
                EBGroup(title: "已预约") {
                    let upcoming = store.experience.reminders.filter { $0.date > Date() }
                    if upcoming.isEmpty {
                        Text("暂无预约。").font(.system(size: 13)).foregroundColor(theme.secondary)
                    }
                    VStack(spacing: 8) {
                        ForEach(upcoming) { reminder in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(reminder.title).font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                                    Text(reminder.date.formatted()).font(.system(size: 12)).foregroundColor(theme.secondary)
                                }
                                Spacer(minLength: 0)
                                Button { EBNotifications.remove(reminder.id); store.updateExperience { $0.reminders.removeAll { $0.id == reminder.id } } } label: {
                                    EBActionLabel(title: "取消", symbol: "xmark", prominent: false, destructive: true)
                                }.buttonStyle(PressableStyle())
                            }
                            .padding(.horizontal, 12).frame(minHeight: 48)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                        }
                    }
                }
                }
            }.padding(16)
        }
        .ebScreenChrome()
        .navigationTitle("")
        .toolbar { ToolbarItem(placement: .principal) { EBHoloTitle(text: "主动关心与提醒", size: 16) } }
    }
}

@MainActor struct EBDiagnosticsScreen: View {
    @ObservedObject var store: EBStore
    var settings: Settings
    @Environment(\.companionTheme) private var theme
    @State private var cache = 0
    @State private var status = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                EBReveal(delay: 0) { EBGroup(title: "现有配置") {
                    VStack(spacing: 6) {
                        EBDiagnosticLine("文字模型", settings.model)
                        EBDiagnosticLine("文字凭据", Secrets.read(settings.provider.rawValue).isEmpty ? "未配置" : "已保存在Keychain")
                        EBDiagnosticLine("视觉模型", settings.visionModel ?? "未配置")
                        EBDiagnosticLine("MiniMax凭据", Secrets.read(EBMiniMax.keyAccount).isEmpty ? "请到角色卡检查" : "已保存")
                    }
                    VStack(spacing: 6) {
                        ForEach(EBRole.allCases) { role in
                            let c = store.character(role)
                            HStack {
                                Text(c.displayName).font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                                Spacer(minLength: 8)
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(c.voice.voiceID).font(.system(size: 11, design: .monospaced)).foregroundColor(theme.secondary)
                                    Text(c.voice.enabled ? c.voice.status : "配音关闭").font(.system(size: 11)).foregroundColor(theme.secondary)
                                }
                            }
                        }
                    }
                    EBToggleRow(title: "流式显示中文",
                                isOn: Binding(get: { store.experience.useStreaming ?? true }, set: { v in store.updateExperience { $0.useStreaming = v } }))
                    Text("服务不支持流式时可主动关闭；不会自动重复生成或静默切换模型。").font(.system(size: 12)).foregroundColor(theme.secondary)
                    EBSecondaryButton(title: "用现有配置测试文字连接", symbol: "bolt.horizontal.circle") {
                        Task { do { try await Services.test(settings); status = "文字连接正常" } catch { status = "连接失败，请检查现有地址、模型与Key。" } }
                    }
                    if !status.isEmpty { Text(status).font(.system(size: 12)).foregroundColor(theme.secondary) }
                } }
                EBReveal(delay: 0.06) { EBGroup(title: "缓存") {
                    Text("音频缓存：\(ByteCountFormatter.string(fromByteCount: Int64(cache), countStyle: .file))")
                        .font(.system(size: 14, design: .rounded)).foregroundColor(theme.text)
                    Stepper("容量预算\(store.experience.audioBudgetMB) MB",
                            value: Binding(get: { store.experience.audioBudgetMB }, set: { v in store.updateExperience { $0.audioBudgetMB = v } }), in: 50...500, step: 50)
                        .font(.system(size: 14, design: .rounded)).foregroundColor(theme.text)
                    EBSecondaryButton(title: "清理配音缓存", symbol: "trash", destructive: true) {
                        Task { do { try await store.clearAudioCache(); cache = await store.cacheBytes(); status = "缓存已清理，聊天和记忆保留。" } catch { status = "缓存清理失败。" } }
                    }
                } }
                EBReveal(delay: 0.12) { EBGroup(title: "本机请求与耗时（不是账单）") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(store.experience.requestCounts.keys.sorted(), id: \.self) { key in
                            Text(key + "：\(store.experience.requestCounts[key] ?? 0)次成功请求").font(.system(size: 12)).foregroundColor(theme.secondary)
                        }
                    }
                    VStack(spacing: 4) {
                        ForEach(store.metrics.reversed()) { metric in
                            HStack {
                                Text(metric.stage).font(.system(size: 12)).foregroundColor(theme.text)
                                Spacer()
                                Text(String(format: "%.2f秒", metric.seconds)).font(.system(size: 12, design: .monospaced)).foregroundColor(theme.secondary)
                            }
                        }
                    }
                    Text("不记录密钥和完整聊天，不把本地计数当成服务商账单。真实试听需你设备中已配置的Key。")
                        .font(.system(size: 12)).foregroundColor(theme.secondary)
                }
                }
            }.padding(16)
        }
        .ebScreenChrome()
        .navigationTitle("")
        .toolbar { ToolbarItem(placement: .principal) { EBHoloTitle(text: "配置自检与缓存", size: 16) } }
        .task { cache = await store.cacheBytes() }
    }
}

private struct EBDiagnosticLine: View {
    @Environment(\.companionTheme) private var theme
    let title: String
    let value: String
    init(_ title: String, _ value: String) { self.title = title; self.value = value }
    var body: some View {
        HStack {
            Text(title).font(.system(size: 14, design: .rounded)).foregroundColor(theme.text)
            Spacer()
            Text(value).font(.system(size: 13)).foregroundColor(theme.secondary).multilineTextAlignment(.trailing)
        }
    }
}
