import SwiftUI

/// One day, top to bottom: hour labels, the real sky down the left edge, blocks, the Teams lane
/// and a line at the current time.
struct DayTimeline: View {
    @ObservedObject var planner: Planner
    var blocks: [PlanBlock]
    var day: Date
    var now: Date
    var onStart: (PlanBlock) -> Void

    static let hour: CGFloat = 60
    var range: (Int, Int) {
        let hs = blocks.map { Calendar.current.component(.hour, from: $0.start) }
        let he = blocks.map { Calendar.current.component(.hour, from: $0.end) + 1 }
        return (min(7, hs.min() ?? 7), max(23, min(24, he.max() ?? 23)))
    }

    func y(_ d: Date) -> CGFloat { CGFloat(Day.hours(d) - Double(range.0)) * Self.hour }

    var body: some View {
        let (lo, hi) = range
        let height = CGFloat(hi - lo) * Self.hour
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    // Hours
                    ZStack(alignment: .topTrailing) {
                        ForEach(lo...hi, id: \.self) { h in
                            Text(hourLabel(h))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(P.dim)
                                .offset(y: CGFloat(h - lo) * Self.hour - 7)
                                .id(h)
                        }
                    }
                    .frame(width: 52, height: height, alignment: .topTrailing)
                    .padding(.trailing, 12)

                    SkyRail(day: day, lo: lo, hi: hi)
                        .frame(width: 10, height: height)

                    ZStack(alignment: .topLeading) {
                        ForEach(lo..<hi, id: \.self) { h in
                            Rectangle().fill(P.rule).frame(height: 1).offset(y: CGFloat(h - lo) * Self.hour)
                            Rectangle().fill(Color(hex: 0x261F1A)).frame(height: 1).offset(y: CGFloat(h - lo) * Self.hour + Self.hour / 2)
                        }
                        GeometryReader { geo in
                            let w = geo.size.width - 16
                            ForEach(blocks) { b in
                                let (x, bw) = column(b, width: w)
                                BlockView(block: b, draft: b.state == .draft && !b.isFixed, onStart: onStart)
                                    .frame(width: bw, height: max(16, CGFloat(b.minutes) / 60 * Self.hour - 3))
                                    .offset(x: x, y: y(b.start))
                            }
                            // Teams status lane
                            ForEach(blocks.filter { $0.state != .removed && $0.source == .wren || $0.isFixed && $0.state != .removed }) { b in
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(b.busy ? P.busy : P.free)
                                    .opacity(b.kind == .rest ? 0.35 : 0.9)
                                    .frame(width: 3, height: max(4, CGFloat(b.minutes) / 60 * Self.hour - 3))
                                    .offset(x: geo.size.width - 3, y: y(b.start))
                                    .help("Teams: \(b.busy ? "Busy" : "Available")")
                            }
                            if Calendar.current.isDate(now, inSameDayAs: day) {
                                NowLine().offset(x: -16, y: y(now)).frame(width: geo.size.width + 16)
                            }
                        }
                    }
                    .frame(height: height)
                    .padding(.leading, 14)
                }
                .padding(.top, 12)
                .padding(.bottom, 40)
                .padding(.trailing, 28)
            }
            .onAppear { scroll(proxy) }
            .onChange(of: day) { _ in scroll(proxy) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        let target = Calendar.current.isDate(now, inSameDayAs: day)
            ? max(range.0, Calendar.current.component(.hour, from: now) - 2)
            : max(range.0, (blocks.first.map { Calendar.current.component(.hour, from: $0.start) } ?? 8) - 1)
        DispatchQueue.main.async { proxy.scrollTo(target, anchor: .top) }
    }

    /// A removed class and the block replacing it sit side by side.
    private func column(_ b: PlanBlock, width: CGFloat) -> (CGFloat, CGFloat) {
        let half = width / 2 - 4
        if b.state == .removed && blocks.contains(where: { $0.replaces == b.id }) { return (0, half) }
        if b.replaces != nil { return (width / 2 + 4, half) }
        return (0, width)
    }

    private func hourLabel(_ h: Int) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("j")
        return f.string(from: Day.at(day, h % 24)).lowercased().replacingOccurrences(of: " ", with: " ")
    }
}

