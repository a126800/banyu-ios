import Foundation

/// Client for the "伴屿 · DSH 电脑桥接" service running next to DeepSeek Harness on the user's computer.
enum DSHBridge {
    static let tokenKey = "dshBridge"
    private static let sessionsKey = "dshSessions"

    struct Health: Decodable {
        let ok: Bool
        let bridge: String?
        let dsh: String?
        let busy: Bool?
        let workdir: String?
        let computer: String?
    }

    struct Result {
        let text: String
        let sessionID: String?
        let seconds: Int?
    }

    private struct Event: Decodable {
        let type: String
        let text: String?
        let message: String?
        let id: String?
        let sessionId: String?
        let seconds: Int?
    }

    private struct Failure: Decodable { let error: String? }

    /// Accepts "192.168.1.10", "192.168.1.10:3210" or a full http(s) URL.
    static func endpoint(_ raw: String) throws -> URL {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw AppError.message("请先填写电脑地址。") }
        if !value.lowercased().hasPrefix("http://") && !value.lowercased().hasPrefix("https://") { value = "http://" + value }
        guard var parts = URLComponents(string: value), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else {
            throw AppError.message("电脑地址格式不对，例如 http://192.168.1.10:3210")
        }
        if parts.port == nil { parts.port = 3210 }
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        for suffix in ["/v1/chat", "/v1/health", "/v1"] where path.hasSuffix(suffix) { path.removeLast(suffix.count); break }
        parts.path = path
        parts.query = nil
        parts.fragment = nil
        guard let url = parts.url else { throw AppError.message("电脑地址无效。") }
        return url
    }

    private static func makeRequest(_ base: URL, path: String, token: String, method: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(token, forHTTPHeaderField: "X-Bridge-Token")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private static func explain(_ error: Error) -> Error {
        guard let failure = error as? URLError else { return error }
        switch failure.code {
        case .timedOut, .cannotConnectToHost, .networkConnectionLost, .cannotFindHost, .notConnectedToInternet:
            return AppError.message("连不上电脑：请确认桥接窗口开着、手机和电脑在同一 Wi-Fi、防火墙已放行 3210 端口，并在 iPhone「设置 → 隐私 → 本地网络」里允许伴屿。")
        case .appTransportSecurityRequiresSecureConnection:
            return AppError.message("系统阻止了 http 连接，请改用局域网 IP 地址（例如 http://192.168.1.10:3210）。")
        default:
            return failure
        }
    }

    private static func failureMessage(_ status: Int, _ data: Data) -> String {
        let detail = (try? JSONDecoder().decode(Failure.self, from: data))?.error
        switch status {
        case 401: return "连接令牌不对，请对照电脑上桥接窗口显示的令牌。"
        case 409: return detail ?? "DSH 正在处理上一个任务，请稍后再试。"
        case 429: return detail ?? "令牌错误次数太多，请 1 分钟后再试。"
        default: return detail ?? "桥接服务返回错误（HTTP \(status)）。"
        }
    }

    static func health(url: String, token: String) async throws -> Health {
        let base = try endpoint(url)
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AppError.message("请先填写连接令牌。") }
        do {
            let (data, response) = try await Services.session.data(for: makeRequest(base, path: "v1/health", token: key, method: "GET", timeout: 25))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw AppError.message(failureMessage(status, data)) }
            guard let health = try? JSONDecoder().decode(Health.self, from: data), health.ok else {
                throw AppError.message("这个地址不是伴屿的 DSH 桥接服务。")
            }
            return health
        } catch { throw explain(error) }
    }

    /// Sends one task and streams progress. `onStatus` gets short progress lines, `onText` the answer so far.
    static func chat(_ message: String, url: String, token: String, sessionID: String?,
                     onStatus: @escaping @MainActor (String) -> Void,
                     onText: @escaping @MainActor (String) -> Void) async throws -> Result {
        let base = try endpoint(url)
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AppError.message("DSH 模式需要连接令牌，请在设置里填写。") }
        var request = makeRequest(base, path: "v1/chat", token: key, method: "POST", timeout: 120)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        var body: [String: Any] = ["message": message]
        if let sessionID { body["sessionId"] = sessionID }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            let (bytes, response) = try await Services.session.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                var data = Data()
                for try await byte in bytes { data.append(byte); if data.count > 64_000 { break } }
                throw AppError.message(failureMessage(status, data))
            }
            var text = "", session = sessionID, seconds: Int?, finished = false
            var lastShown = Date.distantPast
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard line.hasPrefix("data:") else { continue }
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let event = try? JSONDecoder().decode(Event.self, from: Data(payload.utf8)) else { continue }
                switch event.type {
                case "status":
                    if let value = event.text, !value.isEmpty { await onStatus(String(value.prefix(80))) }
                case "delta":
                    text += event.text ?? ""
                    let now = Date()
                    if now.timeIntervalSince(lastShown) > 0.08 { lastShown = now; await onText(text) }
                case "session":
                    if let id = event.id { session = id }
                case "done":
                    finished = true
                    if let final = event.text, !final.isEmpty { text = final }
                    if let id = event.sessionId { session = id }
                    seconds = event.seconds
                case "error":
                    throw AppError.message("DSH：" + (event.message ?? "执行失败"))
                default:
                    break
                }
            }
            let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard finished || !answer.isEmpty else { throw AppError.message("DSH 没有返回结果，连接可能中断了。") }
            await onText(answer)
            return Result(text: answer.isEmpty ? "（DSH 执行完成，没有输出文字）" : answer, sessionID: session, seconds: seconds)
        } catch { throw explain(error) }
    }

    // MARK: - Session continuity per role

    static func session(for role: Companion) -> String? {
        (UserDefaults.standard.dictionary(forKey: sessionsKey) as? [String: String])?[role.id]
    }

    static func setSession(_ id: String?, for role: Companion) {
        var all = (UserDefaults.standard.dictionary(forKey: sessionsKey) as? [String: String]) ?? [:]
        all[role.id] = id
        UserDefaults.standard.set(all, forKey: sessionsKey)
    }

    /// Plain text suitable for TTS: no code blocks, links or markdown symbols, at most ~260 characters.
    static func speakable(_ text: String) -> String {
        var value = text.replacingOccurrences(of: "```[\\s\\S]*?```", with: "（代码略）", options: .regularExpression)
        value = value.replacingOccurrences(of: "`[^`]*`", with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: "\\[([^\\]]*)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        value = value.replacingOccurrences(of: "https?://\\S+", with: "链接", options: .regularExpression)
        value = value.replacingOccurrences(of: "[#*_>|~-]{1,}", with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard value.count > 260 else { return value }
        let cut = value.prefix(260)
        if let end = cut.lastIndex(where: { "。！？!?；;".contains($0) }) { return String(cut[...end]) + "详细内容在聊天里。" }
        return String(cut) + "……详细内容在聊天里。"
    }
}
