import Foundation

// How Wren thinks before it plans, after OpenWorker's agent: it looks at everything first (one gather
// step, not guesses), asks the user only what the tools can't answer (grouped questions with a
// recommended option, answered with a tap), and wakes itself later to check how the day is going.

/// A question Wren puts to the user, with quick answers. The answer comes back as the user's next message.
struct WrenQuestion: Codable, Equatable {
    struct Option: Codable, Equatable, Identifiable {
        var label: String
        var description: String?
        var recommended: Bool?
        var id: String { label }

        enum K: String, CodingKey { case label, description, recommended, why }
        init(label: String, description: String? = nil, recommended: Bool? = nil) {
            self.label = label; self.description = description; self.recommended = recommended
        }
        /// A plain string, or {label, description, recommended}.
        init(from d: Decoder) throws {
            if let s = try? d.singleValueContainer().decode(String.self) { label = s; return }
            let c = try d.container(keyedBy: K.self)
            label = try c.decode(String.self, forKey: .label)
            description = (try? c.decode(String.self, forKey: .description)) ?? (try? c.decode(String.self, forKey: .why))
            recommended = try? c.decode(Bool.self, forKey: .recommended)
        }
        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: K.self)
            try c.encode(label, forKey: .label)
            try c.encodeIfPresent(description, forKey: .description)
            try c.encodeIfPresent(recommended, forKey: .recommended)
        }
    }

    var header: String
    var question: String
    var options: [Option]
    var multi: Bool

    enum K: String, CodingKey { case header, question, options, multi }
    init(header: String = "", question: String, options: [Option] = [], multi: Bool = false) {
        self.header = header; self.question = question; self.options = options; self.multi = multi
    }
    init(from d: Decoder) throws {
        if let s = try? d.singleValueContainer().decode(String.self) { header = ""; question = s; options = []; multi = false; return }
        let c = try d.container(keyedBy: K.self)
        question = try c.decode(String.self, forKey: .question)
        header = String(((try? c.decode(String.self, forKey: .header)) ?? "").prefix(16))
        let opts = (try? c.decode([Planner.Lenient<Option>].self, forKey: .options))?.compactMap(\.value) ?? []
        // The recommended one first, as the card shows it.
        options = opts.filter { $0.recommended == true } + opts.filter { $0.recommended != true }
        multi = (try? c.decode(Bool.self, forKey: .multi)) ?? false
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: K.self)
        try c.encode(header, forKey: .header); try c.encode(question, forKey: .question)
        try c.encode(options, forKey: .options); try c.encode(multi, forKey: .multi)
    }

    /// For a text to the phone: "Lunch? 1) Cook jollof (recommended) 2) Buy something".
    var asText: String {
        guard !options.isEmpty else { return question }
        return question + "\n" + options.enumerated().map { i, o in
            "  \(i + 1)) \(o.label)\(o.recommended == true ? " (my pick)" : "")\(o.description.map { " · \($0)" } ?? "")"
        }.joined(separator: "\n")
    }

    /// The answer as the user's message: "Lunch: Cook jollof" per question, with anything typed instead of
    /// (or as well as) an option, and a closing note.
    static func answer(_ qs: [WrenQuestion], _ picks: [Int: [String]], others: [Int: String] = [:], note: String = "") -> String {
        var lines: [String] = qs.enumerated().compactMap { i, q in
            let typed = others[i]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let p = (picks[i] ?? []) + (typed.isEmpty ? [] : [typed])
            guard !p.isEmpty else { return nil }
            let name = q.header.isEmpty ? q.question : q.header
            return "\(name): \(p.joined(separator: "; "))"
        }
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { lines.append("Also: \(n)") }
        return lines.joined(separator: "\n")
    }

    static let youDecide = "You decide those. Go with what you'd recommend and tell me what you picked."
}

/// A time Wren set itself to come back and look at how the day is going.
struct CheckBack: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var at: Date
    var note: String
    var fired = false
    /// What the run did: "Stayed quiet: all on track", or what Wren said.
    var outcome: String?
    /// What it changed without asking.
    var steps: [String]?
}

enum CheckBacks {
    static var url: URL { PlainPaths.file("checkbacks.json") }
    static func load() -> [CheckBack] { JSONFiles.load([CheckBack].self, from: url) ?? [] }
    static func save(_ all: [CheckBack]) { JSONFiles.save(all, to: url) }

