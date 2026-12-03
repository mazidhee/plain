import Foundation

/// Planning 2.0 on fixture days: a busy class day, an empty day, exam week, missed sessions, overlapping
/// deadlines and a late-night start. Every plan is checked against the same invariants: nothing on a fixed
/// event (or its buffer), nothing overlapping, inside the hours each kind is allowed, under each day's limit,
/// chunks within bounds, deadlines met or flagged, study spaced and linked to Tide, and nothing written.
extension SelfTest {
    static func rangeChecks() {
        let cal = Calendar.current
        let monday = Day.date("2031-03-03")!   // a Monday
        func on(_ day: Date, _ hhmm: String) -> Date { Day.at(day, hhmm)! }
        func plus(_ d: Date, _ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: d)! }
        var rules = RangePlanner.Rules()
        rules.workAreas = ["work"]
        func frame(_ d: Date) -> RangePlanner.Frame { .init(day: d, lo: on(d, "06:45"), hi: on(d, "21:15")) }
        func task(_ id: String, _ kind: BlockKind, _ minutes: Int, deadline: Date? = nil, notBefore: Date? = nil, priority: Int = 2, splittable: Bool = true, due: Bool = false) -> RangePlanner.Task {
            .init(id: id, title: id, kind: kind, minutes: minutes, notBefore: notBefore, deadline: deadline, priority: priority, splittable: splittable,
                  link: kind == .study ? "tide://session?mode=quiz&topic=\(id)" : nil, reason: "test", source: kind == .study ? "study" : "things", due: due)
        }

        /// The invariants every plan must keep.
        func invariants(_ name: String, _ r: RangePlanner.Result, tasks: [RangePlanner.Task], fixed: [RangePlanner.Fixed], frames: [RangePlanner.Frame], examFrom: Date? = nil) {
            let buf = Double(rules.buffer) * 60
            let work = r.blocks.filter { !$0.anchor }
            func overlaps(_ a: (Date, Date), _ b: (Date, Date)) -> Bool { a.0 < b.1 && b.0 < a.1 }
            let hits = r.blocks.filter { b in fixed.contains { f in overlaps((b.start, b.end), f.buffered && !b.anchor ? (f.start.addingTimeInterval(-buf), f.end.addingTimeInterval(buf)) : (f.start, f.end)) } }
            check(hits.isEmpty, "range \(name): nothing on a fixed event or its buffer", hits.map { "\($0.title) \(Day.hhmm($0.start))" }.joined(separator: ", "))
            let clash = r.blocks.enumerated().filter { i, b in r.blocks.enumerated().contains { j, o in i != j && overlaps((b.start, b.end), (o.start, o.end)) } }
            check(clash.isEmpty, "range \(name): no two blocks overlap", clash.map { "\($0.element.title) \(Day.hhmm($0.element.start))" }.joined(separator: ", "))
            let outside = work.filter { b in
                guard let f = frames.first(where: { Day.key($0.day) == b.day }), let w = RangePlanner.window(RangePlanner.bucket(b.kind), f, rules) else { return true }
                return b.start < w.0 || b.end > w.1
            }
            check(outside.isEmpty, "range \(name): inside the hours each kind is allowed", outside.map { "\($0.title) \($0.day) \(Day.hhmm($0.start))–\(Day.hhmm($0.end))" }.joined(separator: ", "))
            var over: [String] = []
            for (key, list) in Dictionary(grouping: work, by: \.day) {
                for b in [RangePlanner.Bucket.study, .work, .personal] {
                    let total = list.filter { RangePlanner.bucket($0.kind) == b }.reduce(0) { $0 + $1.minutes }
                    if total > RangePlanner.cap(b, on: Day.date(key)!, rules, examFrom: examFrom) { over.append("\(key) \(b.rawValue) \(total)") }
                }
            }
            check(over.isEmpty, "range \(name): under each day's limit per kind", over.joined(separator: ", "))
            let badChunk = work.filter { b in
                guard let t = tasks.first(where: { $0.id == b.taskID }) else { return true }
                return t.splittable ? (b.minutes > rules.maxChunk + 15 || b.minutes < min(15, t.minutes)) : b.minutes != t.minutes
            }
            check(badChunk.isEmpty, "range \(name): chunks between the minimum and maximum", badChunk.map { "\($0.title) \($0.minutes)m" }.joined(separator: ", "))
            let sorted = work.sorted { $0.start < $1.start }
            let tight = zip(sorted, sorted.dropFirst()).filter { a, b in a.day == b.day && b.start < a.end.addingTimeInterval(buf) }
            check(tight.isEmpty, "range \(name): a break between blocks", tight.map { "\($0.0.title)→\($0.1.title) \(Day.hhmm($0.1.start))" }.joined(separator: ", "))
            var late: [String] = [], unflagged: [String] = [], tooMuch: [String] = []
            for t in tasks where t.target == nil {
                let mine = r.blocks.filter { $0.taskID == t.id }
                let got = mine.reduce(0) { $0 + $1.minutes }
                if got > t.minutes { tooMuch.append(t.id) }
                if let d = t.deadline, mine.contains(where: { $0.end > d }) { late.append(t.id) }
                if got < t.minutes, t.at == nil, t.due, !r.warnings.contains(where: { $0.id == "nofit-\(t.id)" }) { unflagged.append(t.id) }
            }
            check(late.isEmpty, "range \(name): deadlines met", late.joined(separator: ", "))
            check(unflagged.isEmpty, "range \(name): what didn't fit is flagged, never dropped quietly", unflagged.joined(separator: ", "))
            check(tooMuch.isEmpty, "range \(name): nothing placed twice", tooMuch.joined(separator: ", "))
            check(work.filter { $0.kind == .study }.allSatisfy { ($0.link ?? "").hasPrefix("tide://") }, "range \(name): every study block opens Tide")
            check(r.warnings.filter { $0.level == .nofit }.allSatisfy { !$0.fixes.isEmpty }, "range \(name): every warning offers a fix")
        }

