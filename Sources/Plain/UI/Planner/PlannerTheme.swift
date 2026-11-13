import SwiftUI

/// The planner window's tokens: Plain's night palette, carried into a full window.
enum P {
    static let ink0 = Color(hex: 0x14100E)   // window
    static let ink1 = Color(hex: 0x1A1512)   // side panes
    static let ink2 = Color(hex: 0x231C18)   // raised
    static let ink3 = Color(hex: 0x2D241F)   // hover, inputs
    static let rule = Color(hex: 0x31281F)
    static let rule2 = Color(hex: 0x3F3329)
    static let cream = Color(hex: 0xF1E6D3)
    static let dust = Color(hex: 0xA8957F)
    static let dim = Color(hex: 0x77675A)
    static let lamp = Color(hex: 0xF2C46D)   // Wren, primary actions
    static let lampInk = Color(hex: 0x2A1E0F)
    static let busy = Color(hex: 0xE07A64)
    static let free = Color(hex: 0x8FBF7A)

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
