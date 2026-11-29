import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case day, night
    var id: String { rawValue }
    var title: String { self == .day ? "极光白昼" : "深海星环" }
    var subtitle: String { self == .day ? "冰川白 · 电光蓝 · 极光紫" : "深空黑 · 霓虹青 · 星云紫" }
    var symbol: String { self == .day ? "sun.max" : "moon.stars" }
    var opposite: AppTheme { self == .day ? .night : .day }
    var colorScheme: ColorScheme { self == .day ? .light : .dark }
    var roomAsset: String { self == .day ? "RoomDay" : "RoomNight" }
    var background: Color { color(0xEEF2FA, 0x04060E) }
    var surface: Color { color(0xFFFFFF, 0x10172A) }
    var text: Color { color(0x0D1830, 0xEAF1FF) }
    var secondary: Color { color(0x56658A, 0x8C9CC2) }
    var accent: Color { color(0x2F64FF, 0x5BE3FF) }
    var accent2: Color { color(0x8A55FF, 0x9B7BFF) }
    var glow: Color { color(0x3D7BFF, 0x38D6FF) }
    var listening: Color { color(0x00A88F, 0x3DF5C8) }
    var danger: Color { color(0xD12B4A, 0xFF5C7A) }
    var onAccent: Color { .white }
    var sentBubble: Color { color(0x3264FF, 0x2C6BFF) }
    var sentText: Color { .white }
    var hairline: Color { color(0xD3DCEE, 0x2A3554) }
    var softAccent: Color { accent.opacity(self == .day ? 0.10 : 0.14) }
    var glassTint: Color {
        self == .day ? Color.white.opacity(0.42) : Color(red: 0.04, green: 0.07, blue: 0.15).opacity(0.55)
    }
    var accentGradient: LinearGradient {
        LinearGradient(colors: [color(0x2F7BFF, 0x2E9BFF), color(0x7A4DFF, 0x7C5CFF)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    var titleGradient: LinearGradient {
        LinearGradient(colors: [text, accent, accent2], startPoint: .leading, endPoint: .trailing)
    }

    private func color(_ day: UInt32, _ night: UInt32) -> Color {
        let value = self == .day ? day : night
        return Color(red: Double((value >> 16) & 255) / 255,
                     green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

private struct CompanionThemeKey: EnvironmentKey { static let defaultValue = AppTheme.night }
extension EnvironmentValues {
    var companionTheme: AppTheme {
        get { self[CompanionThemeKey.self] }
        set { self[CompanionThemeKey.self] = newValue }
    }
}

struct CompanionThemeScope: ViewModifier {
    @AppStorage("appearanceTheme") private var storedTheme = AppTheme.night.rawValue
    func body(content: Content) -> some View {
        let theme = AppTheme(rawValue: storedTheme) ?? .night
        content.environment(\.companionTheme, theme)
            .preferredColorScheme(theme.colorScheme).tint(theme.accent)
    }
}

private struct ThemeSwatch: View {
    let option: AppTheme
    var body: some View {
        ZStack {
            LinearGradient(colors: [option.surface, option.background], startPoint: .top, endPoint: .bottom)
            Circle().fill(RadialGradient(colors: [option.accent.opacity(0.75), .clear], center: .center, startRadius: 0, endRadius: 26))
                .frame(width: 52, height: 52).offset(x: -12, y: -14)
            Circle().fill(RadialGradient(colors: [option.accent2.opacity(0.65), .clear], center: .center, startRadius: 0, endRadius: 24))
                .frame(width: 48, height: 48).offset(x: 14, y: 6)
            Ellipse().stroke(option.accent.opacity(0.9), lineWidth: 1).frame(width: 40, height: 9).offset(y: 24)
            Ellipse().stroke(option.accent2.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
                .frame(width: 48, height: 12).offset(y: 24)
        }
        .frame(width: 60, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(option.hairline, lineWidth: 0.8))
    }
}

struct ThemeSelector: View {
    @AppStorage("appearanceTheme") private var selection = AppTheme.night.rawValue
    @Environment(\.companionTheme) private var theme
    var body: some View {
        VStack(spacing: 12) {
            ForEach(AppTheme.allCases) { option in
                Button { selection = option.rawValue } label: {
                    HStack(spacing: 14) {
                        ThemeSwatch(option: option).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Label(option.title, systemImage: option.symbol).font(.headline)
                            Text(option.subtitle).font(.caption).foregroundColor(theme.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: selection == option.rawValue ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(selection == option.rawValue ? theme.accent : theme.secondary)
                    }.padding(12).background(theme.softAccent.opacity(selection == option.rawValue ? 1 : 0),
                                                in: RoundedRectangle(cornerRadius: 18))
                }.buttonStyle(.plain).accessibilityIdentifier("theme-option-" + option.rawValue)
                    .accessibilityValue(selection == option.rawValue ? "已选中" : "未选中")
                    .accessibilityAddTraits(selection == option.rawValue ? .isSelected : [])
            }
        }.padding(.vertical, 4)
    }
}
