import SwiftUI

// MARK: - Empty Box shared design kit
//
// The three-character "空盒子 / Empty Box" experience (EBxxx screens) was built with
// plain List/Form/NavigationView system styling, while the rest of the app (RoomScreen,
// ChatScreen, SettingsScreen, TechUI.swift) uses a bespoke glass/gradient language driven
// by AppTheme. That mismatch is what made Empty Box feel like a different app glued on.
//
// This file collects small, reusable pieces in that same language so every Empty Box
// screen can be rebuilt on top of it instead of default Form/List chrome. It deliberately
// reuses the *existing* public building blocks where they already exist (SettingsCard,
// InputField, ToggleRow, PrimaryButton from SettingsScreen.swift; InlineStatus /
// InlineStatusView from PersonaPresets.swift; GlassBackground/.glass(), PressableStyle,
// AvatarMood, Haptics, StageClock, Perf, MotionPolicy from TechUI.swift) so the result is
// pixel-family-consistent with the rest of the app, not a second parallel design system.
//
// A second pass added a small set of "premium / tech / motion" primitives — a living
// aurora+grid backdrop, a holographic sweep title, neon energy borders, sci-fi corner
// brackets, a cascading reveal-on-appear, and a dashboard-style stat readout — built the
// same way StageBackdrop and Splash already animate the rest of the app (TimelineView +
// StageClock, gated by Perf.smooth / MotionPolicy.decorative / reduce-motion), so Empty
// Box picks up the same "alive" feeling instead of just matching colors. These are used
// deliberately sparingly (hero elements only) so lists of rows stay cheap to scroll.
//
// Stays iOS 15 compatible on purpose (no NavigationStack, no .scrollContentBackground,
// no ShareLink) to match the rest of the project.

/// Small uppercase tracked label — the same treatment as "ROLE PROFILE" / "VOICE LINK"
/// headers on RoleScreen and CallScreen.
struct EBEyebrow: View {
    @Environment(\.companionTheme) private var theme
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .tracking(2)
            .foregroundColor(theme.accent)
    }
}

/// Glass card with an eyebrow + title header, replacing a Form `Section`.
/// Thin wrapper so every converted screen reads as a vertical stack of the
/// same rounded glass panels the rest of the app uses.
///
/// `highlighted` upgrades a card from "glass panel" to "active console": sci-fi
/// corner brackets plus a slow-rotating neon edge. Reserve it for the one or two
/// cards per screen that deserve the extra weight (hero/entry points), not every card.
struct EBGroup<Content: View>: View {
    @Environment(\.companionTheme) private var theme
    var title: String
    var caption: String? = nil
    var highlighted: Bool = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    EBEyebrow(text: title)
                    if let caption { Text(caption).font(.system(size: 12)).foregroundColor(theme.secondary) }
                }
                Spacer(minLength: 0)
                if highlighted { EBLiveDot() }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(22, glow: highlighted)
        .energyBorder(22, active: highlighted)
        .techCorners(length: 12, active: highlighted)
    }
}

/// Icon-chip row used inside a glass card: matches SettingsScreen's private
/// `SettingsRow`, exposed here so every Empty Box screen can share it.
struct EBRow: View {
    @Environment(\.companionTheme) private var theme
    let symbol: String
    let title: String
    var value: String = ""
    var tint: Color? = nil
    var chevron = true
    var busy = false
    var live = false

    var body: some View {
        HStack(spacing: 12) {
            EBIconChip(symbol: symbol, tint: tint ?? theme.accent, live: live)
            Text(title).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(theme.text).lineLimit(1)
            Spacer(minLength: 8)
            if busy { ProgressView().scaleEffect(0.8) }
            if !value.isEmpty {
                Text(value).font(.system(size: 13)).foregroundColor(theme.secondary).lineLimit(1).truncationMode(.middle)
            }
            if chevron { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundColor(theme.secondary) }
        }
        .padding(.horizontal, 12).frame(minHeight: 52)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
        .contentShape(Rectangle())
    }
}

