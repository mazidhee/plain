import Foundation

/// Re-planning: when something moves under a plan (an event lands on a block, a class moves, a deadline comes
/// earlier, a block passes without happening), a revised plan that changes as little as possible. Blocks that
/// are still fine stay exactly where they are; only the ones that broke, plus new work due in these days, are
/// placed again, around everything that stays. Blocks the user moved on the calendar themselves are never moved:
/// if one now clashes, the revision says so instead. Pure: the planner gathers the inputs and decides when to
/// look (`decide`, so it doesn't nag), and nothing is written until the user accepts.
enum Replanner {
    struct Change: Codable, Equatable {
        enum Kind: String, Codable { case moved, added, removed }
        var kind: Kind
        var title: String
        var blockKind: BlockKind
        /// The block in the revised plan (moved, added).
        var id: String?
        /// The block it was (moved, removed).
        var was: String?
        var from: Date?
        var fromEnd: Date?
        var to: Date?
        var toEnd: Date?
        var why: String
        /// It's here because it didn't happen (a missed session or block).
        var missed: Bool?
    }

    struct Context {
        var now: Date
        /// Blocks that really happened (started or ticked off), by id.
        var happened: Set<String> = []
        /// Accepted blocks the user moved on the calendar themselves, to where they put them.
        var handMoved: [String: DateInterval] = [:]
        /// Accepted blocks the user took off the calendar: left off, not put back.
        var gone: Set<String> = []
        /// Open Things to-dos (nil when Things didn't answer: nothing is taken off then).
        var openThings: Set<String>?
        /// Look back at blocks whose time passed since this (the day-end pass); otherwise the past is left alone.
        var missedSince: Date?
        /// …up to this (default now): the morning look doesn't count what ended a moment ago.
        var missedUntil: Date?
        /// Minutes logged in Tide per day (YYYY-MM-DD): study blocks on a day with that much study aren't missed.
        var tideMinutes: [String: Int] = [:]
        var examFrom: Date?
        /// Days missed work is spread over (when it has no later deadline of its own).
        var catchUpDays = 3
    }

    struct Revision {
        var blocks: [RangePlanner.Block]
        var changes: [Change]
        var warnings: [RangePlanner.Warning]
        var loads: [RangePlanner.DayLoad]
        var later: [String]
        /// Accepted blocks to take off the calendar when the revision is applied.
        var drops: [String]
    }

    static let workKinds: Set<BlockKind> = [.study, .work, .todo, .focus]
    /// Sources whose new work, due in these days, joins a revision (study sessions are paced by the study plan).
    static let newSources: Set<String> = ["things", "mail", "tide", "capture"]

    static func overlaps(_ a0: Date, _ a1: Date, _ b0: Date, _ b1: Date) -> Bool { a0 < b1 && b0 < a1 }

