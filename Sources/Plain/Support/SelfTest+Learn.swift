import Foundation

/// Tide Learn on the calendar: Tide says what each day holds, Plain places it after School in real free time
/// (Tide's order, peak work in the best focus hours, earliest/latest, splitting only when allowed, the least
/// important dropped on short days, a short review and the problem in the exam window), tells Tide what's free,
/// and re-places what Tide moved. Against a fake Tide on a port of its own: never the owner's Tide or calendar.
extension SelfTest {
    static func learnChecks() {
        let cal = Calendar.current
        let monday = Day.date("2031-03-03")!
        func on(_ d: Date, _ hhmm: String) -> Date { Day.at(d, hhmm)! }
        func plus(_ d: Date, _ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: d)! }
        let rules = RangePlanner.Rules()
        let buf = Double(rules.buffer) * 60
        func frame(_ d: Date) -> RangePlanner.Frame { .init(day: d, lo: on(d, "06:45"), hi: on(d, "21:15")) }
        func item(_ n: Int, _ kind: String, _ minutes: Int, day: Date = monday, peak: Bool = false, splittable: Bool = false, minChunk: Int? = nil,
                  earliest: String? = nil, latest: String? = nil, priority: Int = 2, due: String? = nil, done: Bool = false) -> LearnPlanner.Item {
            let id = "\(Day.key(day))#\(n)"
            return .init(id: id, kind: kind, title: "\(kind) \(n)", area: "Linear Algebra", minutes: minutes, done: done, link: LearnPlanner.link(item: id),
                         peak: peak, splittable: splittable, minChunk: minChunk, earliest: earliest, latest: latest, priority: priority, due: due, day: day, order: n)
        }
        let afternoon = LearnPlanner.Focus(from: 14 * 60, to: 17 * 60, learned: true)
        func noOverlap(_ bs: [RangePlanner.Block], _ taken: [(Date, Date)]) -> Bool {
            bs.allSatisfy { b in !taken.contains { $0.0 < b.end && b.start < $0.1 } }
                && bs.enumerated().allSatisfy { i, b in !bs.enumerated().contains { j, o in i != j && o.start < b.end.addingTimeInterval(buf) && b.start < o.end.addingTimeInterval(buf) } }
        }

        // 1. Links: the item id is encoded (its # would end the query), the block rides along, both read back.
        let l = LearnPlanner.link(item: "2031-03-03#1")
        check(l == "tide://agenda?item=2031%2D03%2D03%231" && LearnPlanner.safe(l), "learn: a link opens the item and passes the app's check", l)
        let lb = LearnPlanner.link(l, block: "learn-2031-03-03#1#1")
        check(LearnPlanner.safe(lb) && LearnPlanner.itemID(lb) == "2031-03-03#1" && lb.hasSuffix("&block=learn%2D2031%2D03%2D03%231%231"), "learn: the Plain block rides along and the item reads back", lb)
        check(LearnPlanner.link(lb, block: "x") == lb && LearnPlanner.link("tide://session?topic=a", block: "x") == "tide://session?topic=a", "learn: only Learn links get the block, once")
        let decoded = LearnPlanner.week([.init(weekStart: "2031-03-03", days: [.init(date: "2031-03-03", budget: 90, items: [
            .init(id: "2031-03-03#0", kind: "learn", title: "Eigenvalues", area: "Linear Algebra", minutes: 50, done: false, link: "tide://agenda?item=2031-03-03#0", peak: true),
            .init(id: "2031-03-03#1", kind: "practice", title: "Interview problem", area: nil, minutes: 30, done: false, link: "tide://agenda?item=2031-03-03%231", priority: 9)])])])
        check(decoded.items.count == 2 && decoded.items[0].link == LearnPlanner.link(item: "2031-03-03#0") && decoded.items[1].link == "tide://agenda?item=2031-03-03%231"
              && decoded.items[1].priority == 3 && decoded.budgets["2031-03-03"] == 90, "learn: Tide's week reads in order; a link with a bare # is rebuilt", "\(decoded.items.map(\.link))")