/// Icon chip, optionally with a soft breathing glow halo behind it. `live` is
/// off by default (plain flat chip) so long lists of `EBRow`s stay cheap;
/// switch it on for the handful of hero icons that should feel powered-on
/// (stat tiles, the active role, a highlighted card's header icon).
struct EBIconChip: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let symbol: String
    var tint: Color
    var size: CGFloat = 30
    var live: Bool = false

    var body: some View {
        ZStack {
            if live && !reduceMotion && MotionPolicy.decorative {
                TimelineView(.animation(minimumInterval: Perf.frame, paused: false)) { timeline in
                    let phase = StageClock.seconds(timeline.date).truncatingRemainder(dividingBy: 2.6) / 2.6
                    Circle().fill(tint.opacity(0.22 + 0.14 * sin(phase * 2 * .pi)))
                        .frame(width: size + 6, height: size + 6)
                        .blur(radius: 4)
                }
            }
            Image(systemName: symbol).font(.system(size: size * 0.46, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: size, height: size)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).stroke(tint.opacity(0.4), lineWidth: 0.8))
        }
        .accessibilityHidden(true)
    }
}

/// A tiny pulsing "powered on" indicator dot — pairs with `highlighted` cards and
/// anything that should read as live/active rather than static.
struct EBLiveDot: View {
    @Environment(\.companionTheme) private var theme
    var color: Color? = nil
    var body: some View { PulseDot(color: color ?? theme.accent, period: 1.8).frame(width: 14, height: 14) }
}

/// Toggle row with an icon chip (companion to `ToggleRow`, used for lists that
/// need a leading symbol — e.g. per-role toggles).
struct EBToggleRow: View {
    @Environment(\.companionTheme) private var theme
    var symbol: String? = nil
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundColor(theme.accent)
                        .frame(width: 26, height: 26).background(theme.accent.opacity(0.12), in: Circle())
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(theme.text)
                    if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundColor(theme.secondary) }
                }
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: theme.accent))
    }
}

/// Pill button label — prominent (gradient fill) or a quiet glass outline.
/// Mirrors SettingsScreen's private `actionLabel`.
struct EBActionLabel: View {
    @Environment(\.companionTheme) private var theme
    let title: String
    let symbol: String
    var prominent = false
    var destructive = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
            if !title.isEmpty { Text(title).font(.system(size: 13, weight: .semibold, design: .rounded)).lineLimit(1) }
        }
        .foregroundColor(prominent ? .white : (destructive ? theme.danger : theme.text))
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background {
            if prominent { Capsule().fill(theme.accentGradient) }
            else { Capsule().fill(theme.softAccent) }
        }
        .overlay {
            if destructive && !prominent { Capsule().stroke(theme.danger.opacity(0.4), lineWidth: 0.8) }
        }
        .shadow(color: prominent ? theme.glow.opacity(0.35) : .clear, radius: prominent ? 8 : 0, y: prominent ? 2 : 0)
    }
}

/// Secondary (outline) full-width button — the quieter counterpart to `PrimaryButton`.
struct EBSecondaryButton: View {
    @Environment(\.companionTheme) private var theme
    let title: String
    let symbol: String
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1)
            }
            .foregroundColor(destructive ? theme.danger : theme.text)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(destructive ? theme.danger.opacity(0.4) : theme.hairline.opacity(0.8), lineWidth: 0.8))
        }
        .buttonStyle(PressableStyle())
    }
}

/// Selectable capsule chip, for small multi-choice groups (visibility toggles,
/// quick filters) that don't deserve a full `ToggleRow`.
struct EBChip: View {
    @Environment(\.companionTheme) private var theme
    let title: String
    let selected: Bool
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundColor(selected ? .white : theme.text)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background {
                    if selected { Capsule().fill(theme.accentGradient) }
                    else { Capsule().fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)) }
                }
                .overlay(Capsule().stroke(selected ? Color.clear : theme.hairline.opacity(0.7), lineWidth: 0.8))
        }.buttonStyle(PressableStyle())
    }
}

/// Multi-line text field with the same rounded-surface treatment as `InputField`,
/// for the free-text fields Empty Box needs (canon text, persona traits, journal body).
struct EBEditorField: View {
    @Environment(\.companionTheme) private var theme
    var title: String = ""
    @Binding var text: String
    var minHeight: CGFloat = 90

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !title.isEmpty { Text(title).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary) }
            TextEditor(text: $text)
                .font(.system(size: 15)).foregroundColor(theme.text)
                .frame(minHeight: minHeight)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.55 : 0.92)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.hairline.opacity(0.8), lineWidth: 0.8))
        }
    }
}

