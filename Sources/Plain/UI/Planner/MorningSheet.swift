import SwiftUI

/// The morning brief as a sheet for the day, the first thing on screen after you sit down: the date and
/// one line from Wren, a few numbers, the day drawn as a strip from waking to bed, what needs you, then
/// what came in overnight, yesterday, classes, study and work, each line marked with where it came from,
/// and what Wren learned overnight, each with Undo.
struct MorningSheet: View {
    @ObservedObject var planner: Planner
    var brief: Briefs.Brief
    var openToday: () -> Void
    @StateObject private var undone = Box(Set<String>())

    private var day: Date { Day.date(brief.day) ?? Date() }

    /// The brief's sections; timetable classes live in the Classes card above, with Going / Not going.
    private var sections: [Briefs.Section] {
        brief.sections.compactMap { s in
            guard s.title == "Classes" else { return s.lines.isEmpty ? nil : s }
            var x = s; x.lines = s.lines.filter { $0.source != "Timetable" }
            if x.lines.isEmpty { return nil }
            x.title = "From the class chat"
            return x
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            hero
            tiles
            DayStrip(planner: planner, day: day)
            if !needs.isEmpty { needsCard }
            ClassesCard(day: day)
            ForEach(sections) { s in card(s) }
            if let d = DreamRecord.load(), !d.added.isEmpty || !d.dropped.isEmpty, d.made > day.addingTimeInterval(-86400) { dreamCard(d) }
        }
    }

    // MARK: Top

    private var hero: some View {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEE d MMMM")
        return VStack(alignment: .leading, spacing: 10) {
            Text(f.string(from: day).uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1.4).foregroundStyle(P.lamp)
            Text(brief.lead).font(.system(size: 26, weight: .semibold)).tracking(-0.5).foregroundStyle(P.cream)
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                PButton("Start the day", .primary) { openToday() }
                if !(planner.store.load(brief.day)?.isApproved ?? false) { PButton("Plan today with Wren", .normal) { planner.send("Plan today for me"); openToday() } }
                Spacer()
                Text("Made \(Day.time.string(from: brief.made))").font(.system(size: 11.5)).foregroundStyle(P.dim)
            }
        }
    }

    private var tiles: some View {
        let t = School.load()
        let left = t.flatMap { School.daysToExams($0, from: day) }
        let classes = t.map { t in School.slots(t, on: day).filter { !School.skipping(t, $0.course.code, on: day) }.count } ?? 0
        let study = t.map { School.focus($0, on: day, history: School.history($0, before: day, store: planner.store)).minutes } ?? 0
        let plan = planner.store.load(brief.day) ?? (Calendar.current.isDate(planner.day, inSameDayAs: day) ? planner.plan : nil)
        let firstUp = plan?.blocks.filter { !$0.isFixed && $0.kind != .rest && $0.end > Date() }.min { $0.start < $1.start }
        return HStack(spacing: 10) {
            if let left, left >= 0 { tile("\(left)", "days to exams", left <= 14 ? P.busy : P.lamp) }
            tile("\(classes)", classes == 1 ? "class today" : "classes today", P.color(.class))
            if study > 0 { tile(Day.duration(study), "study planned", P.color(.study)) }
            tile(firstUp.map { Day.time.string(from: $0.start) } ?? "—", firstUp.map { "first: \($0.title)" } ?? "nothing planned yet", P.color(.focus))
        }
    }

    private func tile(_ big: String, _ small: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(big).font(.system(size: 22, weight: .semibold).monospacedDigit()).foregroundStyle(P.cream)
            Text(small).font(.system(size: 11.5)).foregroundStyle(P.dust).lineLimit(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: P.r(2)).fill(tint).frame(width: 3).padding(.vertical, 12) }
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
    }

    // MARK: What needs you

    /// Questions Wren is waiting on, and urgent mail.
    private var needs: [(String, String, () -> Void)] {
        var out: [(String, String, () -> Void)] = []
        for m in planner.messages.suffix(30) where m.role == .wren && m.answered != true && !(m.questions ?? []).isEmpty {
            out.append(("Wren asked: " + (m.questions?.first?.question ?? ""), "Answer", { openToday() }))
        }
        for m in planner.mailToAnswer.prefix(3) where m.urgent {
            out.append(("\(m.from): \(m.subject)", "Open", { NSWorkspace.shared.open(URL(string: "plain://mail")!) }))
        }
        return out
    }

    private var needsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("Needs you", "exclamationmark.circle", count: needs.count, tint: P.busy)
            ForEach(Array(needs.enumerated()), id: \.offset) { _, n in
                HStack(spacing: 10) {
                    Text(n.0).font(.system(size: 13.5)).foregroundStyle(P.cream).lineLimit(2)
                    Spacer(minLength: 8)
                    PButton(n.1, .quiet) { n.2() }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.busy.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(P.busy.opacity(0.3)))
    }

    // MARK: Sections

    private func header(_ title: String, _ symbol: String, count: Int? = nil, tint: Color = P.dust) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
            if let count { Text("\(count)").font(.system(size: 11, weight: .semibold)).foregroundStyle(P.dim) }
        }
    }

    private func card(_ s: Briefs.Section) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(s.title, s.symbol)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(s.lines.enumerated()), id: \.element.id) { i, l in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle().fill(l.warn ? P.busy : P.rule2).frame(width: 5, height: 5).offset(y: -2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l.text).font(.system(size: 13.5)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                            if let d = l.detail, !d.isEmpty {
                                Text(d).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 8)
                        if let src = l.source {
                            Text(src).font(.system(size: 10.5, weight: .medium)).foregroundStyle(P.dim)
                                .padding(.horizontal, 7).frame(height: 18).background(Capsule().fill(P.ink3)).fixedSize()
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .onTapGesture { if let u = l.url.flatMap(URL.init(string:)) { NSWorkspace.shared.open(u) } }
                    if i < s.lines.count - 1 { Rectangle().fill(P.rule).frame(height: 1).padding(.leading, 15) }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(P.rule))
    }

    private func dreamCard(_ d: DreamRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header("Last night I remembered", "sparkles", tint: P.lamp)
            ForEach(d.added + d.dropped, id: \.self) { line in
                let added = d.added.contains(line)
                let gone = undone.value.contains(line) || d.undone.contains(line)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(added ? "+" : "−").font(.system(size: 13, weight: .bold).monospaced()).foregroundStyle(added ? P.free : P.dim)
                    Text(line).font(.system(size: 13)).foregroundStyle(gone ? P.dim : P.cream).strikethrough(gone || !added)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if !gone {
                        Button("Undo") { DreamRecord.undo(line, memory: planner.memory); undone.value.insert(line) }
                            .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.lamp)
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(P.lamp.opacity(0.25)))
    }
}

