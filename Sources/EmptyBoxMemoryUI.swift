import SwiftUI

@MainActor struct EBMemoryScreen: View {
    @ObservedObject var store: EBStore
    @Environment(\.companionTheme) private var theme
    @State private var draft = ""
    @State private var editing: UUID?
    @State private var pinned = true
    @State private var visible: Set<EBRole> = []

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                EBGroup(title: editing == nil ? "添加记忆" : "编辑记忆", highlighted: true) {
                    EBEditorField(text: $draft, minHeight: 100)
                        .accessibilityIdentifier("eb-memory-draft")
                    EBToggleRow(title: "固定重要记忆", isOn: $pinned)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("允许谁知道").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary)
                        HStack(spacing: 8) {
                            ForEach(EBRole.allCases.filter { $0 != store.selected }) { role in
                                EBChip(title: store.character(role).displayName, selected: visible.contains(role)) {
                                    if visible.contains(role) { visible.remove(role) } else { visible.insert(role) }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    PrimaryButton(title: editing == nil ? "保存记忆" : "保存修改", symbol: "checkmark.circle.fill") {
                        store.putMemory(id: editing, text: draft, visible: visible, pinned: pinned); draft = ""; editing = nil; visible = []
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("eb-memory-save")
                }
                EBGroup(title: "已保存 · " + store.character(store.selected).displayName) {
                    let memories = store.session.memories.filter { $0.owner == store.selected || $0.visibleTo.contains(store.selected) }
                    if memories.isEmpty {
                        Text("还没有记忆。").font(.system(size: 13)).foregroundColor(theme.secondary)
                    }
                    VStack(spacing: 10) {
                        ForEach(Array(memories.enumerated()), id: \.element.id) { index, memory in
                            EBReveal(delay: Double(index % 6) * 0.05) { VStack(alignment: .leading, spacing: 8) {
                                Text(memory.text).font(.system(size: 14)).foregroundColor(theme.text)
                                Text((memory.pinned == true ? "固定 · " : "") + (memory.sourceMessageID == nil ? "手动记忆" : "来自在场消息"))
                                    .font(.system(size: 12)).foregroundColor(theme.secondary)
                                Text("可见：" + memory.visibleTo.map { store.character($0).displayName }.sorted().joined(separator: "、"))
                                    .font(.system(size: 12)).foregroundColor(theme.secondary)
                                if let source = memory.sourceMessageID, let message = store.session.messages.first(where: { $0.id == source }) {
                                    Text("来源：" + message.chinese).font(.system(size: 12)).foregroundColor(theme.secondary).lineLimit(2)
                                }
                                HStack(spacing: 10) {
                                    Button { editing = memory.id; draft = memory.text; pinned = memory.pinned ?? false; visible = memory.visibleTo } label: {
                                        EBActionLabel(title: "编辑", symbol: "pencil", prominent: false)
                                    }.buttonStyle(PressableStyle())
                                    Spacer(minLength: 0)
                                    Button { store.removeMemory(memory.id) } label: {
                                        EBActionLabel(title: "遗忘", symbol: "trash", prominent: false, destructive: true)
                                    }.buttonStyle(PressableStyle())
                                }
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                        } }
                    }
                }
                EBGroup(title: "摘要与自动记忆") {
                    Text(store.context(for: store.selected).summary.isEmpty ? "暂无摘要" : store.context(for: store.selected).summary)
                        .font(.system(size: 13)).foregroundColor(theme.text)
                    EBToggleRow(title: "自动整理后续记忆",
                                isOn: Binding(get: { store.session.suppressAutomaticMemory != true },
                                              set: { v in store.archive.sessions[store.sessionIndex].suppressAutomaticMemory = !v; store.save() }))
                    Text("手动编辑或遗忘会清空旧摘要并暂停自动整理，避免被遗忘内容从旧记录再次提取。历史消息仍可手动删除。")
                        .font(.system(size: 12)).foregroundColor(theme.secondary)
                }
            }.padding(16)
        }
        .ebScreenChrome()
        .navigationTitle("")
        .toolbar { ToolbarItem(placement: .principal) { EBHoloTitle(text: "记忆管理", size: 16) } }
    }
}

@MainActor struct EBJournalScreen: View {
    @ObservedObject var store: EBStore
    @Environment(\.companionTheme) private var theme
    @State private var title = ""
    @State private var bodyText = ""
    @State private var editing: EBJournalEntry?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                EBGroup(title: "写下共同回忆", highlighted: true) {
                    EBTextField(title: "标题", text: $title)
                    EBEditorField(title: "内容", text: $bodyText, minHeight: 85)
                    PrimaryButton(title: "保存日记", symbol: "square.and.pencil") {
                        store.addJournal(title: title.isEmpty ? "今日记忆" : title, text: bodyText); title = ""; bodyText = ""
                    }.disabled(bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                EBGroup(title: "时间线 · " + store.character(store.selected).displayName) {
                    let items = store.experience.journal.filter { $0.role == store.selected }.sorted { $0.date > $1.date }
                    if items.isEmpty {
                        Text("还没有记录。").font(.system(size: 13)).foregroundColor(theme.secondary)
                    }
                    VStack(spacing: 10) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            EBReveal(delay: Double(index % 6) * 0.05) { VStack(alignment: .leading, spacing: 6) {
                                Text(item.title).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundColor(theme.text)
                                Text(item.text).font(.system(size: 14)).foregroundColor(theme.text)
                                Text(item.date.formatted() + " · " + item.kind).font(.system(size: 12)).foregroundColor(theme.secondary)
                                HStack(spacing: 10) {
                                    Button { editing = item } label: { EBActionLabel(title: "编辑", symbol: "pencil", prominent: false) }
                                        .buttonStyle(PressableStyle())
                                    Spacer(minLength: 0)
                                    Button { store.deleteJournal(item.id) } label: { EBActionLabel(title: "删除", symbol: "trash", prominent: false, destructive: true) }
                                        .buttonStyle(PressableStyle())
                                }
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                        } }
                    }
                }
            }.padding(16)
        }
        .ebScreenChrome()
        .navigationTitle("")
        .toolbar { ToolbarItem(placement: .principal) { EBHoloTitle(text: "共同日记", size: 16) } }
        .sheet(item: $editing) { item in
            NameEntrySheet(title: "编辑回忆", label: item.title, initial: item.text, limit: 4000) { text in
                store.updateExperience { value in if let i = value.journal.firstIndex(where: { $0.id == item.id }) { value.journal[i].text = text } }
            }.modifier(CompanionThemeScope())
        }
    }
}
