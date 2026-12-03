import Foundation

/// Plain and Tide as one study system (docs/research/plain-tide-sync.md). Tide owns the courses, topics, mastery,
/// the revision plan and the studying itself; Plain owns the calendar and the day. So Plain reads what to study
/// from Tide (exams, topics weakest first, the revision plan), places it, and tells Tide what it put on the
/// calendar and how each block went (`PUT /v1/plain/schedule`); a block counts as done when Tide logged the study
/// inside it, and a block from Tide's own plan is then ticked there too (`POST /v1/school/blocks/<id>`).
/// What's pure here is tested in SelfTest+TideSync against a fake Tide.
enum TideSync {
    struct State: Codable, Equatable {
        /// The course difference last raised, and when: raised once, not on every plan.
        var mismatch: String?
        var mismatchAt: Date?
        /// Tide revision blocks already ticked, so each is ticked once.
        var ticked: [String] = []
        /// Study blocks already checked in on at their end.
        var checked: [String] = []
        var pushedAt: Date?
        var problem: String?
        /// What Tide was last told about free study time (a hash), on which day and when; sent again only when
        /// the numbers change, on a new day, or after a plan, an apply or a revision.
        var availabilityHash: String?
        var availabilityDay: String?
        var availabilityAt: Date?
        var availabilityProblem: String?
    }

    /// Tests point this at a temp file.
    nonisolated(unsafe) static var stateURL: URL?
    static var url: URL { stateURL ?? PlainPaths.file("tide-sync.json") }
    static func load() -> State { JSONFiles.load(State.self, from: url) ?? State() }
    static func save(_ s: State) {
        var s = s
        s.ticked = Array(s.ticked.suffix(400)); s.checked = Array(s.checked.suffix(400))
        JSONFiles.save(s, to: url)
    }

    /// Writes to Tide only from the app, or from a test pointed at a fake Tide: never the owner's Tide from a test.
    static var mayWrite: Bool {
        let fake = ProcessInfo.processInfo.environment["PLAIN_TIDE_API"] != nil
        return fake || (!CommandLine.arguments.contains("--selftest") && !Planner.testRun)
    }

    // MARK: Courses

    /// Whether to raise that Tide and the registration plan list different courses: once for a given difference
    /// (and through that day, so a second plan made the same day still says it), then not until it changes.
    static func raiseCourseMismatch(tideOnly: [String], planOnly: [String], now: Date) -> Bool {
        let key = "tide:" + tideOnly.sorted().joined(separator: ",") + "|plan:" + planOnly.sorted().joined(separator: ",")
        var s = load()
        if s.mismatch == key { return s.mismatchAt.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false }
        s.mismatch = key; s.mismatchAt = now
        save(s)
        return true
    }

    // MARK: How a block went

    /// Minutes Tide logged inside a block: from 10 minutes before it to 30 after (starting a little late still
    /// counts), at most the block's length.
    static func studied(start: Date, end: Date, sessions: [TideAPI.Session]) -> Int {
        let lo = start.addingTimeInterval(-600), hi = end.addingTimeInterval(1800)
        let secs = sessions.reduce(0.0) { sum, s in
            let span = max(1, s.end.timeIntervalSince(s.start))
            // A session's minutes are what counted (Tide stops the clock when you're away), spread over its span.
            let share = Double(s.minutes * 60) / span
            return sum + max(0, min(s.end, hi).timeIntervalSince(max(s.start, lo))) * min(1, share)
        }
        return min(Int(end.timeIntervalSince(start) / 60), Int((secs / 60).rounded()))
    }

    /// planned (to come, or under way), done (Tide logged at least half of it, or it was ticked off), missed (it
    /// passed without that: opening Tide isn't studying), moved (it takes the place of one that was moved).
    static func state(_ b: PlanBlock, studied: Int, now: Date) -> String {
        if studied * 2 >= max(1, b.minutes) || b.done == true { return "done" }
        if b.end <= now { return "missed" }
        return b.replaces != nil ? "moved" : "planned"
    }

    /// The tide:// link in a block's note.
    static func link(_ b: PlanBlock) -> String? {
        (b.note ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix("tide://") }
    }

    static func isStudy(_ b: PlanBlock) -> Bool { b.kind == .study && b.source == .wren && b.state != .removed }