    static var pending: [CheckBack] { load().filter { !$0.fired }.sorted { $0.at < $1.at } }

    /// Adds one; a check-back within 10 minutes of another is merged into it. Keeps at most 12 waiting.
    @discardableResult
    static func add(at: Date, note: String, now: Date = Date()) -> CheckBack {
        var all = load().filter { !$0.fired || now.timeIntervalSince($0.at) < 2 * 86400 }
        if let i = all.firstIndex(where: { !$0.fired && abs($0.at.timeIntervalSince(at)) < 600 }) {
            if !all[i].note.contains(note) { all[i].note += "; " + note }
            save(all)
            return all[i]
        }
        let c = CheckBack(at: at, note: note)
        all.append(c)
        let waiting = all.filter { !$0.fired }.sorted { $0.at < $1.at }
        if waiting.count > 12 { let drop = Set(waiting.suffix(waiting.count - 12).map(\.id)); all.removeAll { drop.contains($0.id) } }
        save(all)
        return c
    }

    /// Wren's own runs today and what came of them, oldest first.
    static func today(_ now: Date = Date()) -> [CheckBack] {
        load().filter { Calendar.current.isDate($0.at, inSameDayAs: now) }.sorted { $0.at < $1.at }
    }

    static func record(_ ids: [String], outcome: String, steps: [String]) {
        var all = load()
        for i in all.indices where ids.contains(all[i].id) { all[i].outcome = outcome; all[i].steps = steps }
        save(all)
    }

    /// Runs one at the next tick.
    static func runNow(_ id: String, now: Date = Date()) {
        var all = load()
        if let i = all.firstIndex(where: { $0.id == id }) { all[i].at = now.addingTimeInterval(-1) }
        save(all)
    }

    static func cancel(_ id: String) { var all = load(); all.removeAll { $0.id == id || $0.id.hasPrefix(id) }; save(all) }

    /// Takes the ones due now, marking them done. Ones missed by more than two hours (the Mac was asleep)
    /// are dropped quietly: a stale nudge is worse than none.
    static func takeDue(_ now: Date = Date()) -> [CheckBack] {
        var all = load()
        var due: [CheckBack] = []
        for i in all.indices where !all[i].fired && all[i].at <= now {
            all[i].fired = true
            if now.timeIntervalSince(all[i].at) < 2 * 3600 { due.append(all[i]) }
        }
        if !due.isEmpty || all != load() { save(all) }
        return due
    }

    /// "in 90m", "in 2h", "14:30", "2:30pm" → a time from now.
    static func when(_ s: String, now: Date = Date()) -> Date? {
        let t = s.lowercased().trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("in ") || t.hasSuffix("m") || t.hasSuffix("min") || t.hasSuffix("h") {
            let body = t.replacingOccurrences(of: "in ", with: "")
            let n = Double(body.filter { $0.isNumber || $0 == "." }) ?? 0
            if n > 0, !body.contains(":"), !body.hasSuffix("am"), !body.hasSuffix("pm") {
                return now.addingTimeInterval(body.contains("h") ? n * 3600 : n * 60)
            }
        }
        guard var d = WrenTools.time(t, on: Calendar.current.startOfDay(for: now)) else { return nil }
        if d < now.addingTimeInterval(-60) { d = Calendar.current.date(byAdding: .day, value: 1, to: d)! }
        return d
    }
}

