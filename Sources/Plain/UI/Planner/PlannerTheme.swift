import SwiftUI

/// A look for the planner window: its surfaces, text, accent and the two status colours.
struct ThemeColors: Equatable {
    var ink0, ink1, ink2, ink3, rule, rule2, cream, dust, dim, lamp, lampInk, busy, free: UInt32
    var dark: Bool
}

/// The few colours a theme is made from; every surface, line and text shade is derived from them, so a
/// theme someone makes in Settings stays coherent. (The derivation follows Hermes Agent's desktop app:
/// surfaces are the background nudged toward the text, lines and quiet text are the text at lower
/// strength, and the sidebar and raised cards take a touch of the accent.)
struct ThemeSeeds: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var background: UInt32
    var sidebar: UInt32?
    var text: UInt32
    var accent: UInt32
    var danger: UInt32
    var success: UInt32
    var dark: Bool

    func derive() -> ThemeColors {
        let bg = background, fg = text
        let raised = dark ? mix(bg, fg, 0.055) : mix(bg, 0xFFFFFF, 0.75)
        return ThemeColors(
            ink0: bg,
            ink1: sidebar ?? mix(bg, accent, dark ? 0.03 : 0.025),
            ink2: mix(raised, accent, 0.015),
            ink3: mix(mix(bg, fg, dark ? 0.10 : 0.06), accent, 0.04),
            rule: mix(mix(bg, fg, dark ? 0.12 : 0.08), accent, 0.04),
            rule2: mix(mix(bg, fg, dark ? 0.19 : 0.14), accent, 0.05),
            cream: fg, dust: mix(fg, bg, 0.30), dim: mix(fg, bg, 0.50),
            lamp: accent, lampInk: luminance(accent) > 0.55 ? 0x14100E : 0xFFFFFF,
            busy: danger, free: success, dark: dark)
    }
}

/// Mixes two colours: `t` = how much of b.
func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
    func ch(_ c: UInt32, _ s: UInt32) -> Double { Double((c >> s) & 0xFF) }
    func m(_ s: UInt32) -> UInt32 { UInt32((ch(a, s) * (1 - t) + ch(b, s) * t).rounded()) & 0xFF }
    return (m(16) << 16) | (m(8) << 8) | m(0)
}