    /// The study blocks on the approved day plans, as Tide takes them.
    static func schedule(_ plans: [DayPlan], sessions: [TideAPI.Session], courses: [String], now: Date) -> [TideAPI.ScheduledBlock] {
        var out: [TideAPI.ScheduledBlock] = []
        for p in plans where p.isApproved {
            for b in p.blocks where isStudy(b) {
                let l = link(b)
                let parts = StudyPlanner.parts(l)
                let minutes = studied(start: b.start, end: b.end, sessions: sessions)
                // A Tide Learn block names its item, not a course or a School block (its `block` is Plain's own id).
                let item = LearnPlanner.itemID(l)
                let course = item == nil ? courses.first { School.names(b.title, $0) } : nil
                let items = LearnPlanner.itemIDs(l)
                if items.count > 1 {
                    // A grouped sitting: each item in it, one after another, sharing the block's minutes.
                    let each = max(5, b.minutes / items.count)
                    for (i, it) in items.enumerated() {
                        let s = b.start.addingTimeInterval(Double(i * each) * 60)
                        let got = studied(start: s, end: s.addingTimeInterval(Double(each) * 60), sessions: sessions)
                        out.append(.init(id: i == 0 ? b.id : "\(b.id)~\(i + 1)", date: Day.key(s), start: Day.hhmm(s), minutes: each, course: nil,
                                         topic: nil, link: l, tideBlock: nil, learnItem: it,
                                         state: state(b, studied: minutes, now: now), studied: s <= now ? got : nil))
                    }
                    continue
                }
                out.append(.init(id: b.id, date: Day.key(b.start), start: Day.hhmm(b.start), minutes: max(5, b.minutes), course: course,
                                 topic: item == nil ? parts.topic : nil, link: l, tideBlock: item == nil ? parts.block : nil, learnItem: item,
                                 state: state(b, studied: minutes, now: now), studied: b.start <= now ? minutes : nil))
            }
        }
        return out.sorted { ($0.date, $0.start) < ($1.date, $1.start) }
    }

    /// One study block as the app shows it: what it's for, the link to start it in Tide, and how it's going.
    struct Item: Codable, Equatable {
        var id: String
        var title: String
        var start: Date
        var end: Date
        var link: String?
        var course: String?
        var topic: String?
        var planned: Int
        var studied: Int
        /// planned, done, missed, moved.
        var state: String
        /// The Tide Learn item it is (`<date>#<n>`), for a Learn block.
        var learnItem: String? = nil
    }

    /// Tide right now: what it's open on, and today's minutes.
    struct Live: Codable, Equatable {
        var label: String?
        var minutes: Int?
        var today: Int
        var week: Int
        var streak: Int
    }

    /// Today's studying in one look, for Today and the menu bar: Tide live, the block on now, the next one, and
    /// how the blocks already over went.
    struct Now: Codable, Equatable {
        var tide: Live?
        var current: Item?
        var next: Item?
        var over: [Item]
        var problem: String?
        /// One line: "Studying ECN 451 in Tide, 25 min in" / "Next: ECN 451 at 14:00".
        var line: String
    }

    static func item(_ b: PlanBlock, sessions: [TideAPI.Session], courses: [String], now: Date) -> Item {
        let l = link(b)
        let m = studied(start: b.start, end: b.end, sessions: sessions)
        return Item(id: b.id, title: b.title, start: b.start, end: b.end, link: l, course: courses.first { School.names(b.title, $0) },
                    topic: LearnPlanner.itemID(l) == nil ? StudyPlanner.parts(l).topic : nil, planned: b.minutes, studied: b.start <= now ? m : 0,
                    state: state(b, studied: m, now: now), learnItem: LearnPlanner.itemID(l))
    }

    static func now(plan: DayPlan?, today: TideAPI.Today?, sessions: [TideAPI.Session], courses: [String], now: Date, problem: String? = nil) -> Now {
        let blocks = (plan?.isApproved == true ? plan!.blocks : []).filter(isStudy).sorted { $0.start < $1.start }
        let items = blocks.map { item($0, sessions: sessions, courses: courses, now: now) }
        let current = items.first { $0.start <= now && now < $0.end }
        let next = items.first { $0.start > now }
        let over = items.filter { $0.end <= now }
        let live = today.map { Live(label: $0.now?.label, minutes: $0.now?.minutes, today: $0.minutes, week: $0.thisWeek, streak: $0.streak) }
        var line: String
        if let l = live, let label = l.label {
            line = "Studying \(label) in Tide, \(Day.duration(l.minutes ?? 0)) in"
            if let c = current { line += " · \(c.title) until \(Day.hhmm(c.end))" }
        } else if let c = current {
            line = "\(c.title) now, until \(Day.hhmm(c.end))" + (c.studied > 0 ? " · \(Day.duration(c.studied)) in Tide so far" : " · start it in Tide")
        } else if let n = next {
            line = "Next: \(n.title) at \(Day.hhmm(n.start))"
        } else if !over.isEmpty {
            let done = over.filter { $0.state == "done" }.count
            line = "\(done) of \(over.count) study block\(over.count == 1 ? "" : "s") done today"
        } else {
            line = "No study on the plan today"
        }
        if let l = live, l.today > 0, l.label == nil { line += " · \(Day.duration(l.today)) in Tide today" }
        return Now(tide: live, current: current, next: next, over: over, problem: problem, line: line)
    }

