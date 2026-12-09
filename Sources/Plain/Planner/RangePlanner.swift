import Foundation

/// Planning 2.0: lays out several days at once, in code. What has a time (calendar events, classes, routines,
/// blocks already planned) is fixed; work is ranked by deadline slack and priority, padded, cut into chunks
/// between a minimum and a maximum with a buffer around everything, and placed only inside the hours its kind is
/// allowed (study, work, personal) and under each day's limit. The answer is a proposal: blocks with a reason
/// each, plus what is at risk and what could not fit, with ways to fix it. Nothing here writes anywhere.
/// After Motion (slack-first, events always win, chunking, "could not fit"), Morgen (preview, +20% padding)
/// and Reclaim (allowed hours per kind).
enum RangePlanner {
    /// The user's planning rules, from planning.json in Plain's folder (any key left out keeps its default).
    struct Rules: Codable, Equatable {
        var studyFrom = "06:30", studyTo = "21:30"
        var workFrom = "08:00", workTo = "18:00"
        /// Calendar weekdays work may be placed on (1 Sunday … 7 Saturday).
        var workDays = [2, 3, 4, 5, 6]
        var personalFrom = "07:00", personalTo = "21:30"
        /// Most minutes of each kind on one day.
        var studyMaxPerDay = 180
        var studyMaxNearExams = 300
        /// Most study of any kind (School and Tide Learn together) on one day: what Tide is told is free at most.
        var studyTotalMaxPerDay = 360
        /// Tide Learn in the exam window: a short review and the interview problem, at most this long.
        var learnMaxInExams = 45
        var workMaxPerDay = 360
        var personalMaxPerDay = 150
        var minChunk = 30
        var maxChunk = 90
        /// Minutes kept free around events and between blocks.
        var buffer = 10
        /// Estimates are padded by this much (0.2 = +20%).
        var pad = 0.2
        /// Days kept free of new study before the exams, for catching up.
        var spareDays = 2
        /// Study hours per course unit, before difficulty.
        var studyHoursPerUnit = 6.0
        /// How close to the exams the higher study limit applies.
        var nearExamDays = 14
        /// At most this many chunks of one piece of work on a day.
        var maxPartsPerDay = 2
        /// Things areas that count as work.
        var workAreas = ["work"]
        /// Days missed work is spread over when it has no later deadline of its own.
        var catchUpDays = 3
        /// When the plan has to change, small moves (up to two blocks, within their own day, by up to three
        /// hours) are made without asking. Off unless the user turns it on.
        var autoApplySmallMoves = false
        /// Energy: hard study goes in the focus hours, light admin (to-dos, replies) after lunch.
        var focusFrom = "08:00", focusTo = "12:30"
        var adminFrom = "13:30", adminTo = "16:30"
        /// A labelled break after this many minutes of focus in a row (fewer, well-placed breaks).
        var breakAfter = 90
        var breakMinutes = 15
        /// Days planned in detail; the rest of a month plan is coarse (budgets and key blocks).
        var detailDays = 7
        /// Deep work a day on urgent work (the rest of the day is learning and other things).
        var deepWorkPerDay = 150
        /// The owner's own holidays and breaks (over the built-in ones); empty breaks keep Plain's guess.
        var holidays: [Holidays.Entry]? = nil
        var breaks: [Holidays.Break]? = nil
        /// Family time on holidays, and how light a light day is (fraction of the usual study and work).
        var familyFrom = "12:00", familyTo = "18:00"
        var lightDay = 0.5

        static var url: URL { PlainPaths.file("planning.json") }

        /// The saved rules over the defaults.
        static func load(from url: URL = url) -> Rules {
            guard let data = try? Data(contentsOf: url) else { return Rules() }
            return merged(data) ?? Rules()
        }

