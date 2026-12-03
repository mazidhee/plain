import Foundation

/// Tide Learn (the owner's main study path: an MLE curriculum of lessons, maths, a daily interview problem and
/// reviews) on the calendar. Tide decides WHAT each day holds (`GET /v1/learn/week`: items in its order, a budget
/// per day); Plain decides WHEN, into real free time, after School and everything else, so School is never
/// dropped for Learn. Plain tells Tide how much study time is really free each day (`PUT /v1/plain/availability`)
/// so Tide can size its days, and reports the blocks with `learnItem` in `PUT /v1/plain/schedule`.
/// See docs/research/plain-tide-sync.md. Pure: the planner gathers the inputs; nothing here writes anywhere.
enum LearnPlanner {
    struct Item: Equatable {
        var id: String
        var kind: String
        var title: String
        var area: String?
        var minutes: Int
        var done: Bool
        var link: String
        var peak = false
        var splittable = false
        var minChunk: Int?
        var earliest: String?
        var latest: String?
        /// 1 most important … 3.
        var priority = 2
        var due: String?
        /// The day Tide put it on, and its place in that day's order.
        var day: Date
        var order: Int
        var taskID: String { "learn-\(id)" }
    }

    /// The week(s) Tide sent, as items and each day's budget.
    struct Week: Equatable {
        var items: [Item] = []
        var budgets: [String: Int] = [:]
    }

    static let linkCheck = try! NSRegularExpression(pattern: "^tide://[\\w/?=&%.-]+$")
    static func safe(_ link: String) -> Bool { linkCheck.firstMatch(in: link, range: NSRange(link.startIndex..., in: link)) != nil }

    /// `tide://agenda?item=<id>`, encoded (an id is `<date>#<n>`, and a bare # would end the query).
    static func link(item id: String) -> String { "tide://agenda?item=\(StudyPlanner.encode(id))" }

    /// A Learn link with the Plain block it opens from, so Tide can tie the session to the block.
    static func link(_ link: String, block: String) -> String {
        guard link.hasPrefix("tide://agenda"), !link.contains("&block=") else { return link }
        return link + "&block=\(StudyPlanner.encode(block))"
    }

