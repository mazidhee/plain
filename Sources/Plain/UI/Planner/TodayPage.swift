import SwiftUI

/// The window's home: the day as one ribbon you read top to bottom. What's done fades back, what's on
/// now opens up with its checklist and a live bar, what's next stays compact, and free time is named.
/// The calendar grid is one click away for days you want to see as a calendar.
struct TodayPage: View {
    @ObservedObject var planner: Planner
    @ObservedObject var model: AppModel
    @AppStorage("todayLayout") private var layout = "ribbon"

    var body: some View {
        let blocks = planner.blocks.filter { $0.state != .removed }
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 14)
            header(blocks)
                .padding(.horizontal, 32)
                .padding(.bottom, 14)
            if planner.pending != nil { DraftBar(planner: planner).padding(.horizontal, 32).padding(.bottom, 12) }
            if let missed = (planner.pending ?? planner.plan).didntFit, !missed.isEmpty {
                NoRoomTray(planner: planner, titles: missed).padding(.horizontal, 32).padding(.bottom, 12)
            }
            Rectangle().fill(P.rule).frame(height: 1)
            if blocks.isEmpty {
                EmptyDay(planner: planner, future: isFuture).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if layout == "calendar" {
                DayTimeline(planner: planner, blocks: planner.blocks, day: planner.day, now: model.now) { b in planner.startBlock(b) }
            } else {
                DayRibbon(planner: planner, model: model, blocks: blocks)
            }
        }
    }

    // MARK: Header

    private func header(_ blocks: [PlanBlock]) -> some View {
        var tally = Tally(blocks, now: model.now, sessions: model.store.sessions, day: planner.day)
        if isToday { tally.focused = model.stats.todayMinutes }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(isToday ? "Today" : weekday)
                    .font(.system(size: 26, weight: .bold)).tracking(-0.4).foregroundStyle(P.cream)
                Text(isToday ? "\(weekday) \(dateText)" : dateText)
                    .font(.system(size: 15)).foregroundStyle(P.dust)
                Spacer(minLength: 12)
                HStack(spacing: 2) {
                    navButton("chevron.left", "Previous day") { planner.show(Calendar.current.date(byAdding: .day, value: -1, to: planner.day)!) }
                    navButton("chevron.right", "Next day") { planner.show(Calendar.current.date(byAdding: .day, value: 1, to: planner.day)!) }
                }
                if !isToday { PButton("Today", .quiet) { planner.show(Date()) } }
                LayoutSwitch(layout: $layout)
                if isFuture && !planner.plan.isApproved {
                    PButton("Plan \(weekday)", .primary) { planner.planForMe(planner.day) }
                } else {
                    PButton(blocks.contains { !$0.isFixed } ? "Replan" : "Plan it for me", blocks.contains { !$0.isFixed } ? .normal : .primary) { let d = planner.day; Task { await planner.startPlanning(d) } }
                        .help("\(planner.identity.displayName) plans \(isToday ? "the rest of today" : "the day") from your calendar, to-dos and routines. Done and started blocks stay.")
                }
            }
            if tally.total > 0 {
                HStack(spacing: 14) {
                    DaySegments(blocks: tally.countable, now: model.now).frame(maxWidth: 280)
                    Text("\(tally.done) of \(tally.total) done")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
                        .contentTransition(.numericText(value: Double(tally.done)))
                        .animation(.snappy(duration: 0.25), value: tally.done)
                    if tally.focused > 0 { meta("\(Day.duration(tally.focused)) focused") }
                    if isToday, tally.leftMinutes > 0 { meta("\(Day.duration(tally.leftMinutes)) planned ahead") }
                    if let p = planner.problem { Label(p, systemImage: "exclamationmark.triangle.fill").labelStyle(.titleAndIcon).font(.system(size: 12)).foregroundStyle(P.busy).lineLimit(1).help(p) }
                    Spacer()
                }
            }
        }
    }

    private func meta(_ s: String) -> some View {
        Text(s).font(.system(size: 13).monospacedDigit()).foregroundStyle(P.dust)
    }

    private func navButton(_ name: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 12, weight: .semibold)).foregroundStyle(P.dust).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }

    private var isToday: Bool { Calendar.current.isDateInToday(planner.day) }
    private var isFuture: Bool { planner.day > Calendar.current.startOfDay(for: Date()) }
    private var weekday: String { DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: planner.day) - 1] }
    private var dateText: String { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("d MMMM"); return f.string(from: planner.day) }
}

