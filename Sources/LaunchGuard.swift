import Foundation
import SwiftUI
import UIKit

/// Startup diagnostics and safe mode.
///
/// - Every launch writes short steps to `Documents/肥鱼伴侣-启动日志.txt` (visible in the Files app under 我的 iPhone → 肥鱼伴侣),
///   plus the reason and call stack if the app crashes, and a note if the main thread freezes.
/// - If the previous launch never became stable (crashed, froze or was killed during the first seconds),
///   the next launch starts in safe mode: no Live2D animation, no automatic greeting / sticker shoot,
///   and the older, simpler audio player instead of streaming playback.
enum LaunchGuard {
    private static let inProgressKey = "launchInProgress"
    private static let forceSafeKey = "safeModeNextLaunch"
    private static let lock = NSLock()
    private static var lastStep = ""
    private static var lastBeat = Date()
    private static var hangReported = false

    /// True for this whole launch when the previous one failed (or the user asked for it).
    private(set) static var safeMode = false
    /// Why safe mode is on, shown in the banner.
    private(set) static var safeReason = ""

    static let logURL: URL = {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("肥鱼伴侣-启动日志.txt")
    }()

    static func start() {
        let defaults = UserDefaults.standard
        let failedLastTime = defaults.bool(forKey: inProgressKey)
        let forced = defaults.bool(forKey: forceSafeKey)
        safeMode = failedLastTime || forced
        #if DEBUG
        if ProcessInfo.processInfo.arguments.count > 1 { safeMode = false }
        #endif
        safeReason = forced ? "你选择了用安全模式启动。" : "上次打开没有成功（白屏、闪退或卡住）。"
        defaults.set(false, forKey: forceSafeKey)
        defaults.set(true, forKey: inProgressKey)
        defaults.synchronize()
        try? FileManager.default.removeItem(at: logURL.deletingLastPathComponent().appendingPathComponent("startup-ready.json"))
        trimLog()
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String ?? "?") + " (" + (info?["CFBundleVersion"] as? String ?? "?") + ")"
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        write("\n======== 启动 \(stamp()) ========\n版本 \(version) · iOS \(UIDevice.current.systemVersion) · 机型 \(machine)"
              + (safeMode ? " · 安全模式（\(forced ? "手动" : "上次启动失败")）" : "") + "\n")
        installCrashHandlers()
        startHangWatch()
    }

    /// A timer alone does not prove that a usable scene reached the screen.
    static func interfaceReady() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            UserDefaults.standard.set(false, forKey: LaunchGuard.inProgressKey)
            LaunchGuard.mark("主界面已显示")
            let marker = logURL.deletingLastPathComponent().appendingPathComponent("startup-ready.json")
            if let data = try? JSONSerialization.data(withJSONObject: ["ready": true, "safeMode": safeMode, "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"]) {
                try? data.write(to: marker, options: .atomic)
            }
        }
    }

    /// Records one startup step. Cheap; safe from any thread.
    static func mark(_ step: String) {
        lock.lock()
        lastStep = step
        lock.unlock()
        write("\(stamp()) \(step)\n")
    }

    /// Next launch uses safe mode / normal mode.
    static func setSafeModeNextLaunch(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: forceSafeKey)
        if !value { UserDefaults.standard.set(false, forKey: inProgressKey) }
    }

    static func logText() -> String {
        (try? String(contentsOf: logURL, encoding: .utf8)) ?? "（还没有启动日志）"
    }

    // MARK: - File

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm:ss.SSS"
        return formatter.string(from: Date())
    }

    private static func write(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        let data = Data(text.utf8)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL, options: .atomic)
        }
    }

    /// Keeps the last ~120 KB so the file never grows without bound.
    private static func trimLog() {
        guard let data = try? Data(contentsOf: logURL), data.count > 200_000 else { return }
        try? data.suffix(120_000).write(to: logURL, options: .atomic)
    }

    // MARK: - Crashes

    private static func installCrashHandlers() {
        NSSetUncaughtExceptionHandler { exception in
            let stack = exception.callStackSymbols.prefix(40).joined(separator: "\n")
            LaunchGuard.writeCrash("Objective-C 异常：\(exception.name.rawValue)\n原因：\(exception.reason ?? "")\n\(stack)")
        }
        for code in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE] {
            signal(code) { received in
                let stack = Thread.callStackSymbols.prefix(40).joined(separator: "\n")
                LaunchGuard.writeCrash("崩溃信号 \(received)（SIGTRAP=5 多为 Swift 运行时错误，SIGABRT=6，SIGSEGV=11）\n\(stack)")
                signal(received, SIG_DFL)
                raise(received)
            }
        }
    }

    private static func beat() { lock.lock(); lastBeat = Date(); lock.unlock() }

    private static func watchState() -> (TimeInterval, String, Bool) {
        lock.lock(); defer { lock.unlock() }
        return (Date().timeIntervalSince(lastBeat), lastStep, hangReported)
    }

    private static func setHangReported(_ value: Bool) { lock.lock(); hangReported = value; lock.unlock() }

    static func writeCrash(_ detail: String) {
        // No lock here: the crashing thread may already hold it.
        let text = "\n!!!!!!!! 闪退 \(stamp())\n最后一步：\(lastStep)\n\(detail)\n"
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        }
    }

    // MARK: - Freezes

    /// A background thread checks that the main thread keeps answering; a freeze of 4 s or more is logged
    /// (iOS kills an app whose main thread is stuck at launch, usually without a crash report).
    private static func startHangWatch() {
        let thread = Thread {
            while true {
                Thread.sleep(forTimeInterval: 1)
                DispatchQueue.main.async { LaunchGuard.beat() }
                let (stuck, step, reported) = LaunchGuard.watchState()
                if stuck >= 4, !reported {
                    LaunchGuard.setHangReported(true)
                    LaunchGuard.write("\(LaunchGuard.stamp()) ⚠️ 主线程卡住超过 \(Int(stuck)) 秒，卡在：\(step)\n")
                } else if stuck < 2, reported {
                    LaunchGuard.setHangReported(false)
                    LaunchGuard.write("\(LaunchGuard.stamp()) 主线程恢复\n")
                }
            }
        }
        thread.name = "feiyu-launch-watch"
        thread.qualityOfService = .utility
        thread.start()
    }
}