struct NowLine: View {
    var body: some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(P.lamp).frame(height: 1.5)
            Circle().fill(P.lamp).frame(width: 7, height: 7).offset(x: -3)
        }
        .help("Now")
    }
}

/// The sky over the user's place that day: dawn, daylight, sunset, night, with the sun at sunset
/// and the moon at its phase after dark.
struct SkyRail: View {
    var day: Date
    var lo: Int
    var hi: Int

    var body: some View {
        let place = Place.current
        let midnight = Calendar.current.startOfDay(for: day)
        let rise = Solar.nextCrossing(after: midnight, place: place, rising: true).map(Day.hours) ?? 6.5
        let set = Solar.nextCrossing(after: midnight.addingTimeInterval(3600 * 10), place: place, rising: false).map(Day.hours) ?? 18.5
        let span = Double(hi - lo)
        func at(_ h: Double) -> CGFloat { CGFloat(min(1, max(0, (h - Double(lo)) / span))) }
        let stops: [Gradient.Stop] = [
            .init(color: Color(hex: 0x253058), location: at(rise - 1.2)),
            .init(color: Color(hex: 0xf2a68a), location: at(rise + 0.2)),
            .init(color: Color(hex: 0x8cc4ea), location: at(rise + 1.5)),
            .init(color: Color(hex: 0x5fa8e0), location: at(rise + 3.5)),
            .init(color: Color(hex: 0x5fa8e0), location: at(set - 2.8)),
            .init(color: Color(hex: 0xe9935a), location: at(set - 1.2)),
            .init(color: Color(hex: 0xc76d7e), location: at(set)),
            .init(color: Color(hex: 0x3c3a78), location: at(set + 0.6)),
            .init(color: Color(hex: 0x253058), location: at(set + 1.5)),
            .init(color: Color(hex: 0x10162e), location: 1),
        ]
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("j:mm")
        return GeometryReader { geo in
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 5).fill(LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom))
                PixelDisc(lit: 1, sun: true)
                    .frame(width: 14, height: 14)
                    .offset(y: at(set) * geo.size.height - 7)
                    .help("Sunset \(f.string(from: Day.at(day, Int(set), Int((set - floor(set)) * 60))))")
                PixelDisc(lit: Solar.moonPhase(at: Day.at(day, 21)), sun: false)
                    .frame(width: 14, height: 14)
                    .offset(y: at(min(Double(hi) - 1, set + 2.2)) * geo.size.height - 7)
                    .help("The moon tonight")
            }
        }
        .help("The sky where you are: sunrise \(f.string(from: Day.at(day, Int(rise), Int((rise - floor(rise)) * 60))))")
    }
}

/// A 7×7 pixel sun, or the moon lit for its phase (0 new, 0.5 full).
struct PixelDisc: View {
    var lit: Double
    var sun: Bool
    var body: some View {
        Canvas { ctx, size in
            let px = size.width / 7, r = 3.0
            let t = cos(2 * .pi * lit)
            for y in -3...3 {
                for x in -3...3 {
                    let d = Double(x * x + y * y)
                    guard d <= r * r + 1 else { continue }
                    let color: Color
                    if sun {
                        color = y < 0 ? Color(hex: 0xffb066) : Color(hex: 0xffd59a)
                    } else {
                        let w = sqrt(max(0, 1 - pow(Double(y) / r, 2))), xn = Double(x) / r
                        let on = lit < 0.5 ? xn >= t * w : xn <= -t * w
                        color = on ? Color(hex: 0xF4F1DC) : Color(hex: 0x3a4266)
                    }
                    ctx.fill(Path(CGRect(x: CGFloat(x + 3) * px, y: CGFloat(y + 3) * px, width: px, height: px)), with: .color(color))
                }
            }
        }
    }
}

/// A block on the day.
struct BlockView: View {
    var block: PlanBlock
    var draft: Bool
    var onStart: (PlanBlock) -> Void
    @StateObject private var hover = Box(false)