        // 1. A busy class day (Wednesday): two classes with travel, a meeting, an event; an assignment due tonight.
        do {
            let wed = plus(monday, 2)
            let fixed: [RangePlanner.Fixed] = [
                .init(title: "Head to ECN 451", start: on(wed, "07:30"), end: on(wed, "08:00"), kind: .travel),
                .init(title: "ECN 451", start: on(wed, "08:00"), end: on(wed, "10:00"), kind: .class),
                .init(title: "ECN 452", start: on(wed, "10:00"), end: on(wed, "12:00"), kind: .class),
                .init(title: "Sprint planning", start: on(wed, "13:00"), end: on(wed, "14:00"), kind: .event),
                .init(title: "Bank sync", start: on(wed, "16:00"), end: on(wed, "17:00"), kind: .event),
            ]
            var lunch = task("Lunch", .meal, 30, deadline: on(wed, "15:00"), notBefore: on(wed, "11:30"), splittable: false)
            lunch.target = on(wed, "13:00"); lunch.source = "routine"
            let tasks = [task("ECN 459 assignment", .study, 120, deadline: plus(wed, 1), priority: 1, due: true),
                         task("Metabase dashboard", .work, 60), task("Register courses", .todo, 30, deadline: plus(wed, 1), due: true), lunch]
            let frames = [frame(wed)]
            let r = RangePlanner.place(tasks, fixed: fixed, frames: frames, rules: rules)
            invariants("busy class day", r, tasks: tasks, fixed: fixed, frames: frames)
            check(r.blocks.filter { $0.taskID == "ECN 459 assignment" }.reduce(0) { $0 + $1.minutes } == 120, "range busy class day: the assignment is all placed")
            check(r.blocks.contains { $0.taskID == "Lunch" && $0.start >= on(wed, "11:30") && $0.end <= on(wed, "15:00") }, "range busy class day: lunch around classes")
            let again = RangePlanner.place(tasks, fixed: fixed, frames: frames, rules: rules)
            check(again.blocks == r.blocks && again.warnings == r.warnings, "range: the same inputs give the same plan")
        }