        // 2. Focus hours: from Tide's hours of day once there's enough, else mornings.
        var hours = Array(repeating: 0, count: 24); hours[19] = 200; hours[20] = 250; hours[21] = 100; hours[9] = 60
        let f = LearnPlanner.focus(hours: hours, rules: rules)
        check(f.learned && f.from == 19 * 60 && f.to == 21 * 60 + 30, "learn: the best focus hours come from Tide's hours of day, inside the study hours", "\(f)")
        let m = LearnPlanner.focus(hours: Array(repeating: 1, count: 24), rules: rules)
        check(!m.learned && m.from == 8 * 60 && m.to == 11 * 60, "learn: mornings until Tide has logged enough", "\(m)")

        // 3. Placing a day: after School, Tide's order, peak in the focus hours, earliest respected.
        let school = [(on(monday, "09:00").addingTimeInterval(-buf), on(monday, "11:00").addingTimeInterval(buf))]
        let day = [item(0, "learn", 60, peak: true), item(1, "maths", 45), item(2, "practice", 30, earliest: "18:00"), item(3, "review", 40, splittable: true, minChunk: 20)]
        let p = LearnPlanner.place(day, budgets: [Day.key(monday): 240], frames: [frame(monday)], taken: school, study: [Day.key(monday): 120], rules: rules, focus: afternoon)
        let starts = p.blocks.map { Day.hhmm($0.start) }
        check(p.dropped.isEmpty && p.blocks.count == 4, "learn: a roomy day holds all of it", "\(starts) \(p.dropped.map(\.why))")
        check(p.blocks.first?.start == on(monday, "14:00"), "learn: peak work goes in the best focus hours", starts.joined(separator: ","))
        check(zip(p.blocks, p.blocks.dropFirst()).allSatisfy { $0.start < $1.start } && p.blocks.map(\.taskID) == day.map(\.taskID), "learn: Tide's order is kept within the day", starts.joined(separator: ","))
        check(p.blocks[2].start >= on(monday, "18:00"), "learn: not before its earliest", starts.joined(separator: ","))
        check(noOverlap(p.blocks, school), "learn: nothing on School or another block, with breaks")
        check(p.blocks.allSatisfy { $0.kind == .study && $0.link.map(LearnPlanner.itemID) != nil && $0.reason.hasPrefix("From Tide Learn · Linear Algebra") }, "learn: blocks are study, linked to their item, and say where they're from")
        let late = LearnPlanner.place([item(0, "learn", 30, latest: "07:00")], budgets: [:], frames: [frame(monday)], taken: [], study: [:], rules: rules, focus: afternoon)
        check(late.blocks.isEmpty && late.dropped.first?.why.contains("no room between") == true, "learn: not after its latest", "\(late.dropped.map(\.why))")

        // 4. Splitting only when Tide allows it, never into chunks under its minimum.
        let busy = [(on(monday, "06:45"), on(monday, "10:00")), (on(monday, "10:35"), on(monday, "15:00")), (on(monday, "15:30"), on(monday, "21:15"))]
        let split = LearnPlanner.place([item(0, "review", 60, splittable: true, minChunk: 25)], budgets: [:], frames: [frame(monday)], taken: busy, study: [:], rules: rules, focus: afternoon)
        check(split.blocks.count == 2 && split.blocks.map(\.minutes) == [35, 25] && split.blocks.allSatisfy { $0.parts == 2 }, "learn: a splittable review is cut into chunks of at least its minimum", "\(split.blocks.map(\.minutes))")
        let whole = LearnPlanner.place([item(0, "learn", 60)], budgets: [:], frames: [frame(monday)], taken: busy, study: [:], rules: rules, focus: afternoon)
        check(whole.blocks.isEmpty && whole.dropped.count == 1, "learn: a lesson isn't split")
        let tiny = LearnPlanner.place([item(0, "review", 60, splittable: true, minChunk: 40)], budgets: [:], frames: [frame(monday)], taken: busy, study: [:], rules: rules, focus: afternoon)
        check(tiny.blocks.isEmpty, "learn: …nor cut below its minimum chunk", "\(tiny.blocks.map(\.minutes))")

