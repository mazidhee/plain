import Foundation

/// Places a day's work in code, so clock arithmetic is never the model's job. Wren says WHAT matters (each
/// item with its length, a loose window, a deadline, whether it can split); this fits it around what's fixed.
/// After the open-source schedulers: Super Productivity (free intervals between merged blockers, work flowing
/// in order and splitting around them), TaskCheck (chunks no longer than a cap), and deadline-first ordering
/// (least slack first). Deterministic, so the same inputs always give the same day.
enum DayPlacer {
    enum Window: String, Codable { case morning, midday, afternoon, evening, any }

    struct Item: Equatable {
        var title: String
        var kind: BlockKind = .focus
        var minutes: Int
        var window: Window = .any
        /// "HH:MM": a fixed start (dinner at 19:00, a run at 18:00).
        var at: Date?
        var notBefore: Date?
        var deadline: Date?
        /// 1 is most important.
        var priority = 2
        var mustToday = true
        var splittable = false
        var minChunk = 30
        var maxChunk = 90
        var note: String?
        var thingsID: String?
        /// The time it's best near (dinner around 19:00); without one, the earliest free time in its window.
        var target: Date?
        /// Opaque caller identity used to map placements back to their source.
        var placementID: String? = nil
    }

    struct Placed: Equatable { var item: Item; var start: Date; var end: Date }

    struct Result { var placed: [Placed]; var unplaced: [(Item, String)] }

    /// The window's stretch of the day.
    static func range(_ w: Window, lo: Date, hi: Date, on day: Date) -> (Date, Date) {
        func t(_ h: Int, _ m: Int = 0) -> Date { Day.at(day, h, m) ?? lo }
        switch w {
        case .morning: return (lo, t(12))
        case .midday: return (t(11, 30), t(14, 30))
        case .afternoon: return (t(12), t(17, 30))
        case .evening: return (t(17), hi)
        case .any: return (lo, hi)
        }
    }

    /// Free stretches between `lo` and `hi` once `busy` is taken out.
    static func free(_ busy: [(Date, Date)], lo: Date, hi: Date) -> [(Date, Date)] {
        let merged = busy.filter { $0.1 > lo && $0.0 < hi }.sorted { $0.0 < $1.0 }.reduce(into: [(Date, Date)]()) { acc, b in
            if let last = acc.last, b.0 <= last.1 { acc[acc.count - 1].1 = max(last.1, b.1) } else { acc.append(b) }
        }
        var out: [(Date, Date)] = []
        var t = lo
        for b in merged {
            if b.0 > t { out.append((t, min(b.0, hi))) }
            t = max(t, b.1)
        }
        if hi > t { out.append((t, hi)) }
        return out.filter { $0.1.timeIntervalSince($0.0) >= 5 * 60 }
    }

    static func place(_ items: [Item], busy: [(Date, Date)], lo: Date, hi: Date, on day: Date) -> Result {
        var taken = busy
        var placed: [Placed] = []
        var unplaced: [(Item, String)] = []
        let mins: (Date, Date) -> Int = { Int($1.timeIntervalSince($0) / 60) }

        // Fixed-time items first: they're as fixed as a meeting.
        for i in items where i.at != nil {
            let s = i.at!, e = s.addingTimeInterval(Double(i.minutes) * 60)
            if s < lo || e > hi { unplaced.append((i, "\(Day.hhmm(s)) is outside your day")); continue }
            if let c = taken.first(where: { $0.0 < e && s < $0.1 }) { unplaced.append((i, "\(Day.hhmm(s)) clashes with something fixed until \(Day.hhmm(c.1))")); continue }
            placed.append(Placed(item: i, start: s, end: e)); taken.append((s, e))
        }

        // Then the rest: what must happen today, least slack before its deadline, most important, meals early.
        func slack(_ i: Item) -> Int {
            guard let d = i.deadline else { return Int.max / 2 }
            let room = free(taken, lo: max(lo, i.notBefore ?? lo), hi: min(hi, d)).reduce(0) { $0 + mins($1.0, $1.1) }
            return room - i.minutes
        }
        let order = items.filter { $0.at == nil }.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if x.mustToday != y.mustToday { return x.mustToday }
            if (x.kind == .meal) != (y.kind == .meal) { return x.kind == .meal }
            let sx = slack(x), sy = slack(y)
            if sx != sy { return sx < sy }
            if x.priority != y.priority { return x.priority < y.priority }
            return a.offset < b.offset
        }.map(\.element)

