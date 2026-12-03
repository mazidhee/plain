import Foundation

/// Month planning on fixture days, nothing real touched: a continuous day (every minute from waking to bed is
/// something, nothing overlaps), month coverage with Christmas, New Year and the exam ramp, the holidays
/// themselves, small Tide Learn items grouped into one sitting, Tide's Things copies not planned twice, and
/// plan changes read from sample Teams, WhatsApp and mail texts with the source in the reason.
extension SelfTest {
    static func monthChecks() {
        let cal = Calendar.current
        func on(_ day: Date, _ hhmm: String) -> Date { Day.at(day, hhmm)! }
        func plus(_ d: Date, _ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: d)! }
        var rules = RangePlanner.Rules()
        rules.breaks = nil
        rules.holidays = nil

        // MARK: A continuous day

        let thu = Day.date("2031-03-06")!   // a Thursday
        let busy: [DayFlow.Busy] = [
            .init(title: "Morning routine", start: on(thu, "06:00"), end: on(thu, "06:45"), focus: false),
            .init(title: "Breakfast", start: on(thu, "06:48"), end: on(thu, "07:10"), focus: false),           // 3 min gap
            .init(title: "Tide Learn", start: on(thu, "08:00"), end: on(thu, "09:30"), focus: true),            // 50 min gap
            .init(title: "ECN 451", start: on(thu, "09:40"), end: on(thu, "11:00"), focus: true),               // 10 min gap
            .init(title: "Deep work", start: on(thu, "11:10"), end: on(thu, "12:30"), focus: true),             // 10 min, then 4h of focus
            .init(title: "Lunch", start: on(thu, "13:20"), end: on(thu, "13:50"), focus: false),               // 50 min after a long stretch
            .init(title: "Replies", start: on(thu, "14:15"), end: on(thu, "14:45"), focus: true),               // 25 min
            .init(title: "Run", start: on(thu, "17:30"), end: on(thu, "18:00"), focus: false),                 // long afternoon gap
            .init(title: "Overlapping meeting", start: on(thu, "17:45"), end: on(thu, "18:15"), focus: true),   // overlaps the run
            .init(title: "Wind-down", start: on(thu, "21:15"), end: on(thu, "22:00"), focus: false),
        ]
        let fills = DayFlow.fill(busy, from: on(thu, "06:00"), to: on(thu, "22:00"), buffer: 10, breakAfter: 90, breakMinutes: 15)
        check(DayFlow.uncovered(busy, fills, from: on(thu, "06:00"), to: on(thu, "22:00")) == 0, "flow: every minute from waking to bed is covered",
              "\(DayFlow.uncovered(busy, fills, from: on(thu, "06:00"), to: on(thu, "22:00"))) min uncovered")
        check(DayFlow.overlaps(busy, fills).isEmpty, "flow: no fill overlaps a block or another fill", DayFlow.overlaps(busy, fills).map(\.title).joined(separator: ", "))
        let afterStretch = fills.first { $0.start == on(thu, "12:30") }
        check(afterStretch?.kind == .break && afterStretch?.minutes == 15, "flow: a 15-minute break after a long stretch of focus", "\(String(describing: afterStretch))")
        check(fills.first { $0.start == on(thu, "12:45") }?.kind == .free, "flow: the rest of that gap is free time, labelled")
        check(fills.first { $0.start == on(thu, "09:30") }?.kind == .buffer, "flow: a 10-minute gap is a transition")
        check(fills.first { $0.start == on(thu, "06:45") }?.title == "Transition", "flow: a 3-minute gap is a transition too")
        check(fills.first { $0.start == on(thu, "07:10") }?.kind == .free, "flow: an hour before focus is free time, not a break")
        check(fills.first { $0.start == on(thu, "13:50") }?.kind == .break, "flow: a short gap is a short break")
        check(fills.filter { $0.kind == .break }.count <= 3, "flow: fewer, well-placed breaks (not one after every block)", "\(fills.filter { $0.kind == .break }.count)")
        check(fills.filter { $0.kind == .free }.allSatisfy { $0.title.hasPrefix("Free · ") }, "flow: free time says what it's good for")
        check(DayFlow.fill([], from: on(thu, "06:00"), to: on(thu, "22:00")).count == 1, "flow: an empty day is one stretch of free time")