/// What the header counts: blocks you can tick (not meetings, classes or breaks), focus done today.
struct Tally {
    var countable: [PlanBlock]
    var done: Int
    var total: Int
    var focused: Int
    var leftMinutes: Int

    init(_ blocks: [PlanBlock], now: Date, sessions: [CompletedSession], day: Date) {
        countable = blocks.filter { !$0.isFixed && $0.kind != .rest }
        done = countable.filter(\.isDone).count
        total = countable.count
        focused = sessions.filter { Calendar.current.isDate($0.start, inSameDayAs: day) && !$0.canceled }.reduce(0) { $0 + $1.minutes }
        leftMinutes = countable.filter { !$0.isDone && $0.end > now }.reduce(0) { sum, b in sum + Int(b.end.timeIntervalSince(max(b.start, now)) / 60) }
    }
}

/// One small segment per block, in order: filled when done, lit when it's on now.
struct DaySegments: View {
    var blocks: [PlanBlock]
    var now: Date
    var body: some View {
        HStack(spacing: 3) {
            ForEach(blocks) { b in
                Capsule()
                    .fill(b.isDone ? P.color(b.kind) : b.start <= now && now < b.end ? P.lamp.opacity(0.85) : P.ink3)
                    .frame(height: 6)
                    .animation(.smooth(duration: 0.35), value: b.isDone)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(blocks.filter(\.isDone).count) of \(blocks.count) blocks done")
    }
}

struct LayoutSwitch: View {
    @Binding var layout: String
    var body: some View {
        HStack(spacing: 0) {
            option("list.bullet", "ribbon", "Day as a list")
            option("calendar.day.timeline.left", "calendar", "Day as a calendar")
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
    }

    private func option(_ symbol: String, _ value: String, _ help: String) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { layout = value } } label: {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .foregroundStyle(layout == value ? P.cream : P.dim)
                .frame(width: 30, height: 24)
                .background(RoundedRectangle(cornerRadius: P.r(6), style: .continuous).fill(layout == value ? P.ink3 : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }
}

/// A change Wren proposed, waiting for a yes.
struct DraftBar: View {
    @ObservedObject var planner: Planner
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.lamp)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(planner.identity.displayName) suggested changes").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
                Text("New blocks are marked Suggested. Nothing reaches your calendar until you apply.").font(.system(size: 12)).foregroundStyle(P.dust)
            }
            Spacer()
            PButton("Discard", .quiet) { withAnimation(.smooth(duration: 0.3)) { planner.discardPending() } }
            PButton("Apply", .primary) { planner.applyPending() }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).strokeBorder(P.lamp.opacity(0.35)))
    }
}

/// Blocks Wren couldn't place, named instead of lost.
struct NoRoomTray: View {
    @ObservedObject var planner: Planner
    var titles: [String]
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray.full").font(.system(size: 12, weight: .semibold)).foregroundStyle(P.busy)
            Text("No room for").font(.system(size: 13)).foregroundStyle(P.dust)
            ForEach(titles.prefix(3), id: \.self) { t in
                Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle(P.cream).lineLimit(1)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Capsule().fill(P.ink3))
            }
            if titles.count > 3 { Text("+\(titles.count - 3)").font(.system(size: 12)).foregroundStyle(P.dust) }
            Spacer()
            PButton("Ask \(planner.identity.displayName) what to move", .quiet) {
                planner.send("These didn't fit today: \(titles.joined(separator: "; ")). What should I move or drop to make room?")
            }
        }
    }
}

// MARK: - The ribbon

struct DayRibbon: View {
    @ObservedObject var planner: Planner
    @ObservedObject var model: AppModel
    var blocks: [PlanBlock]

    enum Row: Identifiable {
        case block(PlanBlock)
        case gap(Date, Date)
        case now(Date)
        var id: String {
            switch self {
            case .block(let b): return b.id
            case .gap(let a, _): return "gap-\(a.timeIntervalSince1970)"
            case .now: return "now"
            }
        }
    }

