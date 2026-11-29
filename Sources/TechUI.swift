import SwiftUI
import UIKit
import CoreMotion

// MARK: - Shared clock & device tilt

enum StageClock {
    /// Small, monotonic time base for procedural animation (keeps trig arguments small).
    static let start = Date()
    static func seconds(_ date: Date) -> Double { date.timeIntervalSince(start) }
}

/// Phone tilt used for parallax and for the avatar's gaze. Device motion needs no permission prompt.
final class DeviceTilt {
    static let shared = DeviceTilt()
    private let manager = CMMotionManager()
    private var users = 0

    func start() {
        users += 1
        guard users == 1, !Perf.smooth, manager.isDeviceMotionAvailable, !UIAccessibility.isReduceMotionEnabled else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates()
    }

    func stop() {
        users = max(0, users - 1)
        if users == 0, manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
    }

    /// x: left/right roll, y: forward/back relative to a normal reading angle. Both in -1...1.
    var value: CGPoint {
        guard let gravity = manager.deviceMotion?.gravity else { return .zero }
        let x = max(-1, min(1, gravity.x / 0.45))
        let y = max(-1, min(1, (gravity.z + 0.6) / 0.4))
        return CGPoint(x: x, y: y)
    }
}

/// Decorative animation switch. UI smoke tests run with it off so XCUITest can reach "app idle".
enum MotionPolicy {
    static var decorative: Bool {
        guard !Perf.smooth, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return false }
        #if DEBUG
        return !ProcessInfo.processInfo.arguments.contains("--theme-ui-smoke")
        #else
        return true
        #endif
    }
}

enum Haptics {
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }
}

// MARK: - Avatar state presentation

enum AvatarMood {
    static func label(_ state: String) -> String {
        switch state {
        case "listening": return "正在聆听"
        case "thinking": return "思考中"
        case "speaking": return "说话中"
        case "typing": return "在看你打字…"
        default: return "在线 · 陪伴中"
        }
    }

    static func color(_ state: String, theme: AppTheme) -> Color {
        switch state {
        case "listening": return theme.listening
        case "thinking": return theme.accent2
        case "speaking": return theme.accent
        case "typing": return theme.accent2
        default: return Color(red: 0.30, green: 0.86, blue: 0.56)
        }
    }
}

// MARK: - Glass surfaces

/// 流畅模式 (default on): glass panels skip the live background blur (very expensive over the animated stage
/// and Live2D), decorative animations run at 20 fps instead of 30, and light sweeps are off.
enum Perf {
    static let smoothKey = "smoothMode"
    static var smooth: Bool { UserDefaults.standard.object(forKey: smoothKey) as? Bool ?? true }
    /// Frame interval for small decorative animations.
    static var frame: Double { smooth ? 1.0 / 20 : 1.0 / 30 }
}

struct GlassBackground: ViewModifier {
    @Environment(\.companionTheme) private var theme
    var radius: CGFloat
    var glow: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let night = theme == .night
        let edge = LinearGradient(colors: [Color.white.opacity(night ? 0.22 : 0.95), theme.accent.opacity(0.22),
                                           Color.white.opacity(night ? 0.04 : 0.35)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        if Perf.smooth {
            // Same look without re-blurring the moving stage behind every panel on every frame.
            let solid = night ? Color(red: 0.05, green: 0.08, blue: 0.17).opacity(0.80) : Color.white.opacity(0.80)
            return AnyView(content
                .background { shape.fill(solid) }
                .overlay { shape.strokeBorder(edge, lineWidth: 0.8) }
                .shadow(color: glow ? theme.glow.opacity(0.3) : .clear, radius: glow ? 10 : 0))
        }
        return AnyView(content
            .background { shape.fill(theme.glassTint) }
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.strokeBorder(edge, lineWidth: 0.8) }
            .shadow(color: glow ? theme.glow.opacity(0.35) : Color.black.opacity(night ? 0.35 : 0.08),
                    radius: glow ? 16 : 12, x: 0, y: glow ? 0 : 6))
    }
}

