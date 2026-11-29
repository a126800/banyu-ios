import SwiftUI
import UIKit
import WebKit
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

// MARK: - Built-in pack: poses of the Live2D model + caption + doodles

enum StickerDecor { case hearts, sparkles, question, exclaim, sweat, zzz, anger, notes }

struct StickerSpec {
    let id: String
    let caption: String
    let decor: StickerDecor
    let params: [String: Double]

    /// Version of the built-in pack; bump to regenerate after changing poses or captions.
    static let packVersion = 1

    static let pack: [StickerSpec] = [
        StickerSpec(id: "在呢", caption: "在呢♡", decor: .hearts, params: [
            "EyeSmile": 1, "ParamEyeLOpen": 0.9, "ParamEyeROpen": 0.9, "ParamMouthForm": 1, "ParamMouthOpenY": 0.35,
            "JawOpen": 0.2, "key7": 0.5, "AngleZ": 10, "AngleX": 6, "ParamBrowLY": 0.3, "ParamBrowRY": 0.3]),
        StickerSpec(id: "嘿嘿", caption: "嘿嘿", decor: .sparkles, params: [
            "key5": 1, "ParamMouthOpenY": 0.55, "ParamMouthForm": 1, "AngleZ": -8, "key7": 0.4]),
        StickerSpec(id: "干嘛", caption: "干嘛", decor: .question, params: [
            "ParamEyeBallX": 0.5, "ParamMouthForm": -0.2, "Mouthpucker": 0.6, "ParamBrowLY": 0.5, "ParamBrowRY": -0.2,
            "AngleZ": 12, "AngleX": -10]),
        StickerSpec(id: "哼", caption: "哼！", decor: .anger, params: [
            "CheeckPuff": 1, "ParamBrowLY": -0.8, "ParamBrowRY": -0.8, "ParamEyeLOpen": 0.65, "ParamEyeROpen": 0.65,
            "AngleZ": -12, "AngleX": -18, "ParamEyeBallX": -0.6, "ParamMouthForm": -0.6]),
        StickerSpec(id: "呜呜", caption: "呜呜…", decor: .sweat, params: [
            "key2": 1, "BrowInnerUp": 1, "ParamBrowLY": -0.3, "ParamBrowRY": -0.3, "ParamMouthForm": -1,
            "ParamMouthOpenY": 0.3, "AngleY": -8]),
        StickerSpec(id: "爱你", caption: "爱你！", decor: .hearts, params: [
            "key4": 1, "ParamMouthOpenY": 0.5, "ParamMouthForm": 1, "key7": 0.7, "Movement2": 1, "AngleZ": 8]),
        StickerSpec(id: "害羞", caption: "害羞", decor: .hearts, params: [
            "key7": 1, "EyeSmile": 0.5, "ParamEyeBallY": -0.6, "ParamEyeBallX": 0.4, "AngleY": -10, "AngleZ": -10,
            "Movement2": 1, "ParamMouthForm": 0.4]),
        StickerSpec(id: "思考中", caption: "思考中…", decor: .question, params: [
            "key8": 1, "Movement3": 1, "ParamEyeBallY": 0.8, "ParamEyeBallX": -0.5, "AngleY": 8, "AngleZ": 8,
            "Mouthpucker": 0.5, "ParamBrowLY": 0.5]),
        StickerSpec(id: "晕了", caption: "晕了", decor: .sweat, params: [
            "key3": 1, "key13": 1, "ParamMouthOpenY": 0.4, "ParamMouthForm": -0.4, "AngleZ": 14]),
        StickerSpec(id: "绝了", caption: "绝了!?", decor: .exclaim, params: [
            "ParamEyeLOpen": 1.35, "ParamEyeROpen": 1.35, "ParamBrowLY": 1, "ParamBrowRY": 1, "ParamMouthOpenY": 0.9,
            "JawOpen": 0.8, "ParamMouthForm": -0.3, "AngleY": 6]),
        StickerSpec(id: "就这", caption: "就这？", decor: .sparkles, params: [
            "key6": 1, "ParamMouthForm": 1, "AngleZ": 12, "AngleY": 6, "ParamBrowLY": 0.4, "ParamBrowRY": -0.3]),
        StickerSpec(id: "无语", caption: "无语…", decor: .sweat, params: [
            "key1": 1, "ParamEyeLOpen": 0.45, "ParamEyeROpen": 0.45, "ParamMouthForm": -0.5, "ParamBrowLY": -0.3,
            "ParamBrowRY": -0.3]),
        StickerSpec(id: "慌了", caption: "慌了慌了", decor: .sweat, params: [
            "key13": 1, "BrowInnerUp": 0.8, "ParamMouthForm": -0.6, "ParamMouthOpenY": 0.15, "AngleX": 12,
            "ParamEyeBallX": -0.7]),
        StickerSpec(id: "晚安", caption: "晚安～", decor: .zzz, params: [
            "ParamEyeLOpen": 0, "ParamEyeROpen": 0, "EyeSmile": 1, "ParamMouthForm": 0.6, "AngleZ": 16, "AngleY": -6,
            "key7": 0.4]),
        StickerSpec(id: "收到", caption: "收到！", decor: .sparkles, params: [
            "ParamEyeLOpen": 0, "ParamEyeROpen": 1, "EyeSmile": 0.3, "ParamMouthOpenY": 0.6, "ParamMouthForm": 1,
            "Movement3": 1, "AngleZ": -6]),
        StickerSpec(id: "嘻嘻", caption: "嘻嘻", decor: .notes, params: [
            "key9": 1, "ParamMouthOpenY": 0.5, "ParamMouthForm": 1, "EyeSmile": 0.8]),
        StickerSpec(id: "摸鱼中", caption: "摸鱼中", decor: .notes, params: [
            "Movement1": 1, "EyeSmile": 1, "ParamMouthForm": 0.8, "AngleZ": 10, "ParamEyeBallX": 0.5]),
        StickerSpec(id: "学霸模式", caption: "学霸模式", decor: .sparkles, params: [
            "key11": 1, "Movement3": 1, "ParamMouthForm": 0.3, "ParamBrowLY": 0.4, "ParamBrowRY": 0.4])
    ]
}

