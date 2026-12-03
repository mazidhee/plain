import Foundation

/// Something the user said a day must have: "90m Daniel demo prep before 12:00", "60m BofA prep after 07:10",
/// "run at 21:00 30m". The planner is asked for it, then `PlanCheck` makes sure it's really there.
struct PlanRequirement: Equatable {
    var title: String
    var minutes: Int
    var before: Date?
    var after: Date?
    var at: Date?

    /// One line in plain words: a length ("90m", "1.5h", "1h 30m"), and "before", "after" or "at" a time.
    static func parse(_ line: String, on day: Date) -> PlanRequirement? {
        var t = line.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-•*")))
        guard !t.isEmpty else { return nil }
        func take(_ pattern: String) -> String? {
            guard let r = t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
            let m = String(t[r]); t.removeSubrange(r); return m
        }
        func time(_ word: String) -> Date? {
            guard let m = take(#"\b\#(word)\s+\d{1,2}(:\d{2})?\s*(am|pm)?"#) else { return nil }
            let raw = m.lowercased().replacingOccurrences(of: word, with: "").trimmingCharacters(in: .whitespaces)
            let pm = raw.hasSuffix("pm"), am = raw.hasSuffix("am")
            let digits = raw.replacingOccurrences(of: "am", with: "").replacingOccurrences(of: "pm", with: "").trimmingCharacters(in: .whitespaces)
            let parts = digits.split(separator: ":").compactMap { Int($0) }
            guard var h = parts.first else { return nil }
            if pm && h < 12 { h += 12 }; if am && h == 12 { h = 0 }
            return Day.at(day, h, parts.count > 1 ? parts[1] : 0)
        }
        let before = time("before") ?? time("by")
        let after = time("after") ?? time("from")
        let at = time("at")
        var minutes = 60
        if let m = take(#"\b\d+(\.\d+)?\s*h(ours?|rs?)?(\s*\d+\s*m(in(ute)?s?)?)?\b"#) {
            let nums = m.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
            minutes = Int((nums.first ?? 1) * 60) + (nums.count > 1 ? Int(nums[1]) : 0)
        } else if let m = take(#"\b\d+\s*m(in(ute)?s?)?\b"#) {
            minutes = Int(m.filter(\.isNumber)) ?? 60
        }
        let title = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;-"))
        guard !title.isEmpty else { return nil }
        return PlanRequirement(title: title.prefix(1).uppercased() + title.dropFirst(), minutes: max(10, min(480, minutes)), before: before, after: after, at: at)
    }

    /// Words that tell this requirement apart from other work ("daniel", "bofa"), not "prep" or "work".
    var keywords: [String] {
        let generic: Set<String> = ["prep", "work", "session", "block", "time", "the", "for", "with", "and", "focus", "deep", "my", "on", "of", "a", "an", "to", "final", "meeting", "task", "tasks"]
        let words = title.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 3 }
        let distinct = words.filter { !generic.contains($0) }
        return distinct.isEmpty ? words : distinct
    }

    func matches(_ b: PlanBlock) -> Bool {
        let t = b.title.lowercased()
        return keywords.contains { t.contains($0) }
    }

    func fits(_ b: PlanBlock) -> Bool {
        if let at { return abs(b.start.timeIntervalSince(at)) < 10 * 60 }
        if let before, b.end > before { return false }
        if let after, b.start < after { return false }
        return true
    }

    var label: String {
        var s = "\(title), \(Day.duration(minutes))"
        if let at { s += " at \(Day.time.string(from: at))" }
        if let before { s += " before \(Day.time.string(from: before))" }
        if let after { s += " after \(Day.time.string(from: after))" }
        return s
    }
}

/// Checks a plan before it's called done: no copies, every requirement met (placed by Plain if the planner
/// missed it), and the gaps said out loud.
enum PlanCheck {
    /// Meals and other repeats: a later copy of a block already on the day (same title, or the same meal) goes,
    /// keeping one that's started or done.
    @discardableResult
    static func dedupe(_ p: inout DayPlan) -> [String] {
        func key(_ b: PlanBlock) -> String {
            let t = b.title.lowercased()
            for meal in ["breakfast", "lunch", "dinner", "supper"] where t.hasPrefix(meal) { return meal }
            return t
        }
        var kept: [String: Int] = [:]
        var drop: Set<String> = []
        let order = p.blocks.indices.sorted { a, b in
            let x = p.blocks[a], y = p.blocks[b]
            // Started or done first, then earliest.
            if x.started != y.started { return x.started }
            return x.start < y.start
        }
        for i in order {
            let b = p.blocks[i]
            guard b.source == .wren, b.state != .removed, b.kind != .rest else { continue }
            let k = key(b)
            if kept[k] != nil { drop.insert(b.id) } else { kept[k] = i }
        }
        let gone = p.blocks.filter { drop.contains($0.id) }
        p.blocks.removeAll { drop.contains($0.id) }
        p.superseded = (p.superseded ?? []) + gone
        return gone.map(\.title)
    }

