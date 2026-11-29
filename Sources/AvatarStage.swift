import SwiftUI
import WebKit

struct AvatarStage: View {
    let companion: Companion
    var modelID: String?
    var mouthLevel: Double = 0
    var mouthForm: Double = 0
    var expression: String = ""
    var animated = true
    var closeUp = false
    var topInset: Double = 72
    var bottomInset: Double = 78
    var reaction: AvatarReaction?
    var state: String = "idle"
    var showsBackdrop = true
    var onInteraction: ((String) -> Void)? = nil
    @Environment(\.companionTheme) private var theme
    @State private var status: StageStatus = .loading
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if showsBackdrop {
                StageBackdrop(companion: companion, state: state, level: mouthLevel, animated: runsAnimation,
                              closeUp: closeUp, floorFromBottom: CGFloat(bottomInset) + 14)
            }
            if let role = companion.embeddedRole {
                // One of the three Empty Box characters merged into this roster: show their real
                // illustrated portrait (same art EBPortrait uses) instead of the Live2D/procedural pipeline.
                EBPortrait(character: EBCharacter(role), open: state == "speaking" && mouthLevel > 0.16, emotion: "normal")
                    .padding(.top, topInset).padding(.bottom, bottomInset)
                    .accessibilityLabel(companion.name)
            } else if companion == .deepseekChan || modelID != nil {
                if runsAnimation {
                    LiveAvatar(mouth: mouthLevel, mouthForm: mouthForm, expression: expression, state: state, closeUp: closeUp,
                               topInset: topInset, bottomInset: bottomInset, reaction: reaction,
                               modelID: modelID, modelFile: modelID.flatMap { ModelLibrary.modelFilename(for: Companion(rawValue: $0)) },
                               onInteraction: onInteraction, status: $status)
                        .id("\(attempt)-\(modelID ?? "deepseekChan")")
                        .accessibilityHidden(true)
                }
                if status != .ready || !runsAnimation {
                    if companion == .deepseekChan && modelID == nil {
                        Image("FullBodyPortrait").resizable().scaledToFit()
                            .padding(.top, topInset).padding(.bottom, bottomInset)
                            .opacity(runsAnimation ? 0.55 : 1)
                            .transition(.opacity)
                            .accessibilityLabel(companion.name)
                    } else {
                        IllustratedAvatar(companion: companion, mouthLevel: mouthLevel, animated: runsAnimation, closeUp: closeUp)
                    }
                }
                if runsAnimation && status == .loading {
                    StageLoadingBadge(title: "正在唤醒全身模型…")
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 78)
                        .task(id: attempt) {
                            try? await Task.sleep(nanoseconds: 20_000_000_000)
                            if !Task.isCancelled && status == .loading { status = .failed }
                        }
                }
                if runsAnimation && status == .failed {
                    Button {
                        status = .loading
                        attempt += 1
                    } label: {
                        Label("动画加载失败 · 重试", systemImage: "arrow.clockwise").font(.caption.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 10).glass(18)
                    }.buttonStyle(PressableStyle()).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(12)
                }
            } else {
                IllustratedAvatar(companion: companion, mouthLevel: mouthLevel, animated: animated, closeUp: closeUp)
            }
        }
        .clipped()
        .animation(.easeInOut(duration: 0.8), value: status)
        .onChange(of: animated) { enabled in if enabled { status = .loading } }
    }

    private var runsAnimation: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--theme-ui-smoke") { return false }
        #endif
        return animated
    }
}

private enum StageStatus { case loading, ready, failed }

struct AvatarReaction: Equatable, Identifiable {
    let id = UUID().uuidString
    let kind: String
}

extension Companion {
    var tint: Color {
        switch self {
        case .nari: return Color(red: 0.98, green: 0.89, blue: 0.92)
        case .yume: return Color(red: 0.87, green: 0.95, blue: 0.91)
        case .deepseekChan: return Color(red: 0.87, green: 0.94, blue: 0.99)
        default: return Color(red: 0.87, green: 0.94, blue: 0.99)
        }
    }

    var ink: Color {
        switch self {
        case .nari: return Color(red: 0.65, green: 0.18, blue: 0.31)
        case .yume: return Color(red: 0.14, green: 0.40, blue: 0.33)
        case .deepseekChan: return Color(red: 0.12, green: 0.35, blue: 0.55)
        default: return Color(red: 0.12, green: 0.35, blue: 0.55)
        }
    }
}