/// Single-line field with the same chrome as `InputField` but without the
/// secure/eye affordances — for plain short text (titles, names, voice IDs).
struct EBTextField: View {
    @Environment(\.companionTheme) private var theme
    var title: String = ""
    @Binding var text: String
    var placeholder = ""
    var keyboard: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !title.isEmpty { Text(title).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundColor(theme.secondary) }
            HStack(spacing: 8) {
                TextField(placeholder, text: $text)
                    .font(.system(size: 15)).foregroundColor(theme.text)
                    .keyboardType(keyboard).textInputAutocapitalization(.never).disableAutocorrection(true)
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundColor(theme.secondary.opacity(0.6))
                            .frame(width: 28, height: 32)
                    }.accessibilityLabel("清空")
                }
            }
            .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.55 : 0.92)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.hairline.opacity(0.8), lineWidth: 0.8))
        }
    }
}

/// Frames a portrait/stage view with the same rounded-clip + flowing border +
/// glow used for AvatarStage on RoleScreen/CallScreen. `energy` swaps the thin
/// flowing border for the thicker, blurred `energyBorder` treatment plus corner
/// brackets — reserve it for the one hero portrait on a screen (call, main stage).
struct EBPortraitFrame<Content: View>: View {
    @Environment(\.companionTheme) private var theme
    var cornerRadius: CGFloat = 24
    var glow = true
    var energy = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .energyBorder(cornerRadius, active: energy)
            .flowingBorder(cornerRadius, active: !energy, lineWidth: 1)
            .techCorners(length: 16, active: energy)
            .shadow(color: theme.glow.opacity(glow ? (energy ? 0.32 : 0.22) : 0), radius: energy ? 22 : 16)
    }
}

/// Horizontal role switcher — replaces the plain segmented `Picker` / ad hoc
/// `HStack` of system buttons used to flip between the three Empty Box roles.
struct EBRoleSwitcher: View {
    @Environment(\.companionTheme) private var theme
    let roles: [EBRole]
    let selected: EBRole
    let label: (EBRole) -> String
    var onSelect: (EBRole) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(roles) { role in
                let active = role == selected
                Button { onSelect(role) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "person.crop.circle.fill").font(.system(size: 12, weight: .semibold))
                        Text(label(role)).font(.system(size: 13, weight: active ? .bold : .medium, design: .rounded)).lineLimit(1)
                        if active { EBLiveDot(color: .white).frame(width: 10, height: 10) }
                    }
                    .foregroundColor(active ? .white : theme.secondary)
                    .padding(.horizontal, 13).padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background {
                        if active { Capsule().fill(theme.accentGradient) }
                        else { Capsule().fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)) }
                    }
                    .overlay(Capsule().stroke(active ? Color.clear : theme.hairline.opacity(0.6), lineWidth: 0.8))
                    .shadow(color: active ? theme.glow.opacity(0.4) : .clear, radius: active ? 8 : 0, y: active ? 2 : 0)
                }.buttonStyle(PressableStyle())
            }
        }
    }
}

/// Small translucent capsule badge — used for inline status words that don't
/// need the full weight of `InlineStatusView` (e.g. voice/queue state words).
struct EBBadge: View {
    @Environment(\.companionTheme) private var theme
    let text: String
    var tint: Color? = nil
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundColor(tint ?? theme.secondary)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill((tint ?? theme.secondary).opacity(0.12)))
    }
}

/// Dashboard-style stat tile — monospaced "readout" number under a glowing icon
/// ring. Used to turn plain accumulated numbers (listening minutes, focus
/// sessions) into something that reads as a live instrument rather than a label.
struct EBStatTile: View {
    @Environment(\.companionTheme) private var theme
    let symbol: String
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 8) {
            EBIconChip(symbol: symbol, tint: theme.accent, size: 34, live: true)
            Text(value).font(.system(size: 18, weight: .bold, design: .rounded)).monospacedDigit().foregroundColor(theme.text)
            Text(label).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundColor(theme.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.surface.opacity(theme == .night ? 0.4 : 0.7)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(theme.hairline.opacity(0.5), lineWidth: 0.6))
    }
}

// MARK: - Motion: holographic titles, energy borders, corner brackets, reveal

