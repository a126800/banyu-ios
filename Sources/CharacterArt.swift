import SwiftUI

struct IllustratedAvatar: View {
    let companion: Companion
    let mouthLevel: Double
    let animated: Bool
    let closeUp: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var touchDate = Date.distantPast
    @State private var gaze = CGPoint(x: 0.5, y: 0.5)

    var body: some View {
        TimelineView(.animation(minimumInterval: Perf.frame, paused: !animated)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(touchDate)
            let time = timeline.date.timeIntervalSinceReferenceDate
            let blinkPhase = time.truncatingRemainder(dividingBy: 4.4)
            Canvas { frame, size in
                let scale = min(size.width / 300, size.height / 320) * (closeUp ? 1.24 : 1)
                var context = frame
                context.translateBy(x: (size.width - 300 * scale) / 2, y: size.height * (closeUp ? 0.13 : 0.19))
                context.scaleBy(x: scale, y: scale)
                let sway = animated && !reduceMotion ? sin(time * 1.65) : 0
                context.translateBy(x: 2 * sway, y: -3 + 2.2 * sway)
                let gazeOffset = elapsed < 1.8 ? (Double(gaze.x) - 0.5) * 8 : sway * 0.9
                let blink = animated && blinkPhase < 0.15 ? max(0.10, abs(blinkPhase - 0.075) / 0.075) : 1
                draw(context, gaze: gazeOffset, blink: blink, smile: elapsed < 1.35)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local).onChanged { event in
            gaze = CGPoint(x: min(1, max(0, (event.translation.width + 80) / 160)), y: 0.5)
            touchDate = Date()
        })
        .accessibilityLabel(companion.name)
    }