    /// Blocks in time order, free stretches of 20 minutes or more between them, and a now marker
    /// where nothing is running.
    static func rows(_ blocks: [PlanBlock], now: Date, today: Bool) -> [Row] {
        var out: [Row] = []
        var cursor: Date?
        var placedNow = !today
        let sorted = blocks.sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
        for b in sorted {
            if let c = cursor, b.start.timeIntervalSince(c) >= 20 * 60 {
                if !placedNow, now >= c, now < b.start { out.append(.now(now)); placedNow = true }
                out.append(.gap(c, b.start))
            }
            if !placedNow, b.start > now { out.append(.now(now)); placedNow = true }
            if !placedNow, b.start <= now, now < b.end { placedNow = true }
            out.append(.block(b))
            cursor = max(cursor ?? b.end, b.end)
        }
        if !placedNow { out.append(.now(now)) }
        return out
    }

    var body: some View {
        let today = Calendar.current.isDateInToday(planner.day)
        let rows = Self.rows(blocks, now: model.now, today: today)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        switch row {
                        case .block(let b):
                            RibbonBlock(planner: planner, model: model, block: b, now: model.now, today: today, suggested: isSuggested(b))
                                .id(b.id)
                        case .gap(let a, let e):
                            RibbonGap(start: a, end: e, now: model.now)
                        case .now(let t):
                            RibbonNow(now: t).id("now")
                        }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 18)
                .frame(maxWidth: 880, alignment: .leading)
                .frame(maxWidth: .infinity)
                .animation(.smooth(duration: 0.35), value: blocks.map(\.id))
            }
            .scrollIndicators(.never)
            .onAppear {
                guard today else { return }
                let target = blocks.first { $0.start <= model.now && model.now < $0.end }?.id ?? "now"
                DispatchQueue.main.async { proxy.scrollTo(target, anchor: UnitPoint(x: 0, y: 0.2)) }
            }
        }
    }

    private func isSuggested(_ b: PlanBlock) -> Bool {
        guard let p = planner.pending else { return false }
        return !b.isFixed && !planner.plan.blocks.contains { $0.id == b.id } && p.blocks.contains { $0.id == b.id }
    }
}

/// The time gutter and the spine every row hangs from.
private struct Gutter<Node: View>: View {
    var time: String?
    var strong = false
    var lineAbove = true
    var lineBelow = true
    @ViewBuilder var node: () -> Node
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(time ?? "")
                .font(.system(size: 12, weight: strong ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(strong ? P.cream : P.dim)
                .frame(width: 58, alignment: .trailing)
                .padding(.top, 13)
                .padding(.trailing, 14)
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    Rectangle().fill(lineAbove ? P.rule2 : .clear).frame(width: 1, height: 14)
                    Rectangle().fill(lineBelow ? P.rule2 : .clear).frame(width: 1)
                }
                node().padding(.top, 9)
            }
            .frame(width: 24)
        }
    }
}

struct RibbonBlock: View {
    @ObservedObject var planner: Planner
    @ObservedObject var model: AppModel
    var block: PlanBlock
    var now: Date
    var today: Bool
    var suggested = false
    @StateObject private var hoverBox = Box(false)
    private var hover: Bool { hoverBox.value }

    private var isNow: Bool { today && block.start <= now && now < block.end }
    private var isPast: Bool { today ? block.end <= now : planner.day < Calendar.current.startOfDay(for: Date()) }
    private var slipped: Bool { isPast && !block.isDone && !block.isFixed && block.kind != .rest && !block.started }
    private var tickable: Bool { !block.isFixed && block.kind != .rest }
    private var timerOnThis: Bool {
        guard model.isRunning, let id = model.plan?.taskID else { return false }
        return block.thingsIDs.contains(id)
    }

    var body: some View {
        if block.kind == .rest {
            breakRow
        } else {
            HStack(alignment: .top, spacing: 0) {
                Gutter(time: Day.hhmm(block.start), strong: isNow) { node }
                card.padding(.leading, 10).padding(.vertical, 4)
            }
            .opacity(block.isDone && !isNow ? 0.62 : 1)
            .animation(.smooth(duration: 0.35), value: block.isDone)
        }
    }

    // MARK: Pieces