/// Animated gradient title with a slow light sweep passing through it — the
/// "premium tech" treatment for hero headers, built the same way `Splash`
/// sweeps light across the launch wordmark (a masked, offset gradient band).
struct EBHoloTitle: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    var size: CGFloat = 24
    var weight: Font.Weight = .bold

    private func label() -> some View {
        Text(text).font(.system(size: size, weight: weight, design: .rounded))
    }

    var body: some View {
        let moving = !reduceMotion && MotionPolicy.decorative
        label()
            .foregroundStyle(theme.titleGradient)
            .overlay(
                TimelineView(.animation(minimumInterval: Perf.frame, paused: !moving)) { timeline in
                    let phase = moving ? StageClock.seconds(timeline.date).truncatingRemainder(dividingBy: 3.2) / 3.2 : 0.5
                    Color.clear
                        .overlay(
                            GeometryReader { geo in
                                LinearGradient(colors: [.clear, Color.white.opacity(0.65), .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: max(40, geo.size.width * 0.45))
                                    .offset(x: -geo.size.width * 0.45 + geo.size.width * 1.45 * phase)
                            }
                        )
                        .mask(label())
                }
            )
    }
}

/// Four small sci-fi corner brackets around a panel, with a slow breathing
/// opacity when the user allows motion. `active: false` renders nothing at all
/// (no overlay, no animation) so it is cheap to leave attached everywhere and
/// only switch on for the hero elements that should look like an active console.
private struct EBTechCorners: ViewModifier {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var color: Color?
    var length: CGFloat
    var lineWidth: CGFloat
    var active: Bool
    @State private var pulse = false

    func body(content: Content) -> some View {
        guard active else { return AnyView(content) }
        return AnyView(
            content
                .overlay(
                    GeometryReader { geo in
                        let tint = color ?? theme.accent
                        Path { path in
                            let w = geo.size.width, h = geo.size.height, l = min(length, min(w, h) / 3)
                            path.move(to: CGPoint(x: 0, y: l)); path.addLine(to: CGPoint(x: 0, y: 0)); path.addLine(to: CGPoint(x: l, y: 0))
                            path.move(to: CGPoint(x: w - l, y: 0)); path.addLine(to: CGPoint(x: w, y: 0)); path.addLine(to: CGPoint(x: w, y: l))
                            path.move(to: CGPoint(x: 0, y: h - l)); path.addLine(to: CGPoint(x: 0, y: h)); path.addLine(to: CGPoint(x: l, y: h))
                            path.move(to: CGPoint(x: w - l, y: h)); path.addLine(to: CGPoint(x: w, y: h)); path.addLine(to: CGPoint(x: w, y: h - l))
                        }
                        .stroke(tint.opacity(pulse ? 0.85 : 0.45), lineWidth: lineWidth)
                    }
                    .allowsHitTesting(false)
                )
                .onAppear {
                    guard !reduceMotion, MotionPolicy.decorative else { return }
                    withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) { pulse = true }
                }
        )
    }
}

extension View {
    /// Adds breathing sci-fi corner brackets when `active` is true; a no-op otherwise.
    func techCorners(_ color: Color? = nil, length: CGFloat = 14, lineWidth: CGFloat = 1.6, active: Bool = true) -> some View {
        modifier(EBTechCorners(color: color, length: length, lineWidth: lineWidth, active: active))
    }
}

/// Rotating neon ring with an outer blurred glow layer — a stronger, more
/// "powered on" sibling of `flowingBorder`. `active: false` renders nothing
/// (no TimelineView created), so it is cheap to attach everywhere.
struct EBEnergyBorder: ViewModifier {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var radius: CGFloat
    var active: Bool