private struct LiveAvatar: UIViewRepresentable {
    let mouth: Double
    let mouthForm: Double
    let expression: String
    let state: String
    let closeUp: Bool
    let topInset: Double
    let bottomInset: Double
    let reaction: AvatarReaction?
    let modelID: String?
    let modelFile: String?
    let onInteraction: ((String) -> Void)?
    @Binding var status: StageStatus

    func makeCoordinator() -> Bridge { Bridge(status: $status, modelID: modelID, onInteraction: onInteraction) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(context.coordinator, forURLScheme: "avatar")
        config.userContentController.add(context.coordinator, name: "stage")
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        // Never let keyboard or safe-area changes resize or shift the stage content.
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.navigationDelegate = context.coordinator
        context.coordinator.web = web
        context.coordinator.startTilt()
        var address = "avatar://local/AvatarStage/index.html"
        if let modelID, let modelFile,
           modelID.range(of: "^[A-Za-z0-9-]{1,80}$", options: .regularExpression) != nil,
           modelFile.hasSuffix(".model3.json"), !modelFile.contains("/"), !modelFile.contains("\\") {
            var parts = URLComponents(string: address)!
            parts.queryItems = [URLQueryItem(name: "model", value: modelID), URLQueryItem(name: "file", value: modelFile)]
            address = parts.url!.absoluteString
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--render-smoke") { address += address.contains("?") ? "&check=1" : "?check=1" }
        #endif
        address += address.contains("?") ? "&smooth=" : "?smooth="
        address += Perf.smooth ? "1" : "0"
        if let url = URL(string: address) {
            LaunchGuard.mark("Live2D 舞台：开始加载")
            web.load(URLRequest(url: url))
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let bridge = context.coordinator
        guard status == .ready,
              bridge.lastMouth != mouth || bridge.lastMouthForm != mouthForm || bridge.lastExpression != expression ||
              bridge.lastState != state || bridge.lastCloseUp != closeUp || bridge.lastTop != topInset ||
              bridge.lastBottom != bottomInset || bridge.lastReaction != reaction?.id else { return }
        bridge.lastMouth = mouth
        bridge.lastMouthForm = mouthForm
        bridge.lastExpression = expression
        bridge.lastState = state
        bridge.lastCloseUp = closeUp
        bridge.lastTop = topInset; bridge.lastBottom = bottomInset
        bridge.lastReaction = reaction?.id
        if let data = try? JSONSerialization.data(withJSONObject: [mouth, expression, closeUp, topInset, bottomInset, reaction?.kind ?? "", reaction?.id ?? "", mouthForm, state]),
           let parameters = String(data: data, encoding: .utf8) {
            web.evaluateJavaScript("window.updateAvatar.apply(null, " + parameters + ")", completionHandler: nil)
        }
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Bridge) {
        coordinator.stopTilt()
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "stage")
    }

    final class Bridge: NSObject, WKURLSchemeHandler, WKScriptMessageHandler, WKNavigationDelegate {
        var lastMouth: Double?
        var lastMouthForm: Double?
        var lastExpression: String?
        var lastState: String?
        var lastCloseUp: Bool?
        var lastTop: Double?
        var lastBottom: Double?
        var lastReaction: String?
        weak var web: WKWebView?
        private var tiltTimer: Timer?
        private var ready = false
        private var lastTilt = CGPoint(x: 9, y: 9)
        private let status: Binding<StageStatus>
        private let modelID: String?
        private let onInteraction: ((String) -> Void)?

        init(status: Binding<StageStatus>, modelID: String?, onInteraction: ((String) -> Void)?) {
            self.status = status; self.modelID = modelID; self.onInteraction = onInteraction
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame else { return }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--render-smoke"),
               let dictionary = message.body as? [String: Any],
               let check = dictionary["check"] as? [String: Any] {
                Self.saveCheck(check)
                return
            }
            #endif
            if let dictionary = message.body as? [String: Any],
               let zone = dictionary["touchZone"] as? String,
               ["head", "cheek", "body"].contains(zone) {
                DispatchQueue.main.async { self.onInteraction?(zone) }
                return
            }
            guard let result = message.body as? String else { return }
            LaunchGuard.mark("Live2D 舞台：\(result == "ready" ? "加载完成" : "加载失败 \(result)")")
            ready = result == "ready"
            status.wrappedValue = result == "ready" ? .ready : .failed
            #if DEBUG
            guard ProcessInfo.processInfo.arguments.contains("--render-smoke") else { return }
            if result == "ready" {
                let script = "window.verifyAvatar().then(function(result) { window.webkit.messageHandlers.stage.postMessage({check:result}); }).catch(function(error) { window.webkit.messageHandlers.stage.postMessage({check:{error:String(error)}}); });"
                message.webView?.evaluateJavaScript(script, completionHandler: nil)
            } else {
                Self.saveCheck(["error": "Live2D did not render"])
            }
            #endif
        }

        #if DEBUG
        private static func saveCheck(_ result: [String: Any]) {
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            if let data = try? JSONSerialization.data(withJSONObject: result, options: .sortedKeys) {
                try? data.write(to: directory.appendingPathComponent("stage-check.json"), options: .atomic)
            }
        }
        #endif

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            decisionHandler(url?.scheme == "avatar" && url?.host == "local" && url?.path == "/AvatarStage/index.html" ? .allow : .cancel)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            LaunchGuard.mark("Live2D 舞台：网页进程被系统结束（多为内存不足）")
            ready = false; status.wrappedValue = .failed
        }

        /// Streams phone tilt to the stage so her eyes and body follow the device (15 Hz, only when changed).
        func startTilt() {
            guard tiltTimer == nil, !Perf.smooth, !UIAccessibility.isReduceMotionEnabled else { return }
            DeviceTilt.shared.start()
            tiltTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in self?.pushTilt() }
        }