    @ViewBuilder private var node: some View {
        if tickable {
            TickBox(done: block.isDone, color: P.color(block.kind), size: 18) { planner.tickBlock(block) }
                .help(block.isDone ? "Mark not done" : block.items.map { "Tick off all \($0.count)" } ?? "Tick off")
        } else {
            Image(systemName: block.kind == .class ? "graduationcap.fill" : "calendar")
                .font(.system(size: 9, weight: .bold)).foregroundStyle(P.ink0)
                .frame(width: 18, height: 18)
                .background(Circle().fill(P.color(block.kind)))
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: isNow ? 12 : 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(block.title)
                    .font(.system(size: isNow ? 17 : 14, weight: isNow ? .semibold : .medium))
                    .foregroundStyle(block.isDone ? P.dust : P.cream)
                    .strikethrough(block.isDone && block.items == nil, color: P.dim)
                    .lineLimit(2)
                if suggested { chip("Suggested", P.lamp) }
                if slipped { chip("Didn't happen", P.busy) }
                if block.skipped && !slipped { chip("Skipped", P.dim) }
                Spacer(minLength: 8)
                if isNow {
                    Text(left).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(P.lamp)
                        .contentTransition(.numericText(countsDown: true))
                } else {
                    Text(Day.duration(block.minutes)).font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dim)
                }
            }
            if let line = subline { Text(line).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(1) }
            if let items = block.items, !items.isEmpty { checklist(items) }
            if isNow {
                ProgressTrack(fraction: fraction, color: P.lamp)
                actions
            } else if hover && tickable && !block.isDone && (block.isFocusable || block.kind.isLife) {
                HStack(spacing: 8) { actionButtons }.transition(.opacity)
            }
        }
        .padding(.horizontal, isNow ? 16 : 12)
        .padding(.vertical, isNow ? 14 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(isNow ? P.ink2 : hover ? P.ink1 : .clear))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous)
            .strokeBorder(isNow ? P.lamp.opacity(0.45) : suggested ? P.lamp.opacity(0.4) : .clear, style: StrokeStyle(lineWidth: 1, dash: suggested && !isNow ? [4, 3] : [])))
        .shadow(color: .black.opacity(isNow ? 0.28 : 0), radius: 14, y: 6)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.snappy(duration: 0.18)) { hoverBox.value = h } }
        .contextMenu {
            if tickable { Button(block.isDone ? "Mark not done" : "Tick off") { planner.tickBlock(block) } }
            if block.isFocusable { Button("Start timer") { planner.startBlock(block) } }
            if let id = block.thingsID, let u = URL(string: "things4:///show?id=\(id)") { Button("Open in Things") { NSWorkspace.shared.open(u) } }
        }
    }

    private func checklist(_ items: [BlockItem]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(items.prefix(isNow ? 8 : 4)) { it in
                HStack(spacing: 10) {
                    TickBox(done: it.done == true, color: P.color(block.kind), size: 15) { planner.tickItem(it, in: block) }
                    Text(it.title).font(.system(size: 13)).foregroundStyle(it.done == true ? P.dim : P.cream)
                        .strikethrough(it.done == true, color: P.dim).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(Day.duration(it.minutes)).font(.system(size: 11).monospacedDigit()).foregroundStyle(P.dim)
                }
                .contentShape(Rectangle())
                .animation(.smooth(duration: 0.3), value: it.done)
            }
            if items.count > (isNow ? 8 : 4) {
                Text("\(items.count - (isNow ? 8 : 4)) more").font(.system(size: 12)).foregroundStyle(P.dim).padding(.leading, 25)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 8) {
            actionButtons
            Spacer()
            Text("until \(Day.time.string(from: block.end))").font(.system(size: 12)).foregroundStyle(P.dim)
        }
    }

    @ViewBuilder private var actionButtons: some View {
        if block.kind.isLife {
            PButton(block.kind == .meal ? "Eaten" : "Done", isNow ? .primary : .normal) { planner.tickBlock(block) }
        } else if timerOnThis {
            Label("Timer running", systemImage: "timer").font(.system(size: 12, weight: .medium)).foregroundStyle(P.lamp)
        } else if block.isFocusable {
            PButton("Start timer · \(Day.duration(timerMinutes))", isNow ? .primary : .normal) { planner.startBlock(block) }
        }
        if isNow, !block.kind.isLife, block.isFocusable, block.thingsIDs.isEmpty {
            PButton("Done", .quiet) { planner.tickBlock(block) }
        }
    }

    private var breakRow: some View {
        HStack(spacing: 0) {
            Gutter(time: nil) { Circle().fill(P.rule2).frame(width: 5, height: 5).padding(.top, 2) }
            HStack(spacing: 8) {
                Text(block.title).font(.system(size: 12)).foregroundStyle(P.dim)
                Text(Day.duration(block.minutes)).font(.system(size: 11).monospacedDigit()).foregroundStyle(P.dim.opacity(0.8))
            }
            .padding(.leading, 22)
            .frame(height: 30, alignment: .center)
        }
        .frame(height: 30)
    }

    private func chip(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(c)
            .padding(.horizontal, 7).frame(height: 18)
            .background(Capsule().fill(c.opacity(0.14)))
    }

    private var subline: String? {
        var bits: [String] = []
        if isNow || !block.isFixed { bits.append(Day.range(block.start, block.end)) }
        if let n = block.note, !n.isEmpty, n != "Work block", n != "Study block" { bits.append(n) }
        if block.isFixed, bits.isEmpty { bits.append(Day.range(block.start, block.end)) }
        return bits.isEmpty ? nil : bits.joined(separator: " · ")
    }

    private var fraction: Double {
        let total = block.end.timeIntervalSince(block.start)
        return total > 0 ? min(1, max(0, now.timeIntervalSince(block.start) / total)) : 0
    }
    private var left: String { "\(Day.duration(max(1, Int(ceil(block.end.timeIntervalSince(now) / 60))))) left" }
    private var timerMinutes: Int {
        let mins = Int(block.end.timeIntervalSince(max(Date(), block.start)) / 60)
        return max(10, min(planner.settings.focusMinutes, mins > 0 ? mins : block.minutes))
    }
}

