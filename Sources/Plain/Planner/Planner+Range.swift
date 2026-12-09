import Foundation

/// A proposal for a range of days, saved so it can be shown, adjusted and applied later.
struct RangeProposal: Codable, Equatable {
    var id: String
    var made: Date
    var from: String
    var to: String
    /// Existing plan blocks were kept (false: the range was planned afresh).
    var keptExisting: Bool
    var blocks: [RangePlanner.Block]
    /// Classes, travel and events the plan went around (what's already planned shows on the calendar itself).
    var fixed: [RangePlanner.Fixed]?
    var warnings: [RangePlanner.Warning]
    var days: [RangePlanner.DayLoad]
    var later: [String]
    var study: [StudyPlanner.Status]
    /// What was read, in a few words each.
    var sources: [String]
    /// What couldn't be read, said plainly.
    var problems: [String]
    /// The fixed things the plan was made around, to tell when they've moved.
    var fingerprint: String
    /// Days already put on the calendar.
    var applied: [String] = []
    var summary: String
    /// Set when the calendar or classes changed since it was made.
    var stale: Bool?
    /// Why, when it's something other than the calendar: "ECN 451's exam is now 2 Feb in Tide".
    var staleWhy: String?
    /// A revised plan: the proposal it revises, made by Plain when something moved.
    var revisionOf: String?
    /// pending (waiting for the user), accepted, dismissed, superseded (a newer revision took its place).
    var revisionState: String?
    /// What the revision changed against the plan it revises, and why.
    var changes: [Replanner.Change]?
    /// What set it off, in a few words each.
    var triggers: [String]?
    /// One sentence: "I moved 2 study blocks because ECN 451 moved to Thu 16:30".
    var headline: String?
    /// Accepted blocks the revision takes off the calendar when it's applied (moved or no longer needed).
    var drops: [String]?
    /// The detailed days as one continuous flow: the transitions, breaks and free time between everything,
    /// labelled, from waking to bed. Shown, never written to the calendar.
    var flow: [DayFlow.Item]?
    /// Concrete 2–3 trade-off strategies when a proposal has overloaded or at-risk items.
    var tradeOffs: [TradeOffEngine.Option]? = nil

    var isRevision: Bool { revisionOf != nil }
    /// Shown to the user: not a revision they turned down or one a newer revision replaced.
    var isLive: Bool { revisionState != "dismissed" && revisionState != "superseded" }
}

enum ProposalStore {
    static var directory: URL {
        let d = PlainPaths.directory.appendingPathComponent("proposals", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func save(_ p: RangeProposal) {
        JSONFiles.save(p, to: directory.appendingPathComponent("\(p.id).json"))
        // Keep the last 30 (revisions included).
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasPrefix("p-") }.sorted()
        for n in names.dropLast(30) { try? FileManager.default.removeItem(at: directory.appendingPathComponent(n)) }
    }
    static func load(_ id: String) -> RangeProposal? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("\(id).json")) else { return nil }
        do { return try JSONFiles.decoder.decode(RangeProposal.self, from: data) } catch { ClaudeCLI.log("proposal \(id) didn't load: \(error)"); return nil }
    }
    /// The newest proposal, or the newest that covers a day.
    static func latest(covering day: String? = nil) -> RangeProposal? {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasPrefix("p-") }.sorted(by: >)
        for n in names {
            guard let p = load(String(n.dropLast(5))), p.isLive else { continue }
            if let day { if p.from <= day && day <= p.to { return p } } else { return p }
        }
        return nil
    }
}

extension Planner {
    // MARK: Gathering

    struct RangeInputs {
        var frames: [RangePlanner.Frame] = []
        var fixed: [RangePlanner.Fixed] = []
        var tasks: [RangePlanner.Task] = []
        var courses: [StudyPlanner.Course] = []
        var tide: [StudyPlanner.TideBlock] = []
        var windowStart: Date?
        var studySkip: Set<String> = []
        var warnings: [RangePlanner.Warning] = []
        var sources: [String] = []
        var classNotes: [String] = []
        var problems: [String] = []
        var fingerprint = ""
        /// Minutes logged in Tide per day, YYYY-MM-DD.
        var tideDays: [String: Int] = [:]
        /// Open Things to-dos' ids (nil when Things didn't answer).
        var openThings: Set<String>?
        /// Tide Learn's week(s) over these days (nil: Learn is off, or Tide didn't answer).
        var learn: LearnPlanner.Week?
        /// Learn items already on a kept plan block, so they aren't placed twice.
        var learnKept: Set<String> = []
        /// Minutes of study already planned and kept, per day (counts toward the total study limit).
        var keptStudy: [String: Int] = [:]
        var focus = LearnPlanner.Focus(from: 480, to: 660, learned: false)
        var windowEnd: Date?
        /// What the messages changed, in a line each, and as changes to tell the owner about.
        var signals: [String] = []
        var signalChanges: [Replanner.Change] = []
        /// Asks from the chats too old to plan without asking (CaptureTasks).
        var staleAsks: [PlanCapture.Item] = []
        /// Open Things to-dos with no date, no deadline and no priority: what a long empty stretch can take.
        var backlog: [PlannerTodo] = []
        /// Things to-dos from Tide (tagged tide), by task id: title, and whether it's Learn's week plan or the drill.
        var tideTodos: [String: (title: String, learning: Bool, drill: Bool)] = [:]
        var examWindow: (Date, Date)? { windowStart.flatMap { s in windowEnd.map { (s, $0) } } }
    }

    static func fingerprint(_ fixed: [RangePlanner.Fixed]) -> String {
        let text = fixed.filter { $0.kind != .planned }.map { "\($0.title)|\(Int($0.start.timeIntervalSince1970))|\(Int($0.end.timeIntervalSince1970))" }.sorted().joined(separator: "\n")
        var h: UInt64 = 14695981039346656037
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }

    /// The days' frames and everything fixed in them: calendar events, classes (timetable plus the class chat),
    /// routines, and what's already planned (kept unless `fresh`).
    func fixedForRange(_ days: [Date], fresh: Bool, now: Date, into r: inout RangeInputs) async -> (eventCount: Int, keptThings: Set<String>, keptTitles: [String]) {
        let cal = Calendar.current
        let (profile, routines, settings) = await MainActor.run { (self.profile, self.routines, self.settings) }
        var eventCount = 0
        // Food: what's in, what's cooked and what the owner wants, carried day to day so a pot lasts.
        var food = FoodPlan.load()
        let recent = (1...3).compactMap { cal.date(byAdding: .day, value: -$0, to: cal.startOfDay(for: now)) }.compactMap { store.load(Day.key($0)) }
        FoodPlan.fromPlans(recent + [store.load(Day.key(now))].compactMap { $0 }, now: now, into: &food)
        var keptThings = Set<String>()
        var keptTitles: [String] = []
        for d in days {
            let key = Day.key(d)
            let wake = Day.at(d, profile.isEmpty ? settings.dayStart : profile.wake) ?? Day.at(d, 7)
            let bed = Day.at(d, profile.isEmpty ? settings.dayEnd : profile.bed) ?? Day.at(d, 22)
            let windStart = profile.windDown.isEmpty ? bed : bed.addingTimeInterval(-Double(profile.windDownMinutes) * 60)
            let routineMin = profile.morning.reduce(0) { $0 + $1.minutes }
            let frame = RangePlanner.frame(day: d, start: wake.addingTimeInterval(Double(routineMin) * 60), end: windStart, now: now)
            let lo = frame?.lo ?? windStart
            let existing = store.load(key)
            let kept = (existing?.isApproved == true ? existing!.blocks : []).filter { b in
                b.source == .wren && b.state != .removed && b.kind != .class && (!fresh || b.happened || b.start < now)
            }
            // Holidays and breaks: no classes in a break or on a holiday, no work on a holiday, family first on
            // Christmas and New Year, and a lighter load on the eves.
            let rules = RangePlanner.Rules.load()
            let special = Holidays.on(d, rules: rules)
            if var frame {
                Holidays.shape(&frame, special, rules)
                r.frames.append(frame)
            }
            if let h = special.holiday, h.kind == "family", let a = Day.at(d, rules.familyFrom), let b = Day.at(d, rules.familyTo) {
                r.fixed.append(.init(title: "Family time · \(h.title)", start: a, end: b, kind: .routine))
            }

            // Calendar events (not the ones Plain wrote: those are plan blocks, kept or replaced below).
            let evs = await events(on: d).filter { !$0.madeByPlain && $0.busy && !$0.title.hasPrefix("Skipping: ") }
            eventCount += evs.count
            for e in evs { r.fixed.append(.init(title: e.title, start: e.start, end: e.end, kind: isClass(e) ? .class : .event)) }
            // Classes, with time to get there for the ones in person.
            let travel = UserDefaults.standard.object(forKey: "classTravelMinutes") as? Int ?? 30
            var (slots, notes) = PlanCheck.classSlots(on: d)
            if special.noClasses { slots = []; notes = [] }
            for n in notes where !r.classNotes.contains(n) { r.classNotes.append(n) }
            var lastInPerson: Date?
            for (c, s) in slots {
                guard let st = Day.at(d, s.start), let en = Day.at(d, s.end) else { continue }
                let onCalendar = evs.contains { School.names($0.title, c.code) && abs($0.start.timeIntervalSince(st)) < 1800 }
                if !onCalendar { r.fixed.append(.init(title: "\(c.code) \(c.title)", start: st, end: en, kind: .class)) }
                if s.online != true {
                    if travel > 0, lastInPerson.map({ st.timeIntervalSince($0) > Double(travel) * 60 }) ?? true {
                        r.fixed.append(.init(title: "Head to \(c.code)\(s.room.map { ", \($0)" } ?? "")", start: st.addingTimeInterval(-Double(travel) * 60), end: st, kind: .travel))
                    }
                    lastInPerson = en
                }
            }
            // What's already planned stays (or only what happened, when planning afresh).
            for b in kept {
                r.fixed.append(.init(title: b.title, start: b.start, end: b.end, kind: .planned, id: b.id))
                keptThings.formUnion([b.thingsID].compactMap { $0 } + (b.items ?? []).map(\.thingsID))
                if !b.happened && b.end > now { keptTitles.append(b.title.lowercased()) }
                if b.kind == .study {
                    r.keptStudy[key, default: 0] += b.minutes
                    r.learnKept.formUnion(LearnPlanner.itemIDs(TideSync.link(b)))
                }
                for c in School.load()?.courses ?? [] where b.kind == .study && School.names(b.title, c.code) { r.studySkip.insert("\(c.code)|\(key)") }
            }

            // The day's edges and life: morning routine, wind-down, meals, workouts.
            func has(_ words: [String]) -> Bool { kept.contains { b in words.contains { b.title.lowercased().contains($0) } } }
            func hasKind(_ k: BlockKind, _ words: [String] = []) -> Bool { kept.contains { b in b.kind == k && (words.isEmpty || words.contains { b.title.lowercased().contains($0) }) } }
            func anchorAt(_ id: String, _ title: String, _ kind: BlockKind, _ at: Date, _ minutes: Int, _ why: String) {
                guard at >= now, minutes > 0 else { return }
                r.tasks.append(.init(id: "\(id)-\(key)", title: title, kind: kind, minutes: minutes, at: at, reason: why, source: "routine"))
            }
            if routineMin > 0, !has(["morning routine"]) {
                anchorAt("morning", "Morning routine: " + profile.morning.map { $0.title.lowercased() }.joined(separator: ", "), .routine, wake, routineMin, "Your morning, from your profile")
            }
            if !profile.windDown.isEmpty, !has(["wind-down", "wind down"]) {
                anchorAt("winddown", "Wind-down: " + profile.windDown.map { $0.title.lowercased() }.joined(separator: ", "), .routine, windStart, Int(bed.timeIntervalSince(windStart) / 60), "Before bed at \(profile.bed)")
            }
            // How full the day already is (classes, meetings, what's kept), for what to cook.
            let frameMin = frame.map { RangePlanner.mins($0.lo, $0.hi) } ?? 0
            let fixedMin = r.fixed.filter { Day.key($0.start) == key }.reduce(0) { $0 + RangePlanner.mins($1.start, $1.end) }
            let busy = frameMin > 0 ? Double(fixedMin) / Double(frameMin) : 1
            let dishes = FoodPlan.options(profile: profile, have: food.have[key])
            let dayIndex = cal.ordinality(of: .day, in: .era, for: d) ?? 0
            func meal(_ id: String, _ title: String, _ minutes: Int, _ target: String, _ lo: String, _ hi: String) {
                guard !hasKind(.meal, [id]), let t = Day.at(d, target), let a = Day.at(d, lo), let b = Day.at(d, hi) else { return }
                let from = max(a, cal.isDate(d, inSameDayAs: now) ? now : a)
                guard b > from else { return }
                var name = title, length = minutes, why = profile.eatingGoal.isEmpty ? "Your usual \(id)" : "Your usual \(id) · \(profile.eatingGoal)"
                if id != "breakfast" {
                    let c = FoodPlan.choose(slot: id, day: key, busy: busy, state: food, options: dishes, eatMinutes: minutes - 10, rotation: dayIndex + (id == "dinner" ? 1 : 0))
                    FoodPlan.cooked(c, day: key, options: dishes, into: &food)
                    name = c.title; length = max(minutes, c.minutes)
                    if !c.note.isEmpty { why = c.note + (profile.eatingGoal.isEmpty ? "" : " · \(profile.eatingGoal)") }
                }
                r.tasks.append(.init(id: "\(id)-\(key)", title: name, kind: .meal, minutes: length, notBefore: from, deadline: b, splittable: false,
                                     target: t, reason: why, source: "routine"))
            }
            if profile.mealsPerDay >= 3 { meal("breakfast", "Breakfast", 20, Day.hhmm(lo), Day.hhmm(lo), "10:00") }
            meal("lunch", "Lunch", 30, "13:00", "11:30", "15:00")
            meal("dinner", "Dinner", 40, "19:00", "17:30", Day.hhmm(windStart))
            var workout = false
            for rt in routines where rt.applies(to: d) {
                let isWorkout = ["run", "gym", "workout", "training", "swim"].contains { rt.title.lowercased().contains($0) }
                if isWorkout && (workout || hasKind(.workout)) { continue }
                guard !has([rt.title.lowercased()]) else { continue }
                let (a, b, t): (String, String, String) = {
                    switch rt.when {
                    case .morning: return ("07:00", "12:00", "07:30")
                    case .afternoon: return ("12:00", "17:00", "15:00")
                    case .evening, .any: return ("16:30", Day.hhmm(windStart), "17:30")
                    }
                }()
                guard let ta = Day.at(d, a), let tb = Day.at(d, b), let tt = Day.at(d, t) else { continue }
                let from = max(ta, cal.isDate(d, inSameDayAs: now) ? now : ta)
                guard tb > from else { continue }
                r.tasks.append(.init(id: "routine-\(rt.id.prefix(8))-\(key)", title: rt.title, kind: isWorkout ? .workout : .routine, minutes: rt.minutes,
                                     notBefore: from, deadline: tb, splittable: false, target: tt, reason: "Your \(rt.title.lowercased()) on \(DateFormatter().weekdaySymbols[cal.component(.weekday, from: d) - 1])s", source: "routine"))
                if isWorkout { workout = true }
            }
        }
        // What the messages say: a cancelled class frees its time, a moved meeting sits at its new time, and
        // tests, deadlines and requests with a day are work due by then (said with where they came from).
        let sig = PlanSignals.apply(PlanCapture.load(), fixed: r.fixed, days: days, now: now)
        r.fixed = sig.fixed
        r.tasks += sig.tasks
        r.signals += sig.notes
        r.signalChanges += sig.changes
        r.staleAsks = sig.stale
        if let w = CaptureTasks.staleWarning(sig.stale) { r.warnings.append(w) }
        return (eventCount, keptThings, keptTitles)
    }

