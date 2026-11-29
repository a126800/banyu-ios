import SwiftUI

@MainActor
struct PersonaEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionTheme) private var theme
    @ObservedObject var chat: ChatStore
    let role: Companion?
    var onSaved: ((Companion) -> Void)? = nil
    @State private var value: Persona
    @State private var problem: String?

    init(chat: ChatStore, role: Companion? = nil, onSaved: ((Companion) -> Void)? = nil) {
        self.chat = chat; self.role = role
        self.onSaved = onSaved
        var draft = role.map { chat.persona(for: $0) } ?? Persona(for: .deepseekChan)
        if role == nil { draft.name = ""; draft.subtitle = ""; draft.profile = ""; draft.greeting = "你好，很高兴认识你。" }
        _value = State(initialValue: draft)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                EBGroup(title: "基本信息") {
                    EBTextField(title: "角色名字", text: $value.name).accessibilityIdentifier("persona-name")
                    EBTextField(title: "一句话介绍", text: $value.subtitle)
                }
                EBGroup(title: "人设 · 性格、经历、关系和说话方式", highlighted: true) {
                    EBEditorField(text: $value.profile, minHeight: 180)
                        .accessibilityLabel("角色人设").accessibilityIdentifier("persona-profile")
                    Text("可以直接粘贴完整人设。保存后，下一次回复就会读取。").font(.system(size: 12)).foregroundColor(theme.secondary)
                }
                EBGroup(title: "开场白") {
                    EBEditorField(text: $value.greeting, minHeight: 80).accessibilityLabel("开场白")
                    Text("仅用于没有聊天记录的新对话，已有历史会保留。").font(.system(size: 12)).foregroundColor(theme.secondary)
                }
                if role == nil || !Companion.allCases.contains(role!) {
                    EBGroup(title: "使用已有外观") {
                        HStack {
                            Text("角色外观").font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                            Spacer()
                            Picker("角色外观", selection: $value.appearance) {
                                ForEach(Companion.allCases) { Text($0.name).tag($0) }
                            }.pickerStyle(.menu).tint(theme.accent).labelsHidden()
                        }
                        .padding(.horizontal, 12).frame(minHeight: 46)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                        Text("新增人设拥有独立聊天、记忆和声音样本。外观复用现有模型；修改文字不会生成新立绘。")
                            .font(.system(size: 12)).foregroundColor(theme.secondary)
                    }
                }
                if let problem { Text(problem).font(.system(size: 13)).foregroundColor(theme.danger) }
                VStack(spacing: 10) {
                    PrimaryButton(title: "保存人设", symbol: "checkmark.circle.fill") {
                        do { let saved = try chat.savePersona(value, for: role); onSaved?(saved); dismiss() }
                        catch { problem = error.localizedDescription }
                    }
                    .disabled(chat.pending || value.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || value.profile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("save-persona")
                    if let role = role, Companion.allCases.contains(role), chat.personas[role.id] != nil {
                        EBSecondaryButton(title: "恢复内置人设", symbol: "arrow.counterclockwise", destructive: true) {
                            do { try chat.resetPersona(for: role); value = chat.persona(for: role) }
                            catch { problem = error.localizedDescription }
                        }.disabled(chat.pending)
                    }
                }
            }.padding(16)
        }
        .ebScreenChrome()
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .principal) { EBHoloTitle(text: role == nil ? "新增人设" : "编辑人设", size: 16) }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                    .accessibilityIdentifier("persona-keyboard-done")
            }
        }
    }
}

@MainActor
struct MemoryManager: View {
    @Environment(\.companionTheme) private var theme
    @ObservedObject var chat: ChatStore
    let role: Companion
    @State private var draft = ""
    @State private var editing: UUID?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                EBGroup(title: editing == nil ? "添加想让角色记住的事" : "编辑记忆", highlighted: true) {
                    EBEditorField(text: $draft, minHeight: 130)
                        .accessibilityLabel("记忆内容").accessibilityIdentifier("memory-draft")
                    Text("例如：我的称呼是小林，喜欢拿铁，不吃香菜。记忆只用于当前角色。")
                        .font(.system(size: 12)).foregroundColor(theme.secondary)
                    HStack(spacing: 10) {
                        PrimaryButton(title: editing == nil ? "添加记忆" : "保存修改", symbol: "checkmark.circle.fill") {
                            do { try chat.putMemory(id: editing, text: draft, for: role); draft = ""; editing = nil; problem = nil }
                            catch { problem = error.localizedDescription }
                        }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("save-memory")
                        if editing != nil {
                            EBSecondaryButton(title: "取消编辑", symbol: "xmark") { editing = nil; draft = ""; problem = nil }
                        }
                    }
                    if let problem { Text(problem).font(.system(size: 13)).foregroundColor(theme.danger) }
                }
                EBGroup(title: "已保存 · \(chat.name(role))") {
                    let facts = chat.conversation(for: role).memories
                    if facts.isEmpty {
                        Text("还没有记忆，可以在上方添加。").font(.system(size: 13)).foregroundColor(theme.secondary)
                    }
                    VStack(spacing: 10) {
                        ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                            EBReveal(delay: Double(index % 6) * 0.05) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(fact.text).font(.system(size: 14)).foregroundColor(theme.text).textSelection(.enabled)
                                    HStack {
                                        EBBadge(text: fact.manual ? "手动记忆 · 每次回复都会读取" : "自动提取")
                                        Spacer()
                                        Button { editing = fact.id; draft = fact.text; problem = nil } label: {
                                            EBActionLabel(title: "编辑", symbol: "pencil", prominent: false)
                                        }.buttonStyle(PressableStyle())
                                        Button {
                                            chat.removeMemory(fact.id, for: role)
                                            if editing == fact.id { editing = nil; draft = "" }
                                        } label: {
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
        .toolbar { ToolbarItem(placement: .principal) { EBHoloTitle(text: "记忆管理", size: 16) } }
    }
}