        // A proposal's detailed days are continuous: frames, fixed classes, anchors and work placed by the planner.
        let mon = Day.date("2031-03-03")!
        var inputs = Planner.RangeInputs()
        for n in 0..<7 {
            let d = plus(mon, n), key = Day.key(d)
            inputs.frames.append(.init(day: d, lo: on(d, "06:45"), hi: on(d, "21:15")))
            inputs.tasks.append(.init(id: "morning-\(key)", title: "Morning routine", kind: .routine, minutes: 45, at: on(d, "06:00"), reason: "test", source: "routine"))
            inputs.tasks.append(.init(id: "winddown-\(key)", title: "Wind-down", kind: .routine, minutes: 45, at: on(d, "21:15"), reason: "test", source: "routine"))
            inputs.tasks.append(.init(id: "lunch-\(key)", title: "Lunch", kind: .meal, minutes: 30, notBefore: on(d, "11:30"), deadline: on(d, "15:00"), splittable: false,
                                      target: on(d, "13:00"), reason: "test", source: "routine"))
            if n < 5 { inputs.fixed.append(.init(title: "ECN 451", start: on(d, "10:00"), end: on(d, "12:00"), kind: .class)) }
            if n < 5 { inputs.fixed.append(.init(title: "Head to ECN 451", start: on(d, "09:30"), end: on(d, "10:00"), kind: .travel)) }
        }
        inputs.tasks.append(.init(id: "report", title: "Recon report", kind: .work, minutes: 240, deadline: plus(mon, 4), reason: "test", source: "things", due: true))
        inputs.tasks.append(.init(id: "admin", title: "Fill the form", kind: .todo, minutes: 30, deadline: plus(mon, 2), splittable: false, reason: "test", source: "things", due: true))
        let prop = Planner.propose(inputs, from: mon, to: plus(mon, 6), now: on(mon, "05:00"), fresh: true, rules: rules)
        var holes: [String] = [], clashes: [String] = []
        for f in inputs.frames {
            let key = Day.key(f.day)
            let mine = prop.blocks.filter { $0.day == key }
            let from = mine.filter { $0.taskID.hasPrefix("morning-") }.map(\.start).min() ?? f.lo
            let to = mine.filter { $0.taskID.hasPrefix("winddown-") }.map(\.end).max() ?? f.hi
            let b = DayFlow.busy(day: key, fixed: inputs.fixed, blocks: prop.blocks)
            let fl = (prop.flow ?? []).filter { $0.day == key }
            let u = DayFlow.uncovered(b, fl, from: from, to: to)
            if u > 0 { holes.append("\(key) \(u)m") }
            if !DayFlow.overlaps(b, fl).isEmpty { clashes.append(key) }
        }
        check(prop.flow?.isEmpty == false && holes.isEmpty, "proposal: every minute of each detailed day from waking to bed is assigned", holes.joined(separator: ", "))
        check(clashes.isEmpty, "proposal: the flow never sits on a block", clashes.joined(separator: ", "))
        let admin = prop.blocks.first { $0.taskID == "admin" }
        check(admin.map { Day.hhmm($0.start) >= rules.adminFrom } ?? false, "energy: light admin goes after lunch", admin.map { Day.hhmm($0.start) } ?? "not placed")

        // MARK: Holidays

        let xmas = Holidays.on(Day.date("2026-12-25")!, rules: rules)
        check(xmas.holiday?.kind == "family" && xmas.noWork && xmas.noClasses, "holidays: Christmas Day is for family, no classes, no work")
        check(Holidays.on(Day.date("2026-12-24")!, rules: rules).holiday?.kind == "light", "holidays: Christmas Eve is a lighter day")
        check(Holidays.on(Day.date("2027-01-01")!, rules: rules).noWork, "holidays: New Year's Day is off")
        check(Holidays.on(Day.date("2027-01-02")!, rules: rules).inBreak?.assumed == true, "holidays: the Christmas break is assumed until the owner gives dates")
        check(Holidays.on(Day.date("2026-12-10")!, rules: rules).holiday == nil && Holidays.on(Day.date("2026-12-10")!, rules: rules).inBreak == nil, "holidays: an ordinary day is ordinary")
        var own = rules
        own.breaks = [.init(from: "2026-12-21", to: "2027-01-10", title: "UNILAG break")]
        check(Holidays.on(Day.date("2027-01-08")!, rules: own).inBreak?.title == "UNILAG break" && Holidays.assumption(from: Day.date("2026-12-03")!, to: Day.date("2027-01-02")!, rules: own) == nil,
              "holidays: the owner's own break dates win and aren't called an assumption")
        var xf = RangePlanner.Frame(day: Day.date("2026-12-25")!, lo: on(Day.date("2026-12-25")!, "06:45"), hi: on(Day.date("2026-12-25")!, "21:15"))
        Holidays.shape(&xf, xmas, rules)
        check(RangePlanner.window(.work, xf, rules) == nil && RangePlanner.cap(.study, on: xf.day, rules, examFrom: nil, light: xf.light) < rules.studyMaxPerDay,
              "holidays: no work and less study on Christmas Day")