enum StickerComposer {
    static let side: CGFloat = 360

    /// White die-cut outline, the pose, two doodles and a hand-lettered caption.
    static func compose(_ figure: UIImage, spec: StickerSpec) -> Data? {
        let size = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let inset = CGRect(x: 14, y: 10, width: side - 28, height: side - 28)
        let silhouette = UIGraphicsImageRenderer(size: size, format: format).image { context in
            figure.draw(in: inset)
            context.cgContext.setBlendMode(.sourceIn)
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.saveGState()
            cg.setShadow(offset: .zero, blur: 6, color: UIColor(white: 0, alpha: 0.18).cgColor)
            for step in 0..<16 {
                let angle = Double(step) / 16 * 2 * Double.pi
                silhouette.draw(at: CGPoint(x: cos(angle) * 7, y: sin(angle) * 7))
            }
            cg.restoreGState()
            figure.draw(in: inset)
            drawDecor(spec.decor, in: cg)
            drawCaption(spec.caption, in: cg)
        }
        return image.pngData()
    }

    private static func symbol(_ name: String, _ color: UIColor, _ point: CGFloat, at center: CGPoint, angle: CGFloat, in cg: CGContext) {
        let configuration = UIImage.SymbolConfiguration(pointSize: point, weight: .heavy)
        guard let base = UIImage(systemName: name, withConfiguration: configuration) else { return }
        let outline = base.withTintColor(.white, renderingMode: .alwaysOriginal)
        let fill = base.withTintColor(color, renderingMode: .alwaysOriginal)
        cg.saveGState()
        cg.translateBy(x: center.x, y: center.y)
        cg.rotate(by: angle)
        let origin = CGPoint(x: -base.size.width / 2, y: -base.size.height / 2)
        for step in 0..<8 {
            let a = Double(step) / 8 * 2 * Double.pi
            outline.draw(at: CGPoint(x: origin.x + cos(a) * 3, y: origin.y + sin(a) * 3))
        }
        fill.draw(at: origin)
        cg.restoreGState()
    }

