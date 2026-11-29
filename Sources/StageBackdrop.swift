import SwiftUI

/// Animated sci-fi stage: aurora light, perspective grid, holographic platform and rising bubbles.
/// Everything is drawn in a single Canvas at 30 fps and reacts to the companion's state and voice level.
struct StageBackdrop: View {
    let companion: Companion
    var state: String = "idle"
    var level: Double = 0
    var animated: Bool = true
    var closeUp: Bool = false
    var floorFromBottom: CGFloat = 96
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if animated && !Perf.smooth && !reduceMotion && MotionPolicy.decorative {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    canvas(time: StageClock.seconds(timeline.date), tilt: DeviceTilt.shared.value)
                }
            } else {
                // Smooth mode has no per-frame timer for a full-screen decorative background.
                canvas(time: 0, tilt: .zero)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .onAppear { if animated && !Perf.smooth { DeviceTilt.shared.start() } }
        .onDisappear { if animated && !Perf.smooth { DeviceTilt.shared.stop() } }
    }

    private func canvas(time: Double, tilt: CGPoint) -> some View {
        Canvas(rendersAsynchronously: true) { context, size in
            BackdropPainter(theme: theme, time: time, tiltX: Double(tilt.x), tiltY: Double(tilt.y), state: state,
                            level: level, closeUp: closeUp, floorFromBottom: Double(floorFromBottom))
                .paint(context, size: size)
        }
    }
}

private struct BackdropPainter {
    let theme: AppTheme
    let time: Double
    let tiltX: Double
    let tiltY: Double
    let state: String
    let level: Double
    let closeUp: Bool
    let floorFromBottom: Double

    private var night: Bool { theme == .night }

    private var stateColor: Color {
        switch state {
        case "listening": return theme.listening
        case "thinking": return theme.accent2
        default: return theme.accent
        }
    }