        // MARK: Month coverage

        let start = Day.date("2026-12-03")!
        var mi = MonthPlanner.Inputs()
        mi.examWindow = (Day.date("2027-01-25")!, Day.date("2027-02-12")!)
        mi.study = [.init(code: "ECN 451", title: "Econometrics", needed: 2400, done: 300, left: 2100, exam: "2027-01-27", examKnown: true, lastDay: "2027-01-26",
                          sessions: 20, everyDays: 2, perSession: 90, status: "behind")]
        mi.routines = [("Run", [3, 5, 7])]
        mi.goals = ["CGPA ≥ 4.00", "a light final semester"]
        for n in 0..<62 {
            let d = plus(start, n)
            var f = RangePlanner.Frame(day: d, lo: on(d, "06:45"), hi: on(d, "21:15"))
            let info = Holidays.on(d, rules: rules)
            Holidays.shape(&f, info, rules)
            mi.frames.append(f)
            let wd = cal.component(.weekday, from: d)
            if !info.noClasses, (2...6).contains(wd) { mi.fixed.append(.init(title: "ECN 451", start: on(d, "10:00"), end: on(d, "12:00"), kind: .class)) }
        }
        mi.deadlines = [.init(day: Day.date("2026-12-11")!, title: "Submit term paper", kind: "deadline", source: "WhatsApp")]
        let month = MonthPlanner.outline(from: start, days: 62, proposal: nil, inputs: mi, rules: rules, now: on(start, "08:00"))
        let keys = month.days.map(\.day)
        check(keys.count == 62 && Set(keys).count == 62 && keys.first == "2026-12-03" && keys.last == Day.key(plus(start, 61)), "month: every day covered once, in order")
        func day(_ k: String) -> MonthPlanner.DayOutline? { month.days.first { $0.day == k } }
        check(day("2026-12-25")?.tone == "family" && day("2026-12-25")?.budgets.work == 0 && (day("2026-12-25")?.fixed.contains { $0.kind == "holiday" } ?? false),
              "month: Christmas Day is family, no work, and says it's a holiday")
        check((day("2026-12-25")?.budgets.study ?? 999) < (day("2026-12-10")?.budgets.study ?? 0), "month: Christmas Day is lighter than an ordinary day")
        check(day("2026-12-24")?.tone == "light", "month: Christmas Eve is lighter")
        check(day("2026-12-22")?.fixed.contains { $0.kind == "class" } == false, "month: no classes in the Christmas break")
        check(day("2026-12-11")?.deadlines.contains { $0.title == "Submit term paper" } == true && day("2027-01-27")?.deadlines.contains { $0.kind == "exam" } == true,
              "month: deadlines and exams land on their days")
        let ramp = month.days.filter { $0.tone == "ramp" }
        check(ramp.count >= 15 && (ramp.last?.budgets.study ?? 0) > (ramp.first?.budgets.study ?? 0), "month: study ramps up into the exams",
              "\(ramp.first?.budgets.study ?? -1)→\(ramp.last?.budgets.study ?? -1)")
        check(day("2027-01-26")?.tone == "exams" || day("2027-01-25")?.tone == "exams", "month: the exam window is exam days")
        check(day("2027-01-27").map { $0.budgets.learn <= rules.learnMaxInExams && $0.budgets.work <= 60 } ?? false, "month: Learn short and work light in the exams")
        check(month.days.allSatisfy { $0.budgets.study + $0.budgets.learn + $0.budgets.work <= max(0, Int(Double($0.free) * 0.67)) + 15 }, "month: no day budgeted past what it holds")
        check(day("2026-12-03")?.keyBlocks.contains { $0.kind == "run" } == true, "month: runs on Tue/Thu/Sat")
        check(month.assumptions.contains { $0.contains("UNILAG") } && month.goals.contains("CGPA ≥ 4.00"), "month: says what it assumed and what it's shaped by")