    private static func drawDecor(_ decor: StickerDecor, in cg: CGContext) {
        let pink = UIColor(red: 1, green: 0.42, blue: 0.6, alpha: 1)
        let yellow = UIColor(red: 1, green: 0.78, blue: 0.2, alpha: 1)
        let blue = UIColor(red: 0.35, green: 0.68, blue: 1, alpha: 1)
        let orange = UIColor(red: 1, green: 0.6, blue: 0.15, alpha: 1)
        let red = UIColor(red: 0.95, green: 0.28, blue: 0.3, alpha: 1)
        let left = CGPoint(x: 52, y: 70), right = CGPoint(x: side - 50, y: 58), small = CGPoint(x: side - 78, y: 122)
        switch decor {
        case .hearts:
            symbol("heart.fill", pink, 40, at: right, angle: 0.25, in: cg)
            symbol("heart.fill", pink, 26, at: left, angle: -0.3, in: cg)
        case .sparkles:
            symbol("sparkle", yellow, 42, at: right, angle: 0.1, in: cg)
            symbol("sparkle", yellow, 26, at: left, angle: -0.2, in: cg)
            symbol("sparkle", yellow, 18, at: small, angle: 0, in: cg)
        case .question:
            symbol("questionmark", orange, 46, at: right, angle: 0.25, in: cg)
            symbol("questionmark", orange, 28, at: small, angle: -0.15, in: cg)
        case .exclaim:
            symbol("exclamationmark", red, 48, at: right, angle: 0.2, in: cg)
            symbol("questionmark", orange, 32, at: CGPoint(x: side - 88, y: 70), angle: -0.25, in: cg)
            symbol("bolt.fill", yellow, 26, at: left, angle: -0.3, in: cg)
        case .sweat:
            symbol("drop.fill", blue, 34, at: right, angle: 0.35, in: cg)
            symbol("drop.fill", blue, 22, at: left, angle: -0.4, in: cg)
        case .zzz:
            symbol("zzz", blue, 40, at: right, angle: -0.1, in: cg)
            symbol("moon.stars.fill", yellow, 28, at: left, angle: -0.2, in: cg)
        case .anger:
            symbol("flame.fill", red, 36, at: right, angle: 0.2, in: cg)
            symbol("bolt.fill", yellow, 24, at: left, angle: -0.3, in: cg)
        case .notes:
            symbol("music.note", pink, 38, at: right, angle: 0.2, in: cg)
            symbol("music.note", blue, 24, at: left, angle: -0.25, in: cg)
        }
    }

    private static func drawCaption(_ text: String, in cg: CGContext) {
        var font = UIFont.systemFont(ofSize: 54, weight: .black)
        if let rounded = font.fontDescriptor.withDesign(.rounded) { font = UIFont(descriptor: rounded, size: 54) }
        let ink = UIColor(red: 0.08, green: 0.12, blue: 0.28, alpha: 1)
        var measured = (text as NSString).size(withAttributes: [.font: font])
        if measured.width > side - 40 {
            font = font.withSize(54 * (side - 40) / measured.width)
            measured = (text as NSString).size(withAttributes: [.font: font])
        }
        cg.saveGState()
        cg.translateBy(x: side / 2, y: side - 52)
        cg.rotate(by: -0.05)
        let origin = CGPoint(x: -measured.width / 2, y: -measured.height / 2)
        (text as NSString).draw(at: origin, withAttributes: [.font: font, .strokeColor: UIColor.white, .strokeWidth: 22])
        (text as NSString).draw(at: origin, withAttributes: [.font: font, .foregroundColor: ink])
        cg.restoreGState()
    }
}

// MARK: - Store

@MainActor
final class StickerStore: ObservableObject {
    static let shared = StickerStore()