    func gatherRange(from: Date, to: Date, fresh: Bool, now: Date = Date()) async -> RangeInputs {
        let cal = Calendar.current
        let rules = RangePlanner.Rules.load()
        var r = RangeInputs()
        var days: [Date] = []
        var d = cal.startOfDay(for: from)
        while d <= to { days.append(d); d = cal.date(byAdding: .day, value: 1, to: d)! }

        let (eventCount, keptThings, keptTitles) = await fixedForRange(days, fresh: fresh, now: now, into: &r)
        if let why = calendarProblem() {
            r.problems.append(why)
            r.warnings.append(.init(id: "calendar", level: .check, title: "I can't see your calendar",
                                    detail: why + " This plan only knows your classes and what Plain planned, so it may sit on top of meetings.",
                                    fixes: [.init(label: "Check the calendar connection", ask: "Why can't Plain read my calendar?")]))
        } else {
            r.sources.append("Calendar: \(eventCount) event\(eventCount == 1 ? "" : "s")")
        }
        r.fingerprint = Self.fingerprint(r.fixed)

        // What got done lately (sent mail, PRs, commits, agents' work), read once for to-dos and chat asks alike.
        let corpus = WorkEvidence.corpus(days: 7, now: now)
        // Asks from the chats already done since they came in (evidence newer than the ask) aren't planned.
        let captured = PlanCapture.load()
        var doneAsks: [String] = []
        r.tasks.removeAll { t in
            guard t.source == "capture", let todo = CaptureTasks.asTodo(t) else { return false }
            let ids = t.id.dropFirst("capture-".count).split(separator: "+").map(String.init)
            guard let since = captured.filter({ ids.contains($0.id) }).map(\.at).min(),
                  let m = TaskReconciler.assess(todo, against: corpus, dismissed: [todo.id: since]), m.confidence == .verifiedDone else { return false }
            doneAsks.append("\(t.title) [\(m.sources.joined(separator: "+"))]")
            return true
        }
        if !doneAsks.isEmpty { r.sources.append("Left out \(doneAsks.count) ask\(doneAsks.count == 1 ? "" : "s") from the chats already done: " + doneAsks.prefix(3).joined(separator: "; ")) }

        // Things 4.
        let todayIDs = Set(((try? await things.today()) ?? []).map(\.id))
        if let todos = await loadTodos() {
            r.openThings = Set(todos.map(\.id))
            let ideaWords = ["writing", "ideas", "someday", "reading list", "blog", "essay"]
            let horizon = cal.date(byAdding: .day, value: 7, to: to)!
            let school = (try? await TideAPI.deadlines())?.deadlines ?? []
            var picked = 0, deadlines = 0
            var seenTitles = Set<String>()
            // Cross-agent & completion check: skip tasks already verified done via Sent Mail, GitHub PRs,
            // git/worktrees, Antigravity, Codex, Claude Code, or Plain's own agents.
            let reconciled = Dictionary(TaskReconciler.scan(todos, days: 5, corpus: corpus, now: now).map { ($0.todoID, $0) }, uniquingKeysWith: { a, _ in a })
            var skippedDone: [TaskReconciler.Match] = []
            for t in todos where !keptThings.contains(t.id) {
                if let match = reconciled[t.id], match.confidence == .verifiedDone {
                    skippedDone.append(match)
                    continue
                }
                // One of each (repeating to-dos come in several copies), and not what's already on a kept plan.
                let name = t.title.lowercased().trimmingCharacters(in: .whitespaces)
                guard seenTitles.insert(name).inserted, !keptTitles.contains(where: { $0.contains(name) }) else { continue }
                let ctx = ((t.context ?? "") + " " + (t.area ?? "")).lowercased()
                guard !ideaWords.contains(where: { ctx.contains($0) }) else { continue }
                // A school deadline that's clearly this to-do ("Register course" ↔ "Course registration closes").
                var deadline = t.deadline
                var dueWhy: String?
                if deadline == nil, let s = school.first(where: { sd in
                    let a = Set(TaskSearch.words(sd.title).filter { $0.count > 4 }.map { String($0.prefix(6)) })
                    return !a.isDisjoint(with: Set(TaskSearch.words(t.title).filter { $0.count > 4 }.map { String($0.prefix(6)) }))
                }), let sd = Day.date(s.date) { deadline = sd; dueWhy = "\(s.title) \(Day.dayLabel(sd))" }
                let inToday = todayIDs.contains(t.id)
                guard inToday || t.isUrgent || t.isImportant || (deadline.map { $0 <= horizon } ?? false) || (t.startDate.map { $0 <= to } ?? false) else {
                    // No date, no deadline, no priority: what a long free stretch can take (GapFill), unless it's
                    // waiting for a later start or someone else's.
                    if deadline == nil, t.startDate == nil, t.assignee.map({ $0.lowercased() == "me" }) ?? true, !(reconciled[t.id].map { $0.confidence == .likelyDone } ?? false) {
                        r.backlog.append(t)
                    }
                    continue
                }
                picked += 1
                if deadline != nil { deadlines += 1 }
                let kind: BlockKind = t.isStudy ? .study : rules.workAreas.contains(where: { ctx.contains($0.lowercased()) }) ? .work : .todo
                var est = t.guessMinutes
                let title = t.title.lowercased()
                if ["assignment", "report", "presentation", "proposal", "prd", "essay", "dashboard"].contains(where: { title.contains($0) }) { est = 120 }
                else if ["prep", "project", "build", "site", "system"].contains(where: { title.contains($0) }) { est = 90 }
                est = max(15, est - t.trackedMinutes / 2)
                var why: [String] = []
                let overdue = deadline.map { $0 < cal.startOfDay(for: now) } ?? false
                var due = deadline.flatMap { cal.date(byAdding: .day, value: 1, to: $0) }
                if overdue, let first = days.first { due = cal.date(byAdding: .day, value: 1, to: first); why.append("Overdue since \(Day.dayLabel(deadline!))") }
                else if let dueWhy { why.append(dueWhy) }
                else if let dl = deadline { why.append("Due \(Day.dayLabel(dl))") }
                if t.isUrgent { why.append("urgent in Things") } else if t.isImportant { why.append("high priority in Things") }
                if inToday { why.append("in Things Today") }
                if t.trackedMinutes > 0 { why.append("\(Day.duration(t.trackedMinutes)) done so far") }
                if let m = reconciled[t.id], m.confidence == .likelyDone {
                    why.append("likely done via \(m.sources.joined(separator: "+")) — verify before starting")
                }
                if t.tags.contains(where: { $0.lowercased() == "tide" }) {
                    let tags = Set(t.tags.map { $0.lowercased() })
                    r.tideTodos["things-\(t.id)"] = (t.title, tags.contains("learning"), tags.contains("drill"))
                }
                r.tasks.append(.init(id: "things-\(t.id)", title: t.title, kind: kind, minutes: RangePlanner.pad(est, rules),
                                     notBefore: t.startDate, deadline: due, priority: overdue || t.isUrgent ? 1 : t.isImportant ? 2 : 3,
                                     splittable: est > rules.maxChunk, thingsID: t.id, byTime: RangePlanner.byTime(t.title),
                                     reason: why.isEmpty ? "Open in Things" : why.joined(separator: " · "),
                                     source: "things", due: due.map { $0 <= cal.date(byAdding: .day, value: 1, to: to)! } ?? false))
            }
            if !skippedDone.isEmpty {
                let names = skippedDone.prefix(4).map { "\($0.title) [\($0.sources.joined(separator: "+"))]" }.joined(separator: "; ")
                r.sources.append("Skipped \(skippedDone.count) already-done task\(skippedDone.count == 1 ? "" : "s"): \(names)")
            }
            r.sources.append("Things 4: \(picked) to-do\(picked == 1 ? "" : "s") to place\(deadlines > 0 ? ", \(deadlines) with a deadline" : "")")
        } else {
            r.problems.append("Things 4 isn't answering, so your to-dos aren't in this plan.")
        }

        // Work waiting in mail: replies batched, mail to-dos not already in Things one by one.
        let open = await MainActor.run { self.agentMail }
        let replies = open.filter { $0.kind == .reply }
        if let firstWorkDay = days.first(where: { rules.workDays.contains(cal.component(.weekday, from: $0)) }) {
            if !replies.isEmpty {
                let m = min(60, replies.reduce(0) { $0 + ($1.minutes ?? 10) })
                let due = cal.date(byAdding: .day, value: 2, to: firstWorkDay)
                r.tasks.append(.init(id: "mail-replies", title: "Reply to email (\(replies.count))", kind: .work, minutes: RangePlanner.pad(m, rules), deadline: due,
                                     priority: replies.contains(where: \.urgent) ? 1 : 2, splittable: false,
                                     reason: "Waiting on you: " + replies.prefix(3).map(\.from).joined(separator: ", ") + (replies.count > 3 ? " and \(replies.count - 3) more" : ""),
                                     source: "mail", due: true))
            }
            for m in open where m.kind == .todo && m.thingsID == nil {
                r.tasks.append(.init(id: "mail-\(m.rowID)", title: m.todo ?? m.subject, kind: .work, minutes: RangePlanner.pad(m.minutes ?? 30, rules),
                                     deadline: cal.date(byAdding: .day, value: m.urgent ? 1 : 3, to: firstWorkDay), priority: m.urgent ? 1 : 2,
                                     splittable: (m.minutes ?? 30) > rules.maxChunk, reason: "From \(m.from)'s email", source: "mail", due: m.urgent))
            }
        }
        r.sources.append("Mail: \(replies.count) repl\(replies.count == 1 ? "y" : "ies") waiting")

        // Study: the registration plan's courses, Tide's exams and what was really studied.
        let term = School.load()
        async let exA = try? TideAPI.exams()
        async let smA = try? TideAPI.summary(days: 60)
        async let blA = try? TideAPI.blocks(from: Day.key(days.first ?? from), to: Day.key(to))
        async let tpA = try? TideAPI.topics()
        let (exams, summary, blocks, topics) = await (exA, smA, blA, tpA)
        if exams == nil && summary == nil { r.problems.append("Tide isn't answering, so study is planned from your saved courses without what you've studied.") }
        r.windowStart = (exams?.window?.start).flatMap(Day.date) ?? term.flatMap { Day.date($0.examsFrom) }
        // No registration plan in Plain: the courses are Tide's exams, so study still leads to them.
        var termCourses = term?.courses ?? []
        if termCourses.isEmpty, let ex = exams?.exams {
            termCourses = ex.map { e in SchoolTerm.Course(code: e.course, title: e.title ?? e.course, units: e.units ?? 3, compulsory: e.compulsory ?? true, style: "mixed", risk: 2,
                                                       lecturers: nil, slots: [], notes: [], exam: e.date) }
            if !termCourses.isEmpty { r.sources.append("Courses: \(termCourses.count) from Tide's exams (no registration plan in Plain)") }
        }
        for c in termCourses {
            let tideExam = exams?.exams.first { School.names($0.course, c.code) }
            let tideMin = summary.map { s in
                max(s.notebooks.filter { School.names($0.notebook, c.code) }.reduce(0) { $0 + $1.minutes },
                    s.topics.filter { School.names($0.label, c.code) }.reduce(0) { $0 + $1.minutes })
            } ?? 0
            let weak = c.notes.filter { n in ["got a c", "got a d", "biggest risk", "weak"].contains { n.lowercased().contains($0) } }
            let known = topics?.courses.first { School.names($0.course, c.code) }
            r.courses.append(.init(code: c.code, title: c.title, units: c.units, risk: c.risk, style: c.style,
                                   exam: (tideExam?.date).flatMap(Day.date) ?? School.examDate(c),
                                   studied: max(tideMin, verifiedStudy(c.code, now: now)), missed: missedSessions(c.code, now: now, tide: summary), weak: weak,
                                   topics: known?.topics.map(\.title) ?? [], scope: known?.scope))
        }
        if let topics, topics.courses.contains(where: { !$0.topics.isEmpty }) {
            r.sources.append("Tide's topics: weakest first" + (topics.model == true ? ", from what you've mastered" : ", by exam weight"))
        }
        if let exams, let term {
            let tideOnly = exams.exams.filter { e in !term.courses.contains { School.names(e.course, $0.code) } }.map(\.course)
            let planOnly = term.courses.filter { c in !exams.exams.contains { School.names($0.course, c.code) } }.map(\.code)
            // Said once: the same difference isn't raised again until it changes (or is settled).
            if (!tideOnly.isEmpty || !planOnly.isEmpty), TideSync.raiseCourseMismatch(tideOnly: tideOnly, planOnly: planOnly, now: now) {
                var detail: [String] = []
                if !tideOnly.isEmpty { detail.append("Tide lists \(tideOnly.joined(separator: ", ")), which aren't in your registration plan, so I left them out.") }
                if !planOnly.isEmpty { detail.append("Your registration plan has \(planOnly.joined(separator: ", ")), which Tide doesn't list; I planned them anyway.") }
                r.warnings.append(.init(id: "courses", level: .check, title: "Tide and your registration plan list different courses",
                                        detail: detail.joined(separator: " ") + " Which ones are you taking?",
                                        fixes: [.init(label: "Settle my courses", ask: "Tide and my registration plan list different courses. Help me settle which I'm taking and update both.")]))
            }
        }
        if let s = summary {
            r.tideDays = Dictionary(s.days.map { ($0.date, $0.minutes) }, uniquingKeysWith: +)
            r.sources.append("Tide: \(Day.duration(s.totals.inRange)) studied in the last 60 days" + (exams?.window.map { ", exams \($0.start) to \($0.end)" } ?? ""))
            let last14 = s.days.suffix(14).reduce(0) { $0 + $1.minutes }
            if last14 == 0, !(term?.courses.isEmpty ?? true) {
                r.warnings.append(.init(id: "no-study", level: .behind, title: "No study in Tide for two weeks",
                                        detail: "Tide hasn't logged any study since \(Day.dayLabel(cal.date(byAdding: .day, value: -14, to: now)!)). The plan starts you gently and spreads what's left over the weeks before the exams.",
                                        fixes: [.init(label: "Start a session now", ask: "Start a short study session in Tide now on my weakest course")]))
            }
        }
        if let b = blocks?.blocks, blocks?.accepted != nil {
            r.tide = b.compactMap { x in
                guard let day = Day.date(x.date) else { return nil }
                return .init(id: x.id, kind: x.kind, date: day, start: x.start.flatMap { Day.at(day, $0) }, minutes: x.minutes, course: x.course, topic: x.topic ?? x.title, done: x.done)
            }
            r.sources.append("Tide's revision plan: \(r.tide.count) block\(r.tide.count == 1 ? "" : "s") in these days")
        }
        r.windowEnd = (exams?.window?.end).flatMap(Day.date)
        if let s = summary { r.focus = LearnPlanner.focus(hours: s.hours, rules: rules) }
        await readLearn(from: days.first ?? from, to: to, into: &r)
        Self.dedupeTide(&r)
        if !r.signals.isEmpty { r.sources.append("Messages: " + r.signals.joined(separator: "; ")) }
        r.sources.insert("Classes: your timetable\(r.classNotes.isEmpty ? "" : ", with the class chat's changes (" + r.classNotes.joined(separator: "; ") + ")")", at: 0)
        return r
    }

    /// Tide puts its work in Things too (tagged tide): the week plan's to-dos are the same items as Tide Learn's
    /// week, and the daily drill is one short sitting. With Learn on, the week-plan copies and any to-do with a
    /// Learn item's title go (Learn places them, once); the drill stays, as a short morning study block.
    static func dedupeTide(_ r: inout RangeInputs) {
        guard !r.tideTodos.isEmpty else { return }
        let learnTitles = Set((r.learn?.items ?? []).map { norm($0.title) })
        r.tasks.removeAll { t in
            guard let x = r.tideTodos[t.id] else { return false }
            if x.drill { return false }
            return (r.learn != nil && x.learning) || learnTitles.contains(norm(x.title))
        }
        for i in r.tasks.indices {
            guard let x = r.tideTodos[r.tasks[i].id] else { continue }
            r.tasks[i].kind = .study
            if x.drill { r.tasks[i].minutes = min(r.tasks[i].minutes, 20); r.tasks[i].splittable = false; r.tasks[i].priority = 1 }
        }
    }

    static func norm(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "[^a-z0-9 ]", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// Tide Learn's weeks covering from…to. A 404 means Learn is off: School only, said in the sources.
    func readLearn(from: Date, to: Date, into r: inout RangeInputs) async {
        var weeks: [TideAPI.LearnWeek] = []
        var d = Calendar.current.startOfDay(for: from)
        while d <= to {
            do {
                guard let w = try await TideAPI.learnWeek(date: Day.key(d)) else {
                    if weeks.isEmpty { r.sources.append("Tide Learn: off, so School only") }
                    break
                }
                weeks.append(w)
                // The next week starts the day after this one's last; a week that doesn't reach on ends it.
                guard let last = w.days.compactMap({ Day.date($0.date) }).max(), last >= d else { break }
                d = Calendar.current.date(byAdding: .day, value: 1, to: last)!
            } catch {
                if weeks.isEmpty, (error as? TideAPI.Failure) != .noToken { r.problems.append("Tide's Learn week didn't come through (\((error as? TideAPI.Failure)?.description ?? "\(error)")), so Learn isn't in this plan.") }
                break
            }
        }
        guard !weeks.isEmpty else { return }
        var w = LearnPlanner.week(weeks)
        let lo = Day.key(from), hi = Day.key(to)
        w.items = w.items.filter { let k = Day.key($0.day); return k >= lo && k <= hi }
        r.learn = w
        let open = w.items.filter { !$0.done }
        r.sources.append("Tide Learn: \(open.count) item\(open.count == 1 ? "" : "s") to place (\(Day.duration(open.reduce(0) { $0 + $1.minutes })))"
                         + (r.focus.learned ? ", focus work at \(String(format: "%02d:%02d", r.focus.from / 60, r.focus.from % 60))–\(String(format: "%02d:%02d", r.focus.to / 60, r.focus.to % 60)) from Tide's hours" : ""))
    }

    /// Minutes of study blocks for a course that really happened (started or ticked off) in the last 60 days.
    /// Blocks that only passed by don't count: that's what made old plans think study was done when it wasn't.
    func verifiedStudy(_ code: String, now: Date) -> Int {
        let cal = Calendar.current
        var total = 0
        for back in 0...60 {
            guard let d = cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: now)), let p = store.load(Day.key(d)) else { continue }
            total += p.blocks.filter { $0.state != .removed && $0.happened && $0.kind != .class && School.names($0.title, code) }.reduce(0) { $0 + $1.minutes }
        }
        return total
    }