        // 5. A short day: the budget holds, the least important go first, what's due stays.
        let short = LearnPlanner.place([item(0, "learn", 30, priority: 3), item(1, "maths", 30, priority: 1), item(2, "practice", 30, priority: 2), item(3, "review", 30, priority: 3, due: Day.key(monday))],
                                       budgets: [Day.key(monday): 60], frames: [frame(monday)], taken: [], study: [:], rules: rules, focus: afternoon)
        check(short.blocks.map(\.taskID) == [item(1, "", 0).taskID, item(3, "", 0).taskID], "learn: on a short day the due and important stay, in Tide's order", "\(short.blocks.map(\.title))")
        check(short.dropped.count == 2 && LearnPlanner.warning(short.dropped)?.title == "2 Tide Learn items left out", "learn: what's left out is said once")

        // 6. School over Learn: Learn only gets what the total study limit leaves after School.
        let schoolDay = LearnPlanner.place([item(0, "learn", 60), item(1, "practice", 30, priority: 1)], budgets: [Day.key(monday): 120], frames: [frame(monday)], taken: [],
                                           study: [Day.key(monday): rules.studyTotalMaxPerDay - 30], rules: rules, focus: afternoon)
        check(schoolDay.blocks.map(\.title) == ["practice 1"], "learn: a heavy School day shrinks Learn, never the other way", "\(schoolDay.blocks.map(\.title))")
        // Through the whole planner: School's sessions are placed first and stay whole.
        var r = Planner.RangeInputs()
        r.frames = [frame(monday)]
        r.tasks = [RangePlanner.Task(id: "study-ECN451-\(Day.key(monday))", title: "ECN 451: practice questions", kind: .study, minutes: 180, notBefore: monday, deadline: plus(monday, 1),
                                     priority: 1, splittable: true, link: "tide://session?topic=x", course: "ECN 451", reason: "test", source: "study", due: true)]
        r.learn = .init(items: (0..<8).map { item($0, "learn", 60) }, budgets: [Day.key(monday): 480])
        r.focus = afternoon
        let prop = Planner.propose(r, from: monday, to: monday, now: plus(monday, -1), fresh: true, rules: rules)
        let ecn = prop.blocks.filter { $0.taskID.hasPrefix("study-") }.reduce(0) { $0 + $1.minutes }
        let learnMin = prop.blocks.filter { $0.taskID.hasPrefix("learn-") }.reduce(0) { $0 + $1.minutes }
        check(ecn == 180, "learn: School's session is placed whole before Learn", "\(ecn)")
        check(ecn + learnMin <= rules.studyTotalMaxPerDay && learnMin > 0, "learn: School and Learn together stay under the total study limit", "\(ecn)+\(learnMin)")
        check(noOverlap(prop.blocks.filter { !$0.anchor }, []), "learn: no two blocks of the plan overlap")
        check(prop.warnings.contains { $0.id == "learn-dropped" } && prop.days.first?.study == ecn + learnMin, "learn: the plan says what Learn left out, and the day's load counts it")