    private func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }

    private func fract(_ value: Double) -> Double { value - value.rounded(.down) }

    private func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    private func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    func paint(_ context: GraphicsContext, size: CGSize) {
        let w = Double(size.width), h = Double(size.height)
        guard w > 1, h > 1 else { return }
        background(context, w, h)
        aurora(context, w, h)
        grid(context, w, h)
        if !closeUp { platform(context, w, h) }
        particles(context, w, h)
        scan(context, w, h)
        if night { vignette(context, w, h) }
    }

    private func background(_ context: GraphicsContext, _ w: Double, _ h: Double) {
        let top = night ? rgb(0x081030) : rgb(0xF7F9FF)
        let middle = night ? rgb(0x060A1C) : rgb(0xEAF0FC)
        context.fill(Path(rect(0, 0, w, h)),
                     with: .linearGradient(Gradient(colors: [top, middle, theme.background]),
                                           startPoint: point(0, 0), endPoint: point(0, h)))
    }

    private func aurora(_ context: GraphicsContext, _ w: Double, _ h: Double) {
        let blobs: [(UInt32, Double)] = night
            ? [(0x1C7CFF, 0.40), (0x7B4DFF, 0.34), (0x00D1B2, 0.18)]
            : [(0x8DB8FF, 0.55), (0xC3A8FF, 0.50), (0x9FF0E1, 0.42)]
        for (index, blob) in blobs.enumerated() {
            let i = Double(index)
            let cx = w * (0.5 + 0.36 * sin(time * (0.055 + 0.018 * i) + i * 2.1)) + tiltX * (16 + 10 * i)
            let cy = h * (0.24 + 0.16 * cos(time * (0.045 + 0.012 * i) + i * 1.4)) - tiltY * 12
            let r = max(w, h) * (0.45 + 0.05 * sin(time * 0.31 + i))
            let color = rgb(blob.0)
            context.fill(Path(ellipseIn: rect(cx - r, cy - r, r * 2, r * 2)),
                         with: .radialGradient(Gradient(colors: [color.opacity(blob.1), color.opacity(0)]),
                                               center: point(cx, cy), startRadius: 0, endRadius: CGFloat(r)))
        }
        // State aura behind the character: breathes, and pulses with her voice.
        let pulse = 0.5 + 0.5 * sin(time * (state == "listening" ? 3.2 : 1.4))
        let voice = state == "speaking" ? level : 0
        let strength = (night ? 0.16 : 0.12) + 0.08 * pulse + voice * 0.22
        let ar = min(w, h) * (0.62 + 0.06 * pulse + voice * 0.12)
        let ax = w / 2 + tiltX * 10, ay = h * (closeUp ? 0.42 : 0.50)
        context.fill(Path(ellipseIn: rect(ax - ar, ay - ar, ar * 2, ar * 2)),
                     with: .radialGradient(Gradient(colors: [stateColor.opacity(strength), stateColor.opacity(0)]),
                                           center: point(ax, ay), startRadius: 0, endRadius: CGFloat(ar)))
    }

    private func grid(_ context: GraphicsContext, _ w: Double, _ h: Double) {
        let horizon = h * (closeUp ? 0.74 : 0.62)
        let vanishing = w / 2 + tiltX * 24
        var lines = Path()
        for i in -12...12 {
            let k = Double(i)
            lines.move(to: point(vanishing + k * w * 0.012, horizon))
            lines.addLine(to: point(vanishing + k * w * 0.15, h))
        }
        let scroll = fract(time * 0.05)
        for k in 0..<12 {
            let z = (Double(k) + scroll) / 12
            let y = horizon + (h - horizon) * z * z
            lines.move(to: point(0, y))
            lines.addLine(to: point(w, y))
        }
        let line = night ? rgb(0x4FD8FF) : rgb(0x3F6BFF)
        context.stroke(lines, with: .linearGradient(Gradient(colors: [line.opacity(0), line.opacity(night ? 0.22 : 0.15)]),
                                                    startPoint: point(0, horizon), endPoint: point(0, h)),
                       lineWidth: 0.7)
        var horizonLine = Path()
        horizonLine.move(to: point(0, horizon))
        horizonLine.addLine(to: point(w, horizon))
        context.stroke(horizonLine, with: .linearGradient(Gradient(colors: [line.opacity(0), line.opacity(night ? 0.5 : 0.3), line.opacity(0)]),
                                                          startPoint: point(0, horizon), endPoint: point(w, horizon)),
                       lineWidth: 1)
    }

    private func platform(_ context: GraphicsContext, _ w: Double, _ h: Double) {
        let cx = w / 2, cy = h - floorFromBottom
        let rx = min(w * 0.36, 175), ry = rx * 0.2
        let boost = state == "speaking" ? level : 0
        let color = stateColor
        func ellipse(_ scale: Double) -> Path {
            Path(ellipseIn: rect(cx - rx * scale, cy - ry * scale, rx * 2 * scale, ry * 2 * scale))
        }
        // Hologram beam rising from the platform
        var beam = Path()
        beam.move(to: point(cx - rx * 0.85, cy))
        beam.addLine(to: point(cx + rx * 0.85, cy))
        beam.addLine(to: point(cx + rx * 0.45, cy - h * 0.55))
        beam.addLine(to: point(cx - rx * 0.45, cy - h * 0.55))
        beam.closeSubpath()
        context.fill(beam, with: .linearGradient(Gradient(colors: [color.opacity(0.14 + 0.16 * boost), color.opacity(0)]),
                                                 startPoint: point(0, cy), endPoint: point(0, cy - h * 0.55)))
        // Elliptical light pool
        var pool = context
        pool.translateBy(x: CGFloat(cx), y: CGFloat(cy))
        pool.scaleBy(x: 1, y: 0.26)
        let gr = rx * (1.3 + 0.3 * boost)
        pool.fill(Path(ellipseIn: rect(-gr, -gr, gr * 2, gr * 2)),
                  with: .radialGradient(Gradient(colors: [color.opacity(night ? 0.55 : 0.35), color.opacity(0)]),
                                        center: .zero, startRadius: 0, endRadius: CGFloat(gr)))
        // Rings
        context.stroke(ellipse(1), with: .color(color.opacity(0.8)), lineWidth: 1.4)
        context.stroke(ellipse(0.7), with: .color(color.opacity(0.35)), lineWidth: 1)
        let speed: Double = state == "thinking" ? 160 : state == "listening" ? 60 : state == "speaking" ? 80 + level * 220 : 26
        let pattern: [Double] = [rx * 0.42, rx * 0.22, rx * 0.08, rx * 0.22]
        let total = pattern.reduce(0, +)
        let phase = fract(time * speed / total) * total
        context.stroke(ellipse(1.14), with: .color(theme.accent2.opacity(0.75)),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: pattern.map { CGFloat($0) }, dashPhase: CGFloat(phase)))
        // Sonar pulses
        let period = state == "listening" ? 1.3 : state == "speaking" ? 0.9 : 2.6
        for n in 0..<2 {
            let p = fract(time / period + Double(n) * 0.5)
            let scale = 1 + p * (0.55 + boost * 0.5)
            context.stroke(ellipse(scale), with: .color(color.opacity((1 - p) * 0.45)), lineWidth: 1.2)
        }
        // Rotating HUD ticks
        var ticks = Path()
        let spin = fract(time * 0.02) * 2 * Double.pi
        for k in 0..<56 {
            let a = Double(k) / 56 * 2 * Double.pi + spin
            let outer = k % 7 == 0 ? 1.34 : 1.27
            ticks.move(to: point(cx + cos(a) * rx * 1.22, cy + sin(a) * ry * 1.22))
            ticks.addLine(to: point(cx + cos(a) * rx * outer, cy + sin(a) * ry * outer))
        }
        context.stroke(ticks, with: .color(color.opacity(0.32)), lineWidth: 1)
    }

    private func particles(_ context: GraphicsContext, _ w: Double, _ h: Double) {
        let count = night ? 34 : 24
        let dot = night ? rgb(0xBFF4FF) : rgb(0x5B7CFF)
        let bright: Double = state == "speaking" ? 1 + level * 0.8 : state == "thinking" ? 1.2 : 1
        for index in 0..<count {
            let seed = Double(index)
            let r1 = fract(sin(seed * 12.9898) * 43758.5453)
            let r2 = fract(sin(seed * 78.233) * 12345.678)
            let r3 = fract(sin(seed * 39.425) * 24634.6345)
            let depth = 0.35 + r3 * 0.65
            let speed = (10 + r2 * 26) * depth
            let travel = h + 60
            let y = h + 30 - fract(time * speed / travel + r1) * travel
            let x = r1 * w + sin(time * (0.4 + r2 * 0.6) + seed) * 14 * depth + tiltX * 26 * depth
            let radius = (0.8 + r2 * 2.6) * depth
            let fade = min(1, max(0, y / h * 1.4)) * (night ? 0.75 : 0.5) * depth * bright
            if index % 3 == 0 {
                let bubble = rect(x - radius * 2.2, y - radius * 2.2, radius * 4.4, radius * 4.4)
                context.stroke(Path(ellipseIn: bubble), with: .color(dot.opacity(fade * 0.7)), lineWidth: 0.8)
            } else {
                context.fill(Path(ellipseIn: rect(x - radius, y - radius, radius * 2, radius * 2)), with: .color(dot.opacity(fade)))
            }
        }
    }

    private func scan(_ context: GraphicsContext, _ w: Double, _ h: Double) {
        let p = fract(time / 7)
        guard p < 0.6 else { return }
        let y = h * (p / 0.6)
        context.fill(Path(rect(0, y - 40, w, 40)),
                     with: .linearGradient(Gradient(colors: [stateColor.opacity(0), stateColor.opacity(night ? 0.07 : 0.05)]),
                                           startPoint: point(0, y - 40), endPoint: point(0, y)))
    }

    private func vignette(_ context: GraphicsContext, _ w: Double, _ h: Double) {
        context.fill(Path(rect(0, 0, w, h)),
                     with: .radialGradient(Gradient(colors: [Color.black.opacity(0), Color.black.opacity(0.45)]),
                                           center: point(w / 2, h * 0.45),
                                           startRadius: CGFloat(min(w, h) * 0.45), endRadius: CGFloat(max(w, h) * 0.85)))
    }
}