    /// Makes each requirement true: kept if a matching block already fits, otherwise placed in the best slot
    /// in its window (right before a deadline, first thing after a start), trimming or moving flexible blocks.
    static func enforce(_ p: inout DayPlan, _ reqs: [PlanRequirement], from lo: Date, to hi: Date) -> [String] {
        var notes: [String] = []
        for r in reqs {
            // Classes and meals are never what a requirement is about, even when they share words ("ECN 453 review"
            // vs the ECN 453 class): they're never counted, moved or removed here.
            let live = p.blocks.filter { $0.state != .removed && !$0.isFixed && $0.kind != .rest && $0.kind != .class && $0.kind != .meal && r.matches($0) }
            let inWindow = live.filter(r.fits)
            let have = inWindow.reduce(0) { $0 + $1.minutes }
            if have >= Int(Double(r.minutes) * 0.8) {
                let first = inWindow.min { $0.start < $1.start }!, last = inWindow.max { $0.end < $1.end }!
                notes.append("✓ \(r.label): \(Day.range(first.start, last.end))")
                continue
            }
            // Misplaced copies (after the deadline, say) go; the time is found again below.
            let misplaced = live.filter { !r.fits($0) && !$0.started }
            p.blocks.removeAll { b in misplaced.contains { $0.id == b.id } }
            if let slot = place(r, in: p, from: lo, to: hi) {
                clear(&p, slot.0, slot.1)
                var b = PlanBlock(kind: .focus, title: r.title, start: slot.0, end: slot.1, note: "You asked for this", source: .wren, busy: true, state: .draft)
                b.state = .draft
                p.blocks.append(b)
                p.blocks.sort { $0.start < $1.start }
                notes.append("✓ \(r.label): placed \(Day.range(slot.0, slot.1))")
            } else {
                notes.append("✗ \(r.label): no room left in that window")
            }
        }
        return notes
    }

    /// The best start for a requirement: as late as fits before a deadline (prep right before the meeting),
    /// else as early as fits; free time first, then time taken by flexible blocks.
    static func place(_ r: PlanRequirement, in p: DayPlan, from lo: Date, to hi: Date) -> (Date, Date)? {
        let len = Double(r.minutes) * 60
        if let at = r.at { return (at, at.addingTimeInterval(len)) }
        let start = max(lo, r.after ?? lo), end = min(hi, r.before ?? hi)
        guard end.timeIntervalSince(start) >= len else { return nil }
        let hard = p.blocks.filter { $0.state != .removed && (isHard($0)) }
        func ok(_ s: Date) -> Bool { let e = s.addingTimeInterval(len); return !hard.contains { $0.start < e && s < $0.end } }
        func soft(_ s: Date) -> Double {
            let e = s.addingTimeInterval(len)
            return p.blocks.filter { $0.state != .removed && !isHard($0) && $0.start < e && s < $0.end }
                .reduce(0) { $0 + min($1.end, e).timeIntervalSince(max($1.start, s)) }
        }
        var candidates: [Date] = []
        var s = end.addingTimeInterval(-len)
        while s >= start { candidates.append(s); s = s.addingTimeInterval(-5 * 60) }
        if r.before == nil { candidates.reverse() }   // no deadline: earliest first
        let fitting = candidates.filter(ok)
        // Prefer slots that disturb the least; among equals, keep the preferred order.
        return fitting.min { soft($0) < soft($1) }.map { ($0, $0.addingTimeInterval(len)) }
    }

    /// Events, meals, started or done blocks, and the user's own requirements don't move.
    static func isHard(_ b: PlanBlock) -> Bool {
        b.isFixed || b.started || b.done == true || b.kind == .meal || b.kind == .class || b.note == "You asked for this"
    }

    /// Makes room: flexible blocks overlapping the slot are trimmed if enough is left, else taken off.
    static func clear(_ p: inout DayPlan, _ s: Date, _ e: Date) {
        var out: [PlanBlock] = []
        for var b in p.blocks {
            guard b.state != .removed, !isHard(b), b.start < e, s < b.end else { out.append(b); continue }
            if b.start < s, s.timeIntervalSince(b.start) >= 15 * 60 { b.end = s; out.append(b) }
            else if b.end > e, b.end.timeIntervalSince(e) >= 15 * 60 { b.start = e; out.append(b) }
            else { p.superseded = (p.superseded ?? []) + [b] }
        }
        p.blocks = out
    }

