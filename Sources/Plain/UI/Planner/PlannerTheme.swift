import SwiftUI

/// A look for the planner window: its surfaces, text, accent and the two status colours.
struct ThemeColors: Equatable {
    var ink0, ink1, ink2, ink3, rule, rule2, cream, dust, dim, lamp, lampInk, busy, free: UInt32
    var dark: Bool
}

/// The themes to choose from in Settings → Appearance.
enum PTheme: String, CaseIterable, Identifiable {
    case auto, ember, graphite, midnight, forest, paper, daylight
    var id: String { rawValue }

    var name: String {
        switch self {
        case .auto: return "Match macOS"
        case .ember: return "Ember"
        case .graphite: return "Graphite"
        case .midnight: return "Midnight"
        case .forest: return "Forest"
        case .paper: return "Paper"
        case .daylight: return "Daylight"
        }
    }

    var blurb: String {
        switch self {
        case .auto: return "Ember at night, Paper by day, as macOS switches"
        case .ember: return "Warm dark, lamp-lit"
        case .graphite: return "Neutral dark grey, blue accent"
        case .midnight: return "Deep navy, mint accent"
        case .forest: return "Dark green, sage accent"
        case .paper: return "Warm light, like good paper"
        case .daylight: return "Clean light, blue accent"
        }
    }

    var palette: ThemeColors {
        switch self {
        case .auto:
            let dark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .aqua
            return dark ? PTheme.ember.palette : PTheme.paper.palette
        case .ember: return ThemeColors(ink0: 0x14100E, ink1: 0x1A1512, ink2: 0x231C18, ink3: 0x2D241F, rule: 0x31281F, rule2: 0x3F3329,
                                    cream: 0xF1E6D3, dust: 0xA8957F, dim: 0x77675A, lamp: 0xF2C46D, lampInk: 0x2A1E0F, busy: 0xE07A64, free: 0x8FBF7A, dark: true)
        case .graphite: return ThemeColors(ink0: 0x111214, ink1: 0x16181B, ink2: 0x1E2125, ink3: 0x272B30, rule: 0x2A2E33, rule2: 0x363B41,
                                       cream: 0xE8EAED, dust: 0x9AA1AB, dim: 0x6B727C, lamp: 0x7AA2F7, lampInk: 0x0B1220, busy: 0xF07178, free: 0x8BD5A0, dark: true)
        case .midnight: return ThemeColors(ink0: 0x0E1220, ink1: 0x121729, ink2: 0x182036, ink3: 0x202A44, rule: 0x222C45, rule2: 0x2E3A58,
                                       cream: 0xE6EAF5, dust: 0x9AA5C4, dim: 0x66718F, lamp: 0x8BE3C8, lampInk: 0x08221B, busy: 0xF2888B, free: 0xA6E3A1, dark: true)
        case .forest: return ThemeColors(ink0: 0x0F1512, ink1: 0x131B17, ink2: 0x1A241F, ink3: 0x223029, rule: 0x24312A, rule2: 0x2F3F36,
                                     cream: 0xE9EFE6, dust: 0x9DAD9F, dim: 0x6C7B6E, lamp: 0xB5D99C, lampInk: 0x15210F, busy: 0xE58C73, free: 0x9CCB86, dark: true)
        case .paper: return ThemeColors(ink0: 0xF7F2EA, ink1: 0xF1EADF, ink2: 0xE9E0D2, ink3: 0xE0D5C4, rule: 0xE2D8C8, rule2: 0xD2C5B1,
                                    cream: 0x2A211A, dust: 0x6E6052, dim: 0x9A8B7B, lamp: 0xC98A2E, lampInk: 0xFFFFFF, busy: 0xC4513B, free: 0x4E8A3A, dark: false)
        case .daylight: return ThemeColors(ink0: 0xFAFAFA, ink1: 0xF3F4F6, ink2: 0xECEEF1, ink3: 0xE3E6EA, rule: 0xE4E7EB, rule2: 0xD3D8DE,
                                       cream: 0x1C1F23, dust: 0x5B636E, dim: 0x8C949E, lamp: 0x2F6FEB, lampInk: 0xFFFFFF, busy: 0xD14343, free: 0x2E8B57, dark: false)
        }
    }
}

/// The chosen theme, saved; views that hold the whole window redraw when it changes.
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()
    @Published var theme: PTheme { didSet { UserDefaults.standard.set(theme.rawValue, forKey: "plannerTheme"); P.current = theme.palette } }
    init() {
        theme = PTheme(rawValue: ProcessInfo.processInfo.environment["PLAIN_THEME"] ?? UserDefaults.standard.string(forKey: "plannerTheme") ?? "") ?? .ember
        P.current = theme.palette
    }
    /// For "Match macOS": picks again when the system switches.
    func refresh() { if theme == .auto { P.current = theme.palette; objectWillChange.send() } }
}

/// Redraws its content in the chosen theme whenever it changes (for windows outside the planner).
struct Themed<Content: View>: View {
    @ObservedObject var store = ThemeStore.shared
    @ViewBuilder var content: () -> Content
    var body: some View {
        content().id(store.theme.rawValue + (P.current.dark ? "d" : "l")).preferredColorScheme(P.scheme)
    }
}