    @Published private(set) var items: [StickerLibrary.Item] = []
    private let root: URL
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("PocketCompanion/Stickers", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: root.appendingPathComponent("index.json")),
           let saved = try? JSONDecoder().decode([StickerLibrary.Item].self, from: data) {
            items = saved.filter { $0.file.map { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) } ?? false }
        }
    }

    var builtinReady: Bool {
        UserDefaults.standard.integer(forKey: "stickerPackVersion") >= StickerSpec.packVersion && items.contains(where: \.builtin)
    }

    /// Ids and meanings handed to the model, e.g. "在呢=在呢♡".
    var promptList: [String] { items.map { $0.id == $0.title ? $0.id : "\($0.id)=\($0.title)" } }

    /// Built-in sticker that fits an emotion, used when the model forgot to choose one.
    func fallback(for emotion: String?) -> StickerLibrary.Item? {
        let wanted: [String]
        switch emotion {
        case "happy": wanted = ["嘿嘿", "在呢", "嘻嘻"]
        case "excited": wanted = ["绝了", "嘿嘿", "收到"]
        case "shy": wanted = ["害羞", "爱你"]
        case "angry": wanted = ["哼"]
        case "surprised": wanted = ["绝了", "慌了"]
        case "smug": wanted = ["就这", "学霸模式"]
        case "confused": wanted = ["干嘛", "思考中", "晕了"]
        case "sad": wanted = ["呜呜"]
        default: wanted = ["在呢", "嘻嘻", "摸鱼中", "收到"]
        }
        for id in wanted.shuffled() { if let item = items.first(where: { $0.id == id }) { return item } }
        return items.filter(\.builtin).randomElement() ?? items.randomElement()
    }

    func image(for item: StickerLibrary.Item) -> UIImage? {
        guard let file = item.file else { return nil }
        if let cached = cache.object(forKey: file as NSString) { return cached }
        guard let image = UIImage(contentsOfFile: root.appendingPathComponent(file).path) else { return nil }
        cache.setObject(image, forKey: file as NSString)
        return image
    }

    func installBuiltin(_ made: [(StickerSpec, Data)]) throws {
        guard !made.isEmpty else { throw AppError.message("没有生成任何表情。") }
        for old in items where old.builtin { remove(old) }
        var fresh: [StickerLibrary.Item] = []
        for (spec, data) in made {
            let file = "builtin-" + UUID().uuidString.lowercased() + ".png"
            try data.write(to: root.appendingPathComponent(file), options: .atomic)
            fresh.append(StickerLibrary.Item(id: spec.id, title: spec.caption, symbol: "🐟", file: file, builtin: true))
        }
        items = fresh + items.filter { !$0.builtin }
        try save()
        UserDefaults.standard.set(StickerSpec.packVersion, forKey: "stickerPackVersion")
    }

    @discardableResult
    func addUser(_ data: Data) throws -> StickerLibrary.Item {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 480
              ] as CFDictionary),
              let png = UIImage(cgImage: thumb).pngData() else {
            throw AppError.message("这张图片无法作为表情。")
        }
        let number = (items.filter { !$0.builtin }.count) + 1
        let short = String(UUID().uuidString.lowercased().prefix(6))
        let file = "user-\(short)-\(UUID().uuidString.lowercased()).png"
        try png.write(to: root.appendingPathComponent(file), options: .atomic)
        let item = StickerLibrary.Item(id: "u" + short, title: "表情\(number)", symbol: "🖼️", file: file, builtin: false)
        items.append(item)
        try save()
        return item
    }

    func rename(_ item: StickerLibrary.Item, to title: String) throws {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 12 else { throw AppError.message("表情名称需为 1–12 个字。") }
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].title = value
        try save()
    }

    func delete(_ item: StickerLibrary.Item) throws {
        remove(item)
        items.removeAll { $0.id == item.id }
        try save()
    }

    private func remove(_ item: StickerLibrary.Item) {
        guard let file = item.file else { return }
        cache.removeObject(forKey: file as NSString)
        try? FileManager.default.removeItem(at: root.appendingPathComponent(file))
    }

    private func save() throws {
        try JSONEncoder().encode(items).write(to: root.appendingPathComponent("index.json"), options: .atomic)
    }
}

// MARK: - Studio: renders the poses in a small Live2D view

