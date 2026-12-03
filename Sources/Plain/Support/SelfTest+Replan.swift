import Foundation

/// Re-planning on fixture weeks: a meeting lands on a block, a block is missed, a deadline comes earlier, a
/// to-do is done, new work arrives, the user moved a block themselves. Every revision keeps the invariants: it
/// changes only what broke (everything else identical), nothing overlaps, nothing new sits on a fixed event or
/// its break, each day stays under its limit with the kept blocks counted, hand-placed blocks never move, and
/// nothing is written. Then the watcher's calm (settling, spacing, a daily cap, dismissed changes stay
/// dismissed), and reading test dates, deadlines, class moves and requests out of chat messages.
extension SelfTest {
    static func replanChecks() {
        let cal = Calendar.current
        let monday = Day.date("2031-03-03")!   // a Monday
        func on(_ day: Date, _ hhmm: String) -> Date { Day.at(day, hhmm)! }
        func plus(_ d: Date, _ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: d)! }
        var rules = RangePlanner.Rules()
        rules.workAreas = ["work"]
        func frame(_ d: Date, now: Date) -> RangePlanner.Frame? { RangePlanner.frame(day: d, start: on(d, "06:45"), end: on(d, "21:15"), now: now) }
        func task(_ id: String, _ kind: BlockKind, _ minutes: Int, deadline: Date? = nil, priority: Int = 2, source: String? = nil, thingsID: String? = nil, due: Bool = true) -> RangePlanner.Task {
            .init(id: id, title: id, kind: kind, minutes: minutes, deadline: deadline, priority: priority, splittable: minutes > rules.maxChunk,
                  link: kind == .study ? "tide://session?mode=quiz&topic=\(id)" : nil, thingsID: thingsID, reason: "test", source: source ?? (kind == .study ? "study" : "things"), due: due)
        }
        func accepted(_ r: RangePlanner.Result) -> [RangePlanner.Block] { r.blocks.map { var b = $0; b.state = .accepted; return b } }

        /// The invariants every revision keeps.
        func invariants(_ name: String, base: [RangePlanner.Block], _ rev: Replanner.Revision, fixed: [RangePlanner.Fixed], now: Date, frames: [RangePlanner.Frame], examFrom: Date? = nil) {
            let buf = Double(rules.buffer) * 60
            func ov(_ a0: Date, _ a1: Date, _ b0: Date, _ b1: Date) -> Bool { a0 < b1 && b0 < a1 }
            let live = rev.blocks.filter { $0.state != .dropped }
            let clash = live.enumerated().filter { i, b in live.enumerated().contains { j, o in i != j && ov(b.start, b.end, o.start, o.end) } }
            check(clash.isEmpty, "replan \(name): no two blocks overlap", clash.map { "\($0.element.title) \(Day.hhmm($0.element.start))" }.joined(separator: ", "))
            let new = live.filter { $0.state == .proposed && !base.contains($0) }
            let onFixed = new.filter { b in fixed.contains { f in ov(b.start, b.end, f.buffered && !b.anchor ? f.start.addingTimeInterval(-buf) : f.start, f.buffered && !b.anchor ? f.end.addingTimeInterval(buf) : f.end) } }
            check(onFixed.isEmpty, "replan \(name): nothing new on a fixed event or its break", onFixed.map { "\($0.title) \($0.day) \(Day.hhmm($0.start))" }.joined(separator: ", "))
            check(new.allSatisfy { $0.start >= now }, "replan \(name): nothing new placed in the past")
            let outside = new.filter { b in
                guard !b.anchor else { return false }
                guard let f = frames.first(where: { Day.key($0.day) == b.day }), let w = RangePlanner.window(RangePlanner.bucket(b.kind), f, rules) else { return true }
                return b.start < w.0 || b.end > w.1
            }
            check(outside.isEmpty, "replan \(name): new blocks inside the hours their kind is allowed", outside.map { "\($0.title) \($0.day)" }.joined(separator: ", "))
            var over: [String] = []
            for (key, list) in Dictionary(grouping: live.filter { !$0.anchor && $0.end > now }, by: \.day) {
                for b in [RangePlanner.Bucket.study, .work, .personal] {
                    let total = list.filter { RangePlanner.bucket($0.kind) == b }.reduce(0) { $0 + $1.minutes }
                    let before = base.filter { $0.day == key && !$0.anchor && RangePlanner.bucket($0.kind) == b && $0.end > now }.reduce(0) { $0 + $1.minutes }
                    // Over the limit only counts when the revision made it so.
                    if total > RangePlanner.cap(b, on: Day.date(key)!, rules, examFrom: examFrom) && total > before { over.append("\(key) \(b.rawValue) \(total)") }
                }
            }
            check(over.isEmpty, "replan \(name): each day under its limit, kept blocks counted", over.joined(separator: ", "))
            // Minimal: every base block is either still there exactly, or named in a change.
            let named = Set(rev.changes.compactMap(\.was))
            let silently = base.filter { b in !live.contains(b) && !named.contains(b.id) && b.handPlaced != true }
            check(silently.isEmpty, "replan \(name): nothing changed without saying so", silently.map { "\($0.title) \(Day.hhmm($0.start))" }.joined(separator: ", "))
            let late = new.filter { b in b.deadline.map { b.end > $0 } ?? false }
            check(late.isEmpty, "replan \(name): moved and new blocks meet their deadlines", late.map(\.title).joined(separator: ", "))
            check(rev.changes.filter { $0.kind == .moved }.allSatisfy { c in live.contains { $0.id == c.id } }, "replan \(name): every move points at its new block")
        }

