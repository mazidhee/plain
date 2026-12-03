import Foundation

/// What the owner's messages mean for the plan, before anyone accepts anything: a class the class rep cancelled
/// frees its time (and the trip there), a class or meeting moved to a new time sits there instead, and a test,
/// a deadline or a request with a day becomes work due by then. Each effect carries where it came from in a few
/// words ("Leke moved the sync to 15:00 on Teams"), so a revised plan can say why it moved something. Only the
/// plan is touched: the calendar and Things change only when the owner accepts. Pure.
enum PlanSignals {
    struct Effect {
        var fixed: [RangePlanner.Fixed]
        var tasks: [RangePlanner.Task] = []
        /// One line each, for the proposal's sources: "Teams · Leke: sync moved to 15:00".
        var notes: [String] = []
        /// Changes to fixed things the owner should hear about (a class cancelled, a meeting moved).
        var changes: [Replanner.Change] = []
    }

    static func source(_ c: PlanCapture.Item) -> String {
        c.app + (c.chat.map { " (\($0))" } ?? "")
    }

    /// A person by their first name ("Leke Adeyemi" → "Leke"); a role stays as it is ("Class rep").
    static func name(_ from: String) -> String {
        let full = from.components(separatedBy: " · ").first ?? from
        let parts = full.split(separator: " ")
        guard parts.count >= 2, parts.allSatisfy({ $0.first?.isUppercase == true }) else { return full }
        return String(parts[0])
    }

    /// Applies what the messages say to the fixed things of these days and adds the work they ask for.
    static func apply(_ captures: [PlanCapture.Item], fixed given: [RangePlanner.Fixed], days: [Date], now: Date) -> Effect {
        let cal = Calendar.current
        var e = Effect(fixed: given)
        let keys = Set(days.map(Day.key))
        // Oldest first, so a later message about the same thing wins.
        for c in captures.sorted(by: { $0.at < $1.at }) where c.state != "dismissed" {
            let who = name(c.from)
            let day = c.day.flatMap(Day.date) ?? (c.kind == .meetingMove ? cal.startOfDay(for: c.at) : nil)
            switch c.kind {
            case .classChange:
                guard let code = c.course, let d = day, keys.contains(Day.key(d)) else { continue }
                let key = Day.key(d)
                let isMine = { (f: RangePlanner.Fixed) in Day.key(f.start) == key && (f.kind == .class || f.kind == .travel) && School.names(f.title, code) }
                let old = e.fixed.filter { isMine($0) && $0.kind == .class }.min { $0.start < $1.start }
                if c.cancelled == true {
                    guard let old else { continue }
                    e.fixed.removeAll(where: isMine)
                    let why = "\(who) said \(code) is cancelled on \(source(c))"
                    e.notes.append("\(source(c)) · \(who): \(code) cancelled \(Day.dayLabel(d))")
                    e.changes.append(.init(kind: .removed, title: "\(code) class", blockKind: .class, from: old.start, fromEnd: old.end, why: why))
                } else {
                    guard let t = c.time, let s = Day.at(d, t) else { continue }
                    let length = old.map { $0.end.timeIntervalSince($0.start) } ?? 2 * 3600
                    let why = "\(who) moved \(code) to \(Day.hhmm(s))\(c.place.map { " in \($0)" } ?? "") on \(source(c))"
                    if let old, abs(old.start.timeIntervalSince(s)) < 60 { continue }
                    e.fixed.removeAll(where: isMine)
                    e.fixed.append(.init(title: "\(code)\(c.place.map { " · \($0)" } ?? "")", start: s, end: s.addingTimeInterval(length), kind: .class, why: why))
                    e.notes.append("\(source(c)) · \(who): \(code) moved to \(Day.dayLabel(s)) \(Day.hhmm(s))")
                    e.changes.append(.init(kind: .moved, title: "\(code) class", blockKind: .class, from: old?.start, fromEnd: old?.end,
                                           to: s, toEnd: s.addingTimeInterval(length), why: why))
                }
            case .meetingMove:
                guard let d = day, keys.contains(Day.key(d)) else { continue }
                let word = (c.course ?? "meeting").lowercased()
                let key = Day.key(d)
                let candidates = e.fixed.filter { $0.kind == .event && Day.key($0.start) == key }
                let named = candidates.filter { $0.title.lowercased().contains(word) || (word == "stand-up" && $0.title.lowercased().contains("standup")) }
                guard let old = named.min(by: { abs($0.start.timeIntervalSince(c.at)) < abs($1.start.timeIntervalSince(c.at)) }) else { continue }
                if c.cancelled == true {
                    e.fixed.removeAll { $0 == old }
                    e.notes.append("\(source(c)) · \(who): \(old.title) cancelled")
                    e.changes.append(.init(kind: .removed, title: old.title, blockKind: .work, from: old.start, fromEnd: old.end, why: "\(who) cancelled \(old.title) on \(source(c))"))
                    continue
                }
                guard let t = c.time, let s = Day.at(d, t), abs(s.timeIntervalSince(old.start)) >= 60 else { continue }
                let length = old.end.timeIntervalSince(old.start)
                let why = "\(who) moved the \(word) to \(Day.hhmm(s)) on \(source(c))"
                e.fixed.removeAll { $0 == old }
                e.fixed.append(.init(title: old.title, start: s, end: s.addingTimeInterval(length), kind: .event, why: why))
                e.notes.append("\(source(c)) · \(who): \(old.title) moved to \(Day.hhmm(s))")
                e.changes.append(.init(kind: .moved, title: old.title, blockKind: .work, from: old.start, fromEnd: old.end, to: s, toEnd: s.addingTimeInterval(length), why: why))
            case .test, .deadline, .request:
                guard c.isPending else { continue }
                let due = day.flatMap { d -> Date? in
                    // Ready the day before a test; anything else by the end of its day.
                    c.kind == .test ? cal.startOfDay(for: d) : cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: d))
                }
                if let due, due <= now { continue }
                let (kind, minutes, title): (BlockKind, Int, String) = {
                    switch c.kind {
                    case .test: return (.study, 120, "Prepare for \(c.title)")
                    case .deadline: return (c.agent == "work" ? .work : .study, 90, c.title)
                    default: return (.work, 30, c.title)
                    }
                }()
                let soon = due.map { $0.timeIntervalSince(now) < 3 * 86400 } ?? false
                let last = days.last.flatMap { cal.date(byAdding: .day, value: 1, to: $0) }
                e.tasks.append(.init(id: "capture-\(c.id)", title: title, kind: kind, minutes: minutes,
                                     deadline: due ?? (c.kind == .request ? cal.date(byAdding: .day, value: 3, to: cal.startOfDay(for: now)) : nil),
                                     priority: soon ? 1 : 2, splittable: minutes > 60,
                                     reason: "\(who) on \(source(c)): \"\(c.quote.prefix(90))\"", source: "capture",
                                     due: due.map { d in last.map { d <= $0 } ?? true } ?? (c.kind == .request)))
            }
        }
        return e
    }
}