        // 7. The exam window: a short review and the interview problem only.
        let examDay = plus(monday, 2)
        let exam = LearnPlanner.place([item(0, "learn", 60, day: examDay), item(1, "review", 15, day: examDay), item(2, "practice", 30, day: examDay), item(3, "check", 20, day: examDay)],
                                      budgets: [Day.key(examDay): 120], frames: [frame(examDay)], taken: [], study: [:], rules: rules, focus: afternoon, exams: (monday, plus(monday, 14)))
        check(exam.blocks.map(\.title) == ["review 1", "practice 2"] && exam.blocks.reduce(0, { $0 + $1.minutes }) <= rules.learnMaxInExams, "learn: in the exam window only the review and the problem, kept short", "\(exam.blocks.map(\.title))")
        let before = LearnPlanner.place([item(0, "learn", 60, day: monday)], budgets: [:], frames: [frame(monday)], taken: [], study: [:], rules: rules, focus: afternoon, exams: (plus(monday, 1), plus(monday, 14)))
        check(before.blocks.count == 1, "learn: before the window, lessons as usual")
        let kept = LearnPlanner.place([item(0, "learn", 60), item(1, "maths", 30, done: true), item(2, "review", 20)], budgets: [:], frames: [frame(monday)], taken: [], study: [:],
                                      rules: rules, focus: afternoon, skip: [item(2, "", 0).id])
        check(kept.blocks.map(\.title) == ["learn 0"], "learn: done items and items already on the calendar aren't placed again")

        // 8. Free time for Tide: classes with their buffer, meals and other plans out; study blocks count as free.
        let fixed: [RangePlanner.Fixed] = [.init(title: "ECN 451 class", start: on(monday, "14:00"), end: on(monday, "16:00"), kind: .class),
                                           .init(title: "Rank", start: on(monday, "09:00"), end: on(monday, "12:00"), kind: .planned, id: "work-1"),
                                           .init(title: "Study", start: on(monday, "17:00"), end: on(monday, "18:00"), kind: .planned, id: "study-9")]
        let lunch = RangePlanner.Task(id: "lunch", title: "Lunch", kind: .meal, minutes: 30, notBefore: on(monday, "11:30"), deadline: on(monday, "15:00"), splittable: false,
                                      target: on(monday, "13:00"), reason: "", source: "routine")
        var roomy = rules; roomy.studyTotalMaxPerDay = 1000
        let a = LearnPlanner.availability(frames: [frame(monday), frame(plus(monday, 1))], fixed: fixed, anchors: [lunch], studyIDs: ["study-9"], rules: roomy)
        // Gaps 06:45–09:00, 12:00–13:00, 13:30–13:50 and 16:10–21:15 (the study block is free time): less a break after
        // each sitting but the last, and the 20-minute scrap is too short to count: 125 + 50 + 0 + 305.
        check(a.days[Day.key(monday)] == 480, "learn: free study time is the day less classes (and their buffer), work, meals and breaks", "\(a.days)")
        let capped = LearnPlanner.availability(frames: [frame(plus(monday, 1))], fixed: [], anchors: [], studyIDs: [], rules: rules)
        check(capped.days[Day.key(plus(monday, 1))] == rules.studyTotalMaxPerDay, "learn: an empty day offers at most the total study limit")
        check(a.notes[Day.key(monday)] == "Rank 09:00–12:00, ECN 451 class 14:00–16:00", "learn: notes say what the day goes around", a.notes[Day.key(monday)] ?? "nil")
        check(LearnPlanner.hash(a.days, a.notes) == LearnPlanner.hash(a.days, a.notes) && LearnPlanner.hash(a.days, a.notes) != LearnPlanner.hash(a.days.merging([Day.key(monday): 1]) { _, n in n }, a.notes),
              "learn: the same numbers hash the same, a change doesn't")

