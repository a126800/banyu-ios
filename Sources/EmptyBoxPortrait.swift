import SwiftUI
import ImageIO

private enum EBImageLoader {
    static let cache: NSCache<NSString, UIImage> = {
        let value = NSCache<NSString, UIImage>(); value.totalCostLimit = 48 * 1_024 * 1_024; value.countLimit = 36; return value
    }()
    static func read(_ urls: [URL], maxPixel: Int) -> UIImage? {
        for url in urls {
            let key = (url.path + "#" + String(maxPixel)) as NSString
            if let value = cache.object(forKey: key) { return value }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel] as CFDictionary) else { continue }
            let image = UIImage(cgImage: cg); cache.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height); return image
        }
        return nil
    }
}

/// Adds the "alive" motion a static illustration needs next to Live2D: a slow breathing sway,
/// a subtle rise when she starts speaking, phone-tilt parallax, and a soft glow that pulses with
/// her voice. All gated by the same Perf/MotionPolicy/reduce-motion flags as the rest of the app.
@MainActor struct EBAnimatedPortrait: View {
    var character: EBCharacter
    @ObservedObject var state: EBPlaybackState
    var speaking: Bool
    var emotion: String
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moving: Bool { !Perf.smooth && !reduceMotion && MotionPolicy.decorative }

    var body: some View {
        TimelineView(.animation(minimumInterval: Perf.frame, paused: !moving)) { timeline in
            let time = moving ? StageClock.seconds(timeline.date) : 0
            let tilt = moving ? DeviceTilt.shared.value : .zero
            // Slow sway (breathing) plus a small lean away from the tilt axis, like she's reacting
            // to the phone moving. Speaking adds a faint forward "lean in" lift.
            let sway = sin(time * 0.6) * 1.4
            let bob = sin(time * 1.2) * 1.6
            let leanX = sway + Double(tilt.x) * 3.5
            let leanY = bob - Double(tilt.y) * 2.5 - (speaking ? 3 : 0)
            let breathe = 1 + sin(time * 0.6) * 0.006 + (speaking ? 0.01 : 0)
            ZStack {
                // Rim glow behind her, tinted by current emotion and breathing in time with
                // the speaking pulse — gives a static illustration the same "lit from within"
                // read the Live2D model gets from its state-tinted stage aura.
                if speaking && !Perf.smooth {
                    let pulse = 0.55 + 0.45 * sin(time * 2.4)
                    RadialGradient(colors: [emotionGlow.opacity(0.32 * pulse), emotionGlow.opacity(0)],
                                  center: .center, startRadius: 0, endRadius: 220)
                        .frame(width: 320, height: 320)
                        .blur(radius: 6)
                }
                EBPortrait(character: character, open: speaking && state.opening > 0.16, emotion: emotion)
                    .scaleEffect(breathe, anchor: .bottom)
                    .offset(x: leanX, y: leanY)
                    .overlay(alignment: .bottom) {
                        HStack(spacing: 6) {
                            if speaking { PulseDot(color: AvatarMood.color("speaking", theme: theme), period: 1.1) }
                            Text(character.displayName + (speaking ? " · 发声中" : ""))
                                .font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.text)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .glass(14)
                        .padding(8)
                    }
            }
        }
        .onAppear { DeviceTilt.shared.start() }
        .onDisappear { DeviceTilt.shared.stop() }
    }

    private var emotionGlow: Color {
        EBEmotionPalette.tint(emotion, theme: theme)
    }
}

@MainActor struct EBPortrait: View {
    var character: EBCharacter
    var open: Bool
    var emotion: String
    @Environment(\.companionTheme) private var theme
    @State private var bitmap: UIImage?
    private var urls: [URL] {
        let folder: URL
        if let path = character.art.importedFolder { folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("EmptyBox/Art/" + path) }
        else { folder = Bundle.main.bundleURL.appendingPathComponent("EmptyBox/" + character.id.rawValue) }
        let state = open ? "open" : "closed"
        var names: [String] = []
        if character.art.useEmotions, ["happy", "angry", "sad", "shy"].contains(emotion) { names.append(emotion + "-" + state + ".png") }
        names.append(open ? character.art.open : character.art.closed)
        if open { names.append(character.art.closed) }
        return names.filter { !$0.isEmpty && $0 == URL(fileURLWithPath: $0).lastPathComponent }.map { folder.appendingPathComponent($0) }
    }
    var body: some View {
        Group {
            if let bitmap {
                // These character canvases are cropped tight to the full-body figure (no transparent
                // padding) at roughly a 0.38–0.52 width/height ratio — close to a phone screen's own
                // ratio. scaledToFit at full height (not cropped) shows the whole standing figure;
                // bottom alignment plants their feet on the "floor" instead of floating mid-frame.
                Image(uiImage: bitmap).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .shadow(color: Color.black.opacity(0.25), radius: Perf.smooth ? 0 : 18, x: 0, y: Perf.smooth ? 0 : 10)
            } else {
                ZStack {
                    LinearGradient(colors: [theme.softAccent, theme.background], startPoint: .top, endPoint: .bottom)
                    VStack(spacing: 8) {
                        Image(systemName: "person.crop.rectangle").font(.system(size: 34, weight: .medium)).foregroundColor(theme.accent)
                        Text("立绘未配置").font(.system(size: 12, weight: .medium, design: .rounded)).foregroundColor(theme.secondary)
                    }
                }
            }
        }
        .task(id: urls.map(\.path).joined(separator: "|")) {
            let targets = urls
            let value = await Task.detached(priority: .userInitiated) { EBImageLoader.read(targets, maxPixel: 1500) }.value
            guard !Task.isCancelled else { return }; bitmap = value
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in EBImageLoader.cache.removeAllObjects() }
        .accessibilityLabel(character.displayName + (open ? "，说话差分" : "，闭口立绘"))
        .accessibilityIdentifier("eb-portrait-" + character.id.rawValue)
    }
}
#if DEBUG
@MainActor struct EBMouthDebug: View {
    @ObservedObject var state: EBPlaybackState
    var body: some View { Text(state.opening > 0.16 ? "open" : "closed").accessibilityIdentifier("eb-mouth-state") }
}
#endif

@MainActor struct EBSceneBackground: View {
    let url: URL
    @State private var bitmap: UIImage?
    var body: some View {
        Group { if let bitmap { Image(uiImage: bitmap).resizable().scaledToFill() } }
            .task(id: url) { let target = url; let image = await Task.detached { EBImageLoader.read([target], maxPixel: 1600) }.value; if !Task.isCancelled { bitmap = image } }
            .clipped()
    }
}