    /// The Learn item a block's link names, if it's a Learn block.
    static func itemID(_ link: String?) -> String? {
        guard let link, link.hasPrefix("tide://agenda"), let q = URLComponents(string: link)?.queryItems else { return nil }
        return q.first { $0.name == "item" }?.value.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Every Learn item a block's link names: a grouped block names its first item and the rest as `with`.
    static func itemIDs(_ link: String?) -> [String] {
        guard let first = itemID(link), let q = URLComponents(string: link!)?.queryItems else { return [] }
        return [first] + q.filter { $0.name == "with" }.compactMap { $0.value.flatMap { $0.isEmpty ? nil : $0 } }
    }

    // MARK: Grouping

    /// Small Learn items in a row become one coherent sitting: "Tide Learn · Dicts, sets, functions" for 50
    /// minutes instead of three fragments with breaks between. Items keep Tide's order and their own minutes
    /// (the breaks between them go: it's one sitting); the block links to the first and names the rest, so
    /// Tide still hears about each item. A group holds at most `maxChunk` minutes.
    static func group(_ blocks: [RangePlanner.Block], rules r: RangePlanner.Rules, small: Int = 30) -> [RangePlanner.Block] {
        let sorted = blocks.sorted { $0.start < $1.start }
        var out: [RangePlanner.Block] = []
        var run: [RangePlanner.Block] = []
        func isSmall(_ b: RangePlanner.Block) -> Bool { b.taskID.hasPrefix("learn-") && b.parts == 1 && b.minutes <= small && itemID(b.link) != nil }
        func flush() {
            defer { run = [] }
            guard run.count > 1 else { out += run; return }
            var g = run[0]
            let total = run.reduce(0) { $0 + $1.minutes }
            g.end = g.start.addingTimeInterval(Double(total) * 60)
            let names = run.map { short($0.title) }
            g.title = "Tide Learn · " + names.enumerated().map { i, n in i == 0 ? n : n.prefix(1).lowercased() + n.dropFirst() }.joined(separator: ", ")
            g.link = run.dropFirst().reduce(run[0].link ?? "") { l, b in l + "&with=" + StudyPlanner.encode(itemID(b.link) ?? "") }
            g.reason = "From Tide Learn · \(run.count) items in one sitting: " + run.map(\.title).joined(separator: "; ")
            out.append(g)
        }
        for b in sorted {
            if isSmall(b), let last = run.last, last.day == b.day,
               b.start.timeIntervalSince(last.end) <= Double(r.buffer + 5) * 60,
               run.reduce(0, { $0 + $1.minutes }) + b.minutes <= r.maxChunk {
                run.append(b)
                continue
            }
            flush()
            if isSmall(b) { run = [b] } else { out.append(b) }
        }
        flush()
        return out.sorted { $0.start < $1.start }
    }

    /// A Learn title without its kind in front ("Lesson: Dicts" → "Dicts").
    static func short(_ title: String) -> String {
        let t = title.replacingOccurrences(of: "^(lesson|review|practice|maths?|problem|reading)\\s*[:·-]\\s*", with: "", options: [.regularExpression, .caseInsensitive])
        return t.isEmpty ? title : t
    }

    static func week(_ weeks: [TideAPI.LearnWeek]) -> Week {
        var w = Week()
        var seen = Set<String>()
        for wk in weeks {
            for d in wk.days {
                guard let day = Day.date(d.date), seen.insert(d.date).inserted else { continue }
                w.budgets[d.date] = max(0, d.budget)
                for (i, x) in d.items.enumerated() {
                    let l = x.link.flatMap { safe($0) ? $0 : nil } ?? link(item: x.id)
                    w.items.append(Item(id: x.id, kind: x.kind, title: x.title, area: x.area, minutes: max(5, x.minutes), done: x.done, link: l,
                                        peak: x.peak ?? false, splittable: x.splittable ?? false, minChunk: x.minChunk, earliest: x.earliest, latest: x.latest,
                                        priority: max(1, min(3, x.priority ?? 2)), due: x.due, day: day, order: i))
                }
            }
        }
        return w
    }

    // MARK: The best focus hours

    /// Minutes of the day, from…to.
    struct Focus: Equatable { var from: Int; var to: Int; var learned: Bool }

    /// The three hours Tide's history says the owner studies best in (most minutes logged, by hour of day), inside
    /// the study hours; mornings (08:00–11:00) until Tide has logged enough to tell.
    static func focus(hours: [Int]?, rules r: RangePlanner.Rules) -> Focus {
        let lo = minutes(r.studyFrom) ?? 390, hi = minutes(r.studyTo) ?? 1290
        guard let h = hours, h.count == 24, h.reduce(0, +) >= 300 else { return Focus(from: 480, to: 660, learned: false) }
        var best: (Int, Int)?
        for s in 0...21 where s * 60 >= lo - 30 && (s + 3) * 60 <= hi + 30 {
            let sum = h[s] + h[s + 1] + h[s + 2]
            if best == nil || sum > best!.1 { best = (s, sum) }
        }
        guard let (s, _) = best else { return Focus(from: 480, to: 660, learned: false) }
        return Focus(from: max(lo, s * 60), to: min(hi, (s + 3) * 60), learned: true)
    }

    static func minutes(_ hhmm: String?) -> Int? {
        guard let p = hhmm?.split(separator: ":"), p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
        return h * 60 + m
    }

    static func inExams(_ day: Date, _ window: (Date, Date)?) -> Bool {
        guard let (a, b) = window else { return false }
        let d = Calendar.current.startOfDay(for: day)
        return d >= Calendar.current.startOfDay(for: a) && d <= Calendar.current.startOfDay(for: b)
    }

    // MARK: Placing

    struct Placement {
        var blocks: [RangePlanner.Block] = []
        /// Items left out, with why.
        var dropped: [(item: Item, why: String)] = []
    }

    /// Places Tide's items, a day at a time in Tide's order, into what's free after everything else. `taken`:
    /// what's already there (with its buffer); `study`: minutes of other study already on each day (School).
    /// A day holds at most its budget, what the total study limit leaves after School, and (in the exam window)
    /// a short review and the interview problem. When that's less than Tide asked for, the least important go
    /// first (priority 3 before 1, then the last in Tide's order); something due that day is kept longest.
    static func place(_ items: [Item], budgets: [String: Int], frames: [RangePlanner.Frame], taken given: [(Date, Date)], study: [String: Int],
                      rules r: RangePlanner.Rules, focus: Focus, exams: (Date, Date)? = nil, skip: Set<String> = []) -> Placement {
        var out = Placement()
        var taken = given
        let buf = Double(r.buffer) * 60
        let byDay = Dictionary(grouping: items.filter { !$0.done && !skip.contains($0.id) }, by: { Day.key($0.day) })
        for f in frames.sorted(by: { $0.day < $1.day }) {
            let key = Day.key(f.day)
            guard var list = byDay[key]?.sorted(by: { $0.order < $1.order }), !list.isEmpty else { continue }
            guard let (wl, wh) = RangePlanner.window(.study, f, r) else {
                out.dropped += list.map { ($0, "no study time left that day") }; continue
            }
            let exam = inExams(f.day, exams)
            if exam {
                for x in list where !["review", "practice"].contains(x.kind) { out.dropped.append((x, "exam window: only a short review and the interview problem")) }
                list = list.filter { ["review", "practice"].contains($0.kind) }
            }
            var cap = min(budgets[key] ?? list.reduce(0) { $0 + $1.minutes }, max(0, r.studyTotalMaxPerDay - (study[key] ?? 0)))
            if exam { cap = min(cap, r.learnMaxInExams) }
            if f.light < 1 { cap = Int(Double(cap) * f.light) }
            let free = DayPlacer.free(taken, lo: wl, hi: wh).reduce(0) { $0 + RangePlanner.mins($1.0, $1.1) }
            cap = min(cap, free)
            // Too much for the day: the least important go first.
            while list.reduce(0, { $0 + $1.minutes }) > cap, !list.isEmpty {
                let dueToday = { (x: Item) in x.due.map { $0 <= key } ?? false }
                let victim = list.indices.max { a, b in
                    let x = list[a], y = list[b]
                    if dueToday(x) != dueToday(y) { return dueToday(x) }      // due ones are dropped last
                    if x.priority != y.priority { return x.priority < y.priority }
                    return x.order < y.order
                }!
                out.dropped.append((list[victim], exam ? "exam window: Learn is kept short" : "not enough free study time that day"))
                list.remove(at: victim)
            }
            // In Tide's order: each starts after the one before.
            var cursor = wl
            for x in list {
                let lo = max(cursor, Day.at(f.day, x.earliest ?? "") ?? wl, wl)
                let hi = min(wh, Day.at(f.day, x.latest ?? "") ?? wh)
                let gaps = hi > lo ? DayPlacer.free(taken, lo: lo, hi: hi).map { (RangePlanner.roundUp5($0.0), $0.1) }.filter { RangePlanner.mins($0.0, $0.1) >= 5 } : []
                let need = Double(x.minutes) * 60
                var spans: [(Date, Date)] = []
                if x.peak, let fs = Day.at(f.day, String(format: "%02d:%02d", focus.from / 60, focus.from % 60)),
                   let fe = Day.at(f.day, String(format: "%02d:%02d", focus.to / 60, focus.to % 60)) {
                    for g in gaps {
                        let s = max(g.0, fs)
                        if s < fe, s.addingTimeInterval(need) <= g.1 { spans = [(s, s.addingTimeInterval(need))]; break }
                    }
                }
                if spans.isEmpty, let g = gaps.first(where: { $0.1.timeIntervalSince($0.0) >= need }) { spans = [(g.0, g.0.addingTimeInterval(need))] }
                if spans.isEmpty, x.splittable {
                    let chunk = max(15, x.minChunk ?? r.minChunk)
                    var left = x.minutes
                    for g in gaps where left > 0 && spans.count < r.maxPartsPerDay {
                        var take = min(left, RangePlanner.mins(g.0, g.1))
                        if left - take > 0 && left - take < chunk { take = left - chunk }
                        guard take >= chunk else { continue }
                        spans.append((g.0, g.0.addingTimeInterval(Double(take) * 60)))
                        left -= take
                    }
                    if left > 0 { spans = [] }
                }
                guard !spans.isEmpty else {
                    out.dropped.append((x, x.earliest != nil || x.latest != nil ? "no room between \(x.earliest ?? Day.hhmm(wl)) and \(x.latest ?? Day.hhmm(wh))" : "no room that day"))
                    continue
                }
                for (i, s) in spans.enumerated() {
                    var why = ["From Tide Learn", x.area, x.kind].compactMap { $0 }.joined(separator: " · ")
                    if x.peak { why += focus.learned ? " · in your best hours for focus (from Tide)" : " · in the morning, for focus" }
                    var b = RangePlanner.Block(id: "\(x.taskID)#\(i + 1)", taskID: x.taskID, day: key, kind: .study, title: x.title, start: s.0, end: s.1,
                                               reason: why, link: x.link, deadline: Calendar.current.date(byAdding: .day, value: 1, to: f.day))
                    b.part = i + 1; b.parts = spans.count
                    out.blocks.append(b)
                    taken.append((s.0, s.1.addingTimeInterval(buf)))
                }
                cursor = spans.last!.1.addingTimeInterval(buf)
            }
        }
        return out
    }

    /// One "check" warning for what Tide asked for and didn't fit, rather than one per item.
    static func warning(_ dropped: [(item: Item, why: String)]) -> RangePlanner.Warning? {
        guard !dropped.isEmpty else { return nil }
        let lines = dropped.sorted { ($0.item.day, $0.item.order) < ($1.item.day, $1.item.order) }
            .map { "\(Day.dayLabel($0.item.day)): \($0.item.title) (\($0.why))" }
        return .init(id: "learn-dropped", level: .check, title: "\(dropped.count) Tide Learn item\(dropped.count == 1 ? "" : "s") left out",
                     detail: lines.joined(separator: "; ") + ". Tide hears which ones are on the calendar and moves the rest.",
                     fixes: [.init(label: "Make room for Learn", ask: "Make room for my Tide Learn items this week")])
    }

    // MARK: How much time is free

    /// Study minutes really free each day for Tide to size Learn by: the study hours inside the usable day, after
    /// events, classes and the way there (with their buffer), meals, routines and every planned block that isn't
    /// study, at most the total study limit. Study blocks (School and Learn) count as free study time, so placing
    /// Learn never shrinks what Tide is told (no loop). Notes say what the day goes around.
    static func availability(frames: [RangePlanner.Frame], fixed: [RangePlanner.Fixed], anchors: [RangePlanner.Task], studyIDs: Set<String>,
                             rules r: RangePlanner.Rules) -> (days: [String: Int], notes: [String: String]) {
        let buf = Double(r.buffer) * 60
        var days: [String: Int] = [:], notes: [String: String] = [:]
        let busyFixed = fixed.filter { !($0.kind == .planned && $0.id.map(studyIDs.contains) == true) }
        for f in frames {
            let key = Day.key(f.day)
            guard let (wl, wh) = RangePlanner.window(.study, f, r) else { days[key] = 0; continue }
            var busy = busyFixed.map { $0.buffered ? ($0.start.addingTimeInterval(-buf), $0.end.addingTimeInterval(buf)) : ($0.start, $0.end) }
            for t in anchors {
                guard let s = t.at ?? t.target, Calendar.current.isDate(s, inSameDayAs: f.day) else { continue }
                busy.append((s, s.addingTimeInterval(Double(t.minutes) * 60)))
            }
            let gaps = DayPlacer.free(busy, lo: wl, hi: wh)
            // A sitting needs its break after it: a gap gives its length less one buffer, and scraps don't count.
            let free = gaps.reduce(0) { sum, g in
                let m = RangePlanner.mins(g.0, g.1) - (g.1 < wh ? r.buffer : 0)
                return sum + (m >= 15 ? m : 0)
            }
            days[key] = max(0, min(free, r.studyTotalMaxPerDay))
            let around = busyFixed.filter { Calendar.current.isDate($0.start, inSameDayAs: f.day) && $0.kind != .travel && $0.kind != .routine }
                .sorted { $0.start < $1.start }.map { "\($0.title) \(Day.hhmm($0.start))–\(Day.hhmm($0.end))" }
            if !around.isEmpty { notes[key] = around.joined(separator: ", ") }
        }
        return (days, notes)
    }

    /// A short stable hash of what Tide was told, so the half-hourly sync only sends when the numbers changed.
    static func hash(_ days: [String: Int], _ notes: [String: String]) -> String {
        let text = days.keys.sorted().map { "\($0)=\(days[$0]!)|\(notes[$0] ?? "")" }.joined(separator: "\n")
        var h: UInt64 = 14695981039346656037
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }

    // MARK: Re-planning

    struct Revision {
        var keep: [RangePlanner.Block] = []
        var fresh: [RangePlanner.Block] = []
        var changes: [Replanner.Change] = []
        var drops: [String] = []
        var dropped: [(item: Item, why: String)] = []
    }

    /// Learn blocks against Tide's latest week. Blocks over (happened or missed) stay as the record: Tide moves
    /// what was missed on its own re-plan, and the item comes back here on a later day. Blocks still ahead stay
    /// unless Tide took the item off or it's done, or something that isn't Learn (School, a meeting) now needs
    /// the time. Then every item in the week with no block is placed: what Tide moved, and what's new.
    /// `week` nil (Tide didn't answer, or Learn is off): blocks ahead are left as they are.
    static func revise(base: [RangePlanner.Block], week: Week?, frames: [RangePlanner.Frame], taken: [(Date, Date)], study: [String: Int],
                       rules r: RangePlanner.Rules, focus: Focus, exams: (Date, Date)?, context c: Replanner.Context) -> Revision {
        var out = Revision()
        let now = c.now
        let items = Dictionary((week?.items ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var released: [String: (block: RangePlanner.Block, why: String)] = [:]
        var covered = Set<String>()
        var missedItems = Set<String>()
        for var b in base.sorted(by: { $0.start < $1.start }) where b.state != .dropped && !c.gone.contains(b.id) {
            let id = String(b.taskID.dropFirst("learn-".count))
            let all = Set([id] + itemIDs(b.link))
            if let m = c.handMoved[b.id] { b.start = m.start; b.end = m.end; b.day = Day.key(m.start); b.handPlaced = true }
            if b.end <= now {
                out.keep.append(b)
                if c.happened.contains(b.id) { covered.formUnion(all) } else { missedItems.formUnion(all) }
                continue
            }
            if b.start < now || b.handPlaced == true || week == nil { out.keep.append(b); covered.formUnion(all); continue }
            guard let item = items[id], !item.done else {
                let why = items[id]?.done == true ? "done in Tide" : "Tide took it off its week"
                if b.state == .accepted { out.drops.append(b.id) } else if let rep = b.replaces { out.drops.append(rep) }
                out.changes.append(.init(kind: .removed, title: b.title, blockKind: b.kind, was: b.id, from: b.start, fromEnd: b.end, why: why))
                continue
            }
            if let clash = taken.first(where: { $0.0 < b.end && b.start < $0.1 }) {
                released[id] = (b, "other plans need \(Day.hhmm(clash.0))–\(Day.hhmm(clash.1))")
                continue
            }
            if Day.key(item.day) != b.day {
                released[id] = (b, "Tide moved it to \(Day.dayLabel(item.day))")
                continue
            }
            out.keep.append(b)
            covered.formUnion(all)
        }
        guard let week else { return out }
        let today = Calendar.current.startOfDay(for: now)
        let want = week.items.filter { !$0.done && !covered.contains($0.id) && $0.day >= today }
        // Kept Learn blocks count against each day's budget, and their time is taken.
        var budgets = week.budgets
        for b in out.keep where b.end > now { budgets[b.day] = max(0, (budgets[b.day] ?? 0) - b.minutes) }
        let keptTaken = out.keep.map { ($0.start.addingTimeInterval(-Double(r.buffer) * 60), $0.end.addingTimeInterval(Double(r.buffer) * 60)) }
        let placed = place(want, budgets: budgets, frames: frames, taken: taken + keptTaken, study: study, rules: r, focus: focus, exams: exams)
        out.dropped = placed.dropped
        let stamp = String(Int(now.timeIntervalSince1970 / 60) % 1_000_000, radix: 36)
        for (i, var b) in placed.blocks.enumerated() {
            b.id = "\(b.taskID)#r\(stamp)-\(i + 1)"
            let id = String(b.taskID.dropFirst("learn-".count))
            if let (old, why) = released[id] {
                b.replaces = old.state == .accepted ? old.id : old.replaces
                if let gone = b.replaces { out.drops.append(gone) }
                out.changes.append(.init(kind: .moved, title: old.title, blockKind: .study, id: b.id, was: old.id, from: old.start, fromEnd: old.end, to: b.start, toEnd: b.end, why: why))
                released[id] = nil
            } else {
                let why = missedItems.contains(id) ? "it didn't happen; Tide put it on \(Day.dayLabel(b.start))" : "new in Tide Learn"
                out.changes.append(.init(kind: .added, title: b.title, blockKind: .study, id: b.id, to: b.start, toEnd: b.end, why: why, missed: missedItems.contains(id) ? true : nil))
            }
            out.fresh.append(b)
        }
        for (_, x) in released {
            if x.block.state == .accepted { out.drops.append(x.block.id) } else if let rep = x.block.replaces { out.drops.append(rep) }
            out.changes.append(.init(kind: .removed, title: x.block.title, blockKind: .study, was: x.block.id, from: x.block.start, fromEnd: x.block.end,
                                     why: x.why + "; no room for it that day"))
        }
        return out
    }
}
