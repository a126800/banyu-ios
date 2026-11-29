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
        SettingsCard(title: "语音回复", symbol: "waveform", caption: "三角色共用接口和密钥 · 音色分别保存") {
            Text(store.character(role).voice.status).font(.subheadline)
            Button { editing = true } label: {
                EBRow(symbol: "slider.horizontal.3", title: "平台、密钥和三角色音色")
            }.disabled(!store.ready).accessibilityIdentifier("settings-embedded-voice")
            Text("接口只需在这里选择一次，三位角色共用；角色卡仅管理人设、立绘和记忆。")
                .font(.caption).foregroundColor(.secondary)
        }
        .sheet(isPresented: $editing) { EBCharacterEditor(store: store, role: role, chat: chat, voiceFirst: true).modifier(CompanionThemeScope()) }
    }
}

// One explicit platform choice configures the three embedded characters. Their
// identifiers, presets, chats and per-provider voice selections remain independent.
@MainActor extension EBStore {
    func useSharedVoiceProvider(_ provider: EBVoiceBinding.Provider, chat: ChatStore?) throws {
        guard ready else { return }
        let updated = try archive.characters.map { original -> EBCharacter in
            guard original.voice.provider != provider else { return original }
            var character = original, binding = original.voice
            var remembered = binding.providerVoiceIDs ?? [:]
            remembered[binding.provider.rawValue] = binding.voiceID
            binding.providerVoiceIDs = remembered
            binding.provider = provider; binding.kind = .alternative
            binding.language = .chinese; binding.supportsJapaneseSynthesis = false
            binding.configurationSignature = nil; binding.endpoint = ""; binding.model = ""
            let companion = Companion(rawValue: character.id.rawValue)
            switch provider {
            case .minimax: binding = try EBMiniMax.binding(for: character.id, preserving: binding)
            case .mimo: binding.voiceID = remembered[provider.rawValue] ?? chat?.selectedVoice(for: companion)?.id ?? "default"
            case .volcano: binding.voiceID = remembered[provider.rawValue] ?? chat?.cloudVoiceID(for: companion, provider: .volcano) ?? VolcanoTTS.defaultVoice
            case .breeze: binding.voiceID = remembered[provider.rawValue] ?? chat?.cloudVoiceID(for: companion, provider: .breeze) ?? ""
            case .custom: binding.voiceID = remembered[provider.rawValue] ?? ""; binding.kind = .unconfigured
            }
            character.voice = binding
            return character
        }
        stopVoice(); archive.characters = updated; save()
    }
    func setSharedVoiceEnabled(_ enabled: Bool) {
        guard ready else { return }
        if !enabled { stopVoice() }
        var characters = archive.characters
        for i in characters.indices { characters[i].voice.enabled = enabled }
        archive.characters = characters; save()
    }
}
