import Foundation

extension Planner {
    /// The weeks ahead (Horizon): exams and what each still needs, deadlines from Things, Tide and the chats,
    /// the notable things on the calendar, breaks and holidays. Saved as horizon.json; writes nothing else.
    func planHorizon(from: Date = Date(), weeks: Int = 16, now: Date = Date()) async -> Horizon.Outline {
        let cal = Calendar.current
        let rules = RangePlanner.Rules.load()
        var i = Horizon.Inputs(from: from, weeks: weeks)
        i.rules = rules
        let start = Horizon.monday(from)
        let end = cal.date(byAdding: .day, value: 7 * max(1, min(52, weeks)), to: start)!

        // Exams, and the study each still needs (as plan_range counts it: units, risk, what Tide logged).
        async let exA = try? TideAPI.exams()
        async let smA = try? TideAPI.summary(days: 60)
        async let dlA = try? TideAPI.deadlines()
        let (exams, summary, school) = await (exA, smA, dlA)
        let term = School.load()
        var courses = term?.courses ?? []
        if courses.isEmpty, let ex = exams?.exams {
            courses = ex.map { SchoolTerm.Course(code: $0.course, title: $0.title ?? $0.course, units: $0.units ?? 3, compulsory: $0.compulsory ?? true,
                                                 style: "mixed", risk: 2, lecturers: nil, slots: [], notes: [], exam: $0.date) }
        }
        let windowStart = (exams?.window?.start).flatMap(Day.date) ?? term.flatMap { Day.date($0.examsFrom) }
        let windowEnd = (exams?.window?.end).flatMap(Day.date) ?? windowStart.flatMap { cal.date(byAdding: .day, value: 18, to: $0) }
        if let a = windowStart, let b = windowEnd { i.examWindow = (a, b) }
        for c in courses {
            let tideExam = exams?.exams.first { School.names($0.course, c.code) }
            guard let day = (tideExam?.date).flatMap({ Day.date(String($0.prefix(10))) }) ?? School.examDate(c) ?? windowStart else { continue }
            let studied = summary.map { s in
                max(s.notebooks.filter { School.names($0.notebook, c.code) }.reduce(0) { $0 + $1.minutes },
                    s.topics.filter { School.names($0.label, c.code) }.reduce(0) { $0 + $1.minutes })
            } ?? 0
            let course = StudyPlanner.Course(code: c.code, title: c.title, units: c.units, risk: c.risk, style: c.style, exam: day,
                                             studied: max(studied, verifiedStudy(c.code, now: now)))
            i.exams.append(.init(code: c.code, title: c.title, day: day, left: max(0, StudyPlanner.needed(course, rules) - course.studied)))
        }

        // Deadlines: Things, Tide's school deadlines and what the chats named.
        if let todos = await loadTodos() {
            for t in todos { if let d = t.deadline, d >= start, d < end { i.deadlines.append(.init(day: d, title: t.title, source: "Things")) } }
        }
        for s in school?.deadlines ?? [] {
            guard let d = Day.date(s.date), d >= start, d < end, !i.deadlines.contains(where: { $0.title == s.title }) else { continue }
            i.deadlines.append(.init(day: d, title: s.title, source: "Tide"))
        }
        for c in PlanCapture.load() where c.isPending && (c.kind == .deadline || c.kind == .test) {
            guard let d = c.day.flatMap(Day.date), d >= start, d < end else { continue }
            i.deadlines.append(.init(day: d, title: c.title, source: c.app))
        }

        // Notable calendar events: all-day, three hours or more, or one-off; never Plain's own blocks.
        let accts = await MainActor.run { self.accounts }
        var seen = Set<String>()
        for acct in accts {
            guard let evs = try? await acct.events(from: max(start, cal.startOfDay(for: now)), to: end) else { continue }
            for e in evs where !e.madeByPlain && (e.isAllDay || e.end.timeIntervalSince(e.start) >= 3 * 3600 || !e.recurring) {
                guard seen.insert(e.title.lowercased() + Day.key(e.start)).inserted, !isClass(e) else { continue }
                i.events.append(.init(day: e.start, title: e.title, source: "Calendar"))
            }
        }

        // Goals in the owner's own words.
        if let g = term?.goal, !g.isEmpty { i.goals.append(g) }
        let memory = (try? String(contentsOf: PlainPaths.file("wren-memory.md"), encoding: .utf8)) ?? ""
        for line in memory.split(separator: "\n") where line.range(of: "cgpa|final semester|grade goal|internship start|start date", options: [.regularExpression, .caseInsensitive]) != nil {
            i.goals.append(line.trimmingCharacters(in: CharacterSet(charactersIn: "- ")))
        }
        let o = Horizon.outline(i, now: now)
        JSONFiles.save(o, to: PlainPaths.file("horizon.json"))
        return o
    }
}