    var body: some View {
        let c = P.color(block.kind)
        let height = CGFloat(block.minutes)
        let short = height < 46
        let removed = block.state == .removed
        let rest = block.kind == .rest
        ZStack(alignment: .topLeading) {
            background(c, rest: rest, removed: removed)
            if short {
                HStack(spacing: 8) {
                    title(c, removed: removed, rest: rest, hideTiny: height < 20 && rest)
                    if !rest { meta(c, removed: removed).layoutPriority(-1) }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        title(c, removed: removed, rest: rest, hideTiny: false)
                        Spacer(minLength: 0)
                        if hover.value && (block.kind == .focus || block.kind == .study || block.kind == .work) && !block.isFixed {
                            Button { onStart(block) } label: {
                                Text("Start in Plain").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(P.lamp)
                            }.buttonStyle(.plain)
                        }
                    }
                    if !rest { meta(c, removed: removed) }
                    if let items = block.items, height >= 70 {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(items.prefix(Int((height - 50) / 18))) { i in
                                HStack(spacing: 7) {
                                    Circle().strokeBorder(c.opacity(0.8), lineWidth: 1.2).frame(width: 9, height: 9)
                                    Text(i.title).font(.system(size: 12)).foregroundStyle(P.cream.opacity(0.85)).lineLimit(1)
                                    Text(Day.duration(i.minutes)).font(.system(size: 11).monospacedDigit()).foregroundStyle(P.dim)
                                }
                            }
                        }
                        .padding(.top, 5)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hover.value = $0 }
        .help("\(block.title), \(Day.range(block.start, block.end))")
    }

    @ViewBuilder private func background(_ c: Color, rest: Bool, removed: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        if rest {
            shape.fill(Color.clear)
                .overlay(Hatch().stroke(Color(hex: 0x2a221d), lineWidth: 1).clipShape(shape))
                .overlay(shape.strokeBorder(P.rule2, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        } else if removed {
            shape.strokeBorder(P.rule2, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        } else if draft {
            shape.fill(c.opacity(hover.value ? 0.16 : 0.09))
                .overlay(shape.strokeBorder(c.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        } else {
            shape.fill(c.opacity(hover.value ? 0.24 : 0.16)).overlay(shape.strokeBorder(c.opacity(0.3), lineWidth: 1))
        }
    }

    private func title(_ c: Color, removed: Bool, rest: Bool, hideTiny: Bool) -> some View {
        HStack(spacing: 7) {
            if !rest {
                Text(P.glyph(block))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(P.ink0)
                    .frame(width: 14, height: 14)
                    .background(RoundedRectangle(cornerRadius: 4).fill(removed ? P.dim : c))
            }
            if !hideTiny {
                Text(block.title)
                    .font(.system(size: rest ? 12 : 13, weight: rest ? .medium : .semibold))
                    .foregroundStyle(removed ? P.dim : rest ? P.dust : P.cream)
                    .strikethrough(removed, color: P.dim)
                    .lineLimit(1)
            }
        }
    }

    private func meta(_ c: Color, removed: Bool) -> some View {
        Text(Day.range(block.start, block.end) + (block.note.map { ", \($0)" } ?? ""))
            .font(.system(size: 11.5))
            .foregroundStyle(removed ? P.dim : c.opacity(0.55).blended(with: P.cream))
            .lineLimit(1)
    }
}

/// Diagonal lines for breaks.
struct Hatch: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        var x = -rect.height
        while x < rect.width {
            p.move(to: CGPoint(x: x, y: rect.height))
            p.addLine(to: CGPoint(x: x + rect.height, y: 0))
            x += 7
        }
        return p
    }
}

extension Color {
    /// Mixes two colours, for text tinted by a block's hue.
    func blended(with other: Color) -> Color {
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .white, b = NSColor(other).usingColorSpace(.sRGB) ?? .white
        return Color(.sRGB, red: (a.redComponent + b.redComponent) / 2, green: (a.greenComponent + b.greenComponent) / 2,
                     blue: (a.blueComponent + b.blueComponent) / 2)
    }
}