    /// Blocks that would run past the start of wind-down move into free time earlier the same day; if there's
    /// none, they come off and are named. The wind-down itself and calendar events stay.
    static func keepBeforeBed(_ p: inout DayPlan, latestEnd: Date, from lo: Date) -> [String] {
        var notes: [String] = []
        let late = p.blocks.filter { $0.state != .removed && !$0.isFixed && !$0.started && $0.end > latestEnd
            && !($0.kind == .routine && $0.title.lowercased().contains("wind")) && !$0.title.lowercased().hasPrefix("wind") }
        for b in late {
            p.blocks.removeAll { $0.id == b.id }
            let r = PlanRequirement(title: b.title, minutes: max(10, b.minutes), before: latestEnd, after: nil, at: nil)
            if let slot = place(r, in: p, from: lo, to: latestEnd), soft(slot, in: p) == 0 {
                var moved = b
                moved.start = slot.0; moved.end = slot.1
                p.blocks.append(moved)
                p.blocks.sort { $0.start < $1.start }
                notes.append("Moved \(b.title) to \(Day.range(slot.0, slot.1)), before your wind-down")
            } else {
                p.superseded = (p.superseded ?? []) + [b]
                notes.append("✗ \(b.title) would run past your wind-down, and there's no free time earlier; left out")
            }
        }
        return notes
    }

    /// Minutes of flexible blocks a slot would take over.
    static func soft(_ slot: (Date, Date), in p: DayPlan) -> Double {
        p.blocks.filter { $0.state != .removed && !isHard($0) && $0.start < slot.1 && slot.0 < $0.end }
            .reduce(0) { $0 + min($1.end, slot.1).timeIntervalSince(max($1.start, slot.0)) }
    }

    /// Free stretches of at least `min` minutes between two times.
    static func gaps(_ p: DayPlan, from lo: Date, to hi: Date, min: Int = 30) -> [(Date, Date)] {
        let busy = p.blocks.filter { $0.state != .removed }.sorted { $0.start < $1.start }
        var out: [(Date, Date)] = []
        var t = lo
        for b in busy where b.end > t {
            if b.start > t, b.start.timeIntervalSince(t) >= Double(min * 60) { out.append((t, Swift.min(b.start, hi))) }
            t = Swift.max(t, b.end)
            if t >= hi { break }
        }
        if hi.timeIntervalSince(t) >= Double(min * 60) { out.append((t, hi)) }
        return out.filter { $0.1 > $0.0 }
    }
}