        for item in order {
            var left = item.minutes
            let maxC = item.splittable ? max(item.minChunk, item.maxChunk) : item.minutes
            let minC = item.splittable ? min(item.minChunk, item.minutes) : item.minutes
            let lower = max(lo, item.notBefore ?? lo), upper = min(hi, item.deadline ?? hi)
            let (wl, wh) = range(item.window, lo: lo, hi: hi, on: day)
            var outside = false
            // Its window first, then anywhere it's allowed (said so).
            for pass in 0..<2 where left > 0 {
                let a = pass == 0 ? max(lower, wl) : lower, b = pass == 0 ? min(upper, wh) : upper
                guard b > a else { continue }
                var progress = true
                while left > 0 && progress {
                    progress = false
                    // An item with a target time takes the free start nearest it, whole.
                    if let target = item.target, !item.splittable {
                        var best: Date?
                        for g in free(taken, lo: a, hi: b) where mins(g.0, g.1) >= left {
                            var t = g.0
                            while t.addingTimeInterval(Double(left) * 60) <= g.1 {
                                if best == nil || abs(t.timeIntervalSince(target)) < abs(best!.timeIntervalSince(target)) { best = t }
                                t = t.addingTimeInterval(5 * 60)
                            }
                        }
                        if let s = best {
                            let e = s.addingTimeInterval(Double(left) * 60)
                            placed.append(Placed(item: item, start: s, end: e)); taken.append((s, e))
                            left = 0; if pass == 1 { outside = true }
                        }
                        break
                    }
                    for g in free(taken, lo: a, hi: b) {
                        var s = g.0
                        // A break after 90 minutes of back-to-back focus.
                        if item.kind != .meal, run(ending: s, in: placed) >= 90 { s = s.addingTimeInterval(10 * 60) }
                        let room = mins(s, g.1)
                        let want = min(left, maxC)
                        guard room >= min(minC, left) else { continue }
                        var take = min(want, room)
                        // Never leave a scrap under 15 minutes for later.
                        if left - take > 0 && left - take < 15 && room >= left { take = left }
                        let e = s.addingTimeInterval(Double(take) * 60)
                        placed.append(Placed(item: item, start: s, end: e)); taken.append((s, e))
                        left -= take
                        if pass == 1 { outside = true }
                        progress = true
                        break
                    }
                }
            }
            if left > 0 {
                let why = item.deadline.map { "no free time left before \(Day.hhmm($0))" } ?? "no free time left"
                unplaced.append((Item(title: item.title, kind: item.kind, minutes: left, window: item.window, priority: item.priority,
                                      mustToday: item.mustToday, note: item.note, thingsID: item.thingsID, placementID: item.placementID),
                                 left == item.minutes ? why : "\(left) min of it didn't fit (\(why))"))
            } else if outside && item.window != .any {
                placed = placed.map { p in
                    guard p.item == item else { return p }
                    var q = p; q.item.note = [p.item.note, "outside the \(item.window.rawValue), the only room"].compactMap { $0 }.joined(separator: " · "); return q
                }
            }
        }
        return Result(placed: placed.sorted { $0.start < $1.start }, unplaced: unplaced)
    }

    /// Minutes of non-meal blocks running back to back up to `t`.
    static func run(ending t: Date, in placed: [Placed]) -> Int {
        var total = 0, edge = t
        while let p = placed.first(where: { abs($0.end.timeIntervalSince(edge)) < 60 && $0.item.kind != .meal }) {
            total += Int(p.end.timeIntervalSince(p.start) / 60); edge = p.start
        }
        return total
    }
}
