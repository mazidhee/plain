import Foundation

/// A continuous day: every minute from waking to bed is something, so the plan reads "I'm doing this, I know
/// what's next, and if it's a break it's a break". What's planned or fixed stays as it is; the gaps between
/// become explicit, quietly labelled pieces: a short transition between things, a break after a long stretch
/// of focus (fewer, well-placed breaks, not one after every block), and free time named for what it's good for
/// at that hour. Nothing here is written to the calendar: the flow is drawn around what is. Pure.
enum DayFlow {
    struct Item: Codable, Equatable {
        enum Kind: String, Codable { case buffer, `break`, free }
        var kind: Kind
        var title: String
        var start: Date
        var end: Date
        var day: String
        var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
    }

    /// Something already in the day.
    struct Busy: Equatable {
        var title: String
        var start: Date
        var end: Date
        /// Work, study, a class or a meeting: counts toward the stretch that earns a break.
        var focus: Bool
    }

    /// The gaps between `busy` from `from` to `to`, each filled. A transition is up to `buffer` + 5 minutes; a
    /// stretch of `breakAfter` minutes of focus (small transitions inside it included) is followed by a break;
    /// the rest is free time.
    static func fill(_ busy: [Busy], from: Date, to: Date, buffer: Int = 10, breakAfter: Int = 90, breakMinutes: Int = 15) -> [Item] {
        guard to > from else { return [] }
        let day = Day.key(from)
        let list = busy.filter { $0.end > from && $0.start < to }.sorted { $0.start < $1.start }
        var out: [Item] = []
        var cursor = from
        /// Minutes of focus in a row before the cursor.
        var stretch = 0
        func gap(_ a: Date, _ b: Date, next: Busy?) {
            var a = a
            var m = RangePlanner.mins(a, b)
            guard m > 0 else { return }
            if m <= buffer + 5 {
                let into = next.map { " · then \($0.title)" } ?? ""
                out.append(Item(kind: .buffer, title: m <= 5 ? "Transition" : "Transition · \(m) min\(into)", start: a, end: b, day: day))
                if stretch < breakAfter { stretch = next?.focus == true ? stretch : 0 }
                return
            }
            if stretch >= breakAfter || m <= 30 {
                let take = m <= 30 ? m : min(m, breakMinutes)
                let e = a.addingTimeInterval(Double(take) * 60)
                out.append(Item(kind: .break, title: "Break · \(take) min", start: a, end: e, day: day))
                stretch = 0
                a = e
                m -= take
                guard m > 0 else { return }
                if m <= buffer + 5 { out.append(Item(kind: .buffer, title: "Transition", start: a, end: b, day: day)); return }
            }
            stretch = 0
            out.append(Item(kind: .free, title: freeTitle(a, b, m), start: a, end: b, day: day))
        }
        for b in list {
            if b.start > cursor { gap(cursor, b.start, next: b) }
            if b.end > cursor {
                let s = max(b.start, cursor)
                stretch = b.focus ? stretch + RangePlanner.mins(s, b.end) : 0
                cursor = b.end
            }
        }
        if cursor < to { gap(cursor, to, next: nil) }
        return out
    }

    /// Free time, named for the hour: a slow start, the afternoon, the evening.
    static func freeTitle(_ a: Date, _ b: Date, _ m: Int) -> String {
        let h = Calendar.current.component(.hour, from: a)
        let what: String
        switch h {
        case ..<11: what = "get ahead or ease in"
        case 11..<14: what = "rest, walk or eat slowly"
        case 14..<18: what = "catch up, or rest"
        default: what = "read or rest"
        }
        return "Free · \(what)"
    }

    /// The minutes from `from` to `to` that nothing covers (busy or filled): zero for a continuous day.
    static func uncovered(_ busy: [Busy], _ fills: [Item], from: Date, to: Date) -> Int {
        let spans = busy.map { ($0.start, $0.end) } + fills.map { ($0.start, $0.end) }
        return DayPlacer.free(spans, lo: from, hi: to).reduce(0) { $0 + RangePlanner.mins($1.0, $1.1) }
    }

    /// Fills that overlap something already there or each other (a continuous day has none).
    static func overlaps(_ busy: [Busy], _ fills: [Item]) -> [Item] {
        fills.enumerated().filter { i, f in
            busy.contains { $0.start < f.end && f.start < $0.end } || fills.enumerated().contains { j, g in i != j && g.start < f.end && f.start < g.end }
        }.map(\.element)
    }

    /// What a proposal's day holds, as busy time: its fixed things and every block on it.
    static func busy(day: String, fixed: [RangePlanner.Fixed], blocks: [RangePlanner.Block]) -> [Busy] {
        fixed.filter { Day.key($0.start) == day }.map { Busy(title: $0.title, start: $0.start, end: $0.end, focus: $0.kind == .class || $0.kind == .event) }
            + blocks.filter { $0.day == day && $0.state != .dropped }.map {
                Busy(title: $0.title, start: $0.start, end: $0.end, focus: [.study, .work, .focus, .class].contains($0.kind))
            }
    }
}
