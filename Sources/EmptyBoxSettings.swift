import SwiftUI

@MainActor struct EBSettingsCharacterLink: View {
    @ObservedObject var store: EBStore
    @ObservedObject var chat: ChatStore
    let role: EBRole
    @State private var editing = false
    var body: some View {
        Button { editing = true } label: {
            EBRow(symbol: "person.crop.rectangle", title: store.character(role).displayName + " · 角色卡")
        }
        .disabled(!store.ready).accessibilityIdentifier("settings-character-" + role.rawValue)
        .sheet(isPresented: $editing) { EBCharacterEditor(store: store, role: role, chat: chat).modifier(CompanionThemeScope()) }
    }
}

@MainActor struct EBSettingsVoiceEntry: View {
    @ObservedObject var store: EBStore
    @ObservedObject var chat: ChatStore
    let role: EBRole
    @State private var editing = false
    var body: some View {
        SettingsCard(title: "语音回复", symbol: "waveform", caption: "当前角色独立配置 · 沿用各平台已保存的 Key") {
            Text(store.character(role).voice.status).font(.subheadline)
            Button { editing = true } label: {
                EBRow(symbol: "slider.horizontal.3", title: "音色、平台与试听")
            }.disabled(!store.ready).accessibilityIdentifier("settings-embedded-voice")
            Text("可选小米 MiMo、火山引擎、Breeze、MiniMax 或自定义接口。切换角色不串音色。")
                .font(.caption).foregroundColor(.secondary)
        }
        .sheet(isPresented: $editing) { EBCharacterEditor(store: store, role: role, chat: chat, voiceFirst: true).modifier(CompanionThemeScope()) }
    }
}