/// Everything that shapes a day, gathered in one go before Wren plans: the calendar, classes from the
/// class chat, study in Tide, to-dos, work waiting, food, and how the last days really went.
enum DayLook {
    static func text(_ day: Date, planner p: Planner) async -> String {
        func status(_ s: String) async { await MainActor.run { p.working = s } }
        let key = Day.key(day)
        let today = Calendar.current.isDateInToday(day)
        var out: [String] = ["Looking at \(Day.dayLabel(day)) (\(key))\(today ? ", now \(Day.hhmm(Date()))" : "")."]

        await status("Reading your calendar")
        let calendarIssue = await MainActor.run { p.calendarProblem() }
        out.append("## Calendar and plan\n" + (calendarIssue.map { "WARNING: \($0) Tell the user; don't treat the day as free.\n" } ?? "") + (await WrenTools.run("get_day", ["day": key], planner: p)).text)

        await status("Reading your class chat")
        out.append("## Classes\n" + (await Briefs.classesText(on: day, planner: p)))

        if let school = School.text(on: day, store: p.store) { out.append("## School\n" + school) }

        await status("Checking Tide")
        out.append("## Study (Tide)\n" + (await tide(day)))

        await status("Checking Things")
        // Not everything in Things is today's work: sort it the way a good planner would.
        let all = (await p.loadTodos()) ?? []
        let todayIDs = Set(((try? await p.things.today()) ?? []).map(\.id))
        let weekOut = Calendar.current.date(byAdding: .day, value: 7, to: day)!
        var seenTitles = Set<String>()
        let unique = all.filter { seenTitles.insert($0.title.lowercased()).inserted }
        func isIdea(_ t: PlannerTodo) -> Bool {
            let ctx = ((t.context ?? "") + " " + (t.area ?? "")).lowercased()
            return ["writing", "ideas", "someday", "reading list", "blog", "essay"].contains { ctx.contains($0) }
        }
        func isProject(_ t: PlannerTodo) -> Bool {
            let w = t.title.lowercased()
            return ["site", "system", "agent", "dashboard", "app", "tool", "build ", "project", "platform", "faq", "pipeline"].contains { w.contains($0) } && t.deadline == nil
        }
        func line(_ t: PlannerTodo) -> String {
            var b = ["- thingsId=\(t.id) \"\(t.title)\""]
            if let c = t.context { b.append("in \(c)") }
            if let d = t.deadline { b.append(t.overdue(on: day) ? "OVERDUE since \(Day.key(d))" : "due \(Day.key(d))") }
            if t.isUrgent { b.append("URGENT") }
            if todayIDs.contains(t.id) { b.append("in Things Today") }
            if t.trackedMinutes > 0 { b.append("\(t.trackedMinutes) min so far") }
            return b.joined(separator: ", ")
        }
        let candidates = unique.filter { t in !isIdea(t) && (todayIDs.contains(t.id) || t.isUrgent || (t.deadline.map { $0 <= weekOut } ?? false)) }
        let projects = unique.filter { t in !isIdea(t) && !candidates.contains(t) && isProject(t) }
        let ideas = unique.filter(isIdea)
        let rest = unique.filter { t in !candidates.contains(t) && !projects.contains(t) && !ideas.contains(t) }
        out.append("## To-dos for this day (in Things Today, due within a week, or urgent)\n" + (candidates.isEmpty ? "(none)" : candidates.prefix(15).map(line).joined(separator: "\n")))
        if !projects.isEmpty { out.append("## Long-running projects (never finished in a day: offer a time-boxed session on the next step, only if they want to push it)\n" + projects.prefix(10).map(line).joined(separator: "\n")) }
        if !rest.isEmpty { out.append("## Other open to-dos (not for this day unless they pick them)\n" + rest.prefix(12).map { "- \"\($0.title)\"" + ($0.context.map { " in \($0)" } ?? "") }.joined(separator: "\n")) }
        if !ideas.isEmpty { out.append("## Writing ideas and someday (never plan these unless asked): " + ideas.prefix(12).map(\.title).joined(separator: "; ")) }
        let order = (candidates + projects).map(line)

        // Signs they've already worked on these, so a done task isn't planned or nagged again.
        await status("Checking what you've already worked on")
        let titles = (candidates + projects).prefix(14).map(\.title)
        let signs = titles.compactMap { t in WorkEvidence.summary(t).map { "- \"\(t)\": \($0)" } }
        if !signs.isEmpty { out.append("## Signs of work already done (last 7 days)\n" + signs.joined(separator: "\n")) }

        await status("Checking work")
        let mail = await MainActor.run { p.mailContext() }.trimmingCharacters(in: .whitespacesAndNewlines)
        let accounts = await MainActor.run { p.mailAccounts }
        let teams = Channels.teams(since: Date().addingTimeInterval(-18 * 3600), accounts: accounts)
        var work = mail.isEmpty ? "No email waiting on them." : mail
        if !teams.notes.isEmpty { work += "\nTeams, last 18h:\n" + teams.notes.prefix(10).map { "- \(Day.hhmm($0.at)) \($0.from): \($0.text.prefix(140))" }.joined(separator: "\n") }
        out.append("## Work\n" + work)

        out.append("## Food\n" + (await food(day, p)))

        let before = Calendar.current.date(byAdding: .day, value: -1, to: day)!
        if let note = DailyNotes.read(Day.key(before)) { out.append("## Yesterday's note\n" + note) }
        let recentWork = WorkContext.summary(hours: 24)
        if !recentWork.isEmpty { out.append("## What they've been working on (last 24h)\n" + recentWork) }
        await p.journalBackfill(days: 3)
        let carried = Briefs.carried(for: day)
        var past = MacJournal.context(days: 2, before: day)
        if !carried.isEmpty { past += "\nCarried over, unfinished: " + carried.map(\.title).joined(separator: "; ") }
        out.append("## How the last days went\n" + (past.isEmpty ? "No record yet." : past))

        let (mem, bed) = await MainActor.run { (p.memory.lines, p.profile.isEmpty ? nil : "Wakes \(p.profile.wake), bed \(p.profile.bed), wind-down \(p.profile.windDownMinutes) min before.") }
        if let bed { out.append("## Sleep\n" + bed) }
        if !mem.isEmpty { out.append("## What you've learned about them\n" + mem.map { "- \($0)" }.joined(separator: "\n")) }
        let waiting = CheckBacks.pending.filter { Calendar.current.isDate($0.at, inSameDayAs: day) }
        if !waiting.isEmpty { out.append("## Check-backs you've set\n" + waiting.map { "- \(Day.hhmm($0.at)) \($0.note) (id \($0.id.prefix(8)))" }.joined(separator: "\n")) }
        await status("Thinking it through")
        return out.joined(separator: "\n\n")
    }