    static func revise(base: [RangePlanner.Block], tasks: [RangePlanner.Task], fixed: [RangePlanner.Fixed], frames: [RangePlanner.Frame],
                       rules r: RangePlanner.Rules, context c: Context) -> Revision {
        let cal = Calendar.current
        let now = c.now
        let baseIDs = Set(base.map(\.id))
        // What can't move: events, classes, travel, and plan blocks that aren't this plan's (the user's own).
        let hard = fixed.filter { !($0.kind == .planned && $0.id.map(baseIDs.contains) == true) }
        let taskBy = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func clash(_ b: RangePlanner.Block) -> RangePlanner.Fixed? {
            hard.filter { overlaps($0.start, $0.end, b.start, b.end) }.min { $0.start < $1.start }
        }
        // Tide counts a study day as done when it logged at least half of what was planned for study that day.
        var studyPlanned: [String: Int] = [:]
        for b in base where b.kind == .study { studyPlanned[b.day, default: 0] += b.minutes }

        var keep: [RangePlanner.Block] = []
        var released: [(block: RangePlanner.Block, why: String, missed: Bool)] = []
        var removed: [(block: RangePlanner.Block, why: String)] = []
        var warnings: [RangePlanner.Warning] = []

        for var b in base.sorted(by: { $0.start < $1.start }) where b.state != .dropped && !c.gone.contains(b.id) {
            if let m = c.handMoved[b.id] {
                b.start = m.start; b.end = m.end; b.day = Day.key(m.start); b.handPlaced = true
            }
            let hand = b.handPlaced == true
            let isWork = !b.anchor && workKinds.contains(b.kind)
            if b.end <= now {
                // The past stays as it was, except work that didn't happen, looked at once at the day's end.
                let doneInThings = b.thingsID.map { id in c.openThings.map { !$0.contains(id) } ?? false } ?? false
                let studied = b.kind == .study && Double(c.tideMinutes[b.day] ?? 0) >= Double(studyPlanned[b.day] ?? 0) * 0.5 && (c.tideMinutes[b.day] ?? 0) > 0
                if let since = c.missedSince, b.start >= since, b.end <= (c.missedUntil ?? now), isWork, !hand, !c.happened.contains(b.id), !doneInThings, !studied {
                    released.append((b, b.state == .accepted ? "it didn't happen" : "its time passed", true))
                } else { keep.append(b) }
                continue
            }
            if b.start < now { keep.append(b); continue }       // under way
            if let id = b.thingsID, let open = c.openThings, !open.contains(id) { removed.append((b, "done in Things")); continue }
            if let f = clash(b) {
                if hand {
                    keep.append(b)
                    warnings.append(.init(id: "hand-\(b.id)", level: .check, title: b.title,
                                          detail: "You put it at \(Day.hhmm(b.start)) on \(Day.dayLabel(b.start)), and it now clashes with \(f.title). I left it where you put it.",
                                          fixes: [.init(label: "Move it for me", ask: "Move \(b.title) on \(Day.dayLabel(b.start)) so it doesn't clash with \(f.title)")]))
                } else {
                    released.append((b, f.why ?? "\(f.title) is \(Day.dayLabel(f.start)) \(Day.range(f.start, f.end)) now", false))
                }
                continue
            }
            if !b.anchor, !hand, let d = taskBy[b.taskID]?.deadline, b.end > d {
                released.append((b, "it's due \(Day.dayLabel(d.addingTimeInterval(-60))) now", false))
                continue
            }
            keep.append(b)
        }

        // What goes back in: released work for its own minutes only, and new work due in these days.
        var toPlace: [RangePlanner.Task] = []
        let catchUp = cal.date(byAdding: .day, value: c.catchUpDays, to: cal.startOfDay(for: now))!
        var order: [String] = []
        var byTask: [String: [(block: RangePlanner.Block, why: String, missed: Bool)]] = [:]
        for x in released {
            if byTask[x.block.taskID] == nil { order.append(x.block.taskID) }
            byTask[x.block.taskID, default: []].append(x)
        }
        for id in order {
            let list = byTask[id]!
            let first = list[0].block
            if first.anchor {
                // Meals and routines go back near their usual time, when that's still ahead today.
                if let t = taskBy[id], t.target != nil { toPlace.append(t) }
                continue
            }
            let minutes = list.reduce(0) { $0 + $1.block.minutes }
            var t = taskBy[id] ?? RangePlanner.Task(id: id, title: first.title, kind: first.kind, minutes: minutes, deadline: first.deadline,
                                                     link: first.link, thingsID: first.thingsID, course: first.course, reason: first.reason, source: "plan")
            t.minutes = minutes
            t.at = nil; t.target = nil
            t.title = first.title; t.kind = first.kind
            t.link = t.link ?? first.link; t.thingsID = t.thingsID ?? first.thingsID; t.course = t.course ?? first.course
            t.notBefore = nil
            let deadline = t.deadline ?? first.deadline
            if list.contains(where: { $0.missed }) || deadline.map({ $0 <= now.addingTimeInterval(3600) }) ?? true {
                // Missed work is spread over the next few days, or up to its own deadline when that's later.
                t.deadline = deadline.flatMap { $0 > catchUp ? $0 : nil } ?? catchUp
            } else { t.deadline = deadline }
            t.splittable = t.splittable || minutes > r.maxChunk
            t.due = true
            t.priority = list.contains(where: { $0.missed }) ? min(t.priority, 2) : t.priority
            toPlace.append(t)
        }
        let baseTasks = Set(base.map(\.taskID))
        for t in tasks where t.due && t.target == nil && !baseTasks.contains(t.id) && newSources.contains(t.source) && !toPlace.contains(where: { $0.id == t.id }) {
            toPlace.append(t)
        }

        let placed = RangePlanner.place(toPlace, fixed: hard, frames: frames, rules: r, examFrom: c.examFrom, kept: keep)
        let stamp = String(Int(now.timeIntervalSince1970 / 60) % 1_000_000, radix: 36)
        var fresh = placed.blocks.enumerated().map { i, b -> RangePlanner.Block in
            var x = b
            x.id = "\(b.taskID)#r\(stamp)-\(i + 1)"
            x.state = .proposed
            return x
        }

        // The diff: each released block pairs with its work's new block, in time order.
        var changes: [Change] = []
        var drops: [String] = []
        var used = Set<String>()
        for id in order {
            let list = byTask[id]!.sorted { $0.block.start < $1.block.start }
            var mine = fresh.indices.filter { fresh[$0].taskID == id }.sorted { fresh[$0].start < fresh[$1].start }
            for x in list {
                let b = x.block
                // A missed block stays on its (past) day as a record; only blocks still ahead come off.
                if !x.missed { if b.state == .accepted { drops.append(b.id) } else if let rep = b.replaces { drops.append(rep) } }
                if let i = mine.first {
                    mine.removeFirst()
                    used.insert(fresh[i].id)
                    fresh[i].replaces = b.state == .accepted ? b.id : b.replaces
                    if !b.anchor, b.parts > 1 { fresh[i].part = b.part; fresh[i].parts = b.parts }
                    changes.append(Change(kind: .moved, title: b.title, blockKind: b.kind, id: fresh[i].id, was: b.id, from: b.start, fromEnd: b.end,
                                          to: fresh[i].start, toEnd: fresh[i].end, why: x.why, missed: x.missed ? true : nil))
                } else if !b.anchor {
                    changes.append(Change(kind: .removed, title: b.title, blockKind: b.kind, was: b.id, from: b.start, fromEnd: b.end,
                                          why: x.why + "; no room for it before its deadline", missed: x.missed ? true : nil))
                }
            }
        }
        for b in fresh where !used.contains(b.id) && !b.anchor {
            let again = order.contains(b.taskID)
            changes.append(Change(kind: .added, title: b.title, blockKind: b.kind, id: b.id, to: b.start, toEnd: b.end,
                                  why: again ? "the rest of it" : b.reason))
        }
        for x in removed {
            if x.block.state == .accepted { drops.append(x.block.id) } else if let rep = x.block.replaces { drops.append(rep) }
            changes.append(Change(kind: .removed, title: x.block.title, blockKind: x.block.kind, was: x.block.id, from: x.block.start, fromEnd: x.block.end, why: x.why))
        }
        changes.sort { ($0.to ?? $0.from ?? .distantPast) < ($1.to ?? $1.from ?? .distantPast) }

        let blocks = (keep + fresh).sorted { $0.start < $1.start }
        return Revision(blocks: blocks, changes: changes, warnings: warnings + placed.warnings, loads: placed.loads, later: placed.later, drops: drops)
    }