        // 9. Re-planning: missed stays as the record and comes back where Tide moved it; gone and done come off; clashes move.
        let now = on(monday, "12:00")
        let tue = plus(monday, 1)
        func block(_ it: LearnPlanner.Item, _ s: Date, _ minutes: Int) -> RangePlanner.Block {
            var b = RangePlanner.Block(id: "\(it.taskID)#1", taskID: it.taskID, day: Day.key(s), kind: .study, title: it.title, start: s, end: s.addingTimeInterval(Double(minutes) * 60),
                                       reason: "From Tide Learn", link: it.link)
            b.state = .accepted
            return b
        }
        let missedA = item(0, "learn", 60), aheadB = item(1, "maths", 30), goneC = item(2, "review", 20), doneE = item(4, "practice", 30)
        let base = [block(missedA, on(monday, "08:00"), 60), block(aheadB, on(monday, "15:00"), 30), block(goneC, on(monday, "17:00"), 20), block(doneE, on(monday, "18:00"), 30)]
        var movedA = missedA; movedA.day = tue
        var e = doneE; e.done = true
        let newD = item(3, "practice", 30, day: tue)
        let week = LearnPlanner.Week(items: [movedA, aheadB, e, newD], budgets: [Day.key(monday): 120, Day.key(tue): 120])
        let ctx = Replanner.Context(now: now)
        let frames = [RangePlanner.Frame(day: monday, lo: on(monday, "12:05"), hi: on(monday, "21:15")), frame(tue)]
        let rv = LearnPlanner.revise(base: base, week: week, frames: frames, taken: [], study: [:], rules: rules, focus: afternoon, exams: nil, context: ctx)
        check(rv.keep.map(\.taskID).sorted() == [missedA.taskID, aheadB.taskID].sorted(), "learn re-plan: the missed block stays as the record, a fine one stays put", "\(rv.keep.map(\.title))")
        check(Set(rv.drops) == [base[2].id, base[3].id] && rv.changes.filter { $0.kind == .removed }.map(\.why).sorted() == ["Tide took it off its week", "done in Tide"],
              "learn re-plan: what Tide took off or ticked comes off the calendar", "\(rv.changes.map { "\($0.kind) \($0.title) \($0.why)" })")
        let addedA = rv.fresh.first { $0.taskID == missedA.taskID }
        check(addedA?.day == Day.key(tue) && rv.changes.contains { $0.kind == .added && $0.missed == true && $0.title == missedA.title }, "learn re-plan: a missed item is placed again on the day Tide moved it to", "\(rv.fresh.map { "\($0.title) \($0.day)" })")
        check(rv.fresh.contains { $0.taskID == newD.taskID } && rv.fresh.allSatisfy { $0.start > now }, "learn re-plan: new items in Tide's week are placed, never in the past")
        let clash = LearnPlanner.revise(base: [base[1]], week: week, frames: frames, taken: [(on(monday, "14:50"), on(monday, "16:00"))], study: [:], rules: rules, focus: afternoon, exams: nil, context: ctx)
        let mv = clash.changes.first { $0.kind == .moved }
        check(mv?.was == base[1].id && clash.fresh.first { $0.taskID == aheadB.taskID }?.replaces == base[1].id && clash.drops.isEmpty == false,
              "learn re-plan: School or a meeting on a Learn block moves it", "\(clash.changes.map { "\($0.kind) \($0.why)" })")
        let quiet = LearnPlanner.revise(base: base, week: nil, frames: frames, taken: [], study: [:], rules: rules, focus: afternoon, exams: nil, context: ctx)
        check(quiet.changes.isEmpty && quiet.keep.count == 4, "learn re-plan: without Tide's week, nothing moves")