func luminance(_ c: UInt32) -> Double {
    let r = Double((c >> 16) & 0xFF) / 255, g = Double((c >> 8) & 0xFF) / 255, b = Double(c & 0xFF) / 255
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

extension UInt32 {
    var hexString: String { String(format: "#%06X", self & 0xFFFFFF) }
    init?(hexString s: String) {
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard t.count == 6, let v = UInt32(t, radix: 16) else { return nil }
        self = v
    }
}

/// The themes to choose from in Settings → Appearance.
enum PTheme: String, CaseIterable, Identifiable {
    case auto, nous, nousDark, hearth, hearthDark, almanac, almanacDark, console, vibrancy, ember, graphite, midnight, forest, paper, daylight
    var id: String { rawValue }

    var name: String {
        switch self {
        case .auto: return "Match macOS"
        case .nous: return "Nous"
        case .nousDark: return "Nous Dark"
        case .hearth: return "Hearth"
        case .hearthDark: return "Hearth Night"
        case .almanac: return "Almanac"
        case .almanacDark: return "Almanac Night"
        case .console: return "Console"
        case .vibrancy: return "Vibrancy"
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
        case .auto: return "Nous by day, Nous Dark at night, as macOS switches"
        case .nous: return "Airy blue-white, Nous blue"
        case .nousDark: return "Deep ink, soft blue"
        case .hearth, .hearthDark: return "Warm and soft, coral (after Jan, Open WebUI)"
        case .almanac, .almanacDark: return "A printed daybook, one oxblood mark"
        case .console: return "Dense and plain, after Zed's One Dark"
        case .vibrancy: return "Glassy macOS violet (after Goose)"
        case .ember: return "Warm dark, lamp-lit"
        case .graphite: return "Neutral dark grey, blue accent"
        case .midnight: return "Deep navy, mint accent"
        case .forest: return "Dark green, sage accent"
        case .paper: return "Warm light, like good paper"
        case .daylight: return "Clean light, blue accent"
        }
    }

    var seeds: ThemeSeeds? {
        switch self {
        case .nous: return ThemeSeeds(id: rawValue, name: name, background: 0xF8FAFF, sidebar: 0xF3F7FF, text: 0x17171A, accent: 0x0053FD, danger: 0xC72E4D, success: 0x1F8A65, dark: false)
        case .nousDark: return ThemeSeeds(id: rawValue, name: name, background: 0x0D1117, sidebar: 0x010409, text: 0xE6EDF3, accent: 0x4A84FE, danger: 0xF85149, success: 0x55A583, dark: true)
        case .hearth: return ThemeSeeds(id: rawValue, name: name, background: 0xFBF7F2, sidebar: 0xF4EDE4, text: 0x2B2420, accent: 0xE8694A, danger: 0xD2493E, success: 0x4E9A6A, dark: false)
        case .hearthDark: return ThemeSeeds(id: rawValue, name: name, background: 0x1E1A17, sidebar: 0x191512, text: 0xF3ECE4, accent: 0xF08263, danger: 0xEF6A5E, success: 0x6FBF8A, dark: true)
        case .almanac: return ThemeSeeds(id: rawValue, name: name, background: 0xF7F5F0, sidebar: 0xEFECE5, text: 0x1A1918, accent: 0x9E2B25, danger: 0x9E2B25, success: 0x3F6B4A, dark: false)
        case .almanacDark: return ThemeSeeds(id: rawValue, name: name, background: 0x141413, sidebar: 0x1C1B19, text: 0xECE8E0, accent: 0xD0605A, danger: 0xD0605A, success: 0x7FA287, dark: true)
        case .console: return ThemeSeeds(id: rawValue, name: name, background: 0x1A1C21, sidebar: 0x16181C, text: 0xDCE0E5, accent: 0xA1C181, danger: 0xD07277, success: 0xA1C181, dark: true)
        case .vibrancy: return ThemeSeeds(id: rawValue, name: name, background: 0x1C1C20, sidebar: 0x232329, text: 0xF5F5F7, accent: 0xA277FF, danger: 0xFF453A, success: 0x30D158, dark: true)
        default: return nil
        }
    }

    /// The shape that goes with a theme's look.
    var style: PStyle? {
        switch self {
        case .nous, .nousDark: return PStyle(radius: 0.35, capsLabels: true)
        case .hearth, .hearthDark, .vibrancy: return PStyle(radius: 1.0, capsLabels: false)
        case .almanac, .almanacDark: return PStyle(radius: 0.35, capsLabels: false)
        case .console: return PStyle(radius: 0.25, capsLabels: true)
        default: return nil
        }
    }

    var palette: ThemeColors {
        switch self {
        case .auto:
            let dark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .aqua
            return dark ? PTheme.nousDark.palette : PTheme.nous.palette
        case .nous, .nousDark, .hearth, .hearthDark, .almanac, .almanacDark, .console, .vibrancy: return seeds!.derive()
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

    /// A theme's colours as seeds, to start a custom one from it.
    var asSeeds: ThemeSeeds {
        if let s = seeds { return s }
        let c = palette
        return ThemeSeeds(id: rawValue, name: name, background: c.ink0, sidebar: c.ink1, text: c.cream, accent: c.lamp, danger: c.busy, success: c.free, dark: c.dark)
    }
}

/// How sharp the corners are and how the section labels read.
struct PStyle: Equatable {
    /// 1 = soft and rounded; about 0.35 = crisp, Hermes-like.
    var radius: CGFloat = 0.45
    /// Section labels in small capitals in the accent, with a dithered square.
    var capsLabels = true
}

/// Accents to put on any theme (Hermes' set, plus Ember's lamp).
enum Accents {
    static let all: [(String, UInt32)] = [("Nous", 0x0053FD), ("Azure", 0x2F80ED), ("Indigo", 0x5B5BD6), ("Violet", 0x8A2BE2), ("Fuchsia", 0xC026D3),
                                          ("Pink", 0xE0218A), ("Rose", 0xE11D48), ("Red", 0xE5484D), ("Oxblood", 0x9E2B25), ("Coral", 0xE8694A),
                                          ("Orange", 0xFF6A00), ("Amber", 0xD97706), ("Lamp", 0xF2C46D), ("Lime", 0x65A30D), ("Green", 0x2EA043),
                                          ("Teal", 0x13BBAF), ("Cyan", 0x00A8CC), ("Sky", 0x0EA5E9), ("Mono", 0x000000)]
}

/// The chosen look, saved: a built-in or custom theme, an accent over it, and the shape.
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()
    @Published var theme: PTheme { didSet {
        UserDefaults.standard.set(theme.rawValue, forKey: "plannerTheme")
        if theme != oldValue { custom = nil; if let st = theme.style { style = st } }
        apply()
    } }
    /// A theme the user made, when one is picked (its id).
    @Published var custom: String? { didSet { UserDefaults.standard.set(custom, forKey: "plannerCustomTheme"); apply() } }
    @Published var customs: [ThemeSeeds] { didSet { JSONFiles.save(customs, to: PlainPaths.file("themes.json")); apply() } }
    /// An accent laid over any theme; nil keeps the theme's own.
    @Published var accent: UInt32? { didSet { if let a = accent { UserDefaults.standard.set(Int(a), forKey: "plannerAccent") } else { UserDefaults.standard.removeObject(forKey: "plannerAccent") }; apply() } }
    @Published var style: PStyle { didSet { UserDefaults.standard.set(Double(style.radius), forKey: "plannerRadius"); UserDefaults.standard.set(style.capsLabels, forKey: "plannerCaps"); apply() } }

    init() {
        let d = UserDefaults.standard
        // The redesign starts everyone on Nous once; after that the choice is theirs.
        if d.object(forKey: "themeV2") == nil { d.set(true, forKey: "themeV2"); d.set(PTheme.nous.rawValue, forKey: "plannerTheme") }
        theme = PTheme(rawValue: ProcessInfo.processInfo.environment["PLAIN_THEME"] ?? d.string(forKey: "plannerTheme") ?? "") ?? .nous
        custom = d.string(forKey: "plannerCustomTheme")
        customs = JSONFiles.load([ThemeSeeds].self, from: PlainPaths.file("themes.json")) ?? []
        accent = (d.object(forKey: "plannerAccent") as? Int).map { UInt32($0) }
        style = PStyle(radius: d.object(forKey: "plannerRadius").map { CGFloat($0 as? Double ?? 0.45) } ?? 0.45, capsLabels: d.object(forKey: "plannerCaps") as? Bool ?? true)
        apply()
    }

    /// The seeds being shown: the custom theme, else the built-in one.
    var currentSeeds: ThemeSeeds {
        if let id = custom, let c = customs.first(where: { $0.id == id }) { return c }
        return theme.asSeeds
    }

    private func apply() {
        var c: ThemeColors
        if let id = custom, let s = customs.first(where: { $0.id == id }) { c = s.derive() } else { c = theme.palette }
        if let a = accent { c.lamp = a == 0 ? (c.dark ? 0xF2F2F2 : 0x111111) : a; c.lampInk = luminance(c.lamp) > 0.55 ? 0x14100E : 0xFFFFFF }
        P.current = c
        P.style = style
        objectWillChange.send()
    }

    func save(_ s: ThemeSeeds) {
        if let i = customs.firstIndex(where: { $0.id == s.id }) { customs[i] = s } else { customs.append(s) }
        custom = s.id
    }

    func delete(_ id: String) {
        customs.removeAll { $0.id == id }
        if custom == id { custom = nil }
    }

    /// For "Match macOS": picks again when the system switches.
    func refresh() { if theme == .auto && custom == nil { apply() } }

    /// Changes on every look change, for views that redraw from it.
    var key: String { "\(theme.rawValue)-\(custom ?? "")-\(accent ?? 1)-\(style.radius)-\(style.capsLabels)-\(P.current.dark)" }
}

/// Redraws its content in the chosen theme whenever it changes (for windows outside the planner).
struct Themed<Content: View>: View {
    @ObservedObject var store = ThemeStore.shared
    @ViewBuilder var content: () -> Content
    var body: some View {
        content().id(store.key).preferredColorScheme(P.scheme)
    }
}

/// The planner window's tokens, from the chosen theme.
enum P {
    static var current = PTheme.nous.palette
    static var style = PStyle()
    /// A corner radius in the chosen shape: `soft` is the rounded size.
    static func r(_ soft: CGFloat) -> CGFloat { max(2, (soft * style.radius).rounded()) }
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
                .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.value = $0 }
    }

    private var fill: Color {
        switch style {
        case .primary: return hover.value ? P.lamp.opacity(0.86) : P.lamp
        case .normal: return hover.value ? P.rule2 : P.ink3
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