    // MARK: Words

    static func noun(_ k: BlockKind, _ n: Int) -> String {
        let one: String
        switch k {
        case .study: one = "study block"
        case .work, .focus: one = "work block"
        case .todo: one = "to-do"
        case .meal: one = "meal"
        default: one = "block"
        }
        return n == 1 ? one : one + "s"
    }

    /// One sentence for the nudge: "I moved 2 study blocks because ECN 452 is Thu 16:30–18:30 now."
    static func headline(_ changes: [Change]) -> String {
        guard !changes.isEmpty else { return "Nothing in the plan needs to change." }
        // The rest of a moved block (it was split to fit) is part of the move, not new work.
        let moved = changes.filter { $0.kind == .moved }, added = changes.filter { $0.kind == .added && $0.why != "the rest of it" }
        let removed = changes.filter { $0.kind == .removed }
        func what(_ list: [Change]) -> String {
            let kinds = Set(list.map { $0.blockKind == .focus ? .work : $0.blockKind })
            return "\(list.count) \(kinds.count == 1 ? noun(kinds.first!, list.count) : list.count == 1 ? "block" : "blocks")"
        }
        var parts: [String] = []
        if !moved.isEmpty { parts.append("moved \(what(moved))") }
        if !added.isEmpty { parts.append("added \(what(added))") }
        if !removed.isEmpty { parts.append("took \(what(removed)) off") }
        let list = parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts.last! : parts[0]
        let missed = changes.filter { $0.missed == true }
        let because: String
        if !missed.isEmpty, missed.count == changes.filter({ $0.kind != .added }).count {
            let names = Array(Set(missed.map { $0.title })).sorted()
            because = names.count == 1 ? "\(names[0]) didn't happen" : "\(names.count) blocks didn't happen"
        } else if let first = changes.first(where: { $0.kind != .added && $0.missed != true }) {
            because = first.why.replacingOccurrences(of: "; no room for it before its deadline", with: "")
        } else {
            because = added.first.map { "of new work: \($0.title)" } ?? "the plan changed"
        }
        return "I \(list) because \(because)."
    }