        // MARK: Tide Learn, grouped

        let gd = Day.date("2031-03-04")!
        func learn(_ id: String, _ title: String, _ s: String, _ m: Int) -> RangePlanner.Block {
            .init(id: "learn-\(id)#1", taskID: "learn-\(id)", day: Day.key(gd), kind: .study, title: title, start: on(gd, s), end: on(gd, s).addingTimeInterval(Double(m) * 60),
                  reason: "From Tide Learn", link: LearnPlanner.link(item: id))
        }
        let grouped = LearnPlanner.group([learn("2031-03-04#1", "Lesson: Dicts", "08:00", 15), learn("2031-03-04#2", "Sets", "08:25", 20),
                                          learn("2031-03-04#3", "Functions", "08:55", 15), learn("2031-03-04#4", "Interview problem", "14:00", 45)], rules: rules)
        check(grouped.count == 2, "learn: three small items in a row are one sitting", "\(grouped.map(\.title))")
        check(grouped.first?.title == "Tide Learn · Dicts, sets, functions" && grouped.first?.minutes == 50, "learn: the sitting is named for its items and lasts their minutes",
              "\(grouped.first?.title ?? "") \(grouped.first?.minutes ?? 0)")
        check(LearnPlanner.itemIDs(grouped.first?.link) == ["2031-03-04#1", "2031-03-04#2", "2031-03-04#3"], "learn: the sitting still names every item for Tide",
              "\(LearnPlanner.itemIDs(grouped.first?.link))")
        let synced = TideSync.schedule([DayPlan(day: Day.key(gd), blocks: [PlanBlock(id: "g1", kind: .study, title: grouped[0].title, start: grouped[0].start, end: grouped[0].end,
                                                                                    note: grouped[0].link, source: .wren, busy: true, state: .kept)], approvedAt: Date())],
                                       sessions: [], courses: [], now: on(gd, "07:00"))
        check(synced.compactMap(\.learnItem) == ["2031-03-04#1", "2031-03-04#2", "2031-03-04#3"], "learn: Tide hears about each item in a grouped sitting", "\(synced.compactMap(\.learnItem))")
        let long = (0..<6).map { learn("2031-03-04#\($0 + 10)", "Item \($0)", String(format: "08:%02d", $0 * 10), 5) }
        check(LearnPlanner.group(long, rules: rules).allSatisfy { $0.minutes <= rules.maxChunk }, "learn: a sitting is never longer than a chunk")

        var tide = Planner.RangeInputs()
        tide.learn = .init(items: [.init(id: "x", kind: "lesson", title: "Dicts and sets", minutes: 20, done: false, link: "tide://agenda?item=x", day: gd, order: 0)])
        tide.tasks = [.init(id: "things-a", title: "Dicts and sets", kind: .todo, minutes: 30, reason: "t", source: "things"),
                      .init(id: "things-b", title: "This week: graphs", kind: .todo, minutes: 30, reason: "t", source: "things"),
                      .init(id: "things-c", title: "Morning workout · 15 min: speed maths, bits, odds, logic, recall", kind: .todo, minutes: 30, reason: "t", source: "things"),
                      .init(id: "things-d", title: "Pay rent", kind: .todo, minutes: 15, reason: "t", source: "things")]
        tide.tideTodos = ["things-a": ("Dicts and sets", true, false), "things-b": ("This week: graphs", true, false), "things-c": ("Morning workout", false, true)]
        Planner.dedupeTide(&tide)
        check(tide.tasks.map(\.id) == ["things-c", "things-d"], "tide: Things copies of Learn items aren't planned twice", "\(tide.tasks.map(\.id))")
        check(tide.tasks.first.map { $0.kind == .study && $0.minutes <= 20 && !$0.splittable } ?? false, "tide: the drill is one short study sitting")

        // MARK: Plan changes from messages