extension PlanCheck {
    /// Classes are fixed, like meetings: every class you're going to that day goes on the plan as a locked
    /// block (with time to get there before an in-person one), and anything planned on top of it moves off.
    /// Returns notes for the reply.
    /// The classes really happening on a day: the timetable, corrected by the class chat's latest word (new
    /// times, cancelled or moved classes, extra ones), without the ones the user is skipping. Shared by the
    /// referee below and the range planner, so both see the same classes.
    static func classSlots(on date: Date) -> (slots: [(course: SchoolTerm.Course, slot: SchoolTerm.Slot)], notes: [String]) {
        guard let t = School.load() else { return ([], []) }
        var notes: [String] = []
        // The class chat's latest word beats the timetable: new times, cancelled or moved classes, extra ones.
        let chat = Briefs.classCache(date)?.items ?? []
        func said(_ code: String) -> Channels.ClassItem? { chat.first { School.names($0.title, code) } }
        func off(_ i: Channels.ClassItem) -> Bool {
            let n = (i.note ?? "").lowercased()
            return ["cancel", "moved to", "not hold", "won't hold", "will not hold", "no class", "postponed"].contains { n.contains($0) }
        }
        var slots: [(course: SchoolTerm.Course, slot: SchoolTerm.Slot)] = School.slots(t, on: date).compactMap { cs in
            guard !School.skipping(t, cs.course.code, on: date) else { return nil }
            guard let c = said(cs.course.code) else { return cs }
            if off(c) { notes.append("No \(cs.course.code) today: the class chat says \(c.note ?? "it's off")"); return nil }
            var s = cs.slot
            if let st = c.start, st.count >= 4 { s.start = st.count == 4 ? "0" + st : st }
            if let en = c.end, en.count >= 4 { s.end = en.count == 4 ? "0" + en : en }
            if let r = c.room, !r.isEmpty, r.lowercased() != "online" { s.room = r }
            if (c.room ?? "").lowercased().contains("online") || (c.note ?? "").lowercased().contains("online") { s.online = true }
            return (cs.course, s)
        }
        // Classes announced for this day that the timetable doesn't have here (a moved or extra one).
        let wd = Calendar.current.component(.weekday, from: date)
        for c in chat where !off(c) {
            guard let course = t.courses.first(where: { School.names(c.title, $0.code) }), !slots.contains(where: { $0.course.code == course.code }),
                  !School.skipping(t, course.code, on: date), let st = c.start, let en = c.end else { continue }
            let room = ["online", ""].contains((c.room ?? "").lowercased().trimmingCharacters(in: .whitespaces)) ? nil : c.room
            slots.append((course, SchoolTerm.Slot(weekday: wd, start: st.count == 4 ? "0" + st : st, end: en.count == 4 ? "0" + en : en, room: room,
                                                  online: (c.room ?? "").lowercased().contains("online") ? true : nil)))
            notes.append("Extra class from the chat: \(course.code) \(st)–\(en)")
        }
        slots.sort { $0.slot.start < $1.slot.start }
        return (slots, notes)
    }

    static func lockClasses(_ p: inout DayPlan, on date: Date, travel: Int = UserDefaults.standard.object(forKey: "classTravelMinutes") as? Int ?? 30) -> [String] {
        guard let t = School.load() else { return [] }
        var (slots, notes) = classSlots(on: date)
        // Classes belong to the timetable alone: any class or travel block for a course that isn't exactly at its
        // slot (a copy the planner drew, or one a repair pushed later) goes, so each class appears once, on time.
        let starts: [String: [Date]] = Dictionary(grouping: slots.compactMap { cs -> (String, Date)? in Day.at(date, cs.slot.start).map { (cs.course.code, $0) } }, by: \.0).mapValues { $0.map(\.1) }
        p.blocks.removeAll { b in
            guard b.kind == .class, !b.started, b.done != true else { return false }
            for c in t.courses where School.names(b.title, c.code) {
                let at = starts[c.code] ?? []
                if b.title.hasPrefix("Head to") { return !at.contains { abs($0.timeIntervalSince(b.end)) < 60 } }
                return !at.contains { abs($0.timeIntervalSince(b.start)) < 60 }
            }
            return false
        }
        // Two copies at the same time: keep one.
        var seenClass = Set<String>()
        p.blocks.removeAll { b in b.kind == .class && b.state != .removed && !seenClass.insert("\(b.title)|\(b.start.timeIntervalSince1970)").inserted }
        var lastInPersonEnd: Date?
        for (c, s) in slots {
            guard let start = Day.at(date, s.start), let end = Day.at(date, s.end) else { continue }
            let title = "\(c.code) \(c.title)"
            let already = p.blocks.contains { $0.state != .removed && $0.kind == .class && School.names($0.title, c.code) && abs($0.start.timeIntervalSince(start)) < 1800 }
            let inPerson = s.online != true
            var hard: [(Date, Date)] = [(start, end)]
            if inPerson, travel > 0, lastInPersonEnd.map({ start.timeIntervalSince($0) > Double(travel) * 60 }) ?? true {
                let leave = start.addingTimeInterval(-Double(travel) * 60)
                if !p.blocks.contains(where: { $0.title.hasPrefix("Head to \(c.code)") && $0.state != .removed }) {
                    var b = PlanBlock(kind: .class, title: "Head to \(c.code)\(s.room.map { ", \($0)" } ?? "")", start: leave, end: start, note: "Time to get there", source: .wren, busy: true, state: .kept)
                    b.state = .kept
                    hard.append((leave, start))
                    clearAndNote(&p, leave, start, because: c.code, into: &notes)
                    p.blocks.append(b)
                }
            }
            if !already {
                clearAndNote(&p, start, end, because: c.code, into: &notes)
                let note = [s.room, s.online == true ? "online" : nil, School.attendanceWarning(c)].compactMap { $0 }.joined(separator: " · ")
                p.blocks.append(PlanBlock(kind: .class, title: title, start: start, end: end, note: note.isEmpty ? nil : note, source: .wren, busy: true, state: .kept))
                notes.append("Class: \(title), \(Day.range(start, end))")
            }
            if inPerson { lastInPersonEnd = end }
        }
        p.blocks.sort { $0.start < $1.start }
        return notes
    }

    private static func clearAndNote(_ p: inout DayPlan, _ s: Date, _ e: Date, because code: String, into notes: inout [String]) {
        let before = Set(p.blocks.filter { $0.state != .removed }.map(\.id))
        let titles = Dictionary(p.blocks.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        clear(&p, s, e)
        let gone = before.subtracting(p.blocks.filter { $0.state != .removed }.map(\.id))
        for id in gone { if let t = titles[id] { notes.append("✗ \(t) was on top of \(code), so it's off; place it elsewhere") } }
    }
}

extension PlanCheck {
    /// The referee, run last on every save, whoever wrote the day: nothing sits on a class, a calendar event,
    /// a meal or anything already started; nothing starts before waking or runs into the wind-down; Wren's
    /// own blocks don't overlap each other. A block that collides moves to the nearest free time of the same
    /// length (or, failing that, a shorter stretch of at least 20 minutes); with no room at all it comes off
    /// and is named.
    static func settle(_ p: inout DayPlan, wake: Date, windDown: Date, now: Date) -> [String] {
        var notes: [String] = []
        let lo = max(wake, now), hi = windDown
        func lower(_ s: String) -> String { s.lowercased() }
        func isWindDown(_ b: PlanBlock) -> Bool { b.kind == .routine && (lower(b.title).contains("wind") || lower(b.title).hasPrefix("bed")) }
        func anchored(_ b: PlanBlock) -> Bool {
            b.isFixed || b.kind == .class || b.started || b.done == true || b.start < now || isWindDown(b)
                || (b.kind == .routine && lower(b.title).contains("morning"))
        }
        func blocks(_ b: PlanBlock) -> Bool { b.state != .removed && (b.busy || b.kind == .class || b.kind == .meal || b.source == .wren) }
        // Meals pick first, then what they asked for, then to-dos, then the rest; earlier first within each.
        func rank(_ b: PlanBlock) -> Int { b.kind == .meal ? 0 : b.note == "You asked for this" ? 1 : b.thingsID != nil ? 2 : 3 }
        let removed = p.blocks.filter { $0.state == .removed }
        var placed = p.blocks.filter { $0.state != .removed && anchored($0) }
        let movable = p.blocks.filter { $0.state != .removed && !anchored($0) }
            .sorted { (rank($0), $0.start) < (rank($1), $1.start) }
        func clash(_ s: Date, _ e: Date) -> PlanBlock? { placed.first { blocks($0) && $0.start < e && s < $0.end } }
        func free(_ s: Date, _ e: Date) -> Bool { clash(s, e) == nil }
        var dropped: [PlanBlock] = []
        for var b in movable {
            let len = b.end.timeIntervalSince(b.start)
            guard len > 0 else { dropped.append(b); continue }
            let why: String? = b.start < wake ? "before you're up" : b.end > hi ? "into your wind-down" : b.start < now ? nil
                : clash(b.start, b.end).map { "on top of \($0.title)" }
            guard let why else { placed.append(b); continue }
            // Nearest free start of the full length, every 5 minutes.
            var best: Date?
            var s = lo
            while s.addingTimeInterval(len) <= hi {
                if free(s, s.addingTimeInterval(len)), best == nil || abs(s.timeIntervalSince(b.start)) < abs(best!.timeIntervalSince(b.start)) { best = s }
                s = s.addingTimeInterval(5 * 60)
            }
            if let best {
                b.start = best; b.end = best.addingTimeInterval(len)
                notes.append("Moved \(b.title) to \(Day.range(b.start, b.end)): it was \(why)")
                placed.append(b); continue
            }
            // Otherwise the nearest free stretch of at least 20 minutes, up to the block's length.
            let gaps = PlanCheck.gaps(DayPlan(day: p.day, blocks: placed.filter(blocks)), from: lo, to: hi, min: 20)
            if let g = gaps.min(by: { abs($0.0.timeIntervalSince(b.start)) < abs($1.0.timeIntervalSince(b.start)) }) {
                b.start = g.0; b.end = min(g.1, g.0.addingTimeInterval(len))
                notes.append("Shortened \(b.title) to \(Day.range(b.start, b.end)): it was \(why) and that's the free time left")
                placed.append(b); continue
            }
            dropped.append(b)
            notes.append("✗ \(b.title) was \(why) and there's no free time left; left out")
        }
        p.blocks = (placed + removed).sorted { $0.start < $1.start }
        if !dropped.isEmpty {
            p.superseded = (p.superseded ?? []) + dropped
            p.didntFit = (p.didntFit ?? []) + dropped.map(\.title)
        }
        return notes
    }
}