/// Rounded bubble with one tighter corner on the speaker's side (works on iOS 15, unlike UnevenRoundedRectangle).
struct BubbleShape: Shape {
    var radius: CGFloat = 20
    var small: CGFloat = 6
    /// true = her (tight bottom-left corner), false = you (tight bottom-right corner)
    var leading: Bool

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.height / 2, rect.width / 2)
        let s = min(small, r)
        let tl = r, tr = r
        let bl = leading ? s : r
        let br = leading ? r : s
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr), radius: tr, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        path.addArc(center: CGPoint(x: rect.maxX - br, y: rect.maxY - br), radius: br, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl), radius: bl, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        path.addArc(center: CGPoint(x: rect.minX + tl, y: rect.minY + tl), radius: tl, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Transparent chat bubble: a faint frost, a hairline light edge, no heavy fill or drop shadow,
/// so the room and the avatar show through. Text gets a soft shadow to stay readable on top of her.
struct ClearBubble: ViewModifier {
    @Environment(\.companionTheme) private var theme
    var mine: Bool
    var radius: CGFloat = 20
    var tight = true
    var glow = false

    func body(content: Content) -> some View {
        let night = theme == .night
        let shape = BubbleShape(radius: radius, small: tight ? 6 : radius, leading: !mine)
        let fill: Color = mine
            ? theme.accent.opacity(night ? 0.20 : 0.14)
            : (night ? Color.white.opacity(0.07) : Color.white.opacity(0.30))
        let edge = mine
            ? LinearGradient(colors: [theme.accent.opacity(0.85), theme.accent2.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
            : LinearGradient(colors: [Color.white.opacity(night ? 0.38 : 0.95), Color.white.opacity(night ? 0.06 : 0.35)],
                             startPoint: .topLeading, endPoint: .bottomTrailing)
        if Perf.smooth {
            // Transparent look kept; no live blur and no per-bubble text shadow (both are costly while scrolling).
            let base = mine ? fill : (night ? Color(red: 0.05, green: 0.08, blue: 0.17).opacity(0.38) : Color.white.opacity(0.55))
            return AnyView(content
                .background {
                    ZStack {
                        shape.fill(base)
                        shape.fill(LinearGradient(colors: [Color.white.opacity(night ? 0.10 : 0.35), .clear],
                                                  startPoint: .top, endPoint: .center))
                    }
                }
                .overlay { shape.stroke(edge, lineWidth: mine ? 1 : 0.8) }
                .shadow(color: glow ? theme.glow.opacity(0.3) : .clear, radius: glow ? 10 : 0))
        }
        return AnyView(content
            .shadow(color: (night ? Color.black : Color.white).opacity(night ? 0.55 : 0.8), radius: 2, x: 0, y: 0.5)
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial).opacity(night ? 0.35 : 0.45)
                    shape.fill(fill)
                    // Soft top highlight, like light on a glass surface.
                    shape.fill(LinearGradient(colors: [Color.white.opacity(night ? 0.10 : 0.35), .clear],
                                              startPoint: .top, endPoint: .center))
                }
            }
            .overlay { shape.stroke(edge, lineWidth: mine ? 1 : 0.8) }
            .shadow(color: glow ? theme.glow.opacity(0.35) : .clear, radius: glow ? 14 : 0))
    }
}

extension View {
    func clearBubble(mine: Bool, radius: CGFloat = 20, tight: Bool = true, glow: Bool = false) -> some View {
        modifier(ClearBubble(mine: mine, radius: radius, tight: tight, glow: glow))
    }
}

struct FlowingBorder: ViewModifier {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var radius: CGFloat
    var active: Bool
    var lineWidth: CGFloat

    func body(content: Content) -> some View {
        content.overlay {
            if active {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: Perf.smooth || reduceMotion || !MotionPolicy.decorative)) { timeline in
                    let angle = reduceMotion ? 0 : StageClock.seconds(timeline.date).truncatingRemainder(dividingBy: 5) / 5 * 360
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(AngularGradient(gradient: Gradient(colors: [theme.accent, theme.accent2.opacity(0.9),
                                                                                theme.accent.opacity(0.06), theme.accent2.opacity(0.06), theme.accent]),
                                                      center: .center, angle: .degrees(angle)), lineWidth: lineWidth)
                }
                .allowsHitTesting(false)
            }
        }
    }
}

struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var active: Bool
    var period: Double = 3.6

    func body(content: Content) -> some View {
        content.overlay {
            if active && !reduceMotion && MotionPolicy.decorative && !Perf.smooth {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    GeometryReader { geometry in
                        let phase = StageClock.seconds(timeline.date).truncatingRemainder(dividingBy: period) / period
                        let sweep = min(1, phase * 1.7)
                        let width = geometry.size.width
                        LinearGradient(colors: [.clear, Color.white.opacity(0.5), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: width * 0.35)
                            .offset(x: -width * 0.35 + width * 1.7 * sweep)
                    }
                }
                .mask(alignment: .center) { content }
                .allowsHitTesting(false)
            }
        }
    }
}

extension View {
    func glass(_ radius: CGFloat = 22, glow: Bool = false) -> some View {
        modifier(GlassBackground(radius: radius, glow: glow))
    }

    func flowingBorder(_ radius: CGFloat, active: Bool = true, lineWidth: CGFloat = 1.2) -> some View {
        modifier(FlowingBorder(radius: radius, active: active, lineWidth: lineWidth))
    }

    func shimmer(_ active: Bool = true) -> some View { modifier(Shimmer(active: active)) }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - Small animated pieces

struct PulseDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var color: Color
    var period: Double = 1.6