    private func draw(_ context: GraphicsContext, gaze: Double, blink: Double, smile: Bool) {
        let nari = companion == .nari
        let outline = nari ? Color(red: 0.34, green: 0.20, blue: 0.21) : Color(red: 0.16, green: 0.22, blue: 0.25)
        let hair = nari ? Color(red: 0.55, green: 0.32, blue: 0.29) : Color(red: 0.20, green: 0.29, blue: 0.34)
        let highlight = nari ? Color(red: 0.75, green: 0.49, blue: 0.42) : Color(red: 0.36, green: 0.48, blue: 0.54)
        let skin = Color(red: 1, green: 0.86, blue: 0.76)
        let shade = Color(red: 0.94, green: 0.68, blue: 0.61)
        let outfit = nari ? Color(red: 0.50, green: 0.71, blue: 0.62) : Color(red: 0.35, green: 0.58, blue: 0.56)
        let shirt = nari ? Color(red: 1, green: 0.96, blue: 0.91) : Color(red: 0.91, green: 0.95, blue: 0.90)

        func shape(_ color: Color, line: Bool = true, _ build: (inout Path) -> Void) {
            var path = Path()
            build(&path)
            context.fill(path, with: .color(color))
            if line { context.stroke(path, with: .color(outline), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)) }
        }
        func oval(_ color: Color, _ x: Double, _ y: Double, _ width: Double, _ height: Double) {
            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: width, height: height)), with: .color(color))
        }
        func curve(_ color: Color, _ width: Double, _ start: CGPoint, _ end: CGPoint, _ control: CGPoint) {
            var path = Path(); path.move(to: start); path.addQuadCurve(to: end, control: control)
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

        shape(hair) {
            $0.move(to: p(79, 188)); $0.addCurve(to: p(70, 98), control1: p(68, 157), control2: p(63, 129))
            $0.addCurve(to: p(227, 93), control1: p(76, 16), control2: p(210, 14))
            $0.addCurve(to: p(226, nari ? 205 : 185), control1: p(240, 127), control2: p(226, 170))
            $0.addQuadCurve(to: p(79, 188), control: p(155, 229)); $0.closeSubpath()
        }
        shape(shirt) {
            $0.move(to: p(43, 296)); $0.addCurve(to: p(84, 218), control1: p(48, 257), control2: p(55, 229))
            $0.addQuadCurve(to: p(150, 204), control: p(113, 205))
            $0.addQuadCurve(to: p(215, 218), control: p(187, 205))
            $0.addCurve(to: p(257, 296), control1: p(246, 230), control2: p(250, 257)); $0.closeSubpath()
        }
        shape(outfit) {
            $0.move(to: p(88, 218)); $0.addLine(to: p(108, 212)); $0.addLine(to: p(117, 246))
            $0.addQuadCurve(to: p(184, 246), control: p(151, 255)); $0.addLine(to: p(193, 212))
            $0.addLine(to: p(213, 218)); $0.addLine(to: p(221, 296)); $0.addLine(to: p(79, 296)); $0.closeSubpath()
        }
        shape(skin) {
            $0.move(to: p(131, 180)); $0.addLine(to: p(170, 180)); $0.addLine(to: p(172, 210))
            $0.addQuadCurve(to: p(128, 210), control: p(150, 236)); $0.closeSubpath()
        }
        oval(shade, 78, 126, 28, 39); oval(shade, 195, 126, 28, 39)
        shape(skin) {
            $0.move(to: p(87, 111)); $0.addCurve(to: p(215, 111), control1: p(92, 49), control2: p(204, 42))
            $0.addCurve(to: p(150, 199), control1: p(224, 157), control2: p(198, 196))
            $0.addCurve(to: p(87, 111), control1: p(107, 195), control2: p(84, 163)); $0.closeSubpath()
        }
        shape(hair) {
            $0.move(to: p(83, 142)); $0.addCurve(to: p(75, 93), control1: p(77, 128), control2: p(73, 110))
            $0.addCurve(to: p(221, 89), control1: p(84, 24), control2: p(193, 20))
            $0.addQuadCurve(to: p(215, 148), control: p(231, 116))
            $0.addQuadCurve(to: p(201, 106), control: p(210, 130))
            $0.addQuadCurve(to: p(nari ? 159 : 158, nari ? 96 : 74), control: p(185, 104))
            $0.addQuadCurve(to: p(104, 111), control: p(134, 107))
            $0.addQuadCurve(to: p(83, 142), control: p(99, 121)); $0.closeSubpath()
        }
        curve(highlight, 4, p(91, 82), p(150, 47), p(115, 51))
        curve(highlight.opacity(0.7), 3, p(169, 47), p(206, 74), p(194, 53))
        if nari {
            shape(Color(red: 0.90, green: 0.37, blue: 0.46), line: false) {
                $0.move(to: p(99, 90)); $0.addQuadCurve(to: p(118, 85), control: p(114, 75))
                $0.addQuadCurve(to: p(109, 102), control: p(118, 94))
                $0.addQuadCurve(to: p(99, 90), control: p(100, 99)); $0.closeSubpath()
            }
            curve(outfit, 3, p(103, 86), p(111, 84), p(105, 80))
        } else {
            curve(shirt, 3, p(188, 92), p(203, 101), p(197, 98))
            curve(shirt, 3, p(185, 97), p(200, 106), p(194, 103))
        }
        for x in [117.0, 183.0] {
            curve(outline.opacity(0.8), 2.2, p(x - 12, 121), p(x + 12, 120), p(x, 113))
            oval(.white, x - 14, 139 - 11 * blink, 28, 22 * blink)
            oval(companion.ink, x - 8 + gaze, 139 - 10 * blink, 16, 20 * blink)
            oval(outline, x - 4 + gaze, 139 - 6 * blink, 8, 12 * blink)
            if blink > 0.5 { oval(.white, x - 4 + gaze, 133, 4.5, 4.5) }
            curve(outline, 2.2, p(x - 14, 140), p(x + 14, 140), p(x, 140 - 19 * blink))
        }
        oval(shade.opacity(smile ? 0.9 : 0.54), 100, 151, 19, 10)
        oval(shade.opacity(smile ? 0.9 : 0.54), 181, 151, 19, 10)
        curve(shade, 1.5, p(148, 153), p(153, 154), p(149, 156))
        if mouthLevel > 0.04 {
            let height = min(1, mouthLevel) * 18 + 3
            oval(outline, 140, 169 - height / 2, 20, height)
            if height > 10 { oval(shade, 144, 169, 12, height / 3) }
        } else {
            curve(outline, 2, p(smile ? 138 : 143, 169), p(smile ? 162 : 158, 169), p(150, smile ? 184 : 177))
        }
        oval(shirt, 101, 250, 6, 6); oval(shirt, 192, 250, 6, 6)
    }
}
