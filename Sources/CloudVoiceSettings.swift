import SwiftUI

// MARK: - Voice list for 火山引擎 / Breeze Blue (shown inside the settings card)

@MainActor
struct CloudVoicePanel: View {
    @Environment(\.companionTheme) private var theme
    @ObservedObject var chat: ChatStore
    @ObservedObject var player: Voice
    let provider: VoiceProvider
    let role: Companion
    let key: String
    let saveKey: () -> Void
    var selection: Binding<String>? = nil

    @State private var clones: [CloudVoice] = []
    @State private var catalog: [PresetVoice] = []
    @State private var loadingCatalog = false
    @State private var showAllPresets = false
    @State private var customID = ""
    @State private var status: InlineStatus?
    @State private var busy: String?
    @State private var task: Task<Void, Never>?
    @State private var sheet: PanelSheet?
    @State private var deleting: CloudVoice?
    @State private var confirmDelete = false

    /// One sheet modifier only: iOS 15 ignores all but one `.sheet` on the same view.
    private enum PanelSheet: Identifiable {
        case clone, rename(CloudVoice), importID
        var id: String {
            switch self {
            case .clone: return "clone"
            case .rename(let voice): return "rename-" + voice.id
            case .importID: return "import"
            }
        }
    }

    private var selected: String { selection?.wrappedValue ?? chat.cloudVoiceID(for: role, provider: provider) }
    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var presets: [PresetVoice] { provider == .volcano ? VolcanoTTS.presets : catalog }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("我的克隆音色", detail: clones.isEmpty ? "还没有" : "\(clones.count) 个")
            if clones.isEmpty {
                Text(provider == .volcano
                     ? "上传一段 5–25 秒的清晰人声，火山引擎会训练出专属音色；也可以直接填入控制台里已经复刻好的音色 ID。"
                     : "上传一段 3–20 秒的清晰人声，Breeze 会先生成试听，满意再保存。")
                    .font(.caption).foregroundColor(theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 6) { ForEach(clones) { cloneRow($0) } }
            HStack(spacing: 10) {
                Button {
                    guard !trimmedKey.isEmpty else { status = .failed("请先在上方填写 \(provider.title) API Key。"); return }
                    saveKey()
                    player.stopPlayback()
                    sheet = .clone
                } label: { buttonLabel("添加克隆音色", symbol: "waveform.badge.plus", prominent: clones.isEmpty) }
                .buttonStyle(PressableStyle())
                Button {
                    if provider == .volcano { sheet = .importID } else { syncBreeze() }
                } label: {
                    buttonLabel(provider == .volcano ? "填入已有 ID" : "同步账号音色",
                                symbol: provider == .volcano ? "number" : "arrow.triangle.2.circlepath", prominent: false)
                }
                .buttonStyle(PressableStyle())
            }
            .disabled(busy != nil && busy != "")

            Divider().opacity(0.35).padding(.vertical, 2)

            header(provider == .volcano ? "官方音色" : "热门公开音色",
                   detail: provider == .volcano ? "豆包语音合成 2.0" : (catalog.isEmpty ? "" : "\(catalog.count) 个"))
            if provider == .breeze && catalog.isEmpty {
                Button { loadCatalog() } label: {
                    buttonLabel(loadingCatalog ? "正在加载…" : "加载 Breeze 中文音色", symbol: "list.bullet", prominent: false)
                }
                .buttonStyle(PressableStyle())
                .disabled(loadingCatalog)
                if selected.isEmpty {
                    Text("未选择时，会自动使用 Breeze 最热门的中文音色。").font(.caption).foregroundColor(theme.secondary)
                }
            }
            let visible = showAllPresets ? presets : Array(presets.prefix(6))
            VStack(spacing: 6) { ForEach(visible) { presetRow($0) } }
            if presets.count > 6 {
                Button { withAnimation { showAllPresets.toggle() } } label: {
                    HStack(spacing: 4) {
                        Text(showAllPresets ? "收起" : "展开全部 \(presets.count) 个音色")
                        Image(systemName: showAllPresets ? "chevron.up" : "chevron.down")
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundColor(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 36)
                }
            }
            if provider == .volcano {
                HStack(alignment: .bottom, spacing: 8) {
                    InputField(title: "其他音色 ID（可选）", text: $customID, placeholder: "zh_female_…_bigtts 或 S_…")
                    Button { useCustomID() } label: {
                        Text("使用").font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundColor(.white)
                            .frame(width: 64, height: 48)
                            .background(theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(customID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if let status { InlineStatusView(status: status) }
            Text(provider == .volcano
                 ? "克隆：在控制台「声音复刻」购买的音色槽位（S_ 开头）可直接填入；留空则用后付费自定义音色——训练和官方试听不收费，第一次正式说话时火山会收取音色费用。删除只会从本机列表移除。"
                 : "克隆需要 3 秒以上清晰人声（小于 5 MB），保存后占用账号里的一个音色位。删除会同时从 Breeze 账号里删除。")
                .font(.caption).foregroundColor(theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { reload() }
        .onDisappear { task?.cancel() }
        .sheet(item: $sheet, onDismiss: { reload() }) { item in
            switch item {
            case .clone:
                CloudCloneSheet(chat: chat, provider: provider, role: role, key: trimmedKey) { voice in
                    reload()
                    choose(voice.id, name: voice.name)
                    status = .ok("已保存并选中「\(voice.name)」。")
                }
                .modifier(CompanionThemeScope())
            case .rename(let voice):
                NameEntrySheet(title: "重命名音色", initial: voice.name) { name in rename(voice, to: name) }
                    .modifier(CompanionThemeScope())
            case .importID:
                NameEntrySheet(title: "填入已有音色 ID", label: "音色 ID", placeholder: "例如 S_xxxxxxxx", initial: "",
                               message: "在火山引擎控制台「声音复刻」里复刻完成的音色 ID。", confirm: "添加", limit: 256) { id in
                    importVolcano(id)
                }
                .modifier(CompanionThemeScope())
            }
        }
        .confirmationDialog("删除这个克隆音色？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { remove() }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            Text(provider == .breeze ? "会同时从你的 Breeze 账号里删除。" : "只从本机列表移除，火山控制台里的音色不受影响。")
        }
    }

    // MARK: Rows

    private func header(_ title: String, detail: String) -> some View {
        HStack {
            Text(title).font(.system(size: 14, weight: .bold, design: .rounded)).foregroundColor(theme.text)
            Spacer()
            Text(detail).font(.caption).foregroundColor(theme.secondary)
        }
    }

    private func presetRow(_ preset: PresetVoice) -> some View {
        let isSelected = preset.id == selected
        return HStack(spacing: 10) {
            Button { choose(preset.id, name: preset.name) } label: {
                HStack(spacing: 10) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.system(size: 20))
                        .foregroundColor(isSelected ? theme.accent : theme.secondary.opacity(0.6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.name).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(theme.text).lineLimit(1)
                        if !preset.note.isEmpty { Text(preset.note).font(.caption).foregroundColor(theme.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            playButton(id: preset.id) { preview(id: preset.id, clone: false, link: preset.previewURL, label: preset.name) }
        }
        .padding(.leading, 12).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(isSelected ? theme.softAccent : theme.surface.opacity(theme == .night ? 0.35 : 0.6)))
    }

    private func cloneRow(_ voice: CloudVoice) -> some View {
        let isSelected = voice.id == selected
        return HStack(spacing: 6) {
            Button { choose(voice.id, name: voice.name) } label: {
                HStack(spacing: 10) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.system(size: 20))
                        .foregroundColor(isSelected ? theme.accent : theme.secondary.opacity(0.6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(voice.name).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(theme.text).lineLimit(1)
                        Text(voice.id + (voice.postpaid == true ? " · 后付费" : ""))
                            .font(.caption).foregroundColor(theme.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            playButton(id: voice.id) { preview(id: voice.id, clone: true, link: nil, label: voice.name) }
            Menu {
                Button { preview(id: voice.id, clone: true, link: nil, label: voice.name, synthesize: true) } label: {
                    Label("用她的声音说一句", systemImage: "text.bubble")
                }
                if provider == .volcano {
                    Button { refresh(voice) } label: { Label("刷新训练状态", systemImage: "arrow.clockwise") }
                }
                Button { sheet = .rename(voice) } label: { Label("重命名", systemImage: "pencil") }
                Button(role: .destructive) { deleting = voice; confirmDelete = true } label: { Label("删除", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold)).foregroundColor(theme.secondary)
                    .frame(width: 40, height: 44)
            }
            .accessibilityLabel("\(voice.name) 的更多操作")
        }
        .padding(.leading, 12).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(isSelected ? theme.softAccent : theme.surface.opacity(theme == .night ? 0.35 : 0.6)))
    }

    private func playButton(id: String, action: @escaping () -> Void) -> some View {
        Button {
            if busy == id, player.playing { player.stopPlayback(); busy = nil } else { action() }
        } label: {
            Group {
                if busy == id && !player.playing { ProgressView().scaleEffect(0.8) }
                else { Image(systemName: busy == id && player.playing ? "stop.fill" : "play.circle.fill").font(.system(size: 22)) }
            }
            .foregroundColor(theme.accent)
            .frame(width: 44, height: 44)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("试听")
    }

    private func buttonLabel(_ title: String, symbol: String, prominent: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
            Text(title).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundColor(prominent ? .white : theme.accent)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background {
            if prominent {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.accentGradient)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.accent.opacity(0.1))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.accent.opacity(0.3), lineWidth: 0.8))
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: Actions

    private func reload() { clones = CloudVoiceStore.list(provider) }

    private func choose(_ id: String, name: String) {
        if let selection { selection.wrappedValue = id; CloudVoiceStore.rememberName(name, for: id, provider: provider) }
        else { chat.selectCloudVoice(id, name: name, provider: provider, for: role) }
        Haptics.tap()
        status = .ok("已选用「\(name)」。")
    }

    private func useCustomID() {
        let id = customID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        if id.hasPrefix("S_") {
            CloudVoiceStore.upsert(CloudVoice(id: id, provider: .volcano, name: "复刻音色 " + String(id.suffix(6))))
            reload()
        }
        choose(id, name: CloudVoiceStore.name(for: id, provider: provider) ?? id)
        customID = ""
    }

    /// 试听: official previews when the service gives one (free), otherwise a short line in that voice.
    private func preview(id: String, clone: Bool, link: String?, label: String, synthesize: Bool = false) {
        guard !trimmedKey.isEmpty else { status = .failed("请先在上方填写 \(provider.title) API Key。"); return }
        task?.cancel()
        player.stopPlayback()
        saveKey()
        busy = id
        status = .working("语音生成中…")
        let provider = provider, key = trimmedKey, line = "你好呀，我是\(chat.name(role))。今天过得怎么样？"
        task = Task {
            defer { if busy == id && !player.playing { busy = nil } }
            do {
                var audio: Data?
                if !synthesize {
                    if let link, let url = URL(string: link) {
                        let data: Data
                        if provider == .breeze { data = try await BreezeTTS.downloadPreview(url, key: key) }
                        else { data = try await CloudTTS.download(url) }
                        audio = try CloudTTS.playable(data)
                    } else if provider == .volcano, clone, let demo = try? await VolcanoTTS.status(id, key: key).demoURL, let url = URL(string: demo) {
                        // Volcano's own demo of a cloned voice is free (a real synthesis would bill a post-paid voice).
                        audio = try CloudTTS.playable(try await CloudTTS.download(url))
                    }
                }
                if audio == nil {
                    audio = try await CloudTTS.synthesize(line, target: CloudTarget(provider: provider, voiceID: id, clone: clone),
                                                          emotion: "happy", key: key)
                }
                try Task.checkCancellation()
                if let audio { try player.play(audio) }
                status = .ok("正在试听「\(label)」")
                await waitForPlayback(id)
            } catch {
                if !Task.isCancelled { status = .failed(error.localizedDescription) }
            }
        }
    }

    private func waitForPlayback(_ id: String) async {
        while !Task.isCancelled, player.playing, busy == id {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        if busy == id { busy = nil }
    }

    private func loadCatalog() {
        guard !trimmedKey.isEmpty else { status = .failed("请先在上方填写 Breeze API Key。"); return }
        saveKey()
        loadingCatalog = true
        let key = trimmedKey
        Task {
            defer { loadingCatalog = false }
            do {
                catalog = try await BreezeTTS.catalog(key: key)
                if catalog.isEmpty { status = .failed("没有找到中文公开音色。") } else { status = nil }
            } catch { status = .failed(error.localizedDescription) }
        }
    }

    private func syncBreeze() {
        guard !trimmedKey.isEmpty else { status = .failed("请先在上方填写 Breeze API Key。"); return }
        saveKey()
        busy = ""
        status = .working("正在读取账号里的音色…")
        let key = trimmedKey
        Task {
            defer { busy = nil }
            do {
                let remote = try await BreezeTTS.personal(key: key)
                let known = Set(CloudVoiceStore.list(.breeze).map(\.id))
                for voice in remote where !known.contains(voice.id) { CloudVoiceStore.upsert(voice) }
                reload()
                let added = remote.filter { !known.contains($0.id) }.count
                status = .ok(remote.isEmpty ? "账号里还没有保存的音色。" : "已同步，共 \(remote.count) 个，新增 \(added) 个。")
            } catch { status = .failed(error.localizedDescription) }
        }
    }

    private func importVolcano(_ value: String) {
        let id = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        guard !trimmedKey.isEmpty else { status = .failed("请先在上方填写火山引擎 API Key。"); return }
        saveKey()
        busy = ""
        status = .working("正在查询音色状态…")
        let key = trimmedKey
        Task {
            defer { busy = nil }
            do {
                let result = try await VolcanoTTS.status(id, key: key)
                guard result.status != 0 else { status = .failed("没有找到这个音色 ID，请确认已在控制台复刻。"); return }
                let voice = CloudVoice(id: id, provider: .volcano, name: "复刻音色 " + String(id.suffix(6)),
                                       demoURL: result.demoURL, demoSaved: Date(), postpaid: !id.hasPrefix("S_"))
                CloudVoiceStore.upsert(voice)
                reload()
                if result.ready {
                    choose(id, name: voice.name)
                    status = .ok("已添加并选中「\(voice.name)」，可在 ⋯ 里重命名。")
                } else {
                    status = result.failed ? .failed("这个音色训练失败了，请在控制台重新复刻。") : .ok("已添加，音色还在训练中，稍后点 ⋯ →「刷新训练状态」。")
                }
            } catch { status = .failed(error.localizedDescription) }
        }
    }

    private func refresh(_ voice: CloudVoice) {
        guard !trimmedKey.isEmpty else { status = .failed("请先在上方填写火山引擎 API Key。"); return }
        let key = trimmedKey
        status = .working("正在查询训练状态…")
        Task {
            do {
                let result = try await VolcanoTTS.status(voice.id, key: key)
                var updated = voice
                if let demo = result.demoURL { updated.demoURL = demo; updated.demoSaved = Date() }
                CloudVoiceStore.upsert(updated)
                reload()
                switch result.status {
                case 2, 4: status = .ok("「\(voice.name)」已就绪，可以使用。")
                case 1: status = .ok("还在训练中，请稍后再看。")
                case 3: status = .failed("训练失败，请换一段更清晰的录音重新复刻。")
                default: status = .failed("没有找到这个音色。")
                }
            } catch { status = .failed(error.localizedDescription) }
        }
    }

    private func rename(_ voice: CloudVoice, to name: String) {
        do {
            _ = try CloudVoiceStore.rename(voice, to: name)
            reload()
        } catch { status = .failed(error.localizedDescription) }
    }

    private func remove() {
        guard let voice = deleting else { return }
        deleting = nil
        player.stopPlayback()
        let wasSelected = voice.id == selected
        let key = trimmedKey
        Task {
            if provider == .breeze, !key.isEmpty {
                do { try await BreezeTTS.delete(voice.id, key: key) } catch {
                    // Already gone on the server is fine; anything else is reported but the local entry stays.
                    let text = error.localizedDescription
                    if !text.contains("404") { status = .failed("删除失败：" + text); return }
                }
            }
            CloudVoiceStore.remove(voice)
            if wasSelected { if let selection { selection.wrappedValue = "" } else { chat.selectCloudVoice("", provider: provider, for: role) } }
            reload()
            status = .ok("已删除「\(voice.name)」。")
        }
    }
}

// MARK: - Add a cloned voice

@MainActor
struct CloudCloneSheet: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var chat: ChatStore
    let provider: VoiceProvider
    let role: Companion
    let key: String
    let onFinished: (CloudVoice) -> Void

    private struct Prepared { let wav: Data; let seconds: Double; let label: String }

    @StateObject private var player = Voice()
    @State private var name = ""
    @State private var speakerID = ""
    @State private var prepared: Prepared?
    @State private var preparing = false
    @State private var working = false
    @State private var status: InlineStatus?
    @State private var task: Task<Void, Never>?
    @State private var previewID: String?
    @State private var previewAudio: Data?
    @State private var result: CloudVoice?

    private var maxSeconds: Double { provider == .volcano ? 25 : 20 }
    private var stored: [VoiceSamples.Item] { VoiceSamples.list(role) }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        InputField(title: "音色名称", text: $name, placeholder: "例如：甜甜的肥鱼")
                        if provider == .volcano {
                            InputField(title: "音色 ID（可选）", text: $speakerID, placeholder: "S_ 开头；留空 = 后付费自定义音色")
                            Text("在控制台「声音复刻」下单得到的音色槽位填在这里；留空会自动生成一个后付费音色 ID（训练免费，第一次正式说话时计费）。")
                                .font(.caption).foregroundColor(theme.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(16).glass(22)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("声音样本").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundColor(theme.text)
                        if let prepared {
                            HStack(spacing: 10) {
                                Image(systemName: "waveform").foregroundColor(theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(prepared.label).font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(theme.text).lineLimit(1)
                                    Text(String(format: "有效人声 %.1f 秒", prepared.seconds)).font(.caption).foregroundColor(theme.secondary)
                                }
                                Spacer()
                                Button {
                                    if player.playing { player.stopPlayback() } else { try? player.play(prepared.wav) }
                                } label: {
                                    Image(systemName: player.playing ? "stop.circle.fill" : "play.circle.fill").font(.system(size: 26)).foregroundColor(theme.accent)
                                        .frame(width: 44, height: 44)
                                }
                                .accessibilityLabel("播放样本")
                            }
                        } else {
                            Text("建议 10–20 秒、只有一个人说话、没有背景音乐。会自动裁掉首尾静音，最多保留 \(Int(maxSeconds)) 秒。")
                                .font(.caption).foregroundColor(theme.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 10) {
                            Button { FilePicker.present([.audio]) { url in if let url { prepare(url) } } } label: { chip("从文件选择", symbol: "folder") }
                                .buttonStyle(PressableStyle())
                            if !stored.isEmpty {
                                Menu {
                                    ForEach(stored) { item in
                                        Button(item.name) { useStored(item) }
                                    }
                                } label: { chip("用已存的样本", symbol: "tray.full") }
                            }
                        }
                        .disabled(working || preparing)
                        if preparing { InlineStatusView(status: .working("正在处理样本…")) }
                    }
                    .padding(16).glass(22)

                    if let result {
                        VStack(alignment: .leading, spacing: 12) {
                            InlineStatusView(status: .ok("「\(result.name)」已保存并选中，她之后就用这个声音说话。"))
                            HStack(spacing: 10) {
                                Button { listen(result) } label: { chip(player.playing ? "停止" : "试听", symbol: player.playing ? "stop.fill" : "play.fill") }
                                    .buttonStyle(PressableStyle())
                                Button { onFinished(result); dismiss() } label: { chip("完成", symbol: "checkmark", prominent: true) }
                                    .buttonStyle(PressableStyle())
                            }
                        }
                        .padding(16).glass(22)
                    } else if let previewID {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("试听生成好了，满意就保存。").font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                            HStack(spacing: 10) {
                                Button {
                                    if player.playing { player.stopPlayback() } else if let previewAudio { try? player.play(previewAudio) }
                                } label: { chip(player.playing ? "停止" : "再听一次", symbol: player.playing ? "stop.fill" : "play.fill") }
                                    .buttonStyle(PressableStyle())
                                Button { saveBreeze(previewID) } label: { chip("保存并使用", symbol: "checkmark", prominent: true) }
                                    .buttonStyle(PressableStyle())
                            }
                            .disabled(working)
                            Button { self.previewID = nil; previewAudio = nil; status = nil } label: {
                                Text("不满意，换个样本重来").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary)
                            }
                            .disabled(working)
                        }
                        .padding(16).glass(22)
                    } else {
                        Button { start() } label: {
                            HStack(spacing: 8) {
                                if working { ProgressView().tint(.white).scaleEffect(0.85) } else { Image(systemName: "wand.and.stars") }
                                Text(working ? "正在克隆…" : "开始克隆").font(.system(size: 15, weight: .semibold, design: .rounded))
                            }
                            .foregroundColor(.white).frame(maxWidth: .infinity, minHeight: 50)
                            .background(theme.accentGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .opacity(canStart || working ? 1 : 0.5)
                        }
                        .buttonStyle(PressableStyle())
                        .disabled(!canStart || working)
                    }
                    if let status { InlineStatusView(status: status) }
                    if let problem = player.problem { InlineStatusView(status: .failed(problem)) }
                }
                .padding(16)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle("添加\(provider.title)克隆音色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "取消" : "关闭") {
                        task?.cancel(); player.stopPlayback()
                        if let result { onFinished(result) }
                        dismiss()
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(theme.colorScheme)
        .onAppear {
            if name.isEmpty { name = "\(chat.name(role)) 的声音 \(CloudVoiceStore.list(provider).count + 1)" }
        }
        .onDisappear { task?.cancel(); player.stopPlayback() }
    }

    private var canStart: Bool {
        prepared != nil && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !key.isEmpty
    }

    private func chip(_ title: String, symbol: String, prominent: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
            Text(title).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1)
        }
        .foregroundColor(prominent ? .white : theme.accent)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background {
            if prominent { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.accentGradient) }
            else {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.accent.opacity(0.1))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.accent.opacity(0.3), lineWidth: 0.8))
            }
        }
    }

    // MARK: Steps

    private func prepare(_ url: URL) {
        let limit = maxSeconds
        let label = url.lastPathComponent
        preparing = true
        status = nil
        Task {
            defer { preparing = false }
            do {
                let value = try await Task.detached(priority: .userInitiated) { try CloudTTS.prepareSample(url, maxSeconds: limit) }.value
                prepared = Prepared(wav: value.wav, seconds: value.seconds, label: label)
            } catch { status = .failed(error.localizedDescription) }
        }
    }

    private func useStored(_ item: VoiceSamples.Item) {
        let file = VoiceSamples.file(item, for: role)
        let limit = maxSeconds
        preparing = true
        status = nil
        Task {
            defer { preparing = false }
            do {
                let value = try await Task.detached(priority: .userInitiated) { try CloudTTS.prepareStored(file, maxSeconds: limit) }.value
                prepared = Prepared(wav: value.wav, seconds: value.seconds, label: item.name)
                if name.isEmpty || name.hasPrefix(chat.name(role) + " 的声音") { name = item.name }
            } catch { status = .failed(error.localizedDescription) }
        }
    }

    private func start() {
        guard let prepared else { return }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = speakerID.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = key, provider = provider, role = role
        player.stopPlayback()
        working = true
        status = .working("正在上传样本…")
        task = Task {
            defer { working = false }
            do {
                switch provider {
                case .volcano:
                    let started = try await VolcanoTTS.clone(wav: prepared.wav, speakerID: id.isEmpty ? nil : id, key: key)
                    var current = started.status
                    if !current.ready {
                        status = .working("火山引擎正在训练音色…")
                        current = try await VolcanoTTS.waitUntilReady(current.speakerID, key: key) { seconds in
                            await MainActor.run { status = .working("火山引擎正在训练音色… \(seconds) 秒") }
                        }
                    }
                    let voice = CloudVoice(id: current.speakerID, provider: .volcano, name: String(title.prefix(40)),
                                           demoURL: current.demoURL, demoSaved: Date(), postpaid: started.postpaid)
                    CloudVoiceStore.upsert(voice)
                    chat.selectCloudVoice(voice.id, name: voice.name, provider: .volcano, for: role)
                    result = voice
                    status = nil
                    Haptics.notify(.success)
                    listen(voice)
                case .breeze:
                    let generated = try await BreezeTTS.createClonePreview(wav: prepared.wav, name: title, key: key)
                    status = .working("正在生成试听…")
                    let audio = try CloudTTS.playable(try await BreezeTTS.previewAudio(generated, key: key))
                    previewAudio = audio
                    previewID = generated
                    status = nil
                    try? player.play(audio)
                case .mimo:
                    break
                }
            } catch {
                if !Task.isCancelled { status = .failed(error.localizedDescription); Haptics.notify(.error) }
            }
        }
    }

    private func saveBreeze(_ generated: String) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = key, role = role
        player.stopPlayback()
        working = true
        status = .working("正在保存到 Breeze 账号…")
        task = Task {
            defer { working = false }
            do {
                let voice = try await BreezeTTS.savePreview(generated, name: title.isEmpty ? "我的音色" : title, key: key)
                CloudVoiceStore.upsert(voice)
                chat.selectCloudVoice(voice.id, name: voice.name, provider: .breeze, for: role)
                result = voice
                previewID = nil
                status = nil
                Haptics.notify(.success)
            } catch { status = .failed(error.localizedDescription); Haptics.notify(.error) }
        }
    }

    private func listen(_ voice: CloudVoice) {
        if player.playing { player.stopPlayback(); return }
        let key = key, provider = provider, line = "你好呀，我是\(chat.name(role))，以后就用这个声音陪你聊天啦！"
        task?.cancel()
        status = .working("语音生成中…")
        task = Task {
            do {
                var audio: Data?
                if provider == .volcano, let demo = voice.demoURL, let url = URL(string: demo) {
                    audio = try? CloudTTS.playable(try await CloudTTS.download(url))
                } else if provider == .breeze, let previewAudio {
                    audio = previewAudio
                }
                if audio == nil {
                    audio = try await CloudTTS.synthesize(line, target: CloudTarget(provider: provider, voiceID: voice.id, clone: true),
                                                          emotion: "happy", key: key)
                }
                try Task.checkCancellation()
                if let audio { try player.play(audio) }
                status = nil
            } catch {
                if !Task.isCancelled { status = .failed(error.localizedDescription) }
            }
        }
    }
}
