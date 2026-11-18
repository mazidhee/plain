import Foundation

// The rules that keep a day's plan true: what's been ticked off, where each block really fits, and
// what a replan keeps. Free of UI, clocks and the network so the self-test covers every case.

extension PlanBlock {
    /// Ticked off: the block's own to-do, or every to-do inside it.
    var isDone: Bool {
        if done == true { return true }
        if let items, !items.isEmpty { return items.allSatisfy { $0.done == true } }
        return false
    }

    /// Every Things to-do this block stands for.
    var thingsIDs: [String] { ([thingsID].compactMap { $0 } + (items ?? []).map(\.thingsID)).filter { !$0.isEmpty } }

    /// Something really happened in it, so a replan must keep it.
    var happened: Bool { started || done == true || (items ?? []).contains { $0.done == true } }
}

/// Things 4 is where to-dos live; the plan mirrors its ticks both ways.
enum TickSync {
    struct Result: Equatable {
        var plan: DayPlan
        /// Titles newly ticked off from Things (or the phone).
        var ticked: [String] = []
        /// Titles reopened in Things.
        var reopened: [String] = []
        var changed: Bool { !ticked.isEmpty || !reopened.isEmpty }
    }

    /// Applies Things' state to the plan. `completed` and `open` are Things ids; ids in `pending` were
    /// just ticked here and are still on their way to Things, so a stale read can't undo them.
    /// An id in neither set (deleted, or not read) is left as it is.
    static func reconcile(_ plan: DayPlan, completed: Set<String>, open: Set<String>, pending: Set<String> = []) -> Result {
        var r = Result(plan: plan)
        func state(_ id: String, was: Bool) -> Bool? {
            guard !pending.contains(id) else { return nil }
            if completed.contains(id) && !was { return true }
            if open.contains(id) && was { return false }
            return nil
        }
        for i in r.plan.blocks.indices {
            if let id = r.plan.blocks[i].thingsID, r.plan.blocks[i].items?.isEmpty ?? true,
               let now = state(id, was: r.plan.blocks[i].done == true) {
                r.plan.blocks[i].done = now
                (now ? { r.ticked.append(r.plan.blocks[i].title) } : { r.reopened.append(r.plan.blocks[i].title) })()
            }
            for j in (r.plan.blocks[i].items ?? []).indices {
                let item = r.plan.blocks[i].items![j]
                guard let now = state(item.thingsID, was: item.done == true) else { continue }
                r.plan.blocks[i].items![j].done = now
                (now ? { r.ticked.append(item.title) } : { r.reopened.append(item.title) })()
            }
        }
        r.ticked = unique(r.ticked)
        r.reopened = unique(r.reopened)
        return r
    }

    /// Sets one to-do done or not everywhere it appears in the plan. Returns nil when it isn't there.
    static func set(_ id: String, done: Bool, in plan: DayPlan) -> DayPlan? {
        var p = plan, found = false
        for i in p.blocks.indices {
            if p.blocks[i].thingsID == id, p.blocks[i].items?.isEmpty ?? true { p.blocks[i].done = done; found = true }
            for j in (p.blocks[i].items ?? []).indices where p.blocks[i].items![j].thingsID == id {
                p.blocks[i].items![j].done = done; found = true
            }
        }
        return found ? p : nil
    }

    static func unique(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }
}

/// Puts blocks where they really fit: inside the day, after now, never over a wall or each other.
/// A block that collides moves to the nearest free slot instead of disappearing; one that can't fit
/// anywhere is reported, never dropped in silence.
struct PlanRepair {
    struct Result {
        var placed: [PlanBlock] = []
        /// Moved from where it was asked for: title, and the new start.
        var moved: [(title: String, to: Date)] = []
        /// Asked for, but no room on the day.
        var didntFit: [PlanBlock] = []
    }

    /// The day's edges.
    var lo: Date
    var hi: Date
    /// Taken already: calendar events, and blocks that already happened.
    var walls: [PlanBlock] = []
    /// Times snap to this many minutes.
    var grid = 5
    /// The shortest a work block may be squeezed to before it counts as not fitting.
    var minMinutes = 25

    func snap(_ d: Date) -> Date {
        let s = Double(grid * 60)
        return Date(timeIntervalSinceReferenceDate: (d.timeIntervalSinceReferenceDate / s).rounded() * s)
    }

    /// The first grid time at or after `d`.
    func snapUp(_ d: Date) -> Date {
        let s = Double(grid * 60)
        return Date(timeIntervalSinceReferenceDate: (d.timeIntervalSinceReferenceDate / s).rounded(.up) * s)
    }

