import Foundation

/// Ticks, placing blocks and replanning: the cases that went wrong on real days.
extension SelfTest {
    static func dayLedger() {
        let day = Day.date("2031-11-18")!
        func at(_ s: String) -> Date { Day.at(day, s)! }
        func blk(_ k: BlockKind, _ t: String, _ a: String, _ e: String, thingsID: String? = nil, items: [BlockItem]? = nil) -> PlanBlock {
            var b = PlanBlock(kind: k, title: t, start: at(a), end: at(e), thingsID: thingsID, busy: k.busyByDefault, state: .kept)
            b.items = items
            return b
        }
        func item(_ id: String, _ t: String, done: Bool? = nil) -> BlockItem { BlockItem(thingsID: id, title: t, minutes: 30, done: done) }

        // Ticks from Things land on the plan.
        var plan = DayPlan(day: "2031-11-18")
        plan.blocks = [
            blk(.work, "Work", "09:00", "10:00", items: [item("a", "Docs"), item("b", "Power BI")]),
            blk(.focus, "Book interview slot", "10:30", "11:00", thingsID: "c"),
            blk(.meal, "Lunch", "12:00", "12:30"),
        ]
        var r = TickSync.reconcile(plan, completed: ["a", "c"], open: ["b"])
        check(r.plan.blocks[0].items?[0].done == true && r.plan.blocks[0].items?[1].done != true, "tick: item ticked in Things shows done")
        check(r.plan.blocks[1].done == true && r.plan.blocks[1].isDone, "tick: a one-task block ticks too")
        check(r.ticked == ["Docs", "Book interview slot"], "tick: says what was ticked", "\(r.ticked)")
        check(!r.plan.blocks[0].isDone, "tick: a block with an open item isn't done")
        r = TickSync.reconcile(r.plan, completed: ["a"], open: ["b", "c"])
        check(r.plan.blocks[1].done == false && r.reopened == ["Book interview slot"], "tick: reopened in Things reopens here", "\(r.reopened)")
        r = TickSync.reconcile(r.plan, completed: [], open: ["a"], pending: ["a"])
        check(r.plan.blocks[0].items?[0].done == true && !r.changed, "tick: a tick on its way to Things isn't undone by a stale read")
        r = TickSync.reconcile(r.plan, completed: [], open: [])
        check(!r.changed, "tick: unknown ids are left alone")
        let both = TickSync.reconcile(plan, completed: ["a", "b"], open: [])
        check(both.plan.blocks[0].isDone, "tick: every item done means the block is done")
        var twice = plan
        twice.blocks.append(blk(.study, "Later", "15:00", "16:00", items: [item("a", "Docs")]))
        let set = TickSync.set("a", done: true, in: twice)
        check(set?.blocks.filter { ($0.items ?? []).contains { $0.thingsID == "a" && $0.done == true } }.count == 2, "tick: set marks every copy")
        check(TickSync.set("zz", done: true, in: plan) == nil, "tick: set on a missing id changes nothing")

        // Old plan files (no done field) still load.
        let old = #"{"day":"2031-11-18","blocks":[{"id":"x","kind":"work","title":"W","start":"2031-11-18T09:00:00Z","end":"2031-11-18T10:00:00Z","source":"wren","busy":true,"state":"kept","started":false,"skipped":false}],"answers":{"windows":[],"wrenDecides":false,"skippedClasses":[],"energy":"normal","priorities":[],"note":""},"reasoning":"","learned":[]}"#
        check((try? JSONFiles.decoder.decode(DayPlan.self, from: Data(old.utf8)))?.blocks.first?.done == nil, "old plans without done still load")

        // Placing: move, don't drop.
        let meeting = PlanBlock(kind: .work, title: "Demo", start: at("14:00"), end: at("16:00"), source: .mac, busy: true, state: .kept)
        let repair = PlanRepair(lo: at("06:00"), hi: at("22:00"), walls: [meeting])
        var p = repair.place([blk(.focus, "Prep demo", "15:00", "15:50")])
        check(p.placed.count == 1 && p.placed[0].start == at("16:00") && p.moved.count == 1, "place: a clash moves to the nearest free time", "\(p.placed.map { Day.hhmm($0.start) })")
        p = repair.place([blk(.focus, "Prep", "13:30", "14:20")])
        check(p.placed.first.map { $0.end <= at("14:00") || $0.start >= at("16:00") } == true, "place: never over a calendar event")
        p = repair.place([blk(.study, "Tide", "06:10", "07:00", items: [item("d", "Morning drills"), item("d", "Morning drills")])])
        check(p.placed.first?.items?.count == 1, "place: a to-do twice in one block appears once")
        p = repair.place([blk(.work, "A", "09:00", "10:00", items: [item("x", "X")]), blk(.work, "B", "10:00", "11:00", items: [item("x", "X"), item("y", "Y")])])
        check(p.placed.flatMap { $0.items ?? [] }.map(\.thingsID) == ["x", "y"], "place: a to-do lives in one block only")
        p = repair.place([blk(.focus, "Same", "09:00", "09:30", thingsID: "s"), blk(.focus, "Same again", "11:00", "11:30", thingsID: "s")])
        check(p.placed.count == 1, "place: the same one-task block isn't placed twice")
        p = repair.place([blk(.focus, "Early", "04:00", "04:50")])
        check(p.placed.first?.start == at("06:00"), "place: nothing before the day starts (or before now)")
        p = repair.place([blk(.focus, "Odd time", "09:03", "09:52")])
        check(p.placed.first?.start == at("09:05") && p.placed.first?.end == at("09:50"), "place: times snap to five minutes", "\(p.placed.map { Day.hhmm($0.start) + "-" + Day.hhmm($0.end) })")
        let tight = PlanRepair(lo: at("09:00"), hi: at("10:40"), walls: [PlanBlock(kind: .work, title: "Busy", start: at("09:00"), end: at("10:00"), source: .mac, busy: true, state: .kept)])
        p = tight.place([blk(.focus, "Long", "09:00", "10:30")])
        check(p.placed.first.map { $0.start == at("10:00") && $0.end == at("10:40") } == true, "place: squeezed into the space left when it can't fit whole", "\(p.placed.map { Day.hhmm($0.start) + "-" + Day.hhmm($0.end) })")
        let full = PlanRepair(lo: at("09:00"), hi: at("10:10"), walls: [PlanBlock(kind: .work, title: "Busy", start: at("09:00"), end: at("10:00"), source: .mac, busy: true, state: .kept)])
        p = full.place([blk(.focus, "No room", "09:00", "10:00"), blk(.rest, "Break", "09:30", "09:40")])
        check(p.placed.isEmpty && p.didntFit.map(\.title) == ["No room"], "place: no room is reported, and a clashing break just goes")
        p = repair.place([blk(.focus, "Work", "07:00", "08:00"), blk(.meal, "Breakfast", "07:30", "08:00")])
        check(p.placed.first { $0.kind == .meal }?.start == at("07:30"), "place: meals keep their time; work moves around them")

        // Replanning: what happened stays, the rest is replaced, nothing stacks.
        let now = at("13:00")
        var morning = DayPlan(day: "2031-11-18")
        var ate = blk(.meal, "Breakfast: oats", "05:15", "05:35"); ate.started = true
        var worked = blk(.work, "Docs", "09:00", "10:00", items: [item("a", "Read docs", done: true), item("b", "Power BI")]); worked.started = true
        var running = blk(.work, "Lock-in", "12:30", "14:30"); running.started = true
        morning.blocks = [ate, worked, running,
                          blk(.meal, "Breakfast: oats", "11:05", "11:25"),
                          blk(.todo, "Book interview slot", "11:25", "11:40", thingsID: "c"),
                          blk(.study, "Tide", "19:00", "20:00")]
        morning.approvedAt = at("05:00")
        var redo = DayPlan(day: "2031-11-18")
        redo.blocks = [blk(.todo, "Book interview slot", "13:30", "13:45", thingsID: "c"),
                       blk(.work, "Power BI", "15:00", "16:00", items: [item("a", "Read docs"), item("b", "Power BI")]),
                       blk(.meal, "Dinner", "18:30", "19:15")]
        let merged = PlanRepair.replan(old: morning, new: redo, now: now, repair: PlanRepair(lo: now, hi: at("23:00")))
        check(merged.blocks.filter { $0.title == "Breakfast: oats" }.count == 1, "replan: a skipped earlier version doesn't stay (one breakfast, not three)")
        check(merged.blocks.filter { $0.thingsID == "c" }.count == 1, "replan: the same to-do isn't planned twice")
        check(merged.blocks.contains { $0.title == "Docs" && $0.started }, "replan: blocks already done or started stay")
        check(merged.superseded?.map(\.title).sorted() == ["Breakfast: oats", "Book interview slot", "Tide"].sorted(), "replan: replaced blocks are kept aside", "\(merged.superseded?.map(\.title) ?? [])")
        check(merged.blocks.first { $0.title == "Power BI" }?.items?.map(\.thingsID) == ["b"], "replan: a to-do already ticked isn't planned again")
        let book = merged.blocks.first { $0.thingsID == "c" }
        check(book.map { $0.start >= at("14:30") } == true, "replan: new blocks move off a block that's running", "\(book.map { Day.hhmm($0.start) } ?? "-")")
        var overlaps = false
        let sorted = merged.blocks.sorted { $0.start < $1.start }
        for (x, y) in zip(sorted, sorted.dropFirst()) where y.start < x.end { overlaps = true }
        check(!overlaps, "replan: nothing overlaps")
        let again = PlanRepair.replan(old: merged, new: redo, now: now, repair: PlanRepair(lo: now, hi: at("23:00")))
        check(again.blocks.count == merged.blocks.count, "replan: replanning twice doesn't add copies", "\(again.blocks.count) vs \(merged.blocks.count)")
    }
}