    /// Study blocks planned in the last two weeks for a course that ended without being started or done, on
    /// days Tide logged nothing.
    func missedSessions(_ code: String, now: Date, tide: TideAPI.Summary?) -> Int {
        let cal = Calendar.current
        var n = 0
        for back in 1...14 {
            guard let d = cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: now)), let p = store.load(Day.key(d)), p.isApproved else { continue }
            let studied = tide?.days.first { $0.date == Day.key(d) }?.minutes ?? 0
            guard studied == 0 else { continue }
            n += p.blocks.filter { $0.kind == .study && $0.state != .removed && !$0.happened && $0.end < now && School.names($0.title, code) }.count
        }
        return n
    }

    // MARK: Proposing

    /// Puts the inputs together into a proposal. Pure: nothing is saved or written.
    static func propose(_ r: RangeInputs, from: Date, to: Date, now: Date, fresh: Bool, rules: RangePlanner.Rules = .load()) -> RangeProposal {
        let study = StudyPlanner.plan(r.courses, windowStart: r.windowStart, today: now, from: from, to: to, rules: rules, tide: r.tide, skip: r.studySkip)
        var result = RangePlanner.place(r.tasks + study.tasks, fixed: r.fixed, frames: r.frames, rules: rules, examFrom: r.windowStart)
        // Tide Learn after everything else, into what's left: School is never dropped for it.
        var learnWarning: RangePlanner.Warning?
        if let week = r.learn {
            let buf = Double(rules.buffer) * 60
            var taken = r.fixed.map { $0.buffered ? ($0.start.addingTimeInterval(-buf), $0.end.addingTimeInterval(buf)) : ($0.start, $0.end) }
            taken += result.blocks.map { $0.anchor ? ($0.start, $0.end) : ($0.start.addingTimeInterval(-buf), $0.end.addingTimeInterval(buf)) }
            var school = r.keptStudy
            for b in result.blocks where b.kind == .study { school[b.day, default: 0] += b.minutes }
            var learn = LearnPlanner.place(week.items, budgets: week.budgets, frames: r.frames, taken: taken, study: school, rules: rules,
                                           focus: r.focus, exams: r.examWindow, skip: r.learnKept)
            learn.blocks = LearnPlanner.group(learn.blocks, rules: rules)
            result.blocks = (result.blocks + learn.blocks).sorted { $0.start < $1.start }
            for b in learn.blocks {
                guard let i = result.loads.firstIndex(where: { $0.day == b.day }) else { continue }
                result.loads[i].study += b.minutes; result.loads[i].planned += b.minutes
                let l = result.loads[i], ratio = l.free > 0 ? Double(l.planned) / Double(l.free) : 2
                if l.status != "off" && l.status != "over" { result.loads[i].status = ratio < 0.4 ? "light" : ratio < 0.8 ? "balanced" : ratio <= 1.0 ? "full" : "over" }
            }
            learnWarning = LearnPlanner.warning(learn.dropped)
        }
        // Long free stretches in the daytime take something solid: revision when exams are near, then to-dos
        // with no date (GapFill). A day that already holds enough keeps its free time.
        let revision = r.courses.compactMap { c -> GapFill.Revision? in
            guard let exam = c.exam ?? r.windowStart else { return nil }
            let days = Calendar.current.dateComponents([.day], from: now, to: exam).day ?? 0
            let s = StudyPlanner.session(c, progress: 0.5, daysToExam: days)
            return .init(code: c.code, title: s.topic ?? "", exam: exam, link: s.link)
        }
        let placedThings = Set(result.blocks.compactMap(\.thingsID))
        let filled = GapFill.fill(blocks: result.blocks, fixed: r.fixed, frames: r.frames, backlog: r.backlog.filter { !placedThings.contains($0.id) },
                                  revision: revision, rules: rules, now: now)
        let added = filled.blocks.filter { b in !result.blocks.contains { $0.id == b.id } }
        result.blocks = filled.blocks
        for b in added {
            guard let i = result.loads.firstIndex(where: { $0.day == b.day }) else { continue }
            if b.kind == .study { result.loads[i].study += b.minutes } else { result.loads[i].personal += b.minutes }
            result.loads[i].planned += b.minutes
            let l = result.loads[i], ratio = l.free > 0 ? Double(l.planned) / Double(l.free) : 2
            if l.status != "off" && l.status != "over" { result.loads[i].status = ratio < 0.4 ? "light" : ratio < 0.8 ? "balanced" : ratio <= 1.0 ? "full" : "over" }
        }
        let warnings = r.warnings + study.warnings + result.warnings + [learnWarning].compactMap { $0 }
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
        let work = result.blocks.filter { !$0.anchor }
        let nofit = warnings.filter { $0.level == .nofit }.count, risky = warnings.filter { $0.level == .risk || $0.level == .behind }.count
        var summary = "\(work.count) block\(work.count == 1 ? "" : "s") over \(r.frames.count) day\(r.frames.count == 1 ? "" : "s")"
        if risky > 0 { summary += ", \(risky) at risk" }
        if nofit > 0 { summary += ", \(nofit) that didn't fit" }
        var p = RangeProposal(id: "p-\(f.string(from: now))-\(UUID().uuidString.prefix(4).lowercased())", made: now, from: Day.key(from), to: Day.key(to), keptExisting: !fresh,
                              blocks: result.blocks, fixed: r.fixed.filter { $0.kind != .planned }, warnings: warnings, days: result.loads, later: result.later, study: study.status,
                              sources: r.sources, problems: r.problems, fingerprint: r.fingerprint, summary: summary)
        p.flow = flow(frames: r.frames, fixed: r.fixed, blocks: result.blocks, rules: rules)
        let opts = TradeOffEngine.options(for: p, rules: rules)
        if !opts.isEmpty { p.tradeOffs = opts }
        return p
    }

    /// The first `detailDays` days as a continuous flow (DayFlow): from the morning routine (or the frame's
    /// start) to the end of the wind-down, every gap labelled.
    static func flow(frames: [RangePlanner.Frame], fixed: [RangePlanner.Fixed], blocks: [RangePlanner.Block], rules: RangePlanner.Rules) -> [DayFlow.Item] {
        var out: [DayFlow.Item] = []
        for f in frames.sorted(by: { $0.day < $1.day }).prefix(rules.detailDays) {
            let key = Day.key(f.day)
            let mine = blocks.filter { $0.day == key && $0.state != .dropped }
            let from = min(f.lo, mine.filter { $0.taskID.hasPrefix("morning-") }.map(\.start).min() ?? f.lo)
            let to = max(f.hi, mine.filter { $0.taskID.hasPrefix("winddown-") }.map(\.end).max() ?? f.hi)
            let busy = DayFlow.busy(day: key, fixed: fixed, blocks: mine)
            out += DayFlow.fill(busy, from: from, to: to, buffer: rules.buffer, breakAfter: rules.breakAfter, breakMinutes: rules.breakMinutes)
        }
        return out
    }

    func planRange(from: Date, to: Date, fresh: Bool, now: Date = Date()) async -> RangeProposal {
        await MainActor.run { self.working = "Planning your days" }
        let inputs = await gatherRange(from: from, to: to, fresh: fresh, now: now)
        let p = Self.propose(inputs, from: from, to: to, now: now, fresh: fresh)
        ProposalStore.save(p)
        // Tide sizes Learn by the free time it hears about.
        if TideSync.mayWrite { Task { await self.syncAvailability(now: now, force: true) } }
        await MainActor.run { self.working = nil }
        return p
    }

    /// The proposal as it stands now: marked stale, and blocks that now clash marked, when the calendar or the
    /// classes moved since it was made.
    func checkProposal(_ p: RangeProposal, now: Date = Date()) async -> RangeProposal {
        guard let from = Day.date(p.from), let to = Day.date(p.to) else { return p }
        var days: [Date] = []
        var d = from
        while d <= to { days.append(d); d = Calendar.current.date(byAdding: .day, value: 1, to: d)! }
        var r = RangeInputs()
        _ = await fixedForRange(days, fresh: !p.keptExisting, now: now, into: &r)
        var out = p
        out.stale = Self.fingerprint(r.fixed) != p.fingerprint
        // An exam date set or moved in Tide re-paces study: the plan was made for the old one.
        if let tide = try? await TideAPI.exams() {
            let moved = p.study.compactMap { s -> String? in
                guard let e = tide.exams.first(where: { School.names($0.course, s.code) })?.date, e != s.exam, e >= p.from else { return nil }
                return "\(s.code)'s exam is now \(Day.date(e).map(Day.dayLabel) ?? e) in Tide"
            }
            if !moved.isEmpty { out.stale = true; out.staleWhy = moved.joined(separator: "; ") }
        }
        let hard = r.fixed.filter { $0.kind != .planned }
        for i in out.blocks.indices where out.blocks[i].state == .proposed {
            let b = out.blocks[i]
            out.blocks[i].conflict = hard.first { $0.start < b.end && b.start < $0.end }.map { "Now clashes with \($0.title)" }
        }
        return out
    }

    // MARK: Applying

    /// Puts accepted blocks on the plan and the calendar, a day at a time through the same checked path as every
    /// plan. Only ever called after the user said yes (the tool asks first; the app's Accept button is the yes).
    func applyProposal(_ id: String, day: String?, ids: [String], now: Date = Date()) async -> ToolResult {
        guard var p = ProposalStore.load(id) else { return .fail("There's no proposal \(id). Make one with plan_range.") }
        let chosen = p.blocks.filter { b in
            b.state == .proposed && (day.map { b.day == $0 } ?? true) && (ids.isEmpty || ids.contains(b.id) || ids.contains(b.taskID))
        }
        // A revision also takes accepted blocks off: the ones its chosen blocks replace, and work no longer needed.
        var drop = Set<String>()
        if p.isRevision {
            let all = day == nil && ids.isEmpty
            drop.formUnion(chosen.compactMap(\.replaces))
            for c in p.changes ?? [] where c.kind == .removed && c.missed != true {
                if let was = c.was, (p.drops ?? []).contains(was), all || day.map({ d in c.from.map(Day.key) == d }) == true || ids.contains(was) { drop.insert(was) }
            }
            if all { drop.formUnion(p.drops ?? []) }
        }
        guard !chosen.isEmpty || !drop.isEmpty else { return .fail("Nothing to apply: those blocks are already applied or aren't in this proposal.") }
        // The days the dropped blocks sit on, from the plans themselves.
        var dropDays = Set<String>()
        if !drop.isEmpty, let from = Day.date(p.from), let to = Day.date(p.to) {
            var d = Calendar.current.startOfDay(for: now) > from ? Calendar.current.startOfDay(for: now) : from
            while d <= to {
                if store.load(Day.key(d))?.blocks.contains(where: { drop.contains($0.id) }) == true { dropDays.insert(Day.key(d)) }
                d = Calendar.current.date(byAdding: .day, value: 1, to: d)!
            }
        }
        if let todos = await loadTodos() { await MainActor.run { self.setTodos(todos) } }
        var lines: [String] = [], moved: [String] = [], skippedPast: [String] = []
        let byDay = Dictionary(grouping: chosen, by: \.day)
        for key in Set(byDay.keys).union(dropDays).sorted() {
            let list = byDay[key] ?? []
            guard let date = Day.date(key) else { continue }
            guard date >= Calendar.current.startOfDay(for: now) else { skippedPast.append(key); continue }
            let evs = await events(on: date)
            let base = store.load(key)
            var plan = DayPlan(day: key)
            plan.answers = base?.answers ?? .init()
            let existing = (base?.isApproved == true ? base!.blocks : []).filter { !$0.isFixed && $0.state != .removed && !drop.contains($0.id) && (p.keptExisting || $0.happened || $0.start < now) }.map { b -> PlanBlock in
                // A block the user moved on the calendar stays where they put it.
                guard let eid = b.eventID, let e = evs.first(where: { $0.id == eid && $0.madeByPlain }), e.start != b.start || e.end != b.end else { return b }
                var x = b; x.start = e.start; x.end = e.end; return x
            }
            let fresh = list.filter { b in b.end > now }.map { b -> PlanBlock in
                let note = [b.reason, b.link.map { LearnPlanner.link($0, block: b.id) }].compactMap { $0 }.joined(separator: "\n")
                return PlanBlock(id: b.id, kind: b.kind, title: b.parts > 1 ? "\(b.title) (\(b.part)/\(b.parts))" : b.title, start: b.start, end: b.end, note: note,
                                 source: .wren, thingsID: b.thingsID, busy: b.kind.busyByDefault, state: .draft)
            }
            plan.blocks = (evs.filter { !$0.madeByPlain }.map(fixedBlock) + existing + fresh).sorted { $0.start < $1.start }
            _ = PlanCheck.lockClasses(&plan, on: date)
            await MainActor.run { self.targetEvents = evs }
            await approve(plan, quiet: true)
            let saved = store.load(key)
            for b in list {
                if let s = saved?.blocks.first(where: { $0.id == b.id }) {
                    if s.start != b.start { moved.append("\(b.title) moved to \(Day.range(s.start, s.end)) on \(Day.dayLabel(s.start))") }
                } else { moved.append("\(b.title) on \(Day.dayLabel(b.start)) didn't fit once the calendar was checked") }
            }
            let checks = await MainActor.run { self.planChecks[key] ?? [] }
            let dropped = (base?.blocks ?? []).filter { drop.contains($0.id) }.count
            lines.append("\(Day.dayLabel(date)): \(list.count) block\(list.count == 1 ? "" : "s")" + (dropped > 0 ? ", \(dropped) taken off" : "")
                         + (checks.filter { $0.hasPrefix("✗") }.isEmpty ? "" : " (" + checks.filter { $0.hasPrefix("✗") }.joined(separator: "; ") + ")"))
            for i in p.blocks.indices where list.contains(where: { $0.id == p.blocks[i].id }) {
                p.blocks[i].state = .accepted
                // The proposal keeps the time the block really got, so a later look doesn't take the checker's
                // nudge for the user moving it.
                if let s = saved?.blocks.first(where: { $0.id == p.blocks[i].id }) { p.blocks[i].start = s.start; p.blocks[i].end = s.end; p.blocks[i].day = Day.key(s.start) }
            }
            if !p.applied.contains(key) { p.applied.append(key) }
        }
        for i in p.blocks.indices where drop.contains(p.blocks[i].id) { p.blocks[i].state = .dropped }
        if p.isRevision { p.revisionState = "accepted" }
        ProposalStore.save(p)
        // Tide hears where its study went on the calendar.
        if TideSync.mayWrite, chosen.contains(where: { $0.kind == .study }) || !drop.isEmpty { Task { await self.syncTide() } }
        if TideSync.mayWrite { Task { await self.syncAvailability(force: true) } }
        let where_ = Self.testRun ? "Plain's plan (test run: the calendar isn't touched)" : (writeAccount.map { "your calendar (\($0.name))" } ?? "Plain's plan (no calendar to write to)")
        var text = "Put on \(where_):\n" + lines.map { "- \($0)" }.joined(separator: "\n")
        if !moved.isEmpty { text += "\nChanged on the way (say so):\n" + moved.map { "- \($0)" }.joined(separator: "\n") }
        if !skippedPast.isEmpty { text += "\nSkipped days already over: \(skippedPast.joined(separator: ", "))" }
        if let why = calendarProblem() { text += "\nNOT on the calendar: \(why)" }
        return .done("Planned \(lines.count) day\(lines.count == 1 ? "" : "s")", text)
    }

    // MARK: Words

    static func describe(_ p: RangeProposal) -> String {
        var out: [String] = []
        out.append("Proposal \(p.id) for \(p.from) to \(p.to): \(p.summary). NOTHING IS ON THE CALENDAR YET. Show the user the plan and the warnings; only after they say yes, call plan_apply with this id (optionally a day or block ids).")
        if p.isRevision {
            out.append("REVISED PLAN (\(p.revisionState ?? "pending")) of \(p.revisionOf ?? ""): \(p.headline ?? "")\nChanges (only these differ from the plan it revises; accepting applies them and takes the old blocks off):\n"
                       + (p.changes ?? []).map { "- " + Replanner.line($0) }.joined(separator: "\n"))
        }
        if p.stale == true { out.append("STALE: " + (p.staleWhy ?? "the calendar or classes changed") + " since this was made. Make a new one with plan_range.") }
        out.append("Read: " + p.sources.joined(separator: "; "))
        if !p.problems.isEmpty { out.append("PROBLEMS (tell the user plainly):\n" + p.problems.map { "- \($0)" }.joined(separator: "\n")) }
        let byDay = Dictionary(grouping: p.blocks, by: \.day)
        for load in p.days {
            let list = (byDay[load.day] ?? []).sorted { $0.start < $1.start }
            let label = Day.date(load.day).map(Day.dayLabel) ?? load.day
            let around = (p.fixed ?? []).filter { Day.key($0.start) == load.day }.sorted { $0.start < $1.start }
            let fixedLine = around.isEmpty ? "" : "Fixed: " + around.map { "\(Day.hhmm($0.start))–\(Day.hhmm($0.end)) \($0.title)" }.joined(separator: "; ") + "\n"
            out.append("\(label) (\(load.day)): \(Day.duration(load.planned)) planned of \(Day.duration(load.free)) free, \(load.status)\n" + fixedLine + list.map { b in
                "- \(Day.hhmm(b.start))–\(Day.hhmm(b.end)) \(b.title)\(b.parts > 1 ? " (\(b.part)/\(b.parts))" : "") [\(b.kind.rawValue)] id=\(b.id)\(b.state == .accepted ? " ✓applied" : "")\(b.conflict.map { " ⚠︎ \($0)" } ?? "") · \(b.reason)\(b.link.map { " · \($0)" } ?? "")"
            }.joined(separator: "\n"))
        }
        let groups: [(RangePlanner.Warning.Level, String)] = [(.risk, "AT RISK"), (.behind, "BEHIND"), (.nofit, "COULD NOT FIT"), (.check, "CHECK")]
        for (level, name) in groups {
            let ws = p.warnings.filter { $0.level == level }
            guard !ws.isEmpty else { continue }
            out.append("\(name):\n" + ws.map { w in "- \(w.title): \(w.detail)" + (w.fixes.isEmpty ? "" : " Fixes: " + w.fixes.map(\.label).joined(separator: " / ")) }.joined(separator: "\n"))
        }
        if !p.later.isEmpty { out.append("Waits for later (no deadline in these days): " + p.later.joined(separator: "; ")) }
        if !p.study.isEmpty {
            out.append("Study pace:\n" + p.study.map { s in
                "- \(s.code): \(Day.duration(s.left)) left of \(Day.duration(s.needed)) (done \(Day.duration(s.done))), exam \(s.exam)\(s.examKnown ? "" : " (window start; date not set)"), every \(s.everyDays) day\(s.everyDays == 1 ? "" : "s"), about \(Day.duration(s.perSession)) a session, \(s.status)"
            }.joined(separator: "\n"))
        }
        return out.joined(separator: "\n\n")
    }

    static func json(_ p: RangeProposal) -> String {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(p)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func workloadText(_ p: RangeProposal) -> String {
        var out = ["Workload \(p.from) to \(p.to) (free time is what's left of the day after classes, meetings and routines):"]
        for l in p.days {
            let label = Day.date(l.day).map(Day.dayLabel) ?? l.day
            out.append("- \(label): \(Day.duration(l.free)) free, \(Day.duration(l.planned)) of work for it (study \(Day.duration(l.study)), work \(Day.duration(l.work)), personal \(Day.duration(l.personal))), \(l.status)")
        }
        let risk = p.warnings.filter { $0.level != .check }
        out.append(risk.isEmpty ? "Nothing at risk." : "At risk:\n" + risk.map { "- \($0.title): \($0.detail)" }.joined(separator: "\n"))
        if !p.problems.isEmpty { out.append("Couldn't read: " + p.problems.joined(separator: " ")) }
        return out.joined(separator: "\n")
    }
}