struct StickerStudioView: UIViewRepresentable {
    let specs: [StickerSpec]
    let onProgress: (Int) -> Void
    let onFinish: ([(StickerSpec, Data)], Error?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(specs: specs, onProgress: onProgress, onFinish: onFinish) }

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
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.navigationDelegate = context.coordinator
        LaunchGuard.mark("表情包拍摄开始")
        if let url = URL(string: "avatar://local/AvatarStage/index.html?studio=1") { web.load(URLRequest(url: url)) }
        context.coordinator.timeout = Task { @MainActor [weak coordinator = context.coordinator] in
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            coordinator?.fail(AppError.message("生成超时了，请重试。"))
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.timeout?.cancel()
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "stage")
    }

    final class Coordinator: NSObject, WKURLSchemeHandler, WKScriptMessageHandler, WKNavigationDelegate {
        private let specs: [StickerSpec]
        private let onProgress: (Int) -> Void
        private let onFinish: ([(StickerSpec, Data)], Error?) -> Void
        private var made: [(StickerSpec, Data)] = []
        private var finished = false
        var timeout: Task<Void, Never>?

        init(specs: [StickerSpec], onProgress: @escaping (Int) -> Void, onFinish: @escaping ([(StickerSpec, Data)], Error?) -> Void) {
            self.specs = specs; self.onProgress = onProgress; self.onFinish = onFinish
        }

        func fail(_ error: Error) {
            guard !finished else { return }
            finished = true
            timeout?.cancel()
            onFinish(made, error)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, !finished,
                  let body = message.body as? [String: Any], let kind = body["studio"] as? String else { return }
            switch kind {
            case "ready":
                let payload = specs.map { ["id": $0.id, "params": $0.params] as [String: Any] }
                guard let data = try? JSONSerialization.data(withJSONObject: payload),
                      let json = String(data: data, encoding: .utf8) else { fail(AppError.message("表情参数无效。")); return }
                message.webView?.evaluateJavaScript("window.runStickerStudio(" + json + ")", completionHandler: nil)
            case "sticker":
                guard let id = body["id"] as? String, let spec = specs.first(where: { $0.id == id }),
                      let url = body["data"] as? String, let comma = url.firstIndex(of: ","),
                      let raw = Data(base64Encoded: String(url[url.index(after: comma)...])),
                      let figure = UIImage(data: raw), let sticker = StickerComposer.compose(figure, spec: spec) else { return }
                made.append((spec, sticker))
                onProgress(made.count)
            case "done":
                finished = true
                timeout?.cancel()
                onFinish(made, made.isEmpty ? AppError.message("没有生成任何表情。") : nil)
            default:
                fail(AppError.message("表情生成失败：" + ((body["message"] as? String) ?? "未知错误")))
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            decisionHandler(url?.scheme == "avatar" && url?.host == "local" && url?.path == "/AvatarStage/index.html" ? .allow : .cancel)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail(AppError.message("生成时内存不足，请关掉其他 App 后重试。")) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }

        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let url = task.request.url, url.host == "local", let base = Bundle.main.resourceURL else {
                task.didFailWithError(URLError(.badURL)); return
            }
            let path = Array(url.pathComponents.dropFirst())
            guard path.count >= 2, ["DeepSeekChan", "AvatarStage"].contains(path[0]),
                  !path.contains(where: { $0 == ".." || $0 == "." || $0.contains("/") }) else {
                task.didFailWithError(URLError(.badURL)); return
            }
            let file = path.reduce(base) { $0.appendingPathComponent($1) }.standardizedFileURL
            guard file.path.hasPrefix(base.standardizedFileURL.path + "/"),
                  let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
                task.didFailWithError(URLError(.fileDoesNotExist)); return
            }
            let formats = ["html": "text/html", "js": "text/javascript", "json": "application/json", "png": "image/png"]
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": formats[file.pathExtension] ?? "application/octet-stream",
                "Content-Length": String(data.count), "Access-Control-Allow-Origin": "*"
            ]) else { task.didFailWithError(URLError(.badServerResponse)); return }
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }
}

// MARK: - Views

@MainActor
struct StickerImage: View {
    @ObservedObject private var store = StickerStore.shared
    let item: StickerLibrary.Item
    var size: CGFloat = 120