/// The day from waking to bed as one strip: classes from the timetable and the calendar, the plan's
/// blocks, and a line at now.
struct DayStrip: View {
    @ObservedObject var planner: Planner
    var day: Date

    private struct Seg: Identifiable { var id = UUID(); var start: Date; var end: Date; var color: Color; var label: String; var skipped = false }

    private var range: (Date, Date) {
        let p = planner.profile
        let lo = Day.at(day, p.wake) ?? Day.at(day, 7, 0)
        var hi = Day.at(day, p.bed) ?? Day.at(day, 23, 0)
        if hi <= lo { hi = lo.addingTimeInterval(16 * 3600) }
        return (lo, hi)
    }

    private var segs: [Seg] {
        var out: [Seg] = []
        if let plan = planner.store.load(Day.key(day)) ?? (Calendar.current.isDate(planner.day, inSameDayAs: day) ? planner.plan : nil) {
            out += plan.blocks.filter { $0.state != .removed && $0.kind != .rest }.map { Seg(start: $0.start, end: $0.end, color: P.color($0.kind), label: $0.title) }
        }
        if let t = School.load() {
            for (c, s) in School.slots(t, on: day) {
                if let a = Day.at(day, s.start), let b = Day.at(day, s.end), !out.contains(where: { School.names($0.label, c.code) && abs($0.start.timeIntervalSince(a)) < 1800 }) {
                    out.append(Seg(start: a, end: b, color: P.color(.class), label: c.code, skipped: School.skipping(t, c.code, on: day)))
                }
            }
        }
        return out
    }

