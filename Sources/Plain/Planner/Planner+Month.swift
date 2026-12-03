import Foundation

extension Planner {
    /// The month: the next `detailDays` days as a proposal in full detail (plan_range), and the whole month as an
    /// outline of fixed commitments, deadlines and seasonal budgets (MonthPlanner). Saves the proposal and the
    /// outline; writes nothing to the calendar.
    func planMonth(from: Date = Date(), days count: Int = 30, fresh: Bool = false, now: Date = Date()) async -> (MonthPlanner.Outline, RangeProposal) {
        let cal = Calendar.current
        let rules = RangePlanner.Rules.load()
        let start = cal.startOfDay(for: from)
        let count = max(7, min(62, count))
        let detailTo = cal.date(byAdding: .day, value: min(rules.detailDays, count) - 1, to: start)!
        let proposal = await planRange(from: start, to: detailTo, fresh: fresh, now: now)

        await MainActor.run { self.working = "Planning your month" }
        var days: [Date] = []
        for n in 0..<count { days.append(cal.date(byAdding: .day, value: n, to: start)!) }
        var r = RangeInputs()
        _ = await fixedForRange(days, fresh: false, now: now, into: &r)
        var i = MonthPlanner.Inputs()
        i.frames = r.frames
        i.fixed = r.fixed
        i.study = proposal.study
        let end = days.last!
        // Deadlines: Things, Tide's school deadlines, the exams, and what the chats said.
        if let todos = await loadTodos() {
            for t in todos {
                guard let d = t.deadline, d >= start, d <= end else { continue }
                i.deadlines.append(.init(day: d, title: t.title, kind: "deadline", source: "Things"))
            }
        }
        if let school = try? await TideAPI.deadlines() {
            for s in school.deadlines {
                guard let d = Day.date(s.date), d >= start, d <= end, !i.deadlines.contains(where: { $0.title == s.title }) else { continue }
                i.deadlines.append(.init(day: d, title: s.title, kind: "deadline", source: "Tide School"))
            }
        }
        let exams = try? await TideAPI.exams()
        for e in exams?.exams ?? [] {
            guard let d = e.date.flatMap({ Day.date(String($0.prefix(10))) }), d >= start, d <= end else { continue }
            i.deadlines.append(.init(day: d, title: "\(e.course) exam", kind: "exam", source: "Tide"))
        }
        for c in PlanCapture.load() where c.isPending && [.test, .deadline, .request].contains(c.kind) {
            guard let d = c.day.flatMap(Day.date), d >= start, d <= end else { continue }
            i.deadlines.append(.init(day: d, title: c.kind == .test ? c.title : c.title, kind: c.kind == .test ? "exam" : "deadline", source: "\(c.app) · \(c.from)"))
        }
        let term = School.load()
        let ws = (exams?.window?.start).flatMap(Day.date) ?? term.flatMap { Day.date($0.examsFrom) }
        let we = (exams?.window?.end).flatMap(Day.date) ?? ws.flatMap { cal.date(byAdding: .day, value: 18, to: $0) }
        if let ws, let we { i.examWindow = (ws, we) }
        await readLearn(from: start, to: end, into: &r)
        i.learnBudgets = r.learn?.budgets ?? [:]
        let routines = await MainActor.run { self.routines }
        for rt in routines {
            let wds = (0..<7).compactMap { n -> Int? in
                let d = cal.date(byAdding: .day, value: n, to: start)!
                return rt.applies(to: d) ? cal.component(.weekday, from: d) : nil
            }
            if !wds.isEmpty, !i.routines.contains(where: { $0.title == rt.title }) { i.routines.append((rt.title, wds)) }
        }
        // Goals from the school term and the owner's own words.
        if let g = term?.goal, !g.isEmpty { i.goals.append(g) }
        let memory = (try? String(contentsOf: PlainPaths.file("wren-memory.md"), encoding: .utf8)) ?? ""
        for line in memory.split(separator: "\n") where line.range(of: "cgpa|final semester|grade goal", options: [.regularExpression, .caseInsensitive]) != nil {
            i.goals.append(line.trimmingCharacters(in: CharacterSet(charactersIn: "- ")))
        }
        let o = MonthPlanner.outline(from: start, days: count, proposal: proposal, inputs: i, rules: rules, now: now)
        MonthPlanner.save(o)
        await MainActor.run { self.working = nil }
        return (o, proposal)
    }

    /// Every night after the wind-down starts, a month plan the owner made is re-detailed: the next day comes
    /// into the detailed window, and the rest is refreshed. Once a day.
    func monthTick(_ now: Date) {
        guard !isPreview, !Self.testRun, let o = MonthPlanner.load(), o.to >= Day.key(now) else { return }
        let bed = Day.at(now, profile.bed) ?? Day.at(now, dayEnd) ?? Day.at(now, 22)
        let windDown = profile.windDown.isEmpty ? bed : bed.addingTimeInterval(-Double(profile.windDownMinutes) * 60)
        let key = "monthDetailed"
        guard now >= windDown, UserDefaults.standard.string(forKey: key) != Day.key(now) else { return }
        UserDefaults.standard.set(Day.key(now), forKey: key)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        Task { _ = await self.planMonth(from: tomorrow, days: 30, fresh: false, now: now) }
    }
}