    var body: some View {
        TimelineView(.animation(minimumInterval: Perf.frame, paused: reduceMotion || !MotionPolicy.decorative)) { timeline in
            let phase = reduceMotion ? 0.5 : StageClock.seconds(timeline.date).truncatingRemainder(dividingBy: period) / period
            ZStack {
                Circle().fill(color.opacity(0.45 * (1 - phase))).frame(width: 6 + 10 * phase, height: 6 + 10 * phase)
                Circle().fill(color).frame(width: 6, height: 6).shadow(color: color.opacity(0.9), radius: 3)
            }
            .frame(width: 16, height: 16)
        }
        .accessibilityHidden(true)
    }
}

struct WaveformBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var level: Double
    var active: Bool
    var color: Color
    var count = 5
    var height: CGFloat = 14

    var body: some View {
        TimelineView(.animation(minimumInterval: Perf.frame, paused: !active || reduceMotion || !MotionPolicy.decorative)) { timeline in
            let time = StageClock.seconds(timeline.date)
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<count, id: \.self) { index in
                    Capsule().fill(color)
                        .frame(width: 2.5, height: max(3, height * barAmount(index, time: time)))
                }
            }
            .frame(height: height)
        }
        .accessibilityHidden(true)
    }

    private func barAmount(_ index: Int, time: Double) -> Double {
        guard active else { return 0.2 }
        let i = Double(index)
        let wave = 0.35 + 0.65 * abs(sin(time * (5.2 + i * 1.3) + i * 1.7))
        return min(1, wave * (0.45 + level * 1.4))
    }
}

struct TypingDots: View {
    @Environment(\.companionTheme) private var theme
    var body: some View {
        TimelineView(.animation(minimumInterval: Perf.frame, paused: !MotionPolicy.decorative)) { timeline in
            let time = StageClock.seconds(timeline.date)
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle().fill(theme.accent)
                        .frame(width: 6, height: 6)
                        .offset(y: -3 * max(0, sin(time * 6 - Double(index) * 0.7)))
                        .opacity(0.45 + 0.55 * max(0, sin(time * 6 - Double(index) * 0.7)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct StageLoadingBadge: View {
    @Environment(\.companionTheme) private var theme
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            TimelineView(.animation(minimumInterval: Perf.frame, paused: !MotionPolicy.decorative)) { timeline in
                let angle = StageClock.seconds(timeline.date).truncatingRemainder(dividingBy: 1.1) / 1.1 * 360
                Circle().trim(from: 0, to: 0.72)
                    .stroke(AngularGradient(gradient: Gradient(colors: [theme.accent.opacity(0), theme.accent, theme.accent2]), center: .center),
                            style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .frame(width: 18, height: 18)
                    .rotationEffect(.degrees(angle))
            }
            .frame(width: 18, height: 18)
            Text(title).font(.system(size: 13, weight: .medium, design: .rounded))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glass(20)
    }
}

/// Header orb: gradient core + slowly rotating HUD ring.
struct AvatarOrb: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let symbol: String
    var state: String = "idle"

    var body: some View {
        TimelineView(.animation(minimumInterval: Perf.frame, paused: reduceMotion || !MotionPolicy.decorative)) { timeline in
            let speed = state == "thinking" ? 1.2 : state == "idle" ? 6.0 : 2.4
            let angle = reduceMotion ? 0 : StageClock.seconds(timeline.date).truncatingRemainder(dividingBy: speed) / speed * 360
            ZStack {
                Circle().fill(theme.accentGradient).frame(width: 34, height: 34)
                    .shadow(color: AvatarMood.color(state, theme: theme).opacity(0.6), radius: 8)
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                Circle().trim(from: 0.05, to: 0.38)
                    .stroke(AvatarMood.color(state, theme: theme), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .frame(width: 42, height: 42).rotationEffect(.degrees(angle))
                Circle().trim(from: 0.55, to: 0.72)
                    .stroke(theme.accent2.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .frame(width: 42, height: 42).rotationEffect(.degrees(-angle * 0.7))
            }
            .frame(width: 44, height: 44)
        }
        .accessibilityHidden(true)
    }
}

/// Big microphone button with sonar rings while recording.
struct MicOrb: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let recording: Bool
    var busy = false

    var body: some View {
        TimelineView(.animation(minimumInterval: Perf.frame, paused: reduceMotion || !(recording || busy) || !MotionPolicy.decorative)) { timeline in
            let time = StageClock.seconds(timeline.date)
            let tint = recording ? theme.listening : theme.accent
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    let phase = (time / 1.8 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                    Circle().stroke(tint.opacity(recording || busy ? (1 - phase) * 0.6 : 0), lineWidth: 1.5)
                        .frame(width: 78 + 56 * phase, height: 78 + 56 * phase)
                }
                Circle()
                    .fill(recording ? LinearGradient(colors: [theme.listening, theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing)
                                    : theme.accentGradient)
                    .frame(width: 78, height: 78)
                    .shadow(color: tint.opacity(0.6), radius: 18)
                Image(systemName: recording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 28, weight: .semibold)).foregroundColor(.white)
            }
            .frame(width: 136, height: 136)
        }
    }
}