    func body(content: Content) -> some View {
        content.overlay {
            if active {
                TimelineView(.animation(minimumInterval: Perf.frame, paused: reduceMotion || !MotionPolicy.decorative)) { timeline in
                    let angle = reduceMotion ? 0 : StageClock.seconds(timeline.date).truncatingRemainder(dividingBy: 4.2) / 4.2 * 360
                    let colors = [theme.accent, theme.accent2.opacity(0.9), theme.accent.opacity(0.08), theme.accent2.opacity(0.08), theme.accent]
                    ZStack {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(AngularGradient(gradient: Gradient(colors: colors), center: .center, angle: .degrees(angle)), lineWidth: 2.6)
                            .blur(radius: Perf.smooth ? 0 : 7).opacity(Perf.smooth ? 0 : 0.6)
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(AngularGradient(gradient: Gradient(colors: colors), center: .center, angle: .degrees(angle)), lineWidth: 1.3)
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }
}

extension View {
    func energyBorder(_ radius: CGFloat, active: Bool = true) -> some View { modifier(EBEnergyBorder(radius: radius, active: active)) }
}

/// Cascading "materialize" entrance: fade + rise + unblur, with an optional stagger
/// delay so a list of rows arrives one after another instead of all at once.
/// Mirrors the letter-by-letter reveal used on the launch screen, scaled down for UI chrome.
struct EBReveal<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var delay: Double = 0
    @ViewBuilder var content: Content
    @State private var shown = false

    var body: some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.96)
            .offset(y: shown ? 0 : 10)
            .blur(radius: shown ? 0 : 4)
            .onAppear {
                guard !shown else { return }
                if reduceMotion || Perf.smooth { shown = true; return }
                withAnimation(.spring(response: 0.52, dampingFraction: 0.82).delay(delay)) { shown = true }
            }
    }
}

// MARK: - Motion: living aurora + grid backdrop

/// Lightweight animated backdrop shared by Empty Box screens: a slow aurora glow,
/// a faint drifting dot grid, and an occasional vertical scan sweep. Deliberately
/// cheaper than `StageBackdrop` (no platform, no character beam, no device-tilt
/// sampling) so it can sit behind scrollable glass-card screens all the time.
/// Respects the same perf/motion flags as the rest of the app.
struct EBAuroraField: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var intensity: Double = 1

    var body: some View {
        Group {
            if !Perf.smooth && !reduceMotion && MotionPolicy.decorative {
                TimelineView(.animation(minimumInterval: Perf.frame)) { timeline in
                    aurora(time: StageClock.seconds(timeline.date))
                }
            } else {
                aurora(time: 0)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func aurora(time: Double) -> some View {
        Canvas(rendersAsynchronously: true) { context, size in
            EBAuroraPainter(theme: theme, time: time, intensity: intensity).paint(context, size: size)
        }
    }
}

private struct EBAuroraPainter {
    let theme: AppTheme
    let time: Double
    let intensity: Double
    private var night: Bool { theme == .night }

    private func fract(_ value: Double) -> Double { value - value.rounded(.down) }
    private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
    private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

    func paint(_ context: GraphicsContext, size: CGSize) {
        let w = Double(size.width), h = Double(size.height)
        guard w > 1, h > 1 else { return }
        context.fill(Path(rect(0, 0, w, h)), with: .color(theme.background))
        blobs(context, w, h)
        grid(context, w, h)
        scan(context, w, h)
    }

    private func blobs(_ context: GraphicsContext, _ w: Double, _ h: Double) {
        let palette: [(Color, Double)] = [(theme.accent, night ? 0.22 : 0.14), (theme.accent2, night ? 0.18 : 0.12), (theme.glow, night ? 0.14 : 0.08)]
        for (index, entry) in palette.enumerated() {
            let i = Double(index)
            let cx = w * (0.28 + 0.44 * (0.5 + 0.5 * sin(time * (0.035 + 0.012 * i) + i * 2.3)))
            let cy = h * (0.12 + 0.3 * (0.5 + 0.5 * cos(time * (0.028 + 0.009 * i) + i * 1.6)))
            let r = max(w, h) * (0.32 + 0.05 * sin(time * 0.2 + i)) * intensity
            context.fill(Path(ellipseIn: rect(cx - r, cy - r, r * 2, r * 2)),
                         with: .radialGradient(Gradient(colors: [entry.0.opacity(entry.1 * intensity), entry.0.opacity(0)]),
                                               center: pt(cx, cy), startRadius: 0, endRadius: CGFloat(r)))
        }
    }

    private func grid(_ context: GraphicsContext, _ w: Double, _ h: Double) {
        let spacing = 30.0
        let drift = fract(time * 0.012) * spacing
        let base = night ? 0.10 : 0.07
        var dots = Path()
        var x = -spacing + drift
        while x < w + spacing {
            var y = -spacing + drift
            while y < h + spacing {
                dots.addEllipse(in: rect(x - 0.6, y - 0.6, 1.2, 1.2))
                y += spacing
            }
            x += spacing
        }
        context.fill(dots, with: .color(theme.accent.opacity(base * intensity)))
    }

    private func scan(_ context: GraphicsContext, _ w: Double, _ h: Double) {
        let period = 9.0
        let p = fract(time / period)
        guard p < 0.45 else { return }
        let y = h * (p / 0.45)
        context.fill(Path(rect(0, y - 70, w, 70)),
                     with: .linearGradient(Gradient(colors: [theme.accent.opacity(0), theme.accent.opacity((night ? 0.05 : 0.035) * intensity)]),
                                           startPoint: pt(0, y - 70), endPoint: pt(0, y)))
    }
}

/// Wraps a screen body with the standard themed scaffolding: a living aurora+grid
/// backdrop in place of a flat fill, foreground/tint colors, and an inline title bar
/// — so every converted screen sets it up identically and reads as part of one
/// continuously-animated environment rather than a static page.
struct EBScreenChrome: ViewModifier {
    @Environment(\.companionTheme) private var theme
    var ambient: Bool = true
    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    theme.background
                    if ambient { EBAuroraField(intensity: 0.8) }
                }
                .ignoresSafeArea()
            }
            .foregroundColor(theme.text)
            .tint(theme.accent)
            .navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    func ebScreenChrome(ambient: Bool = true) -> some View { modifier(EBScreenChrome(ambient: ambient)) }
}

// MARK: - Shared emotion color mapping

/// Single source of truth for "what color is this emotion" so the stage particles, the
/// speaking rim-glow, and the arrival pulse all agree instead of drifting apart as each
/// was added separately.
enum EBEmotionPalette {
    static func tint(_ emotion: String, theme: AppTheme) -> Color {
        switch emotion {
        case "happy": return theme.accent2
        case "shy": return Color(red: 1, green: 0.62, blue: 0.75)
        case "sad": return theme.accent
        case "angry": return theme.danger
        default: return theme.glow
        }
    }
}

// MARK: - Motion: emotion-reactive stage particles

/// Floating particles behind the character that change with her current emotion — the
/// "life" detail static illustrations most need next to a Live2D model that already
/// breathes and blinks. Reuses the same bubble motif 大肥鱼's own `StageBackdrop` uses
/// (sea-themed app), just recolored and re-shaped per emotion so each one reads distinctly:
/// happy = warm rising sparkles, shy = soft pink petals, sad = slow blue droplets falling,
/// angry = sharp embers, normal = calm ambient dust. Cheap Canvas particles, same
/// Perf/MotionPolicy/reduce-motion gating as the rest of the stage.
struct EBEmotionAura: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var emotion: String
    var intensity: Double = 1