        // A week: study and work spread Monday to Friday, made on Monday morning and accepted.
        let made = on(monday, "06:00")
        let weekFrames = (0..<5).compactMap { frame(plus(monday, $0), now: made) }
        let standups: [RangePlanner.Fixed] = (0..<5).map { i in .init(title: "Standup", start: on(plus(monday, i), "09:00"), end: on(plus(monday, i), "09:15"), kind: .event) }
        let weekTasks = [task("Job site build", .work, 600, deadline: plus(monday, 5)),
                         task("ECN 451 practice", .study, 240, deadline: plus(monday, 5), source: "study"),
                         task("Bank report", .work, 120, deadline: plus(monday, 3), priority: 1, thingsID: "T-bank"),
                         task("Register courses", .todo, 30, deadline: plus(monday, 2), thingsID: "T-reg")]
        let first = RangePlanner.place(weekTasks, fixed: standups, frames: weekFrames, rules: rules)
        let base = accepted(first)
        check(base.count >= 8, "replan fixture: a week with blocks to keep", "\(base.count)")

        // 1. Nothing moved: nothing changes, and the plan comes back identical.
        do {
            let now = on(monday, "06:30")
            let frames = (0..<5).compactMap { frame(plus(monday, $0), now: now) }
            let rev = Replanner.revise(base: base, tasks: weekTasks, fixed: standups, frames: frames, rules: rules, context: .init(now: now))
            check(rev.changes.isEmpty && rev.drops.isEmpty, "replan: nothing moved, nothing changes", rev.changes.map(Replanner.line).joined(separator: "; "))
            check(rev.blocks == base, "replan: nothing moved, the plan is identical")
        }

