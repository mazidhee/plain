import AppKit

/// The two briefs that bookend the day. Morning: where you left off, today, classes, mail and Teams,
/// Claude Code, habits and a little news. Evening: what got done, what slipped (carried to tomorrow in
/// one tap), where the time went, and a look at tomorrow. Each is a fixed set of sections that ends,
/// every line from a real source.
enum Briefs {
    enum Kind: String, Codable { case morning, evening
        var title: String { self == .morning ? "Morning brief" : "Evening brief" }
    }

    struct Line: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var text: String
        var detail: String?
        /// Where it came from: "Calendar", "Mail", "Teams", "WhatsApp", "Claude Code", "BBC"…
        var source: String?
        var url: String?
        /// A to-do this line can carry over.
        var thingsID: String?
        var warn = false
    }

    struct Section: Codable, Equatable, Identifiable {
        var id: String { title }
        var title: String
        var symbol: String
        var lines: [Line]
    }

    struct Brief: Codable, Equatable {
        var kind: Kind
        var day: String
        var made: Date
        var lead: String
        var sections: [Section]
        /// Unfinished to-dos the evening brief offers to carry.
        var carry: [CarryItem] = []
        var carried = false

        /// A short version for the chat, a notification or a text.
        var text: String {
            var t = lead
            for s in sections where !s.lines.isEmpty {
                t += "\n\n\(s.title):\n" + s.lines.prefix(5).map { "• \($0.text)" + ($0.detail.map { " — \($0)" } ?? "") }.joined(separator: "\n")
            }
            return t
        }
    }

    struct CarryItem: Codable, Equatable, Hashable { var title: String; var thingsID: String? }

    // MARK: Files

    static var folder: URL {
        let d = PlainPaths.directory.appendingPathComponent("briefs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func url(_ kind: Kind, _ day: String) -> URL { folder.appendingPathComponent("\(day)-\(kind.rawValue).json") }
    static func load(_ kind: Kind, _ day: String) -> Brief? { JSONFiles.load(Brief.self, from: url(kind, day)) }
    static func save(_ b: Brief) { JSONFiles.save(b, to: url(b.kind, b.day)) }

    /// The brief to show now: this evening's after it's made, else this morning's, else last night's.
    static func latest(now: Date = Date()) -> Brief? {
        let day = Day.ownerDay(now)
        let today = Day.key(day)
        let yesterday = Day.key(Calendar.current.date(byAdding: .day, value: -1, to: day)!)
        return load(.evening, today) ?? load(.morning, today) ?? load(.evening, yesterday)
    }

    // MARK: Carrying over

    static func carryURL(_ day: Date) -> URL { folder.appendingPathComponent("carry-\(Day.key(day)).json") }
    static func carried(for day: Date) -> [CarryItem] { JSONFiles.load([CarryItem].self, from: carryURL(day)) ?? [] }

    /// What slipped today: unticked to-dos in past blocks, and past blocks that never started.
    static func unfinished(_ plan: DayPlan?, now: Date = Date()) -> [CarryItem] {
        guard let plan else { return [] }
        var out: [CarryItem] = []
        for b in plan.blocks where !b.isFixed && b.kind != .rest && !b.kind.isLife && b.start < now {
            if let items = b.items, !items.isEmpty {
                out += items.filter { $0.done != true }.map { CarryItem(title: $0.title, thingsID: $0.thingsID.isEmpty ? nil : $0.thingsID) }
            } else if !b.isDone && !b.started && b.end <= now {
                out.append(CarryItem(title: b.title, thingsID: b.thingsID))
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.thingsID ?? $0.title.lowercased()).inserted }
    }

    /// Moves unfinished to-dos to tomorrow: Tomorrow in Things, and first in line when tomorrow is planned.
    /// `which` picks by id or title; empty takes everything unfinished today.
    @discardableResult
    static func carry(_ which: [String], planner: Planner, now: Date = Date()) async -> [String] {
        // Up past midnight, "today" is still the day being wrapped up and "tomorrow" is the calendar day.
        let day = Day.ownerDay(now)
        let today = planner.store.load(Day.key(day))
        var items = unfinished(today, now: day.addingTimeInterval(48 * 3600))
        if !which.isEmpty {
            let wanted = which.map { $0.lowercased() }
            items = items.filter { i in wanted.contains { i.thingsID?.lowercased() == $0 || i.title.lowercased().contains($0) } }
            // Named to-dos that weren't on the plan still go, found in Things.
            let todos = await planner.loadTodos() ?? planner.todos
            for w in which where !items.contains(where: { $0.title.lowercased().contains(w.lowercased()) || $0.thingsID == w }) {
                if let t = WrenTools.todo(w, in: todos) { items.append(CarryItem(title: t.title, thingsID: t.id)) }
            }
        }
        if let open = await planner.loadTodos().map({ Set($0.map(\.id)) }) {
            items = items.filter { $0.thingsID.map(open.contains) ?? true }
        }
        guard !items.isEmpty else { return [] }
        let tomorrow = Day.tomorrow(after: day)
        for i in items { if let id = i.thingsID { _ = try? await planner.things.request("PATCH", "tasks/\(id)", body: ["when": "tomorrow"]) } }
        var all = carried(for: tomorrow)
        for i in items where !all.contains(i) { all.append(i) }
        JSONFiles.save(all, to: carryURL(tomorrow))
        var rec = MacJournal.load(Day.key(day)) ?? DayRecord(day: Day.key(day))
        rec.carried = TickSync.unique(rec.carried + items.map(\.title))
        MacJournal.save(rec)
        if var b = load(.evening, Day.key(day)) { b.carried = true; save(b) }
        return items.map(\.title)
    }

    // MARK: Classes

    /// The day's classes, from the calendar and the WhatsApp class channel (read by Claude once a day).
    static func classesText(on day: Date, planner: Planner, fresh: Bool = false) async -> String {
        var lines: [String] = []
        let evs = await planner.events(on: day).filter(planner.isClass)
        if let t = School.load() { lines += School.slots(t, on: day).map { "- " + School.slotLine($0.course, $0.slot) + (School.skipping(t, $0.course.code, on: day) ? " (timetable; NOT GOING, time is free)" : " (timetable)") } }
        lines += evs.map { "- \(Day.hhmm($0.start))–\(Day.hhmm($0.end)) \($0.title)\($0.location.map { ", \($0)" } ?? "") (calendar)" }
        let r = await whatsappClasses(on: day, planner: planner, fresh: fresh)
        if let items = r.items {
            lines += items.map { c in "- " + [c.start.map { "\($0)\(c.end.map { "–\($0)" } ?? "")" }, c.title, c.room, c.note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") + " (WhatsApp \(r.chat ?? ""))" }
        }
        let notices = classCache(day)?.notices ?? []
        let noticeText = notices.isEmpty ? "" : "\nFrom the class chat and course groups:\n" + notices.map { "- \($0)" }.joined(separator: "\n")
        if lines.isEmpty { return "No classes found for \(Day.dayLabel(day))." + noticeText + (r.problem.map { " \($0)" } ?? "") }
        return "Classes \(Day.dayLabel(day)) (the WhatsApp lines are the latest word and override the timetable):\n" + lines.joined(separator: "\n") + noticeText + (r.problem.map { "\n(\($0))" } ?? "")
    }

    struct ClassCache: Codable { var chat: String; var items: [Channels.ClassItem]; var summary: String; var made: Date; var notices: [String]? }

    static func classCache(_ day: Date) -> ClassCache? { JSONFiles.load(ClassCache.self, from: folder.appendingPathComponent("classes-\(Day.key(day)).json")) }

    static func whatsappClasses(on day: Date, planner: Planner, fresh: Bool = false) async -> (items: [Channels.ClassItem]?, chat: String?, problem: String?) {
        guard Channels.whatsappChats(limit: 1) != nil else { return (nil, nil, "WhatsApp can't be read yet: Plain needs Full Disk Access.") }
        guard let chat = Channels.classChannel(chosen: planner.classChannel) else {
            return (nil, nil, "I couldn't tell which WhatsApp chat is your class channel. Tell me its name.")
        }
        let cacheURL = folder.appendingPathComponent("classes-\(Day.key(day)).json")
        // A reading stays good until something new is posted in the class channel or a course group (or 3 hours).
        if !fresh, let c = JSONFiles.load(ClassCache.self, from: cacheURL), c.chat == chat, Date().timeIntervalSince(c.made) < 3 * 3600,
           Channels.latest([chat] + Channels.courseGroups()) <= c.made { return (c.items, chat, nil) }
        do {
            let r = try await Channels.classes(on: day, chat: chat, model: "sonnet")
            JSONFiles.save(ClassCache(chat: chat, items: r.items, summary: r.summary, made: Date(), notices: r.notices), to: cacheURL)
            return (r.items, chat, nil)
        } catch { return (nil, chat, "\(error)") }
    }

    // MARK: Building

    /// Makes and saves a brief. The morning one waits for the owner's wake-up: before it, it's still last
    /// night, so nil comes back and nothing is saved.
    @discardableResult
    static func build(_ kind: Kind, planner: Planner, now: Date = Date(), post: Bool) async -> Brief? {
        if kind == .morning, Day.beforeWake(now) { return nil }
        let b = kind == .morning ? await morning(planner, now: now) : await evening(planner, now: now)
        save(b)
        await MainActor.run {
            planner.brief = b
            guard post else { return }
            let first = b.lead
            planner.say(first + (kind == .evening && !b.carry.isEmpty ? " \(b.carry.count) thing\(b.carry.count == 1 ? "" : "s") can carry to tomorrow." : ""),
                        steps: ["Made the \(kind.title.lowercased())"])
            planner.notify(id: "brief-\(kind.rawValue)", title: kind.title, body: first, action: "plain://brief")
            if AppUsage.secondsIdle() > 300 { planner.remoteNotify(b.text) }
        }
        return b
    }

    static func morning(_ p: Planner, now: Date) async -> Brief {
        let today = Day.ownerDay(now)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        var sections: [Section] = []

        // Where you left off.
        let segs = await MainActor.run { p.app?.appUsage.allSegments(now: now) ?? [] }
        let sessions = await MainActor.run { p.app?.store.sessions ?? [] }
        let claude = ClaudeSessions.recent(since: yesterday.addingTimeInterval(12 * 3600))
        let last = MacJournal.load(Day.key(yesterday)).map { r -> DayRecord in var x = r; x = MacJournal.build(day: yesterday, segments: segs, sessions: sessions, plan: p.store.load(Day.key(yesterday)), claude: claude, now: today); x.note = r.note; x.carried = r.carried; return x }
            ?? MacJournal.build(day: yesterday, segments: segs, sessions: sessions, plan: p.store.load(Day.key(yesterday)), claude: claude, now: today)
        MacJournal.save(last)
        var left: [Line] = []
        if let t = last.lastActive {
            left.append(Line(text: "You stopped at \(Day.time.string(from: t))" + (last.leftOff.isEmpty ? "" : " in \(last.leftOff.prefix(3).joined(separator: ", "))"), source: "Mac"))
        }
        for s in claude.filter({ $0.updated >= yesterday.addingTimeInterval(16 * 3600) }).prefix(3) {
            left.append(Line(text: "\(s.title) (\(s.project))", detail: s.isWorking(now: now) ? "still working" : "last: \(ClaudeSessions.clean(s.lastPrompt, 90))", source: "Claude Code"))
        }
        let carried = carried(for: today)
        if !carried.isEmpty { left.append(Line(text: "Carried from yesterday: " + carried.map(\.title).joined(separator: ", "), source: "Plan")) }
        else if !last.slipped.isEmpty { left.append(Line(text: "Slipped yesterday: " + last.slipped.prefix(3).joined(separator: ", "), source: "Plan", warn: true)) }
        if let missed = Planner.missedNote(now: now) { left.append(Line(text: missed, source: "Plan", warn: true)) }
        sections.append(Section(title: "Where you left off", symbol: "arrow.uturn.backward", lines: left))

        // Yesterday, from the night's note (what was planned, what really happened).
        var ylines: [Line] = []
        if !last.done.isEmpty { ylines.append(Line(text: "Done: " + last.done.prefix(4).joined(separator: ", ") + (last.done.count > 4 ? " and \(last.done.count - 4) more" : ""), source: "Plan")) }
        if last.focusMinutes > 0 { ylines.append(Line(text: "\(Day.duration(last.focusMinutes)) of focused time", source: "Timer")) }
        if let note = DailyNotes.read(Day.key(yesterday)) {
            let body = note.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                .map { $0.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "-• ")) }
            ylines += body.prefix(3).map { Line(text: $0, source: "Note") }
        }
        if !ylines.isEmpty { sections.append(Section(title: "Yesterday", symbol: "clock.arrow.circlepath", lines: ylines)) }

        // While you were away: what came in since you stopped.
        let away = last.lastActive ?? yesterday.addingTimeInterval(22 * 3600)
        var over: [Line] = []
        let newMail = await MainActor.run { p.mail.filter { $0.received >= away && $0.shareable } }
        if !newMail.isEmpty { over.append(Line(text: "\(newMail.count) new email\(newMail.count == 1 ? "" : "s")", detail: newMail.prefix(3).map(\.from).joined(separator: ", "), source: "Mail")) }
        if let chat = Channels.classChannel(chosen: await MainActor.run { p.classChannel }), let msgs = Channels.whatsapp(chat: chat, since: away), !msgs.isEmpty {
            over.append(Line(text: "\(msgs.count) message\(msgs.count == 1 ? "" : "s") in \(chat)", detail: msgs.suffix(2).map { "\($0.from): \(ClaudeSessions.clean($0.text, 90))" }.joined(separator: " · "), source: "WhatsApp"))
        }
        let wrenSaid = await MainActor.run { p.messages.filter { $0.role == .wren && $0.at >= away && $0.via == nil } }
        if let w = wrenSaid.last { over.append(Line(text: "Wren: " + ClaudeSessions.clean(w.text, 120), source: "Wren")) }
        if !over.isEmpty { sections.insert(Section(title: "While you were away", symbol: "moon.zzz", lines: over), at: 0) }

        // Today.
        let blocks = await MainActor.run { p.merged(p.store.load(Day.key(today)) ?? DayPlan(day: Day.key(today)), [] ) }
        let evs = await p.events(on: today)
        var todayLines: [Line] = []
        let mine = blocks.filter { !$0.isFixed && $0.kind != .rest && $0.end > now }
        if mine.isEmpty { todayLines.append(Line(text: "Nothing planned yet", detail: "I can plan it from your calendar and to-dos", source: "Plan")) }
        else {
            todayLines.append(Line(text: "\(mine.count) blocks, starting with \(mine[0].title) at \(Day.time.string(from: mine[0].start))", source: "Plan"))
            let deep = mine.filter(\.isFocusable).reduce(0) { $0 + $1.minutes }
            if deep > 0 { todayLines.append(Line(text: "\(Day.duration(deep)) of focused work planned", source: "Plan")) }
        }
        for e in evs.filter({ !p.isClass($0) && $0.end > now }).prefix(4) {
            todayLines.append(Line(text: "\(Day.time.string(from: e.start)) \(e.title)", detail: e.location, source: "Calendar"))
        }
        sections.append(Section(title: "Today", symbol: "sun.max", lines: todayLines))

        // Classes.
        var classLines = evs.filter(p.isClass).map { Line(text: "\(Day.time.string(from: $0.start)) \($0.title)", detail: $0.location, source: "Calendar") }
        let chatItems = (await whatsappClasses(on: today, planner: p)).items ?? []
        if let t = School.load() {
            // The timetable, unless the class chat already says something about that course today.
            for (c, s) in School.slots(t, on: today) where !chatItems.contains(where: { School.names($0.title, c.code) }) && !School.skipping(t, c.code, on: today) {
                classLines.append(Line(text: "\(s.start) \(c.code) \(c.title)", detail: [s.room, s.online == true ? "online" : nil].compactMap { $0 }.joined(separator: " · ").nilIfEmpty, source: "Timetable"))
            }
        }
        let wa = await whatsappClasses(on: today, planner: p)
        classLines += (wa.items ?? []).map { c in
            Line(text: [c.start, c.title].compactMap { $0 }.joined(separator: " "), detail: [c.room, c.note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ").nilIfEmpty,
                 source: "WhatsApp", warn: c.note?.lowercased().contains("cancel") == true)
        }
        if classLines.isEmpty, let why = wa.problem { classLines.append(Line(text: "No classes found", detail: why, source: "WhatsApp")) }
        if !classLines.isEmpty { sections.append(Section(title: "Classes", symbol: "graduationcap", lines: classLines)) }

        // Mail and Teams.
        let (mail, accounts) = await MainActor.run { (p.agentMail.filter { $0.kind == .reply }, p.mailAccounts) }
        var inbox = mail.prefix(3).map { Line(text: "\($0.from): \($0.subject)", detail: $0.why.nilIfEmpty, source: "Mail", warn: $0.urgent) }
        let todoMail = await MainActor.run { p.agentMail.filter { $0.kind == .todo && $0.urgent } }
        inbox += todoMail.prefix(2).map { Line(text: $0.todo ?? $0.subject, detail: "from \($0.from)", source: "Mail", warn: true) }
        let teams = Channels.teams(since: now.addingTimeInterval(-14 * 3600), accounts: accounts)
        inbox += teams.notes.prefix(4).map { Line(text: "\($0.from): \(ClaudeSessions.clean($0.text, 120))", source: "Teams") }
        if !inbox.isEmpty { sections.append(Section(title: "Mail and Teams", symbol: "tray", lines: inbox)) }

        // Habits.
        let habits = Goals.habitLines(on: today, planner: p)
        if !habits.isEmpty { sections.append(Section(title: "Habits", symbol: "flame", lines: habits)) }

        // School: exams, today's classes from the timetable, and what to study.
        if let t = School.load() {
            var sl: [Line] = []
            if let left = School.daysToExams(t, from: today), left >= 0 { sl.append(Line(text: "Exams in \(left) days", detail: t.examsApprox ? "from about \(t.examsFrom)" : "from \(t.examsFrom)", source: "School", warn: left <= 14)) }
            let f = School.focus(t, on: today, history: School.history(t, before: today, store: p.store, now: now))
            sl += f.picks.map { Line(text: "\($0.code): \($0.minutes) min", detail: $0.how, source: "Study") }
            if !sl.isEmpty { sections.append(Section(title: "Study", symbol: "book", lines: sl)) }
        }

        // News, only when asked for in Settings.
        if UserDefaults.standard.bool(forKey: "briefNews") {
            let news = await News.top(4)
            if !news.isEmpty { sections.append(Section(title: "News", symbol: "newspaper", lines: news)) }
        }

        let name = await MainActor.run { p.identity.userName.split(separator: " ").first.map(String.init) ?? "" }
        var lead = "Morning\(name.isEmpty ? "" : ", \(name)")."
        if mine.isEmpty { lead += " Nothing's planned yet." } else { lead += " First up: \(mine[0].title) at \(Day.time.string(from: mine[0].start))." }
        if !mail.isEmpty { lead += " \(mail.count) email\(mail.count == 1 ? "" : "s") waiting on you." }
        if !classLines.isEmpty { lead += " \(classLines.count) class\(classLines.count == 1 ? "" : "es") today." }
        return Brief(kind: .morning, day: Day.key(today), made: now, lead: lead, sections: sections)
    }

    static func evening(_ p: Planner, now: Date) async -> Brief {
        // After midnight but before wake-up it's still the evening of the day before.
        let today = Day.ownerDay(now)
        // Today's ticks first, so done things aren't offered as left over.
        await p.syncTicks(now: now)
        let open = await p.loadTodos().map { Set($0.map(\.id)) }
        let rec = await p.journalToday(now: now)
        let plan = p.store.load(Day.key(today))
        var sections: [Section] = []
        sections.append(Section(title: "Done", symbol: "checkmark.circle", lines:
            (rec.done.isEmpty ? [Line(text: "Nothing ticked off today", source: "Plan")] : rec.done.prefix(8).map { Line(text: $0, source: "Plan") })
            + (rec.focusMinutes > 0 ? [Line(text: "\(Day.duration(rec.focusMinutes)) of focused time", detail: rec.focus.prefix(3).joined(separator: ", "), source: "Timer")] : [])))
        // Only to-dos still open in Things carry over (when Things can be read).
        let carry = unfinished(p.store.load(Day.key(today)) ?? plan, now: now).filter { c in
            guard let id = c.thingsID, let open else { return true }
            return open.contains(id)
        }
        if !carry.isEmpty {
            sections.append(Section(title: "Didn't get done", symbol: "arrow.turn.down.right", lines: carry.map { Line(text: $0.title, source: "Plan", thingsID: $0.thingsID, warn: true) }))
        }
        var time: [Line] = []
        if let a = rec.firstActive, let b = rec.lastActive { time.append(Line(text: "On the Mac \(Day.time.string(from: a))–\(Day.time.string(from: b)), \(Day.duration(rec.activeMinutes))", source: "Mac")) }
        time += rec.apps.prefix(4).map { Line(text: "\($0.name)", detail: Day.duration($0.minutes), source: "Mac") }
        if !time.isEmpty { sections.append(Section(title: "Where the time went", symbol: "clock", lines: time)) }
        if !rec.claude.isEmpty {
            sections.append(Section(title: "Claude Code", symbol: "terminal", lines: rec.claude.prefix(4).map { Line(text: "\($0.title) (\($0.project))", detail: ClaudeSessions.clean($0.lastReply.isEmpty ? $0.lastPrompt : $0.lastReply, 110), source: "Claude Code") }))
        }
        let tomorrow = Day.tomorrow(after: today)
        let tEvents = await p.events(on: tomorrow).filter { !$0.madeByPlain }
        let tPlan = p.store.load(Day.key(tomorrow))
        var next: [Line] = []
        if tPlan?.isApproved == true { next.append(Line(text: "Tomorrow is planned", detail: tPlan?.blocks.first(where: { !$0.isFixed && $0.kind != .rest }).map { "starts with \($0.title) at \(Day.time.string(from: $0.start))" }, source: "Plan")) }
        else { next.append(Line(text: "Tomorrow isn't planned yet", detail: "plan it now, or I'll draft it at the check-in", source: "Plan")) }
        next += tEvents.prefix(4).map { Line(text: "\(Day.time.string(from: $0.start)) \($0.title)", detail: $0.location, source: "Calendar") }
        let profile = await MainActor.run { p.profile }
        if !profile.windDown.isEmpty { next.append(Line(text: "Wind down at \(Day.time.string(from: Day.at(today, profile.bed)?.addingTimeInterval(Double(-profile.windDownMinutes * 60)) ?? now)), bed by \(profile.bed), up at \(profile.wake)", source: "Sleep")) }
        sections.append(Section(title: "Tomorrow", symbol: "moon.stars", lines: next))
        let done = rec.done.count
        var lead = done == 0 ? "Nothing got ticked off today." : "\(done) thing\(done == 1 ? "" : "s") done today"
        if rec.focusMinutes > 0 { lead += ", \(Day.duration(rec.focusMinutes)) focused" }
        lead += "."
        if !carry.isEmpty { lead += " \(carry.count) left over." }
        var b = Brief(kind: .evening, day: Day.key(today), made: now, lead: lead, sections: sections, carry: carry)
        b.carried = carried(for: tomorrow).contains { c in carry.contains(c) }
        var r = rec; r.note = lead; MacJournal.save(r)
        return b
    }

    // MARK: When

    /// Morning brief once you sit down after waking; evening brief when the wind-down nears (or at the
    /// time set). The journal for today stays fresh in between.
    static func tick(_ p: Planner, now: Date) {
        let d = UserDefaults.standard
        let key = Day.key(now)
        let evening = Day.ownerDay(now), eveningKey = Day.key(evening)
        if now.timeIntervalSince(lastJournal) > 15 * 60 { lastJournal = now; Task { _ = await p.journalToday(now: now) } }
        if p.settings.morningBrief, d.string(forKey: "briefMorning") != key, !Day.beforeWake(now), let wake = Day.at(now, p.dayStart), now >= wake,
           Calendar.current.component(.hour, from: now) < 14, AppUsage.secondsIdle() < 120 || now.timeIntervalSince(wake) > 45 * 60 {
            d.set(key, forKey: "briefMorning")
            Task { await build(.morning, planner: p, now: now, post: true) }
        }
        // Open the morning brief on screen the first time they're at the Mac after it's made.
        if p.settings.morningBrief, d.string(forKey: "briefMorning") == key, d.string(forKey: "briefShown") != key,
           Calendar.current.component(.hour, from: now) < 14, AppUsage.secondsIdle() < 60, load(.morning, key) != nil {
            d.set(key, forKey: "briefShown")
            DispatchQueue.main.async { NSWorkspace.shared.open(URL(string: "plain://brief")!) }
        }
        if d.bool(forKey: "eveningBriefOff") == false, d.string(forKey: "briefEvening") != eveningKey, let at = eveningTime(p, on: evening), now >= at {
            d.set(eveningKey, forKey: "briefEvening")
            Task { await build(.evening, planner: p, now: now, post: true) }
        }
    }
    private static var lastJournal = Date.distantPast

    /// Half an hour before the wind-down starts, or the time picked in Settings.
    static func eveningTime(_ p: Planner, on now: Date) -> Date? {
        if let t = UserDefaults.standard.string(forKey: "eveningBriefTime"), !t.isEmpty { return Day.at(now, t) }
        let bed = Day.at(now, p.dayEnd) ?? Day.at(now, 22)
        let wind = p.profile.windDown.isEmpty ? 0 : p.profile.windDownMinutes
        return bed.addingTimeInterval(Double(-(wind + 30) * 60))
    }
}

/// A few headlines from public feeds (no account): BBC World and BBC Technology.
enum News {
    static let feeds = [("BBC", "https://feeds.bbci.co.uk/news/world/rss.xml"), ("BBC Tech", "https://feeds.bbci.co.uk/news/technology/rss.xml")]

    static func top(_ n: Int) async -> [Briefs.Line] {
        var out: [Briefs.Line] = []
        for (name, url) in feeds {
            guard let u = URL(string: url), let (data, _) = try? await URLSession.shared.data(from: u) else { continue }
            out += parse(data).prefix(n / feeds.count + 1).map { Briefs.Line(text: $0.title, detail: $0.summary, source: name, url: $0.link) }
        }
        return Array(out.prefix(n))
    }

    struct Item { var title: String; var summary: String?; var link: String? }

    /// RSS items: title, description and link.
    static func parse(_ data: Data) -> [Item] {
        final class P: NSObject, XMLParserDelegate {
            var items: [Item] = []
            var cur: [String: String]?
            var text = ""
            func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
                if e == "item" { cur = [:] }
                text = ""
            }
            func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
            func parser(_ p: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }
            func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
                if e == "item", let c = cur {
                    if let t = c["title"], !t.isEmpty { items.append(Item(title: t, summary: c["description"], link: c["link"])) }
                    cur = nil
                } else if cur != nil, ["title", "description", "link"].contains(e) {
                    cur?[e] = text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        let d = P()
        let x = XMLParser(data: data)
        x.delegate = d
        x.parse()
        return d.items
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