// MARK: - Banner and log sharing

struct SafeModeBanner: View {
    @Environment(\.companionTheme) private var theme
    @State private var copied = false
    @State private var sharing = false
    @State private var hidden = false

    var body: some View {
        if LaunchGuard.safeMode && !hidden {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled").foregroundColor(.orange)
                    Text("安全模式").font(.system(size: 14, weight: .bold, design: .rounded)).foregroundColor(theme.text)
                    Spacer(minLength: 0)
                    Button { hidden = true } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(theme.secondary).frame(width: 28, height: 28)
                    }
                    .accessibilityLabel("收起")
                }
                Text(LaunchGuard.safeReason + "这次关掉了 Live2D 动画、自动打招呼和流式语音，聊天和语音都还能用。把启动日志发给开发者就能定位问题。")
                    .font(.system(size: 12)).foregroundColor(theme.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = LaunchGuard.logText()
                        copied = true
                    } label: { chip(copied ? "已复制" : "复制启动日志", symbol: copied ? "checkmark" : "doc.on.doc") }
                    Button { sharing = true } label: { chip("分享日志文件", symbol: "square.and.arrow.up") }
                    Button {
                        LaunchGuard.setSafeModeNextLaunch(false)
                        hidden = true
                    } label: { chip("下次正常启动", symbol: "arrow.clockwise") }
                }
                .buttonStyle(PressableStyle())
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.orange.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.orange.opacity(0.4), lineWidth: 0.8))
            .sheet(isPresented: $sharing) { LogShareSheet() }
        }
    }

    private func chip(_ title: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
            Text(title).font(.system(size: 12, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundColor(theme.accent)
        .padding(.horizontal, 9).frame(minHeight: 34)
        .background(Capsule().fill(theme.accent.opacity(0.12)))
    }
}

struct LogShareSheet: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [LaunchGuard.logURL], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
