import AVFoundation
import SwiftUI
import UIKit

/// Opening animation: the 肥鱼 video full screen, with "伴屿欢迎你的使用！" rising in letter by letter.
/// Tap anywhere (or 跳过) to skip. Plays with the ringer switch: muted phones stay silent.
enum Splash {
    static let enabledKey = "splashEnabled"
    static let soundKey = "splashSound"
    static let text = "伴屿欢迎你的使用！"

    static var videoURL: URL? { Bundle.main.url(forResource: "splash", withExtension: "mp4", subdirectory: "Splash") }
    static var poster: UIImage? {
        Bundle.main.url(forResource: "poster", withExtension: "jpg", subdirectory: "Splash").flatMap { UIImage(contentsOfFile: $0.path) }
    }

    /// Shown on every cold start unless turned off, in safe mode, or during automated tests.
    static var shouldShow: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.count > 1 { return false }
        #endif
        guard !LaunchGuard.safeMode, videoURL != nil else { return false }
        return UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var sound: Bool { UserDefaults.standard.object(forKey: soundKey) as? Bool ?? true }
}

/// Wraps the app: content underneath (so Live2D loads meanwhile), splash on top until it finishes.
@MainActor
struct SplashHost<Content: View>: View {
    @ObservedObject var chat: ChatStore
    let content: Content

    init(chat: ChatStore, @ViewBuilder content: () -> Content) {
        self.chat = chat
        self.content = content()
    }

    var body: some View {
        ZStack {
            content
            if chat.splashing {
                SplashScreen {
                    withAnimation(.easeInOut(duration: 0.55)) { chat.finishSplash() }
                }
                .transition(.opacity.combined(with: .scale(scale: 1.06)))
                .zIndex(10)
            }
        }
    }
}

@MainActor
struct SplashScreen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onFinish: () -> Void

    @State private var player: AVPlayer?
    @State private var shown = 0
    @State private var lineWidth: CGFloat = 0
    @State private var sweep: CGFloat = -0.4
    @State private var hintVisible = false
    @State private var finished = false
    @State private var endObserver: NSObjectProtocol?

    private let letters = Array(Splash.text)

    var body: some View {
        GeometryReader { geometry in
            let size = min(30, max(20, (geometry.size.width - 44) / CGFloat(letters.count)))
            ZStack {
                Color.black
                if let poster = Splash.poster {
                    Image(uiImage: poster).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                }
                if let player {
                    SplashVideo(player: player).frame(width: geometry.size.width, height: geometry.size.height)
                }
                // Darken the lower part so the words stay readable on the video.
                LinearGradient(colors: [.clear, .black.opacity(0.15), .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
                VStack(spacing: 14) {
                    Spacer()
                    word(size: size).foregroundColor(.white)
                        // Brand gradient laid exactly over the letters, plus one light sweep once they are all in.
                        .overlay(
                            LinearGradient(colors: [.white, Color(red: 0.36, green: 0.89, blue: 1), Color(red: 0.61, green: 0.48, blue: 1)],
                                           startPoint: .leading, endPoint: .trailing)
                                .mask(word(size: size))
                        )
                        .overlay(
                            // Full-size clear layer so the mask lines up with the letters; the 70 pt light band moves inside it.
                            Color.clear
                                .overlay(
                                    LinearGradient(colors: [.clear, .white.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing)
                                        .frame(width: 70)
                                        .offset(x: sweep * geometry.size.width)
                                )
                                .mask(word(size: size))
                        )
                        .shadow(color: Color(red: 0.22, green: 0.84, blue: 1).opacity(0.7), radius: 12)
                    Capsule()
                        .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.89, blue: 1).opacity(0), Color(red: 0.36, green: 0.89, blue: 1),
                                                      Color(red: 0.61, green: 0.48, blue: 1), Color(red: 0.61, green: 0.48, blue: 1).opacity(0)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: lineWidth, height: 2)
                        .shadow(color: Color(red: 0.36, green: 0.89, blue: 1).opacity(0.8), radius: 6)
                    Text("轻点任意处跳过").font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.55)).opacity(hintVisible ? 1 : 0)
                        .padding(.top, 10)
                }
                .padding(.bottom, max(36, geometry.safeAreaInsets.bottom + 26))
                VStack {
                    HStack {
                        Spacer()
                        Button { finish() } label: {
                            HStack(spacing: 4) {
                                Text("跳过").font(.system(size: 13, weight: .semibold, design: .rounded))
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                            }
                            .foregroundColor(.white.opacity(0.9))
                            .padding(.horizontal, 14).frame(height: 32)
                            .background(Capsule().fill(Color.black.opacity(0.35)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.8))
                        }
                        .accessibilityLabel("跳过开屏动画")
                    }
                    Spacer()
                }
                .padding(.top, geometry.safeAreaInsets.top + 10).padding(.trailing, 16)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .onTapGesture { finish() }
        }
        .ignoresSafeArea()
        .statusBar(hidden: true)
        .onAppear(perform: start)
        .onDisappear(perform: stop)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Splash.text)
    }

    /// The sentence as individual letters; each one rises, sharpens and grows into place in turn.
    private func word(size: CGFloat) -> some View {
        HStack(spacing: 1) {
            ForEach(Array(letters.enumerated()), id: \.offset) { index, letter in
                let visible = index < shown
                Text(String(letter))
                    .font(.system(size: size, weight: .heavy, design: .rounded))
                    .opacity(visible ? 1 : 0)
                    .offset(y: visible ? 0 : 18)
                    .scaleEffect(visible ? 1 : 1.5)
                    .blur(radius: visible ? 0 : 6)
                    .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.62), value: shown)
            }
        }
    }

    private func start() {
        LaunchGuard.mark("开屏动画开始")
        if let url = Splash.videoURL {
            let item = AVPlayerItem(url: url)
            let next = AVPlayer(playerItem: item)
            next.isMuted = !Splash.sound
            next.preventsDisplaySleepDuringVideoPlayback = false
            // Ambient: follows the ringer switch and does not stop the user's music.
            try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in
                Task { @MainActor in finish() }
            }
            player = next
            next.play()
        }
        Task { @MainActor in
            // Letters start once the camera begins to move in.
            try? await Task.sleep(nanoseconds: 700_000_000)
            for index in 1...letters.count {
                guard !finished else { return }
                shown = index
                try? await Task.sleep(nanoseconds: 95_000_000)
            }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { lineWidth = 170 }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.3)) { sweep = 0.4 }
            try? await Task.sleep(nanoseconds: 600_000_000)
            withAnimation(.easeIn(duration: 0.4)) { hintVisible = true }
        }
        // Never stay longer than the video plus a little, even if playback stalls or fails.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        LaunchGuard.mark("开屏动画结束")
        onFinish()
    }

    private func stop() {
        player?.pause()
        player = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// AVPlayerLayer filling the view (cropped to the screen, no letterboxing).
private struct SplashVideo: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.backgroundColor = .clear
        view.playerLayer?.videoGravity = .resizeAspectFill
        view.playerLayer?.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.playerLayer?.player !== player { view.playerLayer?.player = player }
    }
}