        // 2. A meeting lands on one block on Wednesday: that block moves, everything else stays exactly.
        do {
            let now = on(monday, "12:00")
            let wed = plus(monday, 2)
            guard let hit = base.filter({ $0.day == Day.key(wed) && !$0.anchor }).sorted(by: { $0.start < $1.start }).first else { check(false, "replan clash: a Wednesday block"); return }
            let meeting = RangePlanner.Fixed(title: "Client call", start: hit.start.addingTimeInterval(15 * 60), end: hit.start.addingTimeInterval(75 * 60), kind: .event)
            let fixed = standups + [meeting]
            let frames = (0..<5).compactMap { frame(plus(monday, $0), now: now) }
            let rev = Replanner.revise(base: base, tasks: weekTasks, fixed: fixed, frames: frames, rules: rules, context: .init(now: now))
            invariants("clash", base: base, rev, fixed: fixed, now: now, frames: frames)
            let moved = rev.changes.filter { $0.kind == .moved }
            check(rev.changes.count == 1 && moved.first?.was == hit.id, "replan clash: only the block under the meeting moves", rev.changes.map(Replanner.line).joined(separator: "; "))
            check(base.filter { $0.id != hit.id }.allSatisfy { rev.blocks.contains($0) }, "replan clash: every other block is exactly where it was")
            let newBlock = rev.blocks.first { $0.id == moved.first?.id }
            check(newBlock?.replaces == hit.id && rev.drops == [hit.id], "replan clash: the new block replaces the accepted one, which comes off on apply")
            check(newBlock?.state == .proposed, "replan clash: the moved block waits for a yes")
            check(Replanner.headline(rev.changes).contains("because Client call"), "replan clash: the headline says why", Replanner.headline(rev.changes))
            // Same inputs, same revision.
            let again = Replanner.revise(base: base, tasks: weekTasks, fixed: fixed, frames: frames, rules: rules, context: .init(now: now))
            check(again.blocks == rev.blocks && Replanner.key(again.changes) == Replanner.key(rev.changes), "replan: the same change gives the same revision")
            // A class moved onto two blocks: both move, and the headline counts them.
            let busiest = (1..<5).map { plus(monday, $0) }.map { d in base.filter { $0.day == Day.key(d) && !$0.anchor }.sorted { $0.start < $1.start } }.max { $0.count < $1.count } ?? []
            let thuBlocks = busiest
            check(thuBlocks.count >= 2, "replan class moved: a day with two blocks to move", "\(thuBlocks.count)")
            if thuBlocks.count >= 2 {
                let moved = RangePlanner.Fixed(title: "ECN 452", start: thuBlocks[0].start, end: thuBlocks[1].end, kind: .class)
                let r2 = Replanner.revise(base: base, tasks: weekTasks, fixed: standups + [moved], frames: frames, rules: rules, context: .init(now: now))
                invariants("class moved", base: base, r2, fixed: standups + [moved], now: now, frames: frames)
                check(r2.changes.filter { $0.kind == .moved }.count >= 2 && Replanner.headline(r2.changes).hasPrefix("I moved \(r2.changes.count)"), "replan class moved: every block under it moves, counted",
                      Replanner.headline(r2.changes))
            }
        }

        // 3. Hand-placed: the user moved a block onto a time that now clashes. It stays, and Plain says so.
        do {
            let now = on(monday, "12:00")
            let tue = plus(monday, 1)
            guard let b = base.first(where: { $0.day == Day.key(tue) && !$0.anchor }) else { check(false, "replan hand: a Tuesday block"); return }
            let mine = DateInterval(start: on(tue, "19:00"), duration: TimeInterval(b.minutes * 60))
            let dinner = RangePlanner.Fixed(title: "Dinner with Ada", start: on(tue, "19:30"), end: on(tue, "21:00"), kind: .event)
            var c = Replanner.Context(now: now)
            c.handMoved = [b.id: mine]
            let frames = (0..<5).compactMap { frame(plus(monday, $0), now: now) }
            let rev = Replanner.revise(base: base, tasks: weekTasks, fixed: standups + [dinner], frames: frames, rules: rules, context: c)
            let kept = rev.blocks.first { $0.id == b.id }
            check(kept?.start == mine.start && kept?.handPlaced == true, "replan hand: a block the user moved stays where they put it")
            check(!rev.changes.contains { $0.was == b.id }, "replan hand: it isn't moved by the revision")
            check(rev.warnings.contains { $0.id == "hand-\(b.id)" && $0.detail.contains("left it where you put it") && !$0.fixes.isEmpty }, "replan hand: the clash is said, with a fix to ask for")
            // Without a clash the user's move just stands: no changes at all.
            var quiet = Replanner.Context(now: now)
            quiet.handMoved = [b.id: DateInterval(start: on(tue, "17:00"), duration: TimeInterval(b.minutes * 60))]
            let calm = Replanner.revise(base: base, tasks: weekTasks, fixed: standups, frames: frames, rules: rules, context: quiet)
            check(calm.changes.isEmpty, "replan hand: a move by the user alone changes nothing else", calm.changes.map(Replanner.line).joined(separator: "; "))
            // A block the user took off the calendar isn't put back.
            var gone = Replanner.Context(now: now)
            gone.gone = [b.id]
            let g = Replanner.revise(base: base, tasks: weekTasks, fixed: standups, frames: frames, rules: rules, context: gone)
            check(!g.blocks.contains { $0.id == b.id } && g.changes.isEmpty, "replan hand: a block the user removed stays removed")
        }