    static func line(_ c: Change) -> String {
        func when(_ a: Date?, _ b: Date?) -> String { guard let a, let b else { return "" }; return "\(Day.dayLabel(a)) \(Day.range(a, b))" }
        switch c.kind {
        case .moved: return "Moved \(c.title) from \(when(c.from, c.fromEnd)) to \(when(c.to, c.toEnd)): \(c.why)"
        case .added: return "Added \(c.title), \(when(c.to, c.toEnd)): \(c.why)"
        case .removed: return "Took off \(c.title) (\(when(c.from, c.fromEnd))): \(c.why)"
        }
    }

    /// The same changes give the same key, so one change is surfaced once.
    static func key(_ changes: [Change]) -> String {
        let text = changes.map { "\($0.kind.rawValue)|\($0.was ?? "")|\($0.title)|\(Int($0.to?.timeIntervalSince1970 ?? 0) / 60)" }.sorted().joined(separator: "\n")
        var h: UInt64 = 14695981039346656037
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }

    /// Small enough to move without asking, when the user turned that on: up to two moves, each within its own
    /// day and by at most three hours, nothing missed, added or taken off.
    static func isSmall(_ changes: [Change]) -> Bool {
        guard !changes.isEmpty, changes.count <= 2 else { return false }
        return changes.allSatisfy { c in
            guard c.kind == .moved, c.missed != true, let a = c.from, let b = c.to else { return false }
            return Calendar.current.isDate(a, inSameDayAs: b) && abs(b.timeIntervalSince(a)) <= 3 * 3600
        }
    }

    // MARK: Staying calm

    /// What the watcher remembers between looks.
    struct WatchState: Codable, Equatable {
        /// A change seen once, waiting to settle (the user may still be moving things).
        var pendingKey: String?
        var pendingSince: Date?
        /// The last change surfaced, and when.
        var lastKey: String?
        var lastAt: Date?
        /// Revisions surfaced on `day`.
        var day: String?
        var count: Int?
        /// Changes the user turned down: not offered again.
        var dismissed: [String]?
        /// The last day whose end was looked at for missed blocks.
        var missedDone: String?
        var lastCheck: Date?
    }

    /// Whether to surface a change now. A change has to hold still for `settle` (unless it's urgent: it touches
    /// the next two hours), revisions are at least `gap` apart and at most `perDay` a day, and the same change, or
    /// one the user dismissed, is never offered twice.
    static func decide(_ s: inout WatchState, key: String?, now: Date, urgent: Bool = false,
                       settle: TimeInterval = 5 * 60, gap: TimeInterval = 30 * 60, perDay: Int = 6) -> Bool {
        let today = Day.key(now)
        if s.day != today { s.day = today; s.count = 0 }
        guard let key, !key.isEmpty else { s.pendingKey = nil; s.pendingSince = nil; return false }
        if key == s.lastKey || (s.dismissed ?? []).contains(key) { s.pendingKey = nil; s.pendingSince = nil; return false }
        if s.pendingKey != key { s.pendingKey = key; s.pendingSince = now }
        let settled = urgent || now.timeIntervalSince(s.pendingSince ?? now) >= settle
        let spaced = urgent || s.lastAt.map { now.timeIntervalSince($0) >= gap } ?? true
        guard settled, spaced, (s.count ?? 0) < perDay else { return false }
        s.lastKey = key; s.lastAt = now; s.count = (s.count ?? 0) + 1
        s.pendingKey = nil; s.pendingSince = nil
        return true
    }

    static var watchURL: URL { PlainPaths.file("plan-watch.json") }
    static func loadWatch() -> WatchState { JSONFiles.load(WatchState.self, from: watchURL) ?? WatchState() }
    static func saveWatch(_ s: WatchState) { JSONFiles.save(s, to: watchURL) }
}
