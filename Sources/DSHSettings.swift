import SwiftUI
import UIKit

@MainActor
struct DSHSettingsView: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var chat: ChatStore
    let role: Companion
    @State private var address: String
    @State private var token: String
    @State private var enabled: Bool
    @State private var revealToken = false
    @State private var testing = false
    @State private var status: InlineStatus?
    @State private var health: DSHBridge.Health?
    @FocusState private var focused: Field?

    private enum Field { case address, token }

    init(chat: ChatStore, role: Companion) {
        self.chat = chat
        self.role = role
        _address = State(initialValue: chat.settings.dshURL ?? "")
        _token = State(initialValue: Secrets.read(DSHBridge.tokenKey))
        _enabled = State(initialValue: chat.settings.dshEnabled == true)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("让\(chat.name(role))\n接到 DSH。")
                        .font(.system(size: 34, weight: .heavy, design: .rounded)).lineSpacing(2)
                        .foregroundStyle(theme.titleGradient)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("在电脑上运行配套的 DSH 桥接服务，让手机上的\(chat.name(role))把任务交给 DeepSeek Harness，指挥它查资料、写文件、跑命令。")
                        .font(.subheadline).foregroundColor(theme.secondary).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 6)

                Toggle(isOn: Binding(get: { enabled }, set: { setEnabled($0) })) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("DSH 模式").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundColor(theme.text)
                        Text("开启后，你发的消息会交给电脑上的 DSH，而不是 DeepSeek")
                            .font(.caption).foregroundColor(theme.secondary)
                    }
                }
                .toggleStyle(SwitchToggleStyle(tint: theme.accent))
                .padding(16).glass(22, glow: enabled)
                .flowingBorder(22, active: enabled, lineWidth: 1)
                .accessibilityIdentifier("dsh-mode")

                VStack(alignment: .leading, spacing: 12) {
                    Text("桥接服务").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("电脑地址").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary)
                        TextField("http://192.168.1.10:3210", text: $address)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focused, equals: .address).submitLabel(.next).onSubmit { focused = .token }
                            .font(.system(size: 16, design: .monospaced)).foregroundColor(theme.text)
                            .padding(.horizontal, 14).frame(minHeight: 50).background(field)
                            .accessibilityIdentifier("dsh-address")
                        Text("电脑和手机在同一 Wi-Fi；端口默认 3210，只填 IP 也可以。")
                            .font(.caption).foregroundColor(theme.secondary)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("连接令牌").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary)
                        HStack(spacing: 6) {
                            Group {
                                if revealToken { TextField("启动桥接时显示的 token", text: $token) }
                                else { SecureField("启动桥接时显示的 token", text: $token) }
                            }
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focused, equals: .token).submitLabel(.go).onSubmit { test() }
                            .font(.system(size: 16, design: .monospaced)).foregroundColor(theme.text)
                            Button { revealToken.toggle() } label: {
                                Image(systemName: revealToken ? "eye.slash" : "eye").foregroundColor(theme.secondary).frame(width: 36, height: 36)
                            }
                            .accessibilityLabel(revealToken ? "隐藏令牌" : "显示令牌")
                            Button {
                                if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty {
                                    token = pasted
                                }
                            } label: {
                                Image(systemName: "doc.on.clipboard").foregroundColor(theme.accent).frame(width: 36, height: 36)
                            }
                            .accessibilityLabel("粘贴令牌")
                        }
                        .padding(.leading, 14).padding(.trailing, 4).frame(minHeight: 50).background(field)
                    }
                    Button { test() } label: {
                        HStack(spacing: 8) {
                            if testing { ProgressView().scaleEffect(0.85) } else { Image(systemName: "bolt.horizontal.circle.fill") }
                            Text(testing ? "正在连接…" : "保存并测试连接").font(.system(size: 15, weight: .semibold, design: .rounded))
                        }
                        .foregroundColor(theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(theme.accent.opacity(0.12)))
                    }
                    .buttonStyle(PressableStyle()).disabled(testing)
                    .accessibilityIdentifier("dsh-test")
                }
                .padding(16).glass(22)

                connectionState

                if DSHBridge.session(for: role) != nil {
                    Button {
                        chat.resetDSHSession(for: role)
                        withAnimation { status = .ok("下一条消息会开始新的 DSH 会话。") }
                    } label: {
                        Label("开始新的 DSH 会话", systemImage: "plus.bubble")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(PressableStyle())
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("配置保存后随时可以从「设置 → 电脑桥接 · DSH」回来修改地址或令牌。同一个 DSH 会话会一直续接，想换话题就点「开始新的 DSH 会话」。")
                    Text("桥接服务在项目的 dsh-bridge 文件夹里，拷到电脑后双击 start-dsh-bridge.bat 启动（第一次先以管理员身份运行 allow-firewall.bat）。DSH 模式下的回复来自电脑上的 DSH 执行端，不再是\(chat.name(role))的人格；摸摸她、主动打招呼仍然是她自己。")
                    Text("权限很大：能访问这个端口并知道令牌的人，可以在你的电脑上执行 DSH 任务。只在可信 Wi-Fi 使用，令牌保密，不用时关掉桥接窗口。")
                        .foregroundColor(theme.danger.opacity(0.9))
                }
                .font(.footnote).foregroundColor(theme.secondary).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("POST http://电脑IP:3210/v1/chat")
                    Text("Header: X-Bridge-Token: 你的token")
                    Text("返回: text/event-stream")
                    Text(" ")
                    Text("首次使用请先看 dsh-bridge/README.md")
                }
                .font(.system(size: 12, design: .monospaced)).foregroundColor(theme.secondary)
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
                .textSelection(.enabled)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: status)
        }
        .background(theme.background.ignoresSafeArea())
        .navigationTitle("DSH 连接").navigationBarTitleDisplayMode(.inline)
        .tint(theme.accent)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("保存") { save(); dismiss() }.font(.body.weight(.semibold)) }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focused = nil }
            }
        }
        .onDisappear { save() }
    }

    private var field: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(theme.surface.opacity(theme == .night ? 0.55 : 0.92))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(theme.hairline.opacity(0.8), lineWidth: 0.8))
    }

    @ViewBuilder private var connectionState: some View {
        if let status {
            InlineStatusView(status: status)
        } else {
            let (color, text): (Color, String) = token.trimmingCharacters(in: .whitespaces).isEmpty
                ? (theme.secondary, "还没有连接令牌")
                : address.trimmingCharacters(in: .whitespaces).isEmpty ? (theme.secondary, "还没有填写电脑地址")
                : (Color.orange, "还没测试，点「保存并测试连接」确认一下")
            HStack(spacing: 10) {
                Circle().fill(color.opacity(0.8)).frame(width: 8, height: 8)
                Text(text).font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).frame(minHeight: 50).glass(18)
        }
    }

    private func save() {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        chat.settings.dshURL = value.isEmpty ? nil : value
        try? Secrets.save(DSHBridge.tokenKey, value: token)
    }

    private func setEnabled(_ on: Bool) {
        focused = nil
        if on {
            guard !address.trimmingCharacters(in: .whitespaces).isEmpty, !token.trimmingCharacters(in: .whitespaces).isEmpty else {
                Haptics.notify(.error)
                withAnimation { status = .failed("先填写电脑地址和连接令牌，再打开 DSH 模式。") }
                return
            }
        }
        save()
        enabled = on
        chat.settings.dshEnabled = on
        Haptics.tap(.medium)
        withAnimation { status = on ? .ok("DSH 模式已开启：你的消息会交给电脑上的 DSH。") : .ok("已切回\(chat.name(role))自己回复。") }
        if on && health == nil { test() }
    }

    private func test() {
        focused = nil
        save()
        testing = true
        withAnimation { status = .working("正在连接电脑上的桥接服务…") }
        Task {
            defer { testing = false }
            let started = Date()
            do {
                let result = try await DSHBridge.health(url: address, token: token)
                health = result
                let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
                if let version = result.dsh, !version.isEmpty {
                    let computer = result.computer.map { " · \($0)" } ?? ""
                    status = .ok("已连接\(computer) · DSH \(version) · \(elapsed) 秒\(result.busy == true ? " · 正在执行任务" : "")")
                    Haptics.notify(.success)
                } else {
                    status = .failed("桥接服务在线，但电脑上没找到 dsh。请在电脑上运行 npm i -g @deepseek-ai/dsh，或在 config.json 里改 dshCommand。")
                    Haptics.notify(.warning)
                }
            } catch {
                health = nil
                status = .failed(error.localizedDescription)
                Haptics.notify(.error)
            }
        }
    }
}