    static func json<T: Encodable>(_ v: T) -> String {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(v)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

extension Planner {
    // MARK: Telling Tide

    /// Tells Tide which study is on the calendar from a week ago to three weeks ahead, and how each block went;
    /// ticks Tide's own revision blocks that were studied. Quiet: a closed Tide or an older Tide only notes why.
    @discardableResult
    func syncTide(now: Date = Date(), token: String? = Keychain.tideToken) async -> String {
        guard TideSync.mayWrite else { return "Not in a test." }
        guard let token, !token.isEmpty else { return TideAPI.Failure.noToken.description }
        let cal = Calendar.current
        let from = cal.date(byAdding: .day, value: -7, to: cal.startOfDay(for: now))!
        let to = cal.date(byAdding: .day, value: 21, to: cal.startOfDay(for: now))!
        var plans: [DayPlan] = []
        var d = from
        while d <= to { if let p = store.load(Day.key(d)) { plans.append(p) }; d = cal.date(byAdding: .day, value: 1, to: d)! }
        var s = TideSync.load()
        do {
            let sessions = try await TideAPI.sessions(from: from, token: token)
            let courses = School.load()?.courses.map(\.code) ?? []
            let blocks = TideSync.schedule(plans, sessions: sessions, courses: courses, now: now)
            try await TideAPI.putSchedule(from: Day.key(from), to: Day.key(to), blocks: blocks, token: token)
            var ticked = 0
            for b in blocks where b.state == "done" {
                guard let id = b.tideBlock, !s.ticked.contains(id) else { continue }
                do { try await TideAPI.markBlock(id, done: true, token: token); ticked += 1; s.ticked.append(id) }
                catch TideAPI.Failure.other(let why) where why.contains("No revision block") { s.ticked.append(id) }   // re-planned in Tide since
                catch {}   // tried again next time
            }
            s.pushedAt = now; s.problem = nil
            TideSync.save(s)
            return "Told Tide about \(blocks.count) study block\(blocks.count == 1 ? "" : "s")" + (ticked > 0 ? ", ticked \(ticked) in its revision plan" : "")
        } catch {
            s.problem = (error as? TideAPI.Failure)?.description ?? "\(error)"
            TideSync.save(s)
            return "Tide didn't take the schedule: \(s.problem!)"
        }
    }

    // MARK: Free time, for Tide Learn

    /// Study minutes really free each day, today and 13 days on, and what each day goes around.
    func learnAvailability(now: Date = Date()) async -> (days: [String: Int], notes: [String: String]) {
        let cal = Calendar.current
        let days = (0..<14).map { cal.date(byAdding: .day, value: $0, to: cal.startOfDay(for: now))! }
        var r = RangeInputs()
        _ = await fixedForRange(days, fresh: false, now: now, into: &r)
        var studyIDs = Set<String>()
        for d in days { for b in store.load(Day.key(d))?.blocks ?? [] where b.kind == .study { studyIDs.insert(b.id) } }
        var out = LearnPlanner.availability(frames: r.frames, fixed: r.fixed, anchors: r.tasks, studyIDs: studyIDs, rules: .load())
        // A day with no usable time left (late tonight) is still a day: none free.
        for d in days where out.days[Day.key(d)] == nil { out.days[Day.key(d)] = 0 }
        return out
    }

    /// Tells Tide how much study time is free (`PUT /v1/plain/availability`): after a plan, an apply or a revision
    /// (`force`), on a new day, and otherwise only when the numbers changed. Quiet, like the schedule.
    @discardableResult
    func syncAvailability(now: Date = Date(), force: Bool = false, token: String? = Keychain.tideToken) async -> String {
        guard TideSync.mayWrite else { return "Not in a test." }
        guard let token, !token.isEmpty else { return TideAPI.Failure.noToken.description }
        let a = await learnAvailability(now: now)
        return await pushAvailability(a.days, notes: a.notes, now: now, force: force, token: token)
    }

    func pushAvailability(_ days: [String: Int], notes: [String: String], now: Date, force: Bool, token: String?) async -> String {
        guard TideSync.mayWrite else { return "Not in a test." }
        var s = TideSync.load()
        let h = LearnPlanner.hash(days, notes)
        guard force || s.availabilityDay != Day.key(now) || s.availabilityHash != h else { return "Tide already has today's free time." }
        do {
            try await TideAPI.putAvailability(days: days, notes: notes, token: token)
            s.availabilityHash = h; s.availabilityDay = Day.key(now); s.availabilityAt = now; s.availabilityProblem = nil
            TideSync.save(s)
            return "Told Tide the free study time for \(days.count) days"
        } catch {
            s.availabilityProblem = (error as? TideAPI.Failure)?.description ?? "\(error)"
            TideSync.save(s)
            return "Tide didn't take the free time: \(s.availabilityProblem!)"
        }
    }

    /// Today's studying in one look (the `study_now` tool and the app's Today page).
    func studyNow(now: Date = Date(), token: String? = Keychain.tideToken) async -> TideSync.Now {
        let plan = store.load(Day.key(now))
        async let t = try? TideAPI.today(token: token)
        async let ss = try? TideAPI.sessions(from: Calendar.current.startOfDay(for: now), token: token)
        let (today, sessions) = await (t, ss)
        let problem = today == nil ? ((token ?? "").isEmpty ? TideAPI.Failure.noToken.description : TideAPI.Failure.notRunning.description) : nil
        return TideSync.now(plan: plan, today: today, sessions: sessions ?? [], courses: School.load()?.courses.map(\.code) ?? [], now: now, problem: problem)
    }

    // MARK: At a study block's end

    /// When a study block has just ended: Tide's logged minutes decide how it went. Studied, it's ticked (and
    /// ticked in Tide's plan when it came from there); not, it's said once, and tonight's look re-paces it.
    /// Returns the check-ins made, for the tests.
    @discardableResult
    func studyCheckIns(now: Date = Date(), token: String? = Keychain.tideToken, notifyUser: Bool = true) async -> [TideSync.Item] {
        let key = Day.key(now)
        guard var p = store.load(key), p.isApproved else { return [] }
        var s = TideSync.load()
        let ended = p.blocks.filter { TideSync.isStudy($0) && $0.end <= now && $0.end > now.addingTimeInterval(-3600) && !s.checked.contains($0.id) }
        guard !ended.isEmpty, let sessions = try? await TideAPI.sessions(from: Calendar.current.startOfDay(for: now), token: token) else { return [] }
        let courses = School.load()?.courses.map(\.code) ?? []
        var out: [TideSync.Item] = []
        // Tide ticks a Learn item itself when a session opened from its link ends with real study.
        var learnDone: Set<String>?
        for b in ended {
            var it = TideSync.item(b, sessions: sessions, courses: courses, now: now)
            if it.state != "done", let item = it.learnItem {
                if learnDone == nil {
                    let w = try? await TideAPI.learnWeek(date: key, token: token)
                    learnDone = Set((w?.days ?? []).flatMap(\.items).filter(\.done).map(\.id))
                }
                if learnDone!.contains(item) { it.state = "done" }
            }
            out.append(it)
            s.checked.append(b.id)
            if it.state == "done", let i = p.blocks.firstIndex(where: { $0.id == b.id }) { p.blocks[i].done = true }
            guard notifyUser else { continue }
            if it.state == "done" {
                notify(id: "study-\(b.id)", title: "\(b.title): done", body: "Tide logged \(Day.duration(it.studied)) of \(Day.duration(it.planned)).", action: "plain://plan")
            } else {
                notify(id: "study-\(b.id)", title: "\(b.title) didn't happen in Tide",
                       body: (it.studied > 0 ? "Tide logged \(Day.duration(it.studied)) of \(Day.duration(it.planned)). " : "") + "I'll spread what's left over the sessions to come tonight.",
                       action: "plain://plan")
            }
        }
        store.save(p)
        DispatchQueue.main.async { self.showSaved(p) }
        TideSync.save(s)
        return out
    }

}
