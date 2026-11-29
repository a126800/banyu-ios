import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct SyncSettings: View {
    @Environment(\.companionTheme) private var theme
    @ObservedObject var chat: ChatStore
    @AppStorage("syncFolderName") private var folder = ""
    @State private var password = ""
    @State private var choosing = false
    @State private var status: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                EBGroup(title: "同步文件夹") {
                    Button { choosing = true } label: {
                        EBRow(symbol: "folder.fill", title: folder.isEmpty ? "选择云盘文件夹" : folder, chevron: false)
                    }.buttonStyle(PressableStyle()).disabled(chat.syncing)
                    Text("在两台设备上选择同一个专用云盘文件夹，输入同一个口令，再点「立即同步」。")
                        .font(.system(size: 12)).foregroundColor(theme.secondary)
                    Text("并发操作按最后修改时间合并；已删除的聊天、记忆和人设会同步删除标记。")
                        .font(.system(size: 12)).foregroundColor(theme.secondary)
                }
                EBGroup(title: "同步口令", highlighted: true) {
                    EBSecureField(title: "至少 8 个字符", text: $password).disabled(chat.syncing)
                    PrimaryButton(title: chat.syncing ? "正在同步…" : "立即同步", symbol: "arrow.triangle.2.circlepath", busy: chat.syncing) {
                        let secret = password
                        status = nil
                        Task {
                            do { try await chat.synchronize(password: secret); status = "同步完成：已合并原角色与空盒子的聊天、记忆和人设。" }
                            catch { status = error.localizedDescription }
                        }
                    }
                    .disabled(folder.isEmpty || password.count < 8 || chat.syncing || chat.pending)
                    if let status { Text(status).font(.system(size: 12)).foregroundColor(theme.secondary) }
                    Text("同步包含空盒子三角色的聊天、记忆、人设、场景文字和日记。API密钥、声音样本、音频缓存与图片原文件不上传；换机后图片和立绘需重新导入。")
                        .font(.system(size: 12)).foregroundColor(theme.secondary)
                }
            }.padding(16)
        }
        .ebScreenChrome()
        .navigationTitle("")
        .toolbar { ToolbarItem(placement: .principal) { EBHoloTitle(text: "跨设备同步", size: 16) } }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            do { try FolderSync.connect(result.get()); status = nil }
            catch { status = error.localizedDescription }
        }
    }
}

private struct EBSecureField: View {
    @Environment(\.companionTheme) private var theme
    var title: String = ""
    @Binding var text: String
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !title.isEmpty { Text(title).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary) }
            HStack(spacing: 8) {
                Group { if revealed { TextField("", text: $text) } else { SecureField("", text: $text) } }
                    .font(.system(size: 15, design: revealed ? .monospaced : .default)).foregroundColor(theme.text)
                    .textInputAutocapitalization(.never).disableAutocorrection(true)
                Button { revealed.toggle() } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye").font(.system(size: 14)).foregroundColor(theme.secondary).frame(width: 32, height: 32)
                }.accessibilityLabel(revealed ? "隐藏口令" : "显示口令")
            }
            .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.55 : 0.92)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.hairline.opacity(0.8), lineWidth: 0.8))
        }
    }
}