    func place(_ wanted: [PlanBlock]) -> Result {
        var r = Result()
        var taken: [(Date, Date)] = walls.map { ($0.start, $0.end) }
        func free(_ s: Date, _ e: Date) -> Bool { s >= lo && e <= hi && !taken.contains { $0.0 < e && s < $0.1 } }
        var used = Set<String>()
        // Life and fixed-time blocks first (they are anchored to a time), then work, in time order.
        let order = wanted.enumerated().sorted { a, b in
            let pa = a.element.kind.isLife ? 0 : 1, pb = b.element.kind.isLife ? 0 : 1
            return pa != pb ? pa < pb : a.element.start < b.element.start
        }.map(\.element)
        for var b in order {
            // A to-do lives in one block only; repeats inside a block or across blocks go.
            if let items = b.items {
                var kept: [BlockItem] = []
                for it in items where !it.thingsID.isEmpty ? used.insert(it.thingsID).inserted : !kept.contains(where: { $0.title == it.title }) {
                    kept.append(it)
                }
                b.items = kept.isEmpty ? nil : kept
            }
            if let id = b.thingsID, b.items == nil, !used.insert(id).inserted { continue }
            var s = snap(b.start), e = snap(b.end)
            if e <= s { e = s.addingTimeInterval(Double(grid * 60)) }
            let len = e.timeIntervalSince(s)
            if s < lo { s = snapUp(lo); e = s.addingTimeInterval(len) }
            if free(s, e) {
                b.start = s; b.end = e
                r.placed.append(b); taken.append((s, e))
                continue
            }
            // A break that collides is filler: let it go.
            if b.kind == .rest { continue }
            if let (ns, ne) = nearest(len, around: s, free: free) ?? squeezed(len, around: s, free: free) {
                if abs(ns.timeIntervalSince(b.start)) >= Double(grid * 60) { r.moved.append((b.title, ns)) }
                b.start = ns; b.end = ne
                r.placed.append(b); taken.append((ns, ne))
            } else {
                r.didntFit.append(b)
            }
        }
        r.placed.sort { $0.start < $1.start }
        return r
    }

    /// The free slot of the same length closest to where it was asked for (later wins a tie).
    private func nearest(_ len: TimeInterval, around s: Date, free: (Date, Date) -> Bool) -> (Date, Date)? {
        let step = Double(grid * 60)
        let span = hi.timeIntervalSince(lo)
        var k = 1.0
        while k * step <= span {
            let later = s.addingTimeInterval(k * step), earlier = s.addingTimeInterval(-k * step)
            if free(later, later.addingTimeInterval(len)) { return (later, later.addingTimeInterval(len)) }
            if earlier >= lo, free(earlier, earlier.addingTimeInterval(len)) { return (earlier, earlier.addingTimeInterval(len)) }
            k += 1
        }
        return nil
    }

    /// No room at full length: the longest free stretch of at least `minMinutes`, nearest first.
    private func squeezed(_ len: TimeInterval, around s: Date, free: (Date, Date) -> Bool) -> (Date, Date)? {
        let step = Double(grid * 60), min = Double(minMinutes * 60)
        guard len > min else { return nil }
        var best: (Date, Date)?
        var t = lo
        while t.addingTimeInterval(min) <= hi {
            if free(t, t.addingTimeInterval(min)) {
                var e = t.addingTimeInterval(min)
                while e.addingTimeInterval(step) <= t.addingTimeInterval(len), free(t, e.addingTimeInterval(step)) { e = e.addingTimeInterval(step) }
                if best == nil || e.timeIntervalSince(t) > best!.1.timeIntervalSince(best!.0) + 1
                    || (e.timeIntervalSince(t) == best!.1.timeIntervalSince(best!.0) && abs(t.timeIntervalSince(s)) < abs(best!.0.timeIntervalSince(s))) {
                    best = (t, e)
                }
            }
            t = t.addingTimeInterval(step)
        }
        return best
    }

    /// A replan of a day that already has a plan: what happened stays, what was only planned is
    /// replaced. Past blocks that never started are superseded (kept aside, not shown, not counted),
    /// and to-dos already done drop out of the new blocks.
    /// With `repair`, the new blocks are re-placed around what's kept, so nothing overlaps.
    static func replan(old: DayPlan, new: DayPlan, now: Date, repair: PlanRepair? = nil) -> DayPlan {
        var out = new
        let mine = old.blocks.filter { !$0.isFixed }
        // Kept: anything that happened, and anything skipped on purpose that's already over.
        let kept = mine.filter { $0.happened || ($0.skipped && $0.end <= now) }
        let keptIDs = Set(kept.map(\.id))
        let newIDs = Set(new.blocks.map(\.id))
        out.superseded = (old.superseded ?? []) + mine.filter { !keptIDs.contains($0.id) && !newIDs.contains($0.id) }
        if out.superseded?.isEmpty == true { out.superseded = nil }
        let doneIDs = Set(kept.flatMap { b in
            (b.done == true ? [b.thingsID].compactMap { $0 } : []) + (b.items ?? []).filter { $0.done == true }.map(\.thingsID)
        })
        var fresh = new.blocks.filter { !keptIDs.contains($0.id) }
        for i in fresh.indices {
            fresh[i].items = fresh[i].items?.filter { !doneIDs.contains($0.thingsID) }
            if fresh[i].items?.isEmpty == true { fresh[i].items = nil }
        }
        fresh.removeAll { b in b.items == nil && b.thingsID.map(doneIDs.contains) == true }
        if var repair {
            let fixed = fresh.filter(\.isFixed), wanted = fresh.filter { !$0.isFixed }
            repair.walls += kept + fixed.filter { $0.state != .removed && $0.busy }
            let r = repair.place(wanted)
            fresh = fixed + r.placed
            let missed = r.didntFit.map(\.title)
            out.didntFit = missed.isEmpty ? nil : missed
        }
        out.blocks = (kept + fresh).sorted { $0.start < $1.start }
        return out
    }
}