    /// What Tide says about studying: today so far, the usual amount, the streak, what's been studied
    /// lately, and how recall is going.
    static func tide(_ day: Date) async -> String {
        do {
            let s = try await TideAPI.summary(days: 14)
            var l: [String] = []
            l.append("Today so far: \(s.totals.today) min. Usual on a study day: \(s.totals.averagePerStudyDay) min. Streak: \(s.totals.streak) day\(s.totals.streak == 1 ? "" : "s"). This week: \(s.totals.thisWeek) min.")
            if let now = s.now { l.append("Studying right now: \(now.label) for \(now.minutes) min.") }
            if !s.topics.isEmpty { l.append("Topics, last 14 days (minutes): " + s.topics.prefix(8).map { "\($0.label.count > 70 ? String($0.label.prefix(70)) + "…" : $0.label) \($0.minutes)" }.joined(separator: ", ")) }
            if !s.notebooks.isEmpty { l.append("Notebooks: " + s.notebooks.prefix(6).map { "\($0.notebook) \($0.minutes)" }.joined(separator: ", ")) }
            let fc = s.flashcards
            if fc.reviewed > 0 { l.append("Flashcards: \(fc.reviewed) reviewed, \(fc.again) again, \(fc.hard) hard (weak recall where again/hard is high).") }
            if s.answers.total > 0 { l.append("Practice answers: \(s.answers.right) right, \(s.answers.partly) partly, \(s.answers.wrong) wrong.") }
            let quiet = s.days.suffix(7).filter { $0.minutes == 0 }.count
            if quiet > 0 { l.append("\(quiet) of the last 7 days had no study.") }
            let peak = s.hours.enumerated().max { $0.element < $1.element }
            if let peak, peak.element > 0 { l.append("They study most around \(peak.offset):00.") }
            return l.joined(separator: "\n")
        } catch {
            return "Tide can't be read: \(error)"
        }
    }

    static func food(_ day: Date, _ p: Planner) async -> String {
        let (profile, plan) = await MainActor.run { (p.profile, p.store.load(Day.key(day))) }
        var l: [String] = []
        if let m = Goals.meals()?.days.first(where: { $0.day == Day.key(day) }) {
            l.append("Meal plan for the day: " + m.meals.map { "\($0.when): \($0.name)\($0.minutes.map { " (\($0) min)" } ?? "")" }.joined(separator: "; "))
        }
        if !profile.pantry.isEmpty { l.append("At home: " + profile.pantry.joined(separator: ", ")) }
        if !profile.dishes.isEmpty { l.append("Can cook: " + profile.dishes.map { "\($0.name) (\($0.minutes) min)" }.joined(separator: "; ")) }
        if !profile.eatingGoal.isEmpty { l.append("Goal: \(profile.eatingGoal)") }
        l.append("\(profile.mealsPerDay) meals, \(profile.snacks) snack\(profile.snacks == 1 ? "" : "s"); never more than \(String(format: "%g", profile.maxGapHours))h awake without food.")
        let meals = (plan?.blocks ?? []).filter { $0.kind == .meal && $0.state != .removed }
        if !meals.isEmpty { l.append("Meals on the plan: " + meals.map { "\(Day.hhmm($0.start)) \($0.title)\($0.isDone ? " (eaten)" : "")" }.joined(separator: "; ")) }
        if profile.pantry.isEmpty && profile.dishes.isEmpty { l.append("You don't know what food they have or can cook yet: ask, if a meal matters to the plan.") }
        return l.joined(separator: "\n")
    }
}