    var body: some View {
        let moving = !reduceMotion && MotionPolicy.decorative
        TimelineView(.animation(minimumInterval: Perf.frame, paused: !moving)) { timeline in
            let time = moving ? StageClock.seconds(timeline.date) : 0
            Canvas { context, size in
                EBEmotionAuraPainter(theme: theme, time: time, emotion: emotion, intensity: intensity).paint(context, size: size)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.6), value: emotion)
    }
}

private struct EBEmotionAuraPainter {
    let theme: AppTheme
    let time: Double
    let emotion: String
    let intensity: Double

    private func fract(_ value: Double) -> Double { value - value.rounded(.down) }
    private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

    /// (tint, rises-instead-of-falls, shape-is-ring-instead-of-dot, count, base speed, size)
    private var profile: (Color, Bool, Bool, Int, Double, Double) {
        switch emotion {
        case "happy": return (EBEmotionPalette.tint("happy", theme: theme), true, true, 16, 26, 2.6)
        case "shy": return (EBEmotionPalette.tint("shy", theme: theme), true, false, 10, 14, 3.2)
        case "sad": return (EBEmotionPalette.tint("sad", theme: theme).opacity(0.8), false, false, 12, 20, 2.0)
        case "angry": return (EBEmotionPalette.tint("angry", theme: theme), true, false, 9, 34, 1.8)
        default: return (EBEmotionPalette.tint("normal", theme: theme), true, true, 8, 10, 1.6)
        }
    }

