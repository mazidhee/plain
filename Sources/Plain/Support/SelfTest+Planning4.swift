import Foundation

extension SelfTest {
    /// Planning that reads like a person planned it: chat asks sized and merged, stale ones asked about,
    /// realistic meals that follow what's in and what was cooked, no empty daytime holes, and the long view.
    static func planning4Checks() {
        let cal = Calendar.current
        let day = Day.date("2031-03-11")! // a Tuesday, far from any real date
        func at(_ h: Int, _ m: Int = 0, _ d: Date? = nil) -> Date { Day.at(d ?? day, h, m) }
        func cap(_ id: String, _ kind: PlanCapture.Item.Kind, _ title: String, from: String, app: String = "Teams", chat: String? = nil,
                 quote: String = "", agent: String = "work", at: Date, day: String? = nil) -> PlanCapture.Item {
            PlanCapture.Item(id: id, kind: kind, title: title, day: day, app: app, chat: chat, from: from, at: at, quote: quote.isEmpty ? title : quote, agent: agent)
        }

        // 1. Sizing: a form is admin, a PR an hour, a review half an hour, an assignment two hours.
        check(CaptureTasks.size(title: "Fill out the FYB Finalist of the Day form", kind: .deadline, agent: "school") == (.todo, 15), "p4: a form is 15 min of admin, not study")
        check(CaptureTasks.size(title: "Raise a PR to staging and share with me", kind: .request, agent: "work") == (.work, 60), "p4: raising a PR is an hour of work")
        check(CaptureTasks.size(title: "Check the comments on the PR", kind: .request, agent: "work") == (.work, 30), "p4: checking comments is half an hour")
        check(CaptureTasks.size(title: "Submit ECN 457 assignment", kind: .deadline, agent: "school") == (.study, 120), "p4: an assignment is two hours of study")

        // 2. Several asks from one person are one sitting; stale ones aren't planned; the deadline doesn't roll.
        let now = at(9)
        let caps = [
            cap("a1", .request, "Raise another PR (Kehinde Ojewale)", from: "Kehinde Ojewale", at: now.addingTimeInterval(-26 * 3600)),
            cap("a2", .request, "Check the comments on the PR (Kehinde Ojewale)", from: "Kehinde Ojewale", at: now.addingTimeInterval(-20 * 3600)),
            cap("a3", .request, "Raise a PR to staging and share with me (Kehinde Ojewale)", from: "Kehinde Ojewale", at: now.addingTimeInterval(-2 * 3600)),
            cap("old", .request, "Send the deck (Leke Adeyemi)", from: "Leke Adeyemi", at: now.addingTimeInterval(-8 * 86400)),
            cap("f1", .deadline, "Fill out the FYB Finalist of the Day form", from: "someone in the group", app: "WhatsApp", chat: "Economics set",
                quote: "Gentle reminder to those who are yet to fill out the form", agent: "school", at: now.addingTimeInterval(-86400), day: "2031-03-14"),
        ]
        let days = (0..<5).map { cal.date(byAdding: .day, value: $0, to: day)! }
        let out = CaptureTasks.tasks(caps, days: days, now: now)
        let kehinde = out.tasks.filter { $0.title.contains("Kehinde") || $0.title.hasPrefix("Kehinde") }
        check(kehinde.count == 1, "p4: three asks from Kehinde are one task", out.tasks.map(\.title).joined(separator: " | "))
        if let k = kehinde.first {
            check(k.minutes == 90 && k.kind == .work, "p4: the merged sitting is the biggest ask plus 15 min for each other", "\(k.minutes) \(k.kind)")
            check(k.deadline == cal.date(byAdding: .day, value: 3, to: cal.startOfDay(for: now.addingTimeInterval(-26 * 3600))), "p4: due three days after the first ask, not three days from now")
        }
        check(out.stale.map(\.id) == ["old"] && !out.tasks.contains { $0.title.contains("deck") }, "p4: an ask over five days old isn't planned, it's asked about")
        check(CaptureTasks.staleWarning(out.stale)?.title.contains("Still open") == true, "p4: stale asks become one 'still open?' question")
        let form = out.tasks.first { $0.title.contains("FYB") }
        check(form?.kind == .todo && form?.minutes == 15 && form?.priority == 3, "p4: a group reminder is a low-priority 15 min to-do", "\(String(describing: form))")

        // 3. Meals: what they asked for wins, a pot lasts, a packed day gets something quick, Lagos staples.
        var prof = WrenProfile()
        prof.pantry = ["Rice", "Eggs", "Plantain", "Pasta", "Tomatoes"]
        prof.dishes = [.init(name: "Jollof rice and chicken", minutes: 45, notes: nil)]
        let opts = FoodPlan.options(profile: prof, timeZone: "Africa/Lagos")
        check(opts.first?.name == "Jollof rice and chicken" && opts.contains { $0.name == "Spaghetti and egg" }, "p4: own dishes first, then Lagos staples the pantry allows")
        check(!opts.contains { $0.name == "Yam and egg sauce" }, "p4: no yam in, no yam and egg sauce")
        var st = FoodPlan.State()
        FoodPlan.record(have: nil, want: "egg fried rice", cooked: nil, serves: nil, day: Day.key(day), into: &st)
        let want = FoodPlan.choose(slot: "lunch", day: Day.key(day), busy: 0.3, state: st, options: opts, eatMinutes: 20, rotation: 0)
        check(want.title == "Lunch · Egg fried rice", "p4: what they feel like wins", want.title)
        var pot = FoodPlan.State()
        let first = FoodPlan.choose(slot: "lunch", day: Day.key(day), busy: 0.2, state: pot, options: opts, eatMinutes: 20, rotation: 0)
        FoodPlan.cooked(first, day: Day.key(day), options: opts, into: &pot)
        let next = FoodPlan.choose(slot: "lunch", day: Day.key(cal.date(byAdding: .day, value: 1, to: day)!), busy: 0.2, state: pot, options: opts, eatMinutes: 20, rotation: 0)
        check(first.title.contains("Jollof") && next.title.hasSuffix("(leftover)") && next.minutes == 30, "p4: an easy day cooks a pot and the next day eats it", "\(first.title) → \(next.title)")
        let late = FoodPlan.choose(slot: "lunch", day: Day.key(cal.date(byAdding: .day, value: 5, to: day)!), busy: 0.2, state: pot, options: opts, eatMinutes: 20, rotation: 0)
        check(!late.title.hasSuffix("(leftover)"), "p4: a pot doesn't last five days")
        let packed = FoodPlan.choose(slot: "dinner", day: Day.key(day), busy: 0.9, state: FoodPlan.State(), options: opts, eatMinutes: 20, rotation: 0)
        check(packed.minutes <= 40, "p4: a packed day gets something quick", packed.title)

        // 4. No empty daytime holes: revision when exams are near, then undated to-dos, small ones batched.
        let frame = RangePlanner.Frame(day: day, lo: at(7), hi: at(21))
        let fixed = [RangePlanner.Fixed(title: "ECN 451", start: at(9), end: at(11), kind: .class)]
        let lunch = RangePlanner.Block(id: "lunch#1", taskID: "lunch", day: Day.key(day), kind: .meal, title: "Lunch", start: at(13), end: at(13, 40), reason: "", anchor: true)
        func todo(_ id: String, _ title: String) -> PlannerTodo { PlannerTodo(json: ["id": id, "title": title])! }
        let backlog = [todo("t1", "Email Henry about Power BI"), todo("t2", "Renew gym card"), todo("t3", "Back up phone photos")]
        let rules = RangePlanner.Rules()
        let rev = [GapFill.Revision(code: "ECN 451", title: "Monetary policy", exam: cal.date(byAdding: .day, value: 20, to: day)!, link: nil)]
        let filled = GapFill.fill(blocks: [lunch], fixed: fixed, frames: [frame], backlog: backlog, revision: rev, rules: rules, now: at(6))
        let added = filled.blocks.filter { $0.id != "lunch#1" }
        check(added.contains { $0.title.hasPrefix("Revise ECN 451") }, "p4: a free stretch near exams takes revision", added.map(\.title).joined(separator: " | "))
        check(added.contains { $0.title.hasPrefix("Small to-dos") || backlog.map(\.title).contains($0.title) }, "p4: a free stretch takes undated to-dos")
        check(added.allSatisfy { $0.start >= at(8) && $0.end <= at(19, 30) }, "p4: filling stays in the daytime")
        check(added.allSatisfy { b in !fixed.contains { $0.start < b.end && b.start < $0.end } && !(b.start < lunch.end && lunch.start < b.end) }, "p4: fills never overlap what's there")
        let full = [RangePlanner.Block(id: "w#1", taskID: "w", day: Day.key(day), kind: .work, title: "Deep work", start: at(11, 30), end: at(17, 30), reason: "")]
        let none = GapFill.fill(blocks: full, fixed: fixed, frames: [frame], backlog: backlog, revision: [], rules: rules, now: at(6))
        check(none.blocks.count == 1, "p4: a day that already holds enough keeps its free time")

        // 5. The long view: weeks with a purpose, revision spread before each exam, more near the end.
        var hi = Horizon.Inputs(from: day, weeks: 10)
        let exam = cal.date(byAdding: .day, value: 35, to: day)!
        hi.exams = [.init(code: "ECN 451", title: "Monetary Economics", day: exam, left: 20 * 60)]
        hi.examWindow = (exam, cal.date(byAdding: .day, value: 10, to: exam)!)
        hi.deadlines = [.init(day: cal.date(byAdding: .day, value: 9, to: day)!, title: "Course registration closes", source: "Tide")]
        let o = Horizon.outline(hi, now: at(9))
        let total = o.weeks.reduce(0) { $0 + $1.study }
        check(o.weeks.count == 10, "p4: ten weeks out")
        check(abs(total - 20 * 60) <= 60, "p4: the revision left is spread over the weeks before the exam", "\(total)")
        let studyWeeks = o.weeks.filter { $0.study > 0 }
        check((studyWeeks.last?.study ?? 0) > (studyWeeks.first?.study ?? 0), "p4: the last fortnight carries more")
        check(o.weeks.contains { $0.tone == "exams" } && o.weeks.contains { $0.tone == "ramp" }, "p4: the run-up and the exams are named")
        check(o.now.first?.contains("ECN 451") == true && o.milestones.contains { $0.contains("registration") }, "p4: where we are and the milestones")

        // 6. A to-do named for the morning is placed in the morning; oats are never dinner.
        check(RangePlanner.byTime("Morning workout · 15 min: speed maths") == "12:00" && RangePlanner.byTime("Final year projects") == nil, "p4: a morning to-do is due by noon")
        var mt = RangePlanner.Task(id: "m", title: "Morning workout", kind: .study, minutes: 20, reason: "", source: "things")
        mt.byTime = "12:00"
        let busyMorning = (7..<12).map { RangePlanner.Fixed(title: "Busy \($0)", start: at($0), end: at($0 + 1), kind: .class) }
        let mp = RangePlanner.place([mt], fixed: busyMorning.filter { $0.start != at(8) }, frames: [frame], rules: rules)
        check(mp.blocks.first { $0.taskID == "m" }.map { $0.end <= at(12) } ?? false, "p4: the morning to-do lands before noon", mp.blocks.map { "\($0.title) \(Day.hhmm($0.start))" }.joined(separator: ", "))
        let dinners = (0..<6).map { FoodPlan.choose(slot: "dinner", day: Day.key(day), busy: 0.5, state: FoodPlan.State(), options: FoodPlan.options(profile: { var p = WrenProfile(); p.pantry = ["Oats", "Bread", "Eggs"]; return p }(), timeZone: "Africa/Lagos"), eatMinutes: 20, rotation: $0).title }
        check(!dinners.contains { $0.contains("Oats") }, "p4: oats aren't dinner", dinners.joined(separator: " | "))

        // 7. Tide closed: its last exam dates are kept; study minutes aren't.
        let examJSON = Data(#"{"exams":[{"course":"ECN 451","date":"2031-04-15"}]}"#.utf8)
        TideAPI.remember("school/exams", examJSON)
        TideAPI.remember("summary", Data("{}".utf8))
        check(TideAPI.remembered("school/exams") == examJSON, "p4: Tide's last exam dates are kept for when it's closed")
        check(TideAPI.remembered("summary") == nil, "p4: study minutes are never served stale")
        check(TideAPI.remembered("school/exams", now: Date().addingTimeInterval(61 * 86400)) == nil, "p4: kept school facts expire after 60 days")
        try? FileManager.default.removeItem(at: TideAPI.keptFile("school/exams"))
    }
}