        // 4. Missed: Monday's blocks didn't happen. At the day's end they're re-paced into the coming days.
        do {
            let now = on(monday, "21:30")
            let mon = base.filter { $0.day == Day.key(monday) && !$0.anchor }
            check(!mon.isEmpty, "replan missed: Monday had blocks")
            let frames = (1..<5).compactMap { frame(plus(monday, $0), now: now) }
            var c = Replanner.Context(now: now)
            c.missedSince = monday
            c.openThings = ["T-bank", "T-reg"]
            let rev = Replanner.revise(base: base, tasks: weekTasks, fixed: standups, frames: frames, rules: rules, context: c)
            invariants("missed", base: base, rev, fixed: standups, now: now, frames: frames)
            let missed = rev.changes.filter { $0.missed == true }
            check(Set(missed.compactMap(\.was)) == Set(mon.map(\.id)), "replan missed: every block that didn't happen is re-paced", missed.map(Replanner.line).joined(separator: "; "))
            check(missed.filter { $0.kind == .moved }.allSatisfy { ($0.to ?? .distantPast) > now && ($0.to ?? .distantFuture) < plus(monday, 1 + rules.catchUpDays + 2) }, "replan missed: into the next few days")
            check(rev.drops.isEmpty, "replan missed: the missed blocks stay on their day as a record")
            check(Replanner.headline(rev.changes).contains("didn't happen"), "replan missed: the headline says they didn't happen", Replanner.headline(rev.changes))
            check(base.filter { $0.day != Day.key(monday) }.allSatisfy { rev.blocks.contains($0) }, "replan missed: the rest of the week stays as it was")
            // Started or ticked off: not missed.
            var done = c
            done.happened = Set(mon.map(\.id))
            check(Replanner.revise(base: base, tasks: weekTasks, fixed: standups, frames: frames, rules: rules, context: done).changes.isEmpty, "replan missed: blocks that happened aren't missed")
            // Study logged in Tide that day counts.
            var tide = c
            tide.happened = Set(mon.filter { $0.kind != .study }.map(\.id))
            tide.tideMinutes = [Day.key(monday): mon.filter { $0.kind == .study }.reduce(0) { $0 + $1.minutes }]
            let t = Replanner.revise(base: base, tasks: weekTasks, fixed: standups, frames: frames, rules: rules, context: tide)
            check(!t.changes.contains { $0.blockKind == .study }, "replan missed: study logged in Tide isn't missed")
            // During the day the past is left alone (no nagging about a block that just ended).
            var day = Replanner.Context(now: now)
            day.openThings = c.openThings
            check(Replanner.revise(base: base, tasks: weekTasks, fixed: standups, frames: frames, rules: rules, context: day).changes.isEmpty, "replan missed: only the day-end look counts missed blocks")
        }

        // 5. A to-do done in Things comes off; a deadline that came earlier pulls its block in; new work is added.
        do {
            let now = on(monday, "06:30")
            let frames = (0..<5).compactMap { frame(plus(monday, $0), now: now) }
            var c = Replanner.Context(now: now)
            c.openThings = ["T-bank"]       // Register courses was ticked off
            var tasks = weekTasks
            // The bank report is due Tuesday 12:00 now, not Thursday.
            tasks[2].deadline = on(plus(monday, 1), "12:00")
            tasks.append(task("Send invoice", .work, 30, deadline: plus(monday, 2), priority: 1, thingsID: "T-inv"))
            c.openThings?.insert("T-inv")
            let rev = Replanner.revise(base: base, tasks: tasks, fixed: standups, frames: frames, rules: rules, context: c)
            invariants("deadlines", base: base, rev, fixed: standups, now: now, frames: frames)
            let reg = base.filter { $0.taskID == "Register courses" }
            check(!reg.isEmpty && reg.allSatisfy { r in rev.changes.contains { $0.kind == .removed && $0.was == r.id && $0.why == "done in Things" } } && reg.allSatisfy { rev.drops.contains($0.id) },
                  "replan: a to-do done in Things comes off the plan")
            let bank = rev.blocks.filter { $0.taskID == "Bank report" && $0.state != .dropped }
            check(!bank.isEmpty && bank.allSatisfy { $0.end <= on(plus(monday, 1), "12:00") || $0.end <= now }, "replan: a deadline that came earlier pulls the work before it",
                  bank.map { "\($0.day) \(Day.hhmm($0.end))" }.joined(separator: ", "))
            check(rev.changes.contains { $0.kind == .added && $0.title == "Send invoice" }, "replan: new work due in these days is added")
        }