        func stopTilt() {
            guard let timer = tiltTimer else { return }
            timer.invalidate()
            tiltTimer = nil
            DeviceTilt.shared.stop()
        }

        private func pushTilt() {
            guard ready, let web else { return }
            let value = DeviceTilt.shared.value
            guard abs(value.x - lastTilt.x) > 0.01 || abs(value.y - lastTilt.y) > 0.01 else { return }
            lastTilt = value
            let script = String(format: "window.setAvatarTilt&&window.setAvatarTilt(%.3f,%.3f)", Double(value.x), Double(value.y))
            web.evaluateJavaScript(script, completionHandler: nil)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            status.wrappedValue = .failed
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            status.wrappedValue = .failed
        }

        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let url = task.request.url, url.host == "local",
                  let base = Bundle.main.resourceURL else {
                task.didFailWithError(URLError(.badURL)); return
            }
            let path = url.pathComponents.dropFirst()
            guard path.count >= 2, let directory = path.first,
                  ["DeepSeekChan", "AvatarStage", "Models"].contains(directory),
                  !path.contains(where: { $0 == ".." || $0 == "." || $0.contains("/") }) else {
                task.didFailWithError(URLError(.badURL)); return
            }
            let root: URL
            let components: ArraySlice<String>
            if directory == "Models" {
                guard let modelID, path.count >= 3, path.dropFirst().first == modelID,
                      ["json", "moc3", "png", "jpg", "jpeg", "webp", "wav", "mp3"].contains(url.pathExtension.lowercased()) else {
                    task.didFailWithError(URLError(.badURL)); return
                }
                root = ModelLibrary.root.appendingPathComponent(modelID, isDirectory: true)
                components = path.dropFirst(2)
            } else { root = base; components = path }
            let file = components.reduce(root) { $0.appendingPathComponent($1) }.resolvingSymlinksInPath().standardizedFileURL
            guard file.path.hasPrefix(root.resolvingSymlinksInPath().standardizedFileURL.path + "/") else {
                task.didFailWithError(URLError(.badURL)); return
            }
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
                task.didFailWithError(URLError(.fileDoesNotExist)); return
            }
            let formats = ["html": "text/html", "js": "text/javascript", "json": "application/json", "png": "image/png"]
            let mime = formats[file.pathExtension] ?? "application/octet-stream"
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": mime, "Content-Length": String(data.count), "Access-Control-Allow-Origin": "*"
            ]) else {
                task.didFailWithError(URLError(.badServerResponse)); return
            }
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { }
    }
}