/// The planner window's tokens, from the chosen theme.
enum P {
    static var current = PTheme.ember.palette
    static var ink0: Color { Color(hex: current.ink0) }     // window
    static var ink1: Color { Color(hex: current.ink1) }     // side panes
    static var ink2: Color { Color(hex: current.ink2) }     // raised
    static var ink3: Color { Color(hex: current.ink3) }     // hover, inputs
    static var rule: Color { Color(hex: current.rule) }
    static var rule2: Color { Color(hex: current.rule2) }
    static var cream: Color { Color(hex: current.cream) }   // text
    static var dust: Color { Color(hex: current.dust) }
    static var dim: Color { Color(hex: current.dim) }
    static var lamp: Color { Color(hex: current.lamp) }     // the agent, primary actions
    static var lampInk: Color { Color(hex: current.lampInk) }
    static var busy: Color { Color(hex: current.busy) }
    static var free: Color { Color(hex: current.free) }
    static var scheme: ColorScheme { current.dark ? .dark : .light }

    static func color(_ k: BlockKind) -> Color {
        switch k {
        case .work, .focus: return Color(hex: 0xE39A62)
        case .class: return Color(hex: 0xB8A0E3)
        case .study: return Color(hex: 0x7DB7DA)
        case .todo: return Color(hex: 0x9BC485)
        case .personal: return Color(hex: 0xE08FA8)
        case .meal: return Color(hex: 0x8FCFB4)
        case .workout: return Color(hex: 0xE5736A)
        case .routine: return Color(hex: 0xC9B79C)
        case .rest: return dim
        }
    }

    /// A symbol for blocks of life rather than work.
    static func symbol(_ k: BlockKind) -> String? {
        switch k {
        case .meal: return "fork.knife"
        case .workout: return "figure.run"
        case .routine: return "sunrise.fill"
        default: return nil
        }
    }

    /// Small letter shown in a block's corner for where it came from.
    static func glyph(_ b: PlanBlock) -> String {
        switch b.source {
        case .outlook: return "O"
        case .google: return "G"
        case .mac: return "◷"
        case .tide: return "T"
        case .things: return "✓"
        case .wren:
            switch b.kind {
            case .class: return "U"
            case .study: return "T"
            case .personal: return "♥"
            default: return b.thingsID != nil || b.items != nil ? "✓" : "W"
            }
        }
    }
}

/// A plain text button in the planner's style.
struct PButton: View {
    enum Style { case primary, normal, quiet }
    var title: String
    var style: Style = .normal
    var action: () -> Void
    @StateObject private var hover = Box(false)

    init(_ title: String, _ style: Style = .normal, action: @escaping () -> Void) {
        self.title = title; self.style = style; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: style == .primary ? .semibold : .medium))
                .foregroundStyle(style == .primary ? P.lampInk : style == .quiet && !hover.value ? P.dust : P.cream)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.value = $0 }
    }

    private var fill: Color {
        switch style {
        case .primary: return hover.value ? Color(hex: 0xF7D082) : P.lamp
        case .normal: return hover.value ? Color(hex: 0x382D26) : P.ink3
        case .quiet: return hover.value ? P.ink3 : .clear
        }
    }
}

/// Wren's face from the menu bar character, with pupils.
struct WrenFace: View {
    var pixel: CGFloat = 2
    var body: some View {
        var g = PixelGrid(rows: Wren.head)
        g.set(5, 8, "p")
        g.set(12, 8, "p")
        return PixelView(grid: g, palette: Wren.palette, pixel: pixel)
    }
}

struct WrenAvatar: View {
    var size: CGFloat = 36
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Color(hex: 0x2B3550))
            .frame(width: size, height: size)
            .overlay(WrenFace(pixel: max(1, (size * 0.8 / 18).rounded(.down))))
    }
}

struct Spinner: View {
    @StateObject private var spin = Box(false)
    var body: some View {
        Circle().trim(from: 0, to: 0.75)
            .stroke(P.lamp, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .frame(width: 10, height: 10)
            .rotationEffect(.degrees(spin.value ? 360 : 0))
            .animation(.linear(duration: 0.8).repeatForever(autoreverses: false), value: spin.value)
            .onAppear { spin.value = true }
    }
}

/// "✓ Read your timetable" lines above a reply.
struct StepList: View {
    var steps: [String]
    var pending: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(P.free)
                    Text(s).font(.system(size: 12)).foregroundStyle(P.dim)
                }
            }
            if let pending {
                HStack(spacing: 8) { Spinner(); Text(pending).font(.system(size: 12)).foregroundStyle(P.dim) }
            }
        }
    }
}

/// The small badge at the start of a block: a source letter, or a symbol for meals, workouts and routines.
struct BlockBadge: View {
    var block: PlanBlock
    var size: CGFloat = 14
    var body: some View {
        let removed = block.state == .removed
        let night = block.kind == .routine && Day.hours(block.start) >= 15
        Group {
            if let sym = P.symbol(block.kind) {
                Image(systemName: night ? "moon.fill" : sym).font(.system(size: size * 0.6, weight: .bold))
            } else {
                Text(P.glyph(block)).font(.system(size: size * 0.64, weight: .bold))
            }
        }
        .foregroundStyle(P.ink0)
        .frame(width: size, height: size)
        .background(RoundedRectangle(cornerRadius: size * 0.28).fill(removed ? P.dim : P.color(block.kind)))
    }
}