    var body: some View {
        Group {
            if let image = store.image(for: item) {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Text(item.symbol).font(.system(size: size * 0.45))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("表情：" + item.title)
    }
}

/// "大肥鱼的表情": how often she sends stickers, the pack itself, and your own additions.
@MainActor
struct StickerPanel: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var chat: ChatStore
    @ObservedObject private var store = StickerStore.shared
    var onPick: ((StickerLibrary.Item) -> Void)? = nil
    @State private var generating = false
    @State private var progress = 0
    @State private var status: InlineStatus?
    @State private var picking = false
    @State private var renaming: StickerLibrary.Item?
    @State private var newName = ""
    @State private var naming = false

    private static let frequencies: [(Int, String)] = [(1, "每轮对话"), (2, "每两轮对话"), (3, "每三轮对话"),
                                                       (5, "每五轮对话"), (10, "每十轮对话"), (0, "不发")]
    private let columns = [GridItem(.adaptive(minimum: 76, maximum: 120), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 6) {
                    Text("\(chat.name(chat.companion))的表情").font(.system(size: 24, weight: .heavy, design: .rounded))
                        .foregroundStyle(theme.titleGradient)
                    Text(onPick == nil ? "这些是她自己的表情，聊天时会挑合适的发给你。也可以给她加几张。"
                                       : "点一张发给她；长按可以改名或删除。")
                        .font(.subheadline).foregroundColor(theme.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                frequencyCard
                if generating || !store.builtinReady { studioCard }
                if let status { InlineStatusView(status: status) }
                LazyVGrid(columns: columns, spacing: 10) {
                    Button { picking = true } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "plus").font(.system(size: 26, weight: .medium))
                            Text("添加").font(.system(size: 12, weight: .medium))
                        }
                        .foregroundColor(theme.accent)
                        .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(theme.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("添加表情")
                    ForEach(store.items) { item in
                        Button {
                            if let onPick { Haptics.tap(); onPick(item) }
                        } label: {
                            StickerImage(item: item, size: 96)
                                .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                                .padding(4)
                                .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(Color.white.opacity(theme == .night ? 0.92 : 1)))
                                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(theme.hairline.opacity(0.6), lineWidth: 0.6))
                        }
                        .buttonStyle(PressableStyle())
                        .contextMenu {
                            Text(item.title)
                            Button { renaming = item; newName = item.title; naming = true } label: { Label("改名", systemImage: "pencil") }
                            Button(role: .destructive) { delete(item) } label: { Label("删除", systemImage: "trash") }
                        }
                    }
                }
                Text("她会按表情的名字挑选，名字起得越准越会用（长按可改名）。自己添加的图片会缩小到 480 像素保存在本机。")
                    .font(.caption).foregroundColor(theme.secondary)
                if store.builtinReady && !generating {
                    Button { start() } label: {
                        Label("重新生成内置表情", systemImage: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
        }
        .background(theme.background.ignoresSafeArea())
        .tint(theme.accent)
        .onAppear { if !store.builtinReady && !generating { start() } }
        .sheet(isPresented: $picking) {
            StickerPhotoPicker { results in
                picking = false
                Task { await add(results) }
            }
        }
        .alert("给表情改名", isPresented: $naming) {
            TextField("比如：在呢、晚安、委屈", text: $newName)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let item = renaming {
                    do { try store.rename(item, to: newName) } catch { status = .failed(error.localizedDescription) }
                }
                renaming = nil
            }
        }
    }

    private var frequencyCard: some View {
        let current = chat.settings.stickerEvery ?? 3
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("发表情频率").font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundColor(theme.text)
                Spacer()
                Text(Self.frequencies.first { $0.0 == current }?.1 ?? "每三轮对话")
                    .font(.system(size: 15, weight: .bold, design: .rounded)).foregroundColor(theme.accent)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Self.frequencies, id: \.0) { option in
                    let selected = option.0 == current
                    Button {
                        Haptics.tap()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { chat.settings.stickerEvery = option.0 }
                    } label: {
                        Text(option.1).font(.system(size: 14, weight: selected ? .semibold : .regular, design: .rounded))
                            .foregroundColor(selected ? .white : theme.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.accentGradient)
                                        .shadow(color: theme.glow.opacity(0.35), radius: 8, x: 0, y: 3)
                                } else {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.5 : 0.95))
                                }
                            }
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            Text(current == 0 ? "她不会主动发表情，你仍然可以发给她。" : "每 \(current) 轮对话最多一张；到点后她也可以选择不发。")
                .font(.caption).foregroundColor(theme.secondary)
        }
        .padding(16).glass(22)
    }

    private var studioCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white)
                if generating {
                    StickerStudioView(specs: StickerSpec.pack, onProgress: { count in progress = count },
                                      onFinish: { made, error in finish(made, error) })
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    Image(systemName: "camera.fill").font(.system(size: 24)).foregroundColor(theme.accent)
                }
            }
            .frame(width: 92, height: 92)
            .flowingBorder(16, active: generating, lineWidth: 1.4)
            VStack(alignment: .leading, spacing: 8) {
                Text(generating ? "正在给\(chat.name(chat.companion))拍表情包…" : "还没有内置表情包")
                    .font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundColor(theme.text)
                if generating {
                    ProgressView(value: Double(progress), total: Double(StickerSpec.pack.count)).tint(theme.accent)
                    Text("\(progress) / \(StickerSpec.pack.count) · 用她的 Live2D 模型现拍，只需要一次")
                        .font(.caption).foregroundColor(theme.secondary)
                } else {
                    Button("开始生成") { start() }.font(.system(size: 14, weight: .semibold, design: .rounded))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14).glass(22)
    }

    private func start() {
        status = nil
        progress = 0
        generating = true
    }

    private func finish(_ made: [(StickerSpec, Data)], _ error: Error?) {
        generating = false
        if !made.isEmpty {
            do {
                try store.installBuiltin(made)
                status = .ok("已生成 \(made.count) 张\(chat.name(chat.companion))的表情。")
                Haptics.notify(.success)
            } catch { status = .failed(error.localizedDescription) }
        }
        if let error, made.count < StickerSpec.pack.count {
            status = .failed(error.localizedDescription + (made.isEmpty ? "" : "（已保存 \(made.count) 张）"))
        }
    }

    private func add(_ results: [PHPickerResult]) async {
        var added = 0
        for result in results {
            do {
                let data = try await StickerPhotoPicker.data(result)
                try store.addUser(data)
                added += 1
            } catch { status = .failed(error.localizedDescription) }
        }
        if added > 0 { status = .ok("已添加 \(added) 张。长按表情可以改名，她会按名字来挑。") }
    }

    private func delete(_ item: StickerLibrary.Item) {
        do { try store.delete(item) } catch { status = .failed(error.localizedDescription) }
    }
}