/// A free stretch between blocks.
struct RibbonGap: View {
    var start: Date
    var end: Date
    var now: Date
    var body: some View {
        let m = Int(end.timeIntervalSince(max(start, min(now, end))) / 60)
        HStack(spacing: 0) {
            Text("").frame(width: 72)
            Rectangle().fill(P.rule2).frame(width: 1).frame(width: 24)
            Text(end <= now ? "\(Day.duration(Int(end.timeIntervalSince(start) / 60))) unplanned" : "\(Day.duration(max(m, 0))) free")
                .font(.system(size: 12).italic()).foregroundStyle(P.dim)
                .padding(.leading, 22)
            Spacer()
        }
        .frame(height: 34)
    }
}

/// Where now is, when nothing is running.
struct RibbonNow: View {
    var now: Date
    var body: some View {
        HStack(spacing: 0) {
            Text(Day.hhmm(now)).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(P.lamp)
                .frame(width: 58, alignment: .trailing).padding(.trailing, 14)
            Circle().fill(P.lamp).frame(width: 7, height: 7).frame(width: 24)
            Rectangle().fill(P.lamp.opacity(0.6)).frame(height: 1)
        }
        .frame(height: 22)
        .accessibilityLabel("Now, \(Day.hhmm(now))")
    }
}

/// A thin bar for how far into the block we are.
struct ProgressTrack: View {
    var fraction: Double
    var color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(P.ink3)
                Capsule().fill(color).frame(width: max(4, g.size.width * fraction))
            }
        }
        .frame(height: 4)
        .animation(.smooth(duration: 0.6), value: fraction)
    }
}

/// The tick: the one moment on the page that's allowed to move. A ring fills, the check pops in,
/// and the box gives a small bounce. Under Reduce Motion it simply changes.
struct TickBox: View {
    var done: Bool
    var color: Color
    var size: CGFloat = 16
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var pops = Box(0)
    @StateObject private var hoverBox = Box(false)
    private var hover: Bool { hoverBox.value }

    var body: some View {
        Button {
            if !done { pops.value += 1 }
            action()
        } label: {
            ZStack {
                Circle().strokeBorder(done ? color : hover ? P.dust : P.dim, lineWidth: 1.5)
                Circle().fill(color).scaleEffect(done ? 1 : 0.2).opacity(done ? 1 : 0)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .heavy))
                    .foregroundStyle(P.ink0)
                    .scaleEffect(done ? 1 : 0.4).opacity(done ? 1 : 0)
            }
            .frame(width: size, height: size)
            .background(Circle().fill(P.ink0))
            .keyframeAnimator(initialValue: 1.0, trigger: pops.value) { v, scale in
                v.scaleEffect(reduceMotion ? 1 : scale)
            } keyframes: { _ in
                SpringKeyframe(1.22, duration: 0.14, spring: .snappy)
                SpringKeyframe(1.0, duration: 0.3, spring: .bouncy(duration: 0.3, extraBounce: 0.1))
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : .bouncy(duration: 0.32, extraBounce: 0.05), value: done)
            .frame(width: max(size, 22), height: max(size, 22))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoverBox.value = $0 }
        .accessibilityLabel(done ? "Done" : "Not done")
        .accessibilityAddTraits(.isButton)
    }
}