        // 6. The day's limit counts the blocks that stay: a full study day doesn't take a moved study block.
        do {
            let now = on(monday, "06:30")
            let tue = plus(monday, 1), wed = plus(monday, 2)
            let full = [("a", "07:00", "08:30"), ("b", "09:00", "10:30")].map { id, s, e in
                RangePlanner.Block(id: "keep-\(id)", taskID: "keep-\(id)", day: Day.key(wed), kind: .study, title: "Study \(id)", start: on(wed, s), end: on(wed, e), reason: "", state: .accepted)
            }
            let mover = RangePlanner.Block(id: "mv#1", taskID: "mv", day: Day.key(tue), kind: .study, title: "Mover", start: on(tue, "10:00"), end: on(tue, "11:00"), reason: "",
                                           state: .accepted, deadline: plus(wed, 1))
            let blocker = RangePlanner.Fixed(title: "All-day workshop", start: on(tue, "06:45"), end: on(tue, "21:15"), kind: .event)
            let frames = [tue, wed].compactMap { frame($0, now: now) }
            let rev = Replanner.revise(base: full + [mover], tasks: [], fixed: [blocker], frames: frames, rules: rules, context: .init(now: now))
            invariants("limits", base: full + [mover], rev, fixed: [blocker], now: now, frames: frames)
            check(rev.changes.contains { $0.kind == .removed && $0.was == "mv#1" } && !rev.blocks.contains { $0.taskID == "mv" && $0.state == .proposed },
                  "replan: a study day already at its limit doesn't take more; it says there's no room", rev.changes.map(Replanner.line).joined(separator: "; "))
            check(rev.warnings.contains { $0.level == .nofit }, "replan: what no longer fits is flagged with fixes")
        }

        // 7. Revising writes nothing.
        do {
            let before = (try? FileManager.default.contentsOfDirectory(atPath: PlainPaths.directory.path)) ?? []
            let now = on(monday, "12:00")
            _ = Replanner.revise(base: base, tasks: weekTasks, fixed: standups, frames: (0..<5).compactMap { frame(plus(monday, $0), now: now) }, rules: rules, context: .init(now: now))
            let after = (try? FileManager.default.contentsOfDirectory(atPath: PlainPaths.directory.path)) ?? []
            check(before.sorted() == after.sorted(), "replan: a revision saves and writes nothing")
            check(!RangePlanner.Rules().autoApplySmallMoves, "replan: moving small things without asking is off unless turned on")
            for name in ["plan_changes", "plan_recheck"] { check(WrenTools.named(name)?.effect == .read, "replan: \(name) only reads") }
            for name in ["plan_dismiss", "capture_accept", "capture_dismiss"] { check(WrenTools.named(name)?.effect == .write && !MCPBridge.readOnly(name), "replan: \(name) asks first") }
        }

        // 8. Staying calm.
        do {
            var s = Replanner.WatchState()
            let t0 = on(monday, "10:00")
            check(!Replanner.decide(&s, key: "a", now: t0), "replan calm: a change seen once waits to settle")
            check(!Replanner.decide(&s, key: "a", now: t0.addingTimeInterval(3 * 60)), "replan calm: still settling after 3 minutes")
            check(Replanner.decide(&s, key: "a", now: t0.addingTimeInterval(10 * 60)), "replan calm: a settled change is surfaced")
            check(!Replanner.decide(&s, key: "a", now: t0.addingTimeInterval(60 * 60)), "replan calm: the same change is never surfaced twice")
            check(!Replanner.decide(&s, key: "b", now: t0.addingTimeInterval(11 * 60)) && !Replanner.decide(&s, key: "b", now: t0.addingTimeInterval(20 * 60)),
                  "replan calm: revisions are spaced half an hour apart")
            check(Replanner.decide(&s, key: "b", now: t0.addingTimeInterval(41 * 60)), "replan calm: after the gap, the next change goes out")
            check(Replanner.decide(&s, key: "c", now: t0.addingTimeInterval(42 * 60), urgent: true), "replan calm: a change in the next two hours doesn't wait")
            var capped = Replanner.WatchState()
            var n = 0
            for i in 0..<20 where Replanner.decide(&capped, key: "k\(i)", now: t0.addingTimeInterval(Double(i) * 20 * 60), urgent: true) { n += 1 }
            check(n == 6, "replan calm: at most six revisions a day", "\(n)")
            check(Replanner.decide(&capped, key: "next-day", now: plus(t0, 1), urgent: true), "replan calm: the count starts again the next day")
            var d = Replanner.WatchState(dismissed: ["no"])
            check(!Replanner.decide(&d, key: "no", now: t0, urgent: true), "replan calm: a change the user turned down isn't offered again")
            check(!Replanner.decide(&d, key: nil, now: t0) && d.pendingKey == nil, "replan calm: nothing to change clears what was settling")
            let wed = plus(monday, 2)
            let small = [Replanner.Change(kind: .moved, title: "x", blockKind: .work, from: on(wed, "10:00"), fromEnd: on(wed, "11:00"), to: on(wed, "12:00"), toEnd: on(wed, "13:00"), why: "")]
            check(Replanner.isSmall(small), "replan calm: one move within the day is small")
            var far = small; far[0].to = on(plus(wed, 1), "10:00")
            check(!Replanner.isSmall(far) && !Replanner.isSmall(small + small + small), "replan calm: moves to another day or several at once aren't small")
        }