extension Planner {
    /// Runs Wren for each check-back that's due: it looks at what really happened and sends one short
    /// message, a question, or a fix to the plan; or stays quiet if all is well.
    func checkBacksDue(_ now: Date) {
        guard working == nil, !checkingBack else { return }
        // Plain's server runs check-backs as its own schedules (EngineJobs): never here too.
        guard !SchedulerOwner.serverOwns else { return }
        let due = CheckBacks.takeDue(now)
        guard !due.isEmpty else { return }
        checkingBack = true
        let note = due.map(\.note).joined(separator: "; ")
        Task {
            defer { Task { @MainActor in self.checkingBack = false } }
            let viewed = Calendar.current.startOfDay(for: now)
            var prompt = await MainActor.run { self.chatPrompt(now: now, viewed: viewed) }
            prompt += "\n\nNo new message from the user. It's \(Day.hhmm(now)) and you set yourself a check-back: \"\(note)\". "
                + "Look at what really happened (get_day; mac_context if it helps; worked_on before nudging about a task) and decide. If something needs them, send ONE short message: "
                + "a nudge, a question with \"ask\", or a fix to the plan (move_block, remove_block, or place_day for the rest of the day). If all is on track, answer with an empty \"reply\" and nothing else."
            await MainActor.run { self.working = "Checking in" }
            do {
                let (a, steps) = try await agentTurn(prompt)
                await MainActor.run {
                    self.working = nil
                    guard !(a.silent && steps.isEmpty && a.ask == nil) else {
                        ClaudeCLI.log("check-back quiet: \(note)")
                        CheckBacks.record(due.map(\.id), outcome: "Stayed quiet: all on track", steps: [])
                        return
                    }
                    CheckBacks.record(due.map(\.id), outcome: a.silent ? "Changed the plan" : a.reply, steps: steps)
                    self.apply(a, viewed: viewed, now: now, toolSteps: steps)
                    let body = a.silent ? (steps.last ?? "I changed your plan.") : a.reply
                    self.notify(id: "checkback-\(Int(now.timeIntervalSince1970))", title: self.identity.displayName, body: body, action: "plain://wren")
                    if AppUsage.secondsIdle() > 300 { self.remoteNotify(body + (a.ask.map { "\n\n" + $0.map(\.asText).joined(separator: "\n\n") } ?? "")) }
                }
            } catch {
                ClaudeCLI.log("check-back failed: \(error)")
                CheckBacks.record(due.map(\.id), outcome: "Didn't run: \(error)", steps: [])
                await MainActor.run { self.working = nil }
            }
        }
    }

    /// The user answered Wren's questions (or said "you decide").
    func answer(_ messageID: UUID, _ text: String) {
        updateMessage(messageID) { $0.answered = true }
        AnswerLog.add(text)
        send(text)
    }
}

/// Every answer to Wren's questions, kept for two days outside any one chat, so a new chat or the next
/// planning run uses them instead of asking again.
enum AnswerLog {
    struct Entry: Codable { var at: Date; var text: String }
    static var url: URL { PlainPaths.file("answers.json") }
    static func load() -> [Entry] { JSONFiles.load([Entry].self, from: url) ?? [] }
    static func add(_ text: String, now: Date = Date()) {
        let keep = load().filter { now.timeIntervalSince($0.at) < 48 * 3600 }
        JSONFiles.save(keep + [Entry(at: now, text: text)], to: url)
    }
    /// For Wren's prompt; empty when there's nothing recent.
    static func context(now: Date = Date()) -> String {
        let recent = load().filter { now.timeIntervalSince($0.at) < 36 * 3600 }
        guard !recent.isEmpty else { return "" }
        return "\n\nWhat they've already answered (in any chat, newest last). These are settled: use them and never ask them again; ask only about what they don't cover:\n"
            + recent.map { "- \(Day.dayLabel($0.at)) \(Day.hhmm($0.at)): " + $0.text.replacingOccurrences(of: "\n", with: " · ") }.joined(separator: "\n")
    }
}