        // 2. An empty day with far too much: limits hold and the rest is named.
        do {
            let tue = plus(monday, 1)
            let tasks = (1...5).map { task("Study \($0)", .study, 90, deadline: plus(tue, 1), due: true) }
                + (1...5).map { task("Work \($0)", .work, 120, deadline: plus(tue, 1), due: true) }
                + [task("Long project", .work, 600)]
            let frames = [frame(tue)]
            let r = RangePlanner.place(tasks, fixed: [], frames: frames, rules: rules)
            invariants("empty day", r, tasks: tasks, fixed: [], frames: frames)
            check(r.warnings.contains { $0.level == .nofit }, "range empty day: too much work is flagged as not fitting")
            check(r.later.contains("Long project"), "range empty day: work without a deadline waits for later, not flagged", r.later.joined(separator: ", "))
            check(r.loads.first.map { $0.status == "full" || $0.status == "over" } == true, "range empty day: the day reads as full", r.loads.first?.status ?? "")
        }

        // 3. Overlapping deadlines: three 2-hour reports due the same evening with room for two.
        do {
            let thu = plus(monday, 3)
            let fixed: [RangePlanner.Fixed] = [.init(title: "Workshop", start: on(thu, "08:00"), end: on(thu, "14:00"), kind: .event)]
            let tasks = [task("Report A", .work, 120, deadline: on(thu, "18:00"), priority: 3, splittable: false, due: true),
                         task("Report B", .work, 120, deadline: on(thu, "18:00"), priority: 1, splittable: false, due: true),
                         task("Report C", .work, 120, deadline: on(thu, "18:00"), priority: 2, splittable: false, due: true)]
            let frames = [frame(thu)]
            let r = RangePlanner.place(tasks, fixed: fixed, frames: frames, rules: rules)
            invariants("overlapping deadlines", r, tasks: tasks, fixed: fixed, frames: frames)
            check(r.blocks.contains { $0.taskID == "Report B" }, "range overlapping deadlines: the most important goes first")
            check(r.warnings.contains { $0.level == .nofit && $0.title == "Report A" }, "range overlapping deadlines: the least important is flagged with fixes",
                  r.warnings.map(\.title).joined(separator: ", "))
        }

        // 4. A week of work: spread over days, never on the weekend, chunked.
        do {
            let frames = (0..<7).map { frame(plus(monday, $0)) }
            let tasks = [task("Job site build", .work, 900, deadline: plus(monday, 7), priority: 2, due: true),
                         task("Reply to email", .work, 45, deadline: plus(monday, 2), priority: 1, splittable: false, due: true),
                         task("Overdue form", .todo, 30, deadline: plus(monday, 1), priority: 1, due: true)]
            let fixedWeek: [RangePlanner.Fixed] = (0..<5).map { i in .init(title: "Standup", start: on(plus(monday, i), "09:00"), end: on(plus(monday, i), "09:15"), kind: .event) }
            let r = RangePlanner.place(tasks, fixed: fixedWeek, frames: frames, rules: rules)
            invariants("week of work", r, tasks: tasks, fixed: fixedWeek, frames: frames)
            check(!r.blocks.contains { $0.kind == .work && [1, 7].contains(cal.component(.weekday, from: $0.start)) }, "range week: no work on the weekend")
            check(Set(r.blocks.filter { $0.taskID == "Job site build" }.map(\.day)).count >= 3, "range week: long work spread over several days")
        }

        // 5. Late-night start: nothing tonight, tomorrow starts after the morning routine.
        do {
            let tue = plus(monday, 1), wed = plus(monday, 2)
            check(RangePlanner.frame(day: tue, start: on(tue, "06:45"), end: on(tue, "21:15"), now: on(tue, "23:30")) == nil, "range late night: tonight has no time left")
            let next = RangePlanner.frame(day: wed, start: on(wed, "06:45"), end: on(wed, "21:15"), now: on(tue, "23:30"))
            check(next?.lo == on(wed, "06:45"), "range late night: tomorrow starts after the morning routine")
            let small = RangePlanner.frame(day: wed, start: on(wed, "06:45"), end: on(wed, "21:15"), now: on(wed, "00:30"))
            check(small?.lo == on(wed, "06:45"), "range after midnight: nothing before you wake")
            let mid = RangePlanner.frame(day: wed, start: on(wed, "06:45"), end: on(wed, "21:15"), now: on(wed, "14:02"))
            check(mid?.lo == on(wed, "14:10"), "range mid-day: starts a few minutes from now, on a 5-minute mark", mid.map { Day.hhmm($0.lo) } ?? "nil")
            // A routine at a fixed time that clashes with a real event is left out, not stacked.
            var routine = task("Morning routine", .routine, 45, splittable: false)
            routine.at = on(wed, "06:00"); routine.source = "routine"
            let ev: [RangePlanner.Fixed] = [.init(title: "Early flight", start: on(wed, "05:30"), end: on(wed, "07:00"), kind: .event)]
            let r = RangePlanner.place([routine], fixed: ev, frames: [frame(wed)], rules: rules)
            check(r.blocks.isEmpty, "range: a fixed-time routine never sits on an event")
        }