struct StickerPhotoPicker: UIViewControllerRepresentable {
    let selected: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 20
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(selected: selected) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let selected: ([PHPickerResult]) -> Void
        init(selected: @escaping ([PHPickerResult]) -> Void) { self.selected = selected }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) { selected(results) }
    }

    static func data(_ result: PHPickerResult) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let provider = result.itemProvider
            guard let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else {
                continuation.resume(throwing: AppError.message("没有找到可导入的图片格式。")); return
            }
            provider.loadDataRepresentation(forTypeIdentifier: type) { data, error in
                if let data { continuation.resume(returning: data) }
                else { continuation.resume(throwing: error ?? AppError.message("无法读取相册图片。")) }
            }
        }
    }
}


/// Makes the built-in pack once, automatically, the first time the app runs (shown as a small card).
@MainActor
struct StickerAutoMaker: View {
    @Environment(\.companionTheme) private var theme
    let name: String
    let onFinish: () -> Void
    @State private var progress = 0

    var body: some View {
        HStack(spacing: 12) {
            StickerStudioView(specs: StickerSpec.pack, onProgress: { count in progress = count }, onFinish: { made, _ in
                if !made.isEmpty { try? StickerStore.shared.installBuiltin(made) }
                onFinish()
            })
            .frame(width: 64, height: 64)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .flowingBorder(14, lineWidth: 1.2)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(name)正在拍表情包…").font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundColor(theme.text)
                ProgressView(value: Double(progress), total: Double(StickerSpec.pack.count)).tint(theme.accent)
                Text("\(progress) / \(StickerSpec.pack.count) · 只需要一次").font(.caption).foregroundColor(theme.secondary)
            }
        }
        .padding(12).frame(maxWidth: 300).glass(20, glow: true)
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }
}