        let day0 = Day.date("2031-03-05")!   // a Wednesday
        let sent = on(day0, "08:10")
        let teams = PlanCapture.parse("I've moved the sync to 15:00 today, see you there", sent: sent, app: "Teams", chat: nil, from: "Leke Adeyemi", agent: "work", requests: true, me: ["Divine"])
        check(teams?.kind == .meetingMove && teams?.time == "15:00" && teams?.day == Day.key(day0), "messages: a moved meeting on Teams is read", "\(String(describing: teams))")
        let wa = PlanCapture.parse("CSC 401 class won't hold tomorrow, the lecturer travelled", sent: sent, app: "WhatsApp", chat: "CSC 401 class", from: "Class rep", agent: "school")
        check(wa?.kind == .classChange && wa?.cancelled == true && wa?.course == "CSC 401", "messages: a cancelled class on WhatsApp is read", "\(String(describing: wa))")
        let mail = PlanCapture.parse("Reconciliation report. Hi Divine, could you send the reconciliation report by Friday?", sent: sent, app: "Mail", chat: nil, from: "Ada Obi",
                                     agent: "work", requests: true, me: ["Divine"])
        check(mail?.kind == .request && mail?.day == Day.key(plus(day0, 2)), "messages: a request by Friday in mail is read", "\(String(describing: mail))")
        let moved = PlanCapture.parse("Standup is now at 3pm", sent: sent, app: "Teams", chat: nil, from: "Leke", agent: "work", requests: true)
        check(moved?.kind == .meetingMove && moved?.time == "15:00", "messages: 'standup is now at 3pm' is a moved meeting", "\(String(describing: moved))")

        let fixed: [RangePlanner.Fixed] = [
            .init(title: "Team sync", start: on(day0, "11:00"), end: on(day0, "11:30"), kind: .event),
            .init(title: "Head to CSC 401", start: on(plus(day0, 1), "09:30"), end: on(plus(day0, 1), "10:00"), kind: .travel),
            .init(title: "CSC 401 Compilers", start: on(plus(day0, 1), "10:00"), end: on(plus(day0, 1), "12:00"), kind: .class),
        ]
        let effect = PlanSignals.apply([teams!, wa!, mail!], fixed: fixed, days: [day0, plus(day0, 1), plus(day0, 2), plus(day0, 3)], now: sent)
        let sync = effect.fixed.first { $0.title == "Team sync" }
        check(sync.map { Day.hhmm($0.start) == "15:00" && Day.hhmm($0.end) == "15:30" } ?? false, "signals: the sync sits at its new time, same length")
        check(sync?.why == "Leke moved the sync to 15:00 on Teams", "signals: and says who moved it, where", sync?.why ?? "")
        check(!effect.fixed.contains { $0.title.contains("CSC 401") }, "signals: a cancelled class frees its time and the trip there")
        check(effect.changes.contains { $0.kind == .removed && $0.why.contains("Class rep") && $0.why.contains("WhatsApp") }, "signals: the cancelled class is said, with its source")
        let ask = effect.tasks.first { $0.id == "capture-\(mail!.id)" }
        check(ask.map { $0.deadline == plus(day0, 3) && $0.reason.contains("Ada on Mail") && $0.due } ?? false, "signals: a request by Friday is work due Friday, citing the mail",
              "\(String(describing: ask))")
        var dismissed = wa!; dismissed.state = "dismissed"
        check(PlanSignals.apply([dismissed], fixed: fixed, days: [plus(day0, 1)], now: sent).fixed.count == fixed.count, "signals: a dismissed message changes nothing")

        // The revision says why, from the message: the study block at 15:00 moves because Leke moved the sync.
        let frames = [RangePlanner.Frame(day: day0, lo: on(day0, "08:30"), hi: on(day0, "21:15"))]
        var block = RangePlanner.Block(id: "s#1", taskID: "s", day: Day.key(day0), kind: .study, title: "ECN 451 study", start: on(day0, "15:00"), end: on(day0, "16:00"), reason: "test")
        block.state = .accepted
        let rev = Replanner.revise(base: [block], tasks: [], fixed: effect.fixed, frames: frames, rules: rules, context: .init(now: sent))
        let change = rev.changes.first { $0.was == "s#1" }
        check(change?.kind == .moved && change?.why == "Leke moved the sync to 15:00 on Teams", "revision: the moved block cites the Teams message", "\(String(describing: change))")
        check(rev.blocks.allSatisfy { b in !effect.fixed.contains { $0.start < b.end && b.start < $0.end } }, "revision: nothing sits on the moved sync")
    }
}