        // 6. Study: spacing, exam week, missed sessions, Tide's own plan.
        do {
            let today = monday
            let window = plus(today, 50)
            let micro = StudyPlanner.Course(code: "ECN 451", title: "Advanced Microeconomics", units: 3, risk: 3, style: "analytical", weak: ["Got a C in 300L Micro"])
            let essay = StudyPlanner.Course(code: "ECN 452", title: "Structure of the Nigerian Economy", units: 3, risk: 1, style: "essay")
            check(StudyPlanner.needed(micro, rules) > StudyPlanner.needed(essay, rules), "study: a weak, analytical course needs more hours",
                  "\(StudyPlanner.needed(micro, rules)) vs \(StudyPlanner.needed(essay, rules))")
            let days = StudyPlanner.sessionDays(start: today, last: plus(window, -3), exam: window, maxGap: 4)
            let gaps = zip(days, days.dropFirst()).map { StudyPlanner.daysBetween($0, $1) }
            check(!gaps.isEmpty && gaps.allSatisfy { (1...4).contains($0) } && zip(gaps, gaps.dropFirst()).allSatisfy { $0 >= $1 },
                  "study: sessions spaced, closer together near the exam", gaps.map(String.init).joined(separator: ","))
            check(days.last.map { $0 <= plus(window, -3) } == true, "study: spare days kept free before the exams")

            let week = StudyPlanner.plan([micro, essay], windowStart: window, today: today, from: today, to: plus(today, 6), rules: rules)
            check(!week.tasks.isEmpty && week.tasks.allSatisfy { ($0.link ?? "").hasPrefix("tide://session") }, "study: this week's sessions open Tide to learn or practise")
            let perCourse = Dictionary(grouping: week.tasks, by: { $0.course ?? "" })
            check(perCourse.values.allSatisfy { Set($0.map { Day.key($0.notBefore!) }).count == $0.count }, "study: at most one session per course a day")
            let frames = (0..<7).map { frame(plus(today, $0)) }
            let placed = RangePlanner.place(week.tasks, fixed: [], frames: frames, rules: rules, examFrom: window)
            invariants("study week", placed, tasks: week.tasks, fixed: [], frames: frames, examFrom: window)

            // Re-paced: ten days later with nothing studied, each session is longer.
            let later = StudyPlanner.plan([micro], windowStart: window, today: plus(today, 30), from: plus(today, 30), to: plus(today, 36), rules: rules)
            let early = StudyPlanner.plan([micro], windowStart: window, today: today, from: today, to: plus(today, 6), rules: rules)
            let perLater = later.status.first?.perSession ?? 0, perEarly = early.status.first?.perSession ?? 0
            check(perLater > perEarly, "study: time lost is spread over the sessions left", "\(perEarly) → \(perLater)")
            var missed = micro; missed.missed = 2
            let behind = StudyPlanner.plan([missed], windowStart: window, today: today, from: today, to: plus(today, 6), rules: rules)
            check(behind.warnings.contains { $0.level == .behind && $0.title.contains("ECN 451") } && behind.status.first?.status == "behind", "study: missed sessions say you're behind")
            var studied = micro; studied.studied = 600
            let ahead = StudyPlanner.plan([studied], windowStart: window, today: today, from: today, to: plus(today, 6), rules: rules)
            check((ahead.status.first?.left ?? 0) == StudyPlanner.needed(micro, rules) - 600, "study: real study in Tide counts")

            // Exam week: exams in five days.
            var exam = micro; exam.exam = plus(today, 5)
            let close = StudyPlanner.plan([exam], windowStart: plus(today, 5), today: today, from: today, to: plus(today, 6), rules: rules)
            check(close.tasks.allSatisfy { ($0.link ?? "").hasPrefix("tide://exam") }, "study exam week: timed past questions")
            check(close.tasks.allSatisfy { $0.notBefore! <= plus(today, 2) }, "study exam week: nothing new in the spare days before the exam")
            let closeR = RangePlanner.place(close.tasks, fixed: [], frames: (0..<5).map { frame(plus(today, $0)) }, rules: rules, examFrom: plus(today, 5))
            invariants("exam week", closeR, tasks: close.tasks, fixed: [], frames: (0..<5).map { frame(plus(today, $0)) }, examFrom: plus(today, 5))
            check(RangePlanner.cap(.study, on: today, rules, examFrom: plus(today, 5)) == rules.studyMaxNearExams, "study exam week: the higher daily limit applies")

            // Tide's accepted plan wins over generated sessions.
            let tideBlock = StudyPlanner.TideBlock(date: plus(today, 1), start: on(plus(today, 1), "18:00"), minutes: 60, course: "ECN 451", topic: "Consumer theory", done: false)
            let withTide = StudyPlanner.plan([micro, essay], windowStart: window, today: today, from: today, to: plus(today, 6), rules: rules, tide: [tideBlock])
            check(withTide.tasks.contains { $0.source == "tide" && $0.course == "ECN 451" } && !withTide.tasks.contains { $0.source == "study" && $0.course == "ECN 451" },
                  "study: Tide's revision blocks are used instead of generated ones")
            let tr = RangePlanner.place(withTide.tasks, fixed: [], frames: frames, rules: rules, examFrom: window)
            check(tr.blocks.contains { $0.taskID.hasPrefix("tide-") && $0.start == on(plus(today, 1), "18:00") }, "study: Tide's block keeps its time")
            let skip = StudyPlanner.plan([micro], windowStart: window, today: today, from: today, to: plus(today, 6), rules: rules,
                                         skip: Set(week.tasks.filter { $0.course == "ECN 451" }.map { "ECN 451|\(Day.key($0.notBefore!))" }))
            check(skip.tasks.isEmpty, "study: a day already holding that course's study isn't given another")
        }