        learnAgainstFakeTide()
    }

    /// The Learn endpoints against a fake Tide: the week (and Learn off), free time sent only when it changed,
    /// Learn blocks in the schedule, and a check-in that takes Tide's own tick.
    static func learnAgainstFakeTide() {
        let cal = Calendar.current
        let now = Date()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plain-learn-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        TideSync.stateURL = dir.appendingPathComponent("tide-sync.json")
        guard let tide = try? FakeTide(), tide.port > 0 else { check(false, "learn: fake Tide starts"); return }
        setenv("PLAIN_TIDE_API", tide.base, 1)
        setenv("PLAIN_TIDE_TOKEN", "test-token", 1)
        defer { unsetenv("PLAIN_TIDE_API"); unsetenv("PLAIN_TIDE_TOKEN"); tide.stop(); TideSync.stateURL = nil; try? FileManager.default.removeItem(at: dir) }
        check(!TideAPI.baseURL.absoluteString.contains("47820"), "learn: the tests talk to the fake Tide, not the owner's")

        let today = Day.key(now)
        let tomorrow = Day.key(cal.date(byAdding: .day, value: 1, to: now)!)
        tide.routes["GET /v1/learn/week"] = (200, """
            {"weekStart":"\(today)","days":[{"date":"\(today)","budget":90,"items":[{"id":"\(today)#0","kind":"learn","title":"Eigenvalues","area":"Linear Algebra","minutes":50,"done":true,"link":"tide://agenda?item=\(today)%230","peak":true}]},
              {"date":"\(tomorrow)","budget":60,"items":[{"id":"\(tomorrow)#0","kind":"practice","title":"Interview problem","area":"Probability","minutes":30,"done":false,"link":"tide://agenda?item=\(tomorrow)%230","priority":1,"splittable":false}]}]}
            """)
        let w = wait { try? await TideAPI.learnWeek(date: today, token: "test-token") }
        check(w?.days.count == 2 && w?.days[1].items.first?.priority == 1, "learn: Tide's week is read")
        check(tide.requests.last?.path == "/v1/learn/week?date=\(today)" && tide.requests.last?.headers["authorization"] == "Bearer test-token", "learn: asked for the day's week with the token", tide.requests.last?.path ?? "")

        let plans = PlanStore(directory: dir.appendingPathComponent("plans"))
        let planner = Planner(store: plans, memory: WrenMemory(url: dir.appendingPathComponent("memory.md")))
        // A range longer than the week reads the next one too.
        let before = tide.requests.count
        let r = wait { var x = Planner.RangeInputs(); await planner.readLearn(from: now, to: cal.date(byAdding: .day, value: 9, to: now)!, into: &x); return x }
        let reads = tide.requests.dropFirst(before).map(\.path)
        check(reads.count == 2 && reads[1] == "/v1/learn/week?date=\(Day.key(cal.date(byAdding: .day, value: 2, to: now)!))", "learn: a longer range reads the following week", "\(reads)")
        check(r.learn?.items.count == 2 && r.sources.contains { $0.hasPrefix("Tide Learn: 1 item to place") }, "learn: the plan says what Learn brought", "\(r.sources)")
        // Learn off: School only, said plainly, not a problem.
        tide.routes["GET /v1/learn/week"] = (404, "{\"error\":\"Learn is off.\"}")
        let off = wait { var x = Planner.RangeInputs(); await planner.readLearn(from: now, to: now, into: &x); return x }
        check(off.learn == nil && off.sources == ["Tide Learn: off, so School only"] && off.problems.isEmpty, "learn: a 404 means Learn is off: School only", "\(off.sources) \(off.problems)")
        let said = wait { () async -> String in do { return try await TideAPI.learnWeek(date: today, token: "test-token") == nil ? "off" : "on" } catch { return "\(error)" } }
        check(said == "off", "learn: 404 reads as off, not as an error", said)

        // Free time: sent on a new day, then only when it changed, always when forced.
        tide.routes["PUT /v1/plain/availability"] = (200, "{\"ok\":true}")
        let noon = Day.at(now, "12:00")!
        let days = [today: 240, tomorrow: 300], notes = [today: "class 14:00–16:00, Rank 09:00–12:00"]
        func puts() -> [FakeTide.Request] { tide.requests.filter { $0.method == "PUT" && $0.path == "/v1/plain/availability" } }
        _ = wait { await planner.pushAvailability(days, notes: notes, now: noon, force: false, token: "test-token") }
        let body = puts().first.flatMap { try? JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? [String: Any] }
        check(puts().count == 1 && (body?["days"] as? [String: Int]) == days && (body?["notes"] as? [String: String]) == notes
              && puts().first?.headers["authorization"] == "Bearer test-token", "learn: free time goes to Tide as days and notes, with the token", puts().first?.body ?? "none")
        _ = wait { await planner.pushAvailability(days, notes: notes, now: noon.addingTimeInterval(1800), force: false, token: "test-token") }
        check(puts().count == 1, "learn: the same numbers aren't sent again")
        _ = wait { await planner.pushAvailability([today: 200, tomorrow: 300], notes: notes, now: noon.addingTimeInterval(3600), force: false, token: "test-token") }
        check(puts().count == 2, "learn: changed numbers are sent")
        _ = wait { await planner.pushAvailability([today: 200, tomorrow: 300], notes: notes, now: noon.addingTimeInterval(3700), force: true, token: "test-token") }
        check(puts().count == 3, "learn: a plan, an apply or a revision always sends")
        _ = wait { await planner.pushAvailability([today: 200, tomorrow: 300], notes: notes, now: cal.date(byAdding: .day, value: 1, to: noon)!, force: false, token: "test-token") }
        check(puts().count == 4, "learn: a new day sends")
        tide.routes["PUT /v1/plain/availability"] = (404, "{\"error\":\"No such endpoint.\"}")
        let older = wait { await planner.pushAvailability([today: 1], notes: [:], now: now, force: true, token: "test-token") }
        check(TideSync.load().availabilityProblem != nil && older.contains("didn't take"), "learn: an older Tide's refusal is noted, not raised", older)

        // Learn blocks in the schedule: the item, not a course or a School block; never ticked as one.
        let start = now.addingTimeInterval(-70 * 60), end = now.addingTimeInterval(-10 * 60)
        let itemLink = LearnPlanner.link(LearnPlanner.link(item: "\(today)#0"), block: "learn-\(today)#0#1")
        var plan = DayPlan(day: today)
        plan.blocks = [PlanBlock(id: "learn-\(today)#0#1", kind: .study, title: "Eigenvalues", start: start, end: end, note: "From Tide Learn · Linear Algebra · learn\n" + itemLink, busy: true, state: .kept)]
        plan.approvedAt = now
        plans.save(plan)
        tide.routes["PUT /v1/plain/schedule"] = (200, "{\"ok\":true}")
        tide.routes["GET /v1/sessions"] = (200, "{\"count\":0,\"minutes\":0,\"sessions\":[]}")
        tide.routes["GET /v1/learn/week"] = (200, """
            {"weekStart":"\(today)","days":[{"date":"\(today)","budget":90,"items":[{"id":"\(today)#0","kind":"learn","title":"Eigenvalues","minutes":50,"done":true}]}]}
            """)
        // Tide logged nothing in the block, but ticked the item itself (a session opened from the link): done.
        let checked = wait { await planner.studyCheckIns(now: now, token: "test-token", notifyUser: false) }
        check(checked.first?.state == "done" && checked.first?.learnItem == "\(today)#0" && plans.load(today)?.blocks.first?.done == true, "learn: a check-in takes Tide's own tick of the item", "\(checked)")
        _ = wait { await planner.syncTide(now: now, token: "test-token") }
        let put = tide.requests.last { $0.method == "PUT" && $0.path == "/v1/plain/schedule" }
        let sent = (put.flatMap { try? JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? [String: Any] }?["blocks"] as? [[String: Any]])?.first
        check(sent?["learnItem"] as? String == "\(today)#0" && sent?["course"] == nil && sent?["tideBlock"] == nil && sent?["state"] as? String == "done"
              && sent?["link"] as? String == itemLink, "learn: the schedule names the Learn item, with the link and how it went", "\(sent ?? [:])")
        check(!tide.requests.contains { $0.method == "POST" }, "learn: a Learn block is never ticked as a School block")
    }
}