        // 9. Reading the chats.
        do {
            let thu = Day.date("2026-12-03")!          // a Thursday
            let sent = on(thu, "10:00")
            let micro = PlanCapture.parse("test next Mon 7 Dec", sent: sent, app: "WhatsApp", chat: "ECN 451 ADVANCED MICRO", from: "Class rep", agent: "school")
            check(micro?.kind == .test && micro?.day == "2026-12-07" && micro?.course == "ECN 451" && micro?.title == "ECN 451 test" && micro?.time == nil,
                  "capture: \"test next Mon 7 Dec\" is the ECN 451 test on Mon 7 Dec", "\(String(describing: micro))")
            let a = PlanCapture.parse("assignment due Sun 6 Dec 23:49 by email", sent: sent, app: "WhatsApp", chat: "400L Economics", from: "Rep", agent: "school")
            check(a?.kind == .deadline && a?.day == "2026-12-06" && a?.time == "23:49" && a?.how == "by email" && a?.title == "Submit assignment (by email)",
                  "capture: \"assignment due Sun 6 Dec 23:49 by email\" is a deadline at 23:49, by email", "\(String(describing: a))")
            let tue = on(Day.date("2026-12-01")!, "08:00")
            let z = PlanCapture.parse("class moved to Zoom Thursday 16:30", sent: tue, app: "WhatsApp", chat: "ECN 452 Nigerian Economy", from: "Lecturer", agent: "school")
            check(z?.kind == .classChange && z?.day == "2026-12-03" && z?.time == "16:30" && z?.place == "Zoom" && z?.course == "ECN 452" && z?.title == "ECN 452 moved to Zoom, Thu 3 Dec 16:30",
                  "capture: \"class moved to Zoom Thursday 16:30\" is a class move to Zoom on Thursday at 16:30", "\(String(describing: z))")
            let cx = PlanCapture.parse("No ECN 453 lecture tomorrow, it's cancelled", sent: sent, app: "WhatsApp", chat: "400L Economics", from: "Rep", agent: "school")
            check(cx?.kind == .classChange && cx?.cancelled == true && cx?.day == "2026-12-04", "capture: a cancelled class tomorrow", "\(String(describing: cx))")
            let q = PlanCapture.parse("Quiz on 10/12 at 2pm in LT1", sent: sent, app: "WhatsApp", chat: "ECN 459 MONETARY", from: "Rep", agent: "school")
            check(q?.kind == .test && q?.day == "2026-12-10" && q?.time == "14:00" && q?.title == "ECN 459 quiz" && q?.place == "LT1", "capture: a quiz on 10/12 at 2pm in LT1", "\(String(describing: q))")
            let range = PlanCapture.times(in: "Tutorial holds 4-6pm")
            check(range?.0 == "16:00" && range?.1 == "18:00", "capture: 4-6pm is 16:00 to 18:00", "\(String(describing: range))")
            let jan = PlanCapture.parse("ECN 451 exam on 5 Jan", sent: sent, app: "WhatsApp", chat: nil, from: "Rep", agent: "school")
            check(jan?.day == "2027-01-05", "capture: 5 Jan read in December is next year", jan?.day ?? "nil")
            check(PlanCapture.parse("Results of the test are out, check the portal tomorrow", sent: sent, app: "WhatsApp", chat: nil, from: "Rep", agent: "school") == nil,
                  "capture: test results aren't a test date")
            check(PlanCapture.parse("Good morning everyone, hope you all slept well", sent: sent, app: "WhatsApp", chat: nil, from: "Rep", agent: "school") == nil, "capture: small talk adds nothing")
            check(PlanCapture.parse("Please can someone send the notes", sent: sent, app: "WhatsApp", chat: nil, from: "Rep", agent: "school") == nil, "capture: class chats don't give requests")
            let ask = PlanCapture.parse("Hi Divine, can you send me the updated Metabase dashboard by Friday? Thanks", sent: sent, app: "Teams", chat: nil, from: "Tolu Ade", agent: "work", requests: true)
            check(ask?.kind == .request && ask?.day == "2026-12-04" && ask?.agent == "work" && ask?.title == "Send me the updated Metabase dashboard by Friday (Tolu Ade)",
                  "capture: a Teams request with its day goes to the work agent", "\(String(describing: ask))")
            let pr = PlanCapture.parse("It has now been closed. Please raise another PR so I can add the comments", sent: sent, app: "Teams", chat: nil, from: "Kehinde", agent: "work", requests: true)
            check(pr?.title == "Raise another PR so I can add the comments (Kehinde)", "capture: the request is the sentence that asks", pr?.title ?? "nil")
            check(PlanCapture.parse("Please let me know when you're done", sent: sent, app: "Teams", chat: nil, from: "Kehinde", agent: "work", requests: true) == nil, "capture: let me know isn't a to-do")
            check(PlanCapture.parse("Ebuka: I'd share that by end of day, need to clean something up", sent: sent, app: "Teams", chat: nil, from: "Design Space", agent: "work", requests: true, me: ["Divine"]) == nil,
                  "capture: someone promising something isn't a request")
            check(PlanCapture.parse("Feyikemi: Moyo please can you review the approval UI", sent: sent, app: "Teams", chat: nil, from: "Design Space", agent: "work", requests: true, me: ["Divine"]) == nil,
                  "capture: a request in a channel to someone else isn't the user's")
            let named = PlanCapture.parse("Feyikemi: Divine please can you review the approval UI by tomorrow", sent: sent, app: "Teams", chat: nil, from: "Design Space", agent: "work", requests: true, me: ["Divine", "Uzo"])
            check(named?.title == "Review the approval UI by tomorrow (Design Space)" && named?.day == "2026-12-04", "capture: a request in a channel that names the user is theirs", named?.title ?? "nil")
            let form = PlanCapture.parse("Reminder to fill out the FYB Finalist of the Day Form before 15th Dec", sent: sent, app: "WhatsApp", chat: "400L Economics", from: "CJGNwNgGIABIAZABAPABAtgC=", agent: "school")
            check(form?.title == "Fill out the FYB Finalist of the Day form" && form?.day == "2026-12-15" && form?.from == "someone in the group", "capture: a form with a deadline, sender ids hidden",
                  "\(String(describing: form))")
            check(PlanCapture.parse("Thanks, that works!", sent: sent, app: "Teams", chat: nil, from: "Tolu", agent: "work", requests: true) == nil, "capture: thanks isn't a request")
            check(micro?.agent == "school" && micro?.link == "whatsapp://", "capture: school items go to the school agent, with a way back to the chat")
            // The same test posted twice is one item; a past one falls away; read twice, nothing doubles.
            let again = PlanCapture.parse("Reminder: test next Mon 7 Dec", sent: on(thu, "18:00"), app: "WhatsApp", chat: "ECN 451 ADVANCED MICRO", from: "Rep 2", agent: "school")
            let merged = PlanCapture.merge([], [micro!, again!, a!], now: sent)
            check(merged.count == 2, "capture: the same test posted twice is one item", "\(merged.count)")
            check(PlanCapture.merge(merged, [micro!, again!, a!], now: sent) == merged, "capture: reading again adds nothing")
            check(PlanCapture.merge(merged, [], now: on(Day.date("2026-12-09")!, "09:00")).isEmpty, "capture: unanswered items fall away once their day has passed")
            let text = Planner.changesText(revision: nil, captures: merged)
            check(text.contains("[school] ECN 451 test") && text.contains("capture_accept") && text.contains("nothing to revise"), "capture: plan_changes lists them for a yes", text)
        }
    }
}