        static func merged(_ data: Data) -> Rules? {
            guard let user = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Rules())) as? [String: Any] else { return nil }
            let all = base.merging(user) { _, new in new }
            guard let d = try? JSONSerialization.data(withJSONObject: all) else { return nil }
            return try? JSONDecoder().decode(Rules.self, from: d)
        }
    }

    /// Something with a time that work goes around.
    struct Fixed: Codable, Equatable {
        enum Kind: String, Codable { case event, `class`, travel, routine, meal, planned, workout }
        var title: String
        var start: Date
        var end: Date
        var kind: Kind
        /// The plan block it is, for what's already planned (so a re-plan can tell its own blocks apart).
        var id: String?
        /// Why it is where it is when a message moved it: "Leke moved the sync to 15:00 on Teams".
        var why: String? = nil
        /// Keeps `buffer` minutes free on both sides (meetings and classes, not travel or routines).
        var buffered: Bool { kind == .event || kind == .class }
    }

    /// The usable part of a day: after the morning routine, before the wind-down (and not before now).
    struct Frame: Equatable {
        var day: Date; var lo: Date; var hi: Date
        /// How much of the usual study and work the day takes (a light day like Christmas Eve: 0.5; a holiday: 0.25).
        var light: Double = 1
        /// A public holiday or family day: no work is placed.
        var noWork = false
    }

    /// A piece of work to place.
    struct Task: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var kind: BlockKind
        /// Already padded.
        var minutes: Int
        var notBefore: Date?
        var deadline: Date?
        /// 1 is most important.
        var priority = 2
        var splittable = true
        /// A fixed time (Tide's own revision block, a routine at its hour).
        var at: Date?
        /// For meals and routines: the time it's best near, inside notBefore…deadline.
        var target: Date?
        var link: String?
        var thingsID: String?
        var course: String?
        /// Done by this time of day ("12:00"): a to-do the owner named for a part of the day ("Morning workout").
        var byTime: String?
        var reason: String
        /// things, study, tide, mail, school, routine.
        var source: String
        /// Belongs in this range: its deadline is inside it, or it's a dated study session.
        var due = false
        /// Meals, routines and workouts: they shape the day but aren't work.
        var anchor: Bool { at != nil && source == "routine" || target != nil }
    }

    struct Block: Codable, Equatable, Identifiable {
        enum State: String, Codable { case proposed, accepted, dropped }
        var id: String
        var taskID: String
        var day: String
        var kind: BlockKind
        var title: String
        var start: Date
        var end: Date
        var reason: String
        var link: String?
        var thingsID: String?
        var course: String?
        var part = 1
        var parts = 1
        var anchor = false
        var state: State = .proposed
        /// Set when the calendar changed under it after the proposal was made.
        var conflict: String?
        /// The deadline of the work it belongs to, so a re-plan knows how far it may move.
        var deadline: Date?
        /// In a revised plan: the block (already accepted) this one takes the place of.
        var replaces: String?
        /// The user moved it on the calendar themselves: a re-plan never moves it.
        var handPlaced: Bool?
        var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
    }

    struct Fix: Codable, Equatable {
        var label: String
        /// What to tell the assistant to do it.
        var ask: String
    }

    struct Warning: Codable, Equatable, Identifiable {
        enum Level: String, Codable { case risk, nofit, behind, check }
        var id: String
        var level: Level
        var title: String
        var detail: String
        var fixes: [Fix] = []
    }

    struct DayLoad: Codable, Equatable {
        var day: String
        /// Free minutes in the usable day once fixed things are out.
        var free: Int
        var fixed: Int
        /// Planned before (kept) plus proposed.
        var planned: Int
        var study: Int
        var work: Int
        var personal: Int
        /// light, balanced, full, over, off (no usable time left).
        var status: String
    }

    struct Result {
        var blocks: [Block]
        var warnings: [Warning]
        var loads: [DayLoad]
        /// Work that waits for a later range (no deadline inside this one).
        var later: [String]
    }

    enum Bucket: String { case study, work, personal }
    static func bucket(_ k: BlockKind) -> Bucket {
        switch k {
        case .study: return .study
        case .work, .focus: return .work
        default: return .personal
        }
    }

    /// The usable part of a day from the end of the morning routine to the wind-down; once `now` has passed
    /// the start, from a few minutes after now. Nil when nothing is left (planning late at night).
    static func frame(day: Date, start: Date, end: Date, now: Date) -> Frame? {
        let lo = now > start ? max(start, roundUp5(now.addingTimeInterval(5 * 60))) : start
        return lo < end ? Frame(day: Calendar.current.startOfDay(for: day), lo: lo, hi: end) : nil
    }

    static func mins(_ a: Date, _ b: Date) -> Int { Int(b.timeIntervalSince(a) / 60) }
    static func roundUp5(_ d: Date) -> Date { Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 300).rounded(.up) * 300) }
    static func pad(_ minutes: Int, _ rules: Rules) -> Int { Int((Double(minutes) * (1 + rules.pad) / 5).rounded(.up)) * 5 }

    /// The hours a kind may use on a frame's day.
    /// When a to-do the owner named for the morning ("Morning workout") has to be done by.
    static func byTime(_ title: String) -> String? {
        title.range(of: #"\b(morning|breakfast|sunrise)\b"#, options: [.regularExpression, .caseInsensitive]) != nil ? "12:00" : nil
    }

    static func window(_ b: Bucket, _ f: Frame, _ r: Rules) -> (Date, Date)? {
        let (from, to): (String, String)
        switch b {
        case .study: (from, to) = (r.studyFrom, r.studyTo)
        case .work:
            guard !f.noWork, r.workDays.contains(Calendar.current.component(.weekday, from: f.day)) else { return nil }
            (from, to) = (r.workFrom, r.workTo)
        case .personal: (from, to) = (r.personalFrom, r.personalTo)
        }
        guard let a = Day.at(f.day, from), let b = Day.at(f.day, to) else { return nil }
        let lo = max(a, f.lo), hi = min(b, f.hi)
        return hi > lo ? (lo, hi) : nil
    }

    static func cap(_ b: Bucket, on day: Date, _ r: Rules, examFrom: Date?, light: Double = 1) -> Int {
        Int(Double(baseCap(b, on: day, r, examFrom: examFrom)) * light)
    }

    static func baseCap(_ b: Bucket, on day: Date, _ r: Rules, examFrom: Date?) -> Int {
        switch b {
        case .study:
            if let e = examFrom, let d = Calendar.current.dateComponents([.day], from: day, to: e).day, d <= r.nearExamDays { return r.studyMaxNearExams }
            return r.studyMaxPerDay
        case .work: return r.workMaxPerDay
        case .personal: return r.personalMaxPerDay
        }
    }

    // MARK: Energy

    /// The order to try a day's gaps in: one that holds the whole chunk before a scrap, and within those the
    /// hours the work suits first: hard study in the focus hours, light admin after lunch. A gap that starts
    /// before the preferred hours is used from where they start, so the morning is kept for focus.
    static func energyOrder(_ gaps: [(Date, Date)], kind: BlockKind, whole: Int, day: Date, _ r: Rules) -> [(Date, Date)] {
        let pref: (Date, Date)? = {
            switch kind {
            case .study, .focus: return Day.at(day, r.focusFrom).flatMap { a in Day.at(day, r.focusTo).map { (a, $0) } }
            case .todo: return Day.at(day, r.adminFrom).flatMap { a in Day.at(day, r.adminTo).map { (a, $0) } }
            default: return nil
            }
        }()
        let fits = gaps.filter { mins($0.0, $0.1) >= whole }, scraps = gaps.filter { mins($0.0, $0.1) < whole }
        guard let (pa, pb) = pref else { return fits + scraps }
        var inside: [(Date, Date)] = [], rest: [(Date, Date)] = []
        for g in fits {
            let s = max(g.0, pa)
            if s < pb, mins(s, g.1) >= whole { inside.append((s, g.1)) } else { rest.append(g) }
        }
        return inside + rest + scraps
    }

    // MARK: Placing

    /// `kept`: blocks of an earlier plan that stay where they are (a re-plan): nothing goes on them or their
    /// break, and their minutes count toward each day's limit.
    static func place(_ tasks: [Task], fixed: [Fixed], frames: [Frame], rules r: Rules, examFrom: Date? = nil, kept: [Block] = []) -> Result {
        let cal = Calendar.current
        let buf = Double(r.buffer) * 60
        var taken: [(Date, Date)] = fixed.map { $0.buffered ? ($0.start.addingTimeInterval(-buf), $0.end.addingTimeInterval(buf)) : ($0.start, $0.end) }
        taken += kept.map { $0.anchor ? ($0.start, $0.end) : ($0.start.addingTimeInterval(-buf), $0.end.addingTimeInterval(buf)) }
        var blocks: [Block] = []
        var warnings: [Warning] = []
        var later: [String] = []
        var load: [String: [Bucket: Int]] = [:]
        var partsOn: [String: Int] = [:]
        for k in kept where !k.anchor {
            load[k.day, default: [:]][bucket(k.kind), default: 0] += k.minutes
            partsOn["\(k.taskID)|\(k.day)", default: 0] += 1
        }
        var left: [String: Int] = Dictionary(tasks.map { ($0.id, $0.minutes) }, uniquingKeysWith: { a, _ in a })
        let frameFor: [String: Frame] = Dictionary(frames.map { (Day.key($0.day), $0) }, uniquingKeysWith: { a, _ in a })
        let order = Dictionary(tasks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })

        func free(_ a: Date, _ b: Date) -> [(Date, Date)] {
            DayPlacer.free(taken, lo: a, hi: b).map { (roundUp5($0.0), $0.1) }.filter { mins($0.0, $0.1) >= 5 }
        }
        func add(_ t: Task, _ s: Date, _ e: Date, note: String? = nil) {
            let key = Day.key(s)
            blocks.append(Block(id: "\(t.id)#\(blocks.filter { $0.taskID == t.id }.count + 1)", taskID: t.id, day: key, kind: t.kind,
                                title: t.title, start: s, end: e, reason: [t.reason, note].compactMap { $0 }.joined(separator: " · "),
                                link: t.link, thingsID: t.thingsID, course: t.course, anchor: t.anchor, deadline: t.deadline))
            // Anchors (meals, routines) need no break after them; work does.
            taken.append((s, t.anchor ? e : e.addingTimeInterval(buf)))
            if !t.anchor { load[key, default: [:]][bucket(t.kind), default: 0] += mins(s, e) }
            partsOn["\(t.id)|\(key)", default: 0] += 1
            left[t.id, default: 0] -= mins(s, e)
        }
        func days(for t: Task) -> [Frame] {
            frames.filter { f in
                (t.notBefore.map { cal.startOfDay(for: $0) <= f.day } ?? true) && (t.deadline.map { f.day < $0 } ?? true)
            }
        }
        /// The kind's free minutes before the deadline: how much room the task has.
        func room(_ t: Task) -> Int {
            days(for: t).reduce(0) { sum, f in
                guard let (wl, wh) = window(bucket(t.kind), f, r) else { return sum }
                let a = max(wl, t.notBefore ?? wl), b = min(wh, t.deadline ?? wh, t.byTime.flatMap { Day.at(f.day, $0) } ?? wh)
                guard b > a else { return sum }
                let capLeft = cap(bucket(t.kind), on: f.day, r, examFrom: examFrom, light: f.light) - (load[Day.key(f.day)]?[bucket(t.kind)] ?? 0)
                return sum + min(max(0, capLeft), free(a, b).reduce(0) { $0 + mins($1.0, $1.1) })
            }
        }

        // 1. Fixed times: as fixed as a meeting, unless something real is already there.
        for t in tasks where t.at != nil {
            let s = t.at!, e = s.addingTimeInterval(Double(t.minutes) * 60)
            guard frameFor[Day.key(s)] != nil else { left[t.id] = 0; continue }
            if taken.contains(where: { $0.0 < e && s < $0.1 }) {
                if t.source == "routine" { left[t.id] = 0; continue }
                // Tide's block clashes: place it as flexible work on that day instead.
                continue
            }
            add(t, s, e)
        }
        // 2. Meals and routines near their usual time.
        for t in tasks where t.at == nil && t.target != nil {
            guard let lo = t.notBefore, let hi = t.deadline, let target = t.target else { continue }
            var best: Date?
            for g in free(lo, hi) where mins(g.0, g.1) >= t.minutes {
                var s = g.0
                while s.addingTimeInterval(Double(t.minutes) * 60) <= g.1 {
                    if best == nil || abs(s.timeIntervalSince(target)) < abs(best!.timeIntervalSince(target)) { best = s }
                    s = s.addingTimeInterval(5 * 60)
                }
            }
            if let s = best { add(t, s, s.addingTimeInterval(Double(t.minutes) * 60)) }
            else {
                left[t.id] = 0
                warnings.append(Warning(id: "anchor-\(t.id)", level: .check, title: "No room for \(t.title.lowercased()) on \(Day.dayLabel(lo))",
                                        detail: "The day is full around the time you usually have it.",
                                        fixes: [Fix(label: "Shorten something", ask: "Make room for \(t.title.lowercased()) on \(Day.dayLabel(lo))")]))
            }
        }

        // 3. The rest: least slack first, one chunk at a time, so the most constrained work is never squeezed out.
        var pool = tasks.filter { $0.target == nil && (left[$0.id] ?? 0) > 0 }
        var stuck: [Task] = []
        while !pool.isEmpty {
            let scored = pool.map { t -> (Task, Int) in (t, room(t) - (left[t.id] ?? 0)) }
            let pick = scored.min { a, b in
                if a.0.due != b.0.due { return a.0.due }
                if a.1 != b.1 { return a.1 < b.1 }
                if a.0.priority != b.0.priority { return a.0.priority < b.0.priority }
                let da = a.0.deadline ?? .distantFuture, db = b.0.deadline ?? .distantFuture
                if da != db { return da < db }
                return (order[a.0.id] ?? 0) < (order[b.0.id] ?? 0)
            }!.0
            let want = left[pick.id] ?? 0
            var placed = false
            for f in days(for: pick) {
                let key = Day.key(f.day), b = bucket(pick.kind)
                guard (partsOn["\(pick.id)|\(key)"] ?? 0) < (pick.splittable ? r.maxPartsPerDay : 1),
                      let (wl, wh) = window(b, f, r) else { continue }
                let capLeft = cap(b, on: f.day, r, examFrom: examFrom, light: f.light) - (load[key]?[b] ?? 0)
                let lo = max(wl, pick.notBefore ?? wl), hi = min(wh, pick.deadline ?? wh, pick.byTime.flatMap { Day.at(f.day, $0) } ?? wh)
                guard hi > lo else { continue }
                let maxC = pick.splittable ? r.maxChunk : want
                let minC = pick.splittable ? min(r.minChunk, want) : want
                guard capLeft >= minC else { continue }
                // A gap that holds the whole chunk first, so work isn't cut into a scrap and a rest when a
                // single sitting fits later the same day.
                let whole = min(want, maxC, capLeft)
                let gaps = energyOrder(free(lo, hi), kind: pick.kind, whole: whole, day: f.day, r)
                for g in gaps {
                    let space = mins(g.0, g.1)
                    var take = min(want, maxC, space, capLeft)
                    // Never leave a scrap shorter than a chunk for later.
                    let rest = want - take, least = pick.splittable ? max(15, min(r.minChunk, want / 2)) : 15
                    if rest > 0 && rest < least {
                        if space >= want && capLeft >= want { take = want } else { take -= least - rest }
                    }
                    guard take >= minC, take > 0 else { continue }
                    add(pick, g.0, g.0.addingTimeInterval(Double(take) * 60))
                    placed = true
                    break
                }
                if placed { break }
            }
            if !placed || (left[pick.id] ?? 0) <= 0 {
                pool.removeAll { $0.id == pick.id }
                if (left[pick.id] ?? 0) > 0 { stuck.append(pick) }
            }
        }

        // What didn't fit, and what's tight.
        let lastDay = frames.map(\.day).max()
        let rangeEnd = lastDay.flatMap { cal.date(byAdding: .day, value: 1, to: $0) }
        for t in stuck {
            let miss = left[t.id] ?? t.minutes
            let inRange = t.due || (t.deadline.map { d in rangeEnd.map { d <= $0 } ?? true } ?? false)
            guard inRange else { later.append(t.title); continue }
            let got = t.minutes - miss
            var fixes: [Fix] = []
            if got > 0 { fixes.append(Fix(label: "Do \(Day.duration(got)) of it", ask: "Keep \(got) minutes of \(t.title) and plan the rest after \(t.deadline.map(Day.dayLabel) ?? "this week")")) }
            // Lower-priority work with no deadline in the range is the first thing to move.
            let movable = blocks.filter { b in
                guard !b.anchor, let other = tasks.first(where: { $0.id == b.taskID }), other.id != t.id, !other.due, other.priority >= t.priority else { return false }
                return days(for: t).contains { Day.key($0.day) == b.day }
            }
            if let m = movable.max(by: { $0.minutes < $1.minutes }), m.minutes >= min(miss, r.minChunk) {
                fixes.append(Fix(label: "Move \(m.title) later", ask: "Re-plan without \(m.title) on \(Day.dayLabel(m.start)) so \(t.title) fits"))
            }
            if bucket(t.kind) == .work, let weekend = days(for: t).first(where: { !r.workDays.contains(cal.component(.weekday, from: $0.day)) }) {
                fixes.append(Fix(label: "Use \(Day.dayLabel(weekend.day))", ask: "Plan \(t.title) on \(Day.dayLabel(weekend.day))"))
            }
            if let d = t.deadline, t.source != "study" { fixes.append(Fix(label: "Ask for more time", ask: "Help me ask for more time on \(t.title), due \(Day.dayLabel(d.addingTimeInterval(-60)))")) }
            fixes.append(Fix(label: "Leave it out", ask: "Leave \(t.title) out of the plan"))
            let due = t.deadline.map { " before \(Day.dayLabel($0.addingTimeInterval(-60)))" } ?? " in these days"
            warnings.append(Warning(id: "nofit-\(t.id)", level: .nofit, title: t.title,
                                    detail: got > 0 ? "Only \(Day.duration(got)) of \(Day.duration(t.minutes)) fits\(due)." : "No room for \(Day.duration(t.minutes))\(due).",
                                    fixes: fixes))
        }
        for t in tasks where t.target == nil && !stuck.contains(t) && t.source != "study" && t.source != "tide" {
            guard let d = t.deadline, let last = blocks.filter({ $0.taskID == t.id }).map(\.end).max() else { continue }
            let today = frames.first.map(\.day) ?? cal.startOfDay(for: last)
            if t.reason.lowercased().contains("overdue") {
                warnings.append(Warning(id: "risk-\(t.id)", level: .risk, title: t.title, detail: "\(t.reason). It's first in line: \(Day.dayLabel(blocks.first { $0.taskID == t.id }!.start)).",
                                        fixes: [Fix(label: "Do it now", ask: "Let's do \(t.title) now")]))
            } else if d.timeIntervalSince(last) < 3 * 3600 || cal.isDate(last, inSameDayAs: d.addingTimeInterval(-60)), d > today {
                warnings.append(Warning(id: "risk-\(t.id)", level: .risk, title: t.title, detail: "Finishes \(Day.dayLabel(last)) at \(Day.hhmm(last)), the day it's due. Anything that slips puts it at risk.",
                                        fixes: [Fix(label: "Start it sooner", ask: "Move \(t.title) earlier so it isn't done on the day it's due")]))
            }
        }

        // The load of each day.
        var loads: [DayLoad] = []
        for f in frames {
            let key = Day.key(f.day)
            let inDay = fixed.filter { $0.end > f.lo && $0.start < f.hi }
            let fixedMin = inDay.filter { $0.kind != .planned }.reduce(0) { $0 + mins(max(f.lo, $1.start), min(f.hi, $1.end)) }
            let keptMin = inDay.filter { $0.kind == .planned }.reduce(0) { $0 + mins(max(f.lo, $1.start), min(f.hi, $1.end)) }
            let busy = fixed.map { ($0.start, $0.end) }
            let freeMin = DayPlacer.free(busy, lo: f.lo, hi: f.hi).reduce(0) { $0 + mins($1.0, $1.1) } + keptMin
            let mine = (blocks + kept).filter { $0.day == key && !$0.anchor }
            let byB: (Bucket) -> Int = { b in mine.filter { bucket($0.kind) == b }.reduce(0) { $0 + $1.minutes } }
            let planned = keptMin + mine.reduce(0) { $0 + $1.minutes }
            let ratio = freeMin > 0 ? Double(planned) / Double(freeMin) : (planned > 0 ? 2 : 0)
            let status = freeMin < 30 ? "off" : ratio < 0.4 ? "light" : ratio < 0.8 ? "balanced" : ratio <= 1.0 ? "full" : "over"
            loads.append(DayLoad(day: key, free: freeMin, fixed: fixedMin, planned: planned, study: byB(.study), work: byB(.work), personal: byB(.personal), status: status))
        }

        // A day that couldn't hold everything due on it is over, however much of it is free.
        let overDays = Set(stuck.filter { t in warnings.contains { $0.id == "nofit-\(t.id)" } }.flatMap { days(for: $0).map { Day.key($0.day) } })
        for i in loads.indices where overDays.contains(loads[i].day) && loads[i].status != "off" { loads[i].status = "over" }

        // Several chunks of one task are numbered, so each block says which part it is.
        let counts = Dictionary(grouping: blocks.filter { !$0.anchor }, by: \.taskID).mapValues(\.count)
        blocks.sort { $0.start < $1.start }
        var seen: [String: Int] = [:]
        for i in blocks.indices where !blocks[i].anchor {
            let n = counts[blocks[i].taskID] ?? 1
            seen[blocks[i].taskID, default: 0] += 1
            blocks[i].part = seen[blocks[i].taskID]!
            blocks[i].parts = n
        }
        return Result(blocks: blocks, warnings: warnings, loads: loads, later: later)
    }
}