    var body: some View {
        let (lo, hi) = range
        let span = hi.timeIntervalSince(lo)
        let hours = stride(from: 0, through: Int(span / 3600), by: 3).map { lo.addingTimeInterval(Double($0) * 3600) }
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                let w = g.size.width
                let x: (Date) -> CGFloat = { d in CGFloat(max(0, min(1, d.timeIntervalSince(lo) / span))) * w }
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2).frame(height: 44)
                    ForEach(segs) { s in
                        let sx = x(s.start), ex = x(s.end)
                        RoundedRectangle(cornerRadius: P.r(5), style: .continuous).fill(s.skipped ? Color.clear : s.color.opacity(0.85))
                            .overlay(RoundedRectangle(cornerRadius: P.r(5), style: .continuous).strokeBorder(s.skipped ? s.color.opacity(0.7) : .clear, style: StrokeStyle(lineWidth: 1.2, dash: [3, 3])))
                            .frame(width: max(3, ex - sx - 2), height: 32)
                            .overlay(alignment: .leading) {
                                if ex - sx > 54 { Text(s.label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(s.skipped ? s.color : .black.opacity(0.72)).strikethrough(s.skipped).lineLimit(1).padding(.horizontal, 6) }
                            }
                            .offset(x: sx + 1, y: 6)
                            .help("\(Day.range(s.start, s.end)) \(s.label)\(s.skipped ? " (not going)" : "")")
                    }
                    if Calendar.current.isDateInToday(day), Date() > lo, Date() < hi {
                        Rectangle().fill(P.cream).frame(width: 2, height: 52).offset(x: x(Date()) - 1, y: -4)
                    }
                }
            }
            .frame(height: 44)
            HStack(spacing: 0) {
                ForEach(Array(hours.enumerated()), id: \.offset) { i, h in
                    Text(Day.time.string(from: h)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(P.dim)
                    if i < hours.count - 1 { Spacer(minLength: 0) }
                }
            }
            if segs.isEmpty {
                Text("Nothing on the day yet. Ask Wren to plan it.").font(.system(size: 12)).foregroundStyle(P.dim)
            }
        }
    }
}


/// Today's classes from the timetable, each with Going / Not going. Not going frees the time for the plan;
/// a class whose notes say attendance counts says so once.
struct ClassesCard: View {
    var day: Date
    @StateObject private var tick = Box(0)

    var body: some View {
        let t = School.load()
        let rows = t.map { School.slots($0, on: day) } ?? []
        if let t, !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "graduationcap").font(.system(size: 12, weight: .semibold)).foregroundStyle(P.color(.class))
                    Text("Classes").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
                    Spacer()
                    Text("Not going frees the time for your plan").font(.system(size: 11)).foregroundStyle(P.dim)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    row(t, r.course, r.slot)
                    if i < rows.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                }
            }
            .id(tick.value)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(P.rule))
        }
    }

    private func row(_ t: SchoolTerm, _ c: SchoolTerm.Course, _ slot: SchoolTerm.Slot) -> some View {
        let off = School.skipping(t, c.code, on: day)
        let place = [slot.room, slot.online == true ? "online" : nil].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text("\(slot.start)–\(slot.end)").font(.system(size: 12.5).monospacedDigit()).foregroundStyle(P.dust).frame(width: 92, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(c.code) \(c.title)").font(.system(size: 13.5)).foregroundStyle(off ? P.dim : P.cream).strikethrough(off)
                    Text(place).font(.system(size: 11.5)).foregroundStyle(P.dim)
                }
                Spacer(minLength: 8)
                segmented(on: !off) { going in
                    _ = School.setSkip(c.code, day: day, skip: !going)
                    tick.value += 1
                }
            }
            if off, let w = School.attendanceWarning(c) {
                Label(w, systemImage: "exclamationmark.triangle").font(.system(size: 11.5)).foregroundStyle(P.busy)
                    .padding(.leading, 104).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func segmented(on: Bool, set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 0) {
            ForEach([true, false], id: \.self) { v in
                Button { set(v) } label: {
                    Text(v ? "Going" : "Not going").font(.system(size: 11.5, weight: on == v ? .semibold : .regular))
                        .foregroundStyle(on == v ? P.cream : P.dim)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: P.r(6), style: .continuous).fill(on == v ? P.ink3 : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink0))
    }
}