        // 7. Proposing writes nothing; only plan_apply changes things, and it asks first.
        do {
            let before = (try? FileManager.default.contentsOfDirectory(atPath: PlainPaths.directory.path)) ?? []
            var inputs = Planner.RangeInputs()
            inputs.frames = [frame(monday)]
            inputs.tasks = [task("Something", .todo, 30, deadline: plus(monday, 1), due: true)]
            let p = Planner.propose(inputs, from: monday, to: monday, now: on(monday, "06:00"), fresh: false, rules: rules)
            let after = (try? FileManager.default.contentsOfDirectory(atPath: PlainPaths.directory.path)) ?? []
            check(before.sorted() == after.sorted() && p.blocks.allSatisfy { $0.state == .proposed } && p.applied.isEmpty, "range: a proposal saves and writes nothing")
            check(Planner.describe(p).contains("NOTHING IS ON THE CALENDAR YET"), "range: the proposal says it isn't on the calendar")
            for name in ["plan_range", "plan_proposal", "workload"] { check(WrenTools.named(name)?.effect == .read && MCPBridge.readOnly(name), "range: \(name) only reads") }
            check(WrenTools.named("plan_apply")?.effect == .write && !MCPBridge.readOnly("plan_apply"), "range: plan_apply changes things, so it asks first")
            let data = Data(#"{"studyMaxPerDay": 240, "workDays": [2,3,4,5]}"#.utf8)
            let merged = RangePlanner.Rules.merged(data)
            check(merged?.studyMaxPerDay == 240 && merged?.workDays == [2, 3, 4, 5] && merged?.maxChunk == 90, "range: planning.json overrides only what it names")
        }
    }
}