    func paint(_ context: GraphicsContext, size: CGSize) {
        let w = Double(size.width), h = Double(size.height)
        guard w > 1, h > 1 else { return }
        let (tint, rising, ring, count, speed, baseSize) = profile
        let emotionOffset = Double(emotion.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 97)
        for index in 0..<count {
            let seed = Double(index) + emotionOffset
            let r1 = fract(sin(seed * 12.9898) * 43758.5453)
            let r2 = fract(sin(seed * 78.233) * 12345.678)
            let r3 = fract(sin(seed * 39.425) * 24634.6345)
            let depth = 0.4 + r3 * 0.6
            let travel = h + 60
            let progress = fract(time * (speed * depth) / travel + r1)
            let y = rising ? h - progress * travel + 30 : progress * travel - 30
            let x = r1 * w + sin(time * (0.4 + r2 * 0.6) + seed) * 16 * depth
            let radius = (baseSize + r2 * baseSize) * depth
            let fade = (1 - abs(progress - 0.5) * 2) * 0.8 * depth * intensity
            guard fade > 0.02 else { continue }
            if ring {
                context.stroke(Path(ellipseIn: rect(x - radius, y - radius, radius * 2, radius * 2)), with: .color(tint.opacity(fade)), lineWidth: 1)
            } else {
                context.fill(Path(ellipseIn: rect(x - radius * 0.6, y - radius * 0.6, radius * 1.2, radius * 1.2)), with: .color(tint.opacity(fade)))
            }
        }
    }
}

// MARK: - Motion: typewriter text, arrival pulse, parallax depth

/// Reveals `text` a character at a time instead of popping in whole — the difference between
/// a subtitle that "appears" and one that is being "said". Restarts whenever `id` changes
/// (pass the message's own id), and respects reduce-motion by showing the full text at once.
struct EBTypewriterText: View {
    @Environment(\.companionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    var id: AnyHashable
    var size: CGFloat = 16
    var color: Color? = nil
    /// Characters per second; long lines still finish in a reasonable time via the cap below.
    var charsPerSecond: Double = 26

    @State private var revealed = 0

    var body: some View {
        Text(String(text.prefix(revealed)))
            .font(.system(size: size))
            .foregroundColor(color ?? theme.text)
            .task(id: id) { await run() }
    }

    private func run() async {
        guard !reduceMotion, MotionPolicy.decorative else { revealed = text.count; return }
        revealed = 0
        let total = text.count
        guard total > 0 else { return }
        // Cap the whole reveal at ~1.6s even for a long line, so a verbose character never
        // leaves the reader waiting on the animation rather than the content.
        let perCharNanos = min(1_000_000_000 / charsPerSecond, 1_600_000_000 / Double(total))
        for count in 1...total {
            if Task.isCancelled { return }
            try? await Task.sleep(nanoseconds: UInt64(perCharNanos))
            if Task.isCancelled { return }
            revealed = count
        }
    }
}

/// One-shot expanding ring that fires whenever `trigger` changes — a cheap "something just
/// landed" cue (a new line arriving) without a continuously-ticking TimelineView. Pass the
/// message id as the trigger and the current emotion's color via `EBEmotionPalette`.
struct EBArrivalPulse: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var trigger: AnyHashable
    var color: Color
    var diameter: CGFloat = 150
    @State private var scale: CGFloat = 0.6
    @State private var opacity: Double = 0

    var body: some View {
        Circle()
            .stroke(color.opacity(0.7), lineWidth: 2)
            .frame(width: diameter, height: diameter)
            .scaleEffect(scale)
            .opacity(opacity)
            .allowsHitTesting(false)
            .onChange(of: trigger) { _ in fire() }
    }

    private func fire() {
        guard !reduceMotion, MotionPolicy.decorative else { return }
        scale = 0.55; opacity = 0.6
        withAnimation(.easeOut(duration: 0.85)) { scale = 1.9; opacity = 0 }
    }
}

/// Offsets its content opposite (or at a different rate from) the foreground by phone tilt,
/// giving a flat background a sense of depth behind the character instead of moving in lockstep
/// with her. `depth` is the offset multiplier in points per unit of tilt; use a small negative
/// value for something that should drift the *other* way from the foreground.
struct EBParallaxLayer<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var depth: Double = -6
    @ViewBuilder var content: Content

    var body: some View {
        let moving = !reduceMotion && MotionPolicy.decorative
        TimelineView(.animation(minimumInterval: Perf.frame, paused: !moving)) { _ in
            let tilt = moving ? DeviceTilt.shared.value : .zero
            content.offset(x: Double(tilt.x) * depth, y: Double(tilt.y) * depth * 0.5)
        }
    }
}
