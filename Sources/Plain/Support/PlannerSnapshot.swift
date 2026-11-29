import SwiftUI

/// `Plain --planner-snapshot <dir>`: the planner window in its main states, with made-up data.
enum PlannerSnapshot {
    static func run(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let model = AppModel.shared
        let planner = Planner.shared
        planner.app = model
        let day = Day.date("2026-11-16")!
        func at(_ s: String) -> Date { Day.at(day, s)! }

        let todos = [
            PlannerTodo(id: "mix", title: "Integrating Mixpanel into Metabase", context: "Metabase", area: "Work", deadline: Day.date("2026-11-09"), tags: ["Important"]),
            PlannerTodo(id: "pkg", title: "Package application for staging", context: "Bank reconciliation", area: "Work", deadline: Day.date("2026-11-09"), tags: ["Important"]),
            PlannerTodo(id: "flag", title: "Automatic flag of data patterns", context: "Metabase", area: "Work"),
            PlannerTodo(id: "pull", title: "Pull event from Mixpanel", context: "Work", area: "Work", tags: ["Important"]),
            PlannerTodo(id: "risk", title: "Prepare for risk AC", context: "Work", area: "Work"),
            PlannerTodo(id: "ver", title: "Reply to Veronica re risk AVP", context: "Work", area: "Work"),
            PlannerTodo(id: "fey", title: "Internal reporting for Feyikemi", context: "Metabase", area: "Work"),
            PlannerTodo(id: "raft", title: "Lesson: Raft log replication", context: "Distributed systems", tags: ["tide"]),
            PlannerTodo(id: "sql", title: "Practice: SQL window functions", context: "Data engineering", tags: ["tide"]),
        ]
        let events = [
            CalendarEvent(id: "ds", title: "Distributed Systems", start: at("09:00"), end: at("11:00"), location: "LT2", busy: true, source: .outlook, tags: ["Class"]),
            CalendarEvent(id: "kenny", title: "Sync with Kenny", start: at("11:15"), end: at("11:45"), location: "Teams", busy: true, source: .outlook),
            CalendarEvent(id: "recon", title: "Bank reconciliation dashboard", start: at("11:00"), end: at("11:30"), location: "Teams", busy: true, source: .outlook),
            CalendarEvent(id: "dm", title: "Data Mining", start: at("14:00"), end: at("16:00"), location: "Lab 3", busy: true, source: .outlook, tags: ["Class"]),
            CalendarEvent(id: "riskac", title: "Risk AC", start: at("16:15"), end: at("17:00"), location: "Teams", busy: true, source: .outlook),
        ]
        func b(_ k: BlockKind, _ t: String, _ a: String, _ e: String, note: String? = nil, items: [BlockItem]? = nil, busy: Bool? = nil) -> PlanBlock {
            var x = PlanBlock(kind: k, title: t, start: at(a), end: at(e), note: note, busy: busy ?? k.busyByDefault, state: .kept)
            x.items = items
            return x
        }
        var plan = DayPlan(day: "2026-11-16")
        plan.blocks = [
            b(.work, "Work", "07:45", "08:50", note: "Work block", items: [BlockItem(thingsID: "mix", title: "Integrating Mixpanel into Metabase", minutes: 50), BlockItem(thingsID: "pull", title: "Pull event from Mixpanel", minutes: 15)]),
            b(.rest, "Break", "11:00", "11:15"),
            b(.focus, "Package application for staging", "11:50", "12:40", note: "Bank reconciliation"),
            b(.rest, "Lunch", "12:40", "13:25"),
            b(.todo, "Prepare for risk AC", "13:25", "13:55", note: "Before the 4:15 meeting", busy: false),
            b(.rest, "Break", "16:00", "16:15"),
            b(.todo, "Reply to Veronica, update Martins and Tolu", "17:00", "17:30", note: "Admin", busy: false),
            b(.rest, "Dinner and a walk", "17:30", "18:45"),
            b(.study, "Study", "19:00", "20:30", note: "Study block", items: [BlockItem(thingsID: "raft", title: "Lesson: Raft log replication", minutes: 50), BlockItem(thingsID: "sql", title: "Practice: SQL window functions", minutes: 30)]),
            b(.personal, "Read: Things Fall Apart", "21:00", "21:50", note: "Routine", busy: false),
        ]
        plan.approvedAt = Date()
        let msgs = [
            WrenMessage(role: .me, text: "Here's my timetable\nMON 9-11 CSC412 Distributed Systems LT2\nMON 2-4 CSC431 Data Mining Lab 3\nTUE 10-12 CSC405 Software Architecture LT1"),
            WrenMessage(role: .wren, text: "Three weekly classes. I'll add them as busy, so Teams shows you in class. They repeat until 11 December.",
                        steps: ["Read your timetable"], timetable: [
                            TimetableClass(weekday: 2, start: "09:00", end: "11:00", title: "Distributed Systems", room: "LT2"),
                            TimetableClass(weekday: 2, start: "14:00", end: "16:00", title: "Data Mining", room: "Lab 3"),
                            TimetableClass(weekday: 3, start: "10:00", end: "12:00", title: "Software Architecture", room: "LT1"),
                        ]),
            WrenMessage(role: .me, text: "I want to read a novel most evenings, about 50 minutes"),
            WrenMessage(role: .wren, text: "Added. I'll find 50 quiet minutes each evening, after study.", steps: ["Added Read: Things Fall Apart to your routines"]),
            WrenMessage(role: .me, text: "follow up with Veronica about the risk AVP deck, ask if Thursday works"),
            { var m = WrenMessage(role: .wren, text: "Drafted. Change anything, then send.")
              m.email = EmailDraft(to: ["veronica@example.com"], toNames: ["Veronica Obi <veronica@example.com>"], subject: "Risk AVP deck",
                                   body: "Hi Veronica,\n\nFollowing up on the risk AVP deck. Would Thursday work to go through it together? Happy to send it over beforehand.\n\nThanks,\nDivine")
              return m }(),
            WrenMessage(role: .wren, text: "I couldn't reach Claude: Claude's answer didn't parse: DecodingError.typeMismatch"),
            WrenMessage(role: .me, text: "tidy my downloads"),
            { var m = WrenMessage(role: .wren, text: "Your Downloads has 61 loose files. I'd sort them into five folders and leave this week's files where they are.")
              m.tidy = TidyPlan(folder: "/Users/you/Downloads", summary: "", moves:
                (1...14).map { .init(file: "Invoice-\($0).pdf", to: "Invoices") } + (1...22).map { .init(file: "Screenshot \($0).png", to: "Screenshots") }
                + (1...9).map { .init(file: "Setup-\($0).dmg", to: "Installers") } + (1...11).map { .init(file: "Lecture \($0).pdf", to: "Course notes/Distributed systems") }
                + (1...5).map { .init(file: "Statement-\($0).pdf", to: "Bank statements") })
              return m }(),
        ]
        planner.routines = [Routine(title: "Read: Things Fall Apart", minutes: 50, when: .evening)]
        planner.preview(plan: plan, events: events, todos: todos, messages: msgs, day: day)
        planner.identity.userName = "Divine"
        planner.lastMailCheck = at("10:20")
        func mail(_ id: String, _ from: String, _ subject: String, _ at: String, _ kind: MailItem.Kind, urgent: Bool = false, why: String = "", todo: String? = nil, minutes: Int? = nil, draft: String? = nil, things: String? = nil, snippet: String = "") -> MailItem {
            MailItem(id: id, rowID: 1, messageID: id, from: from, address: "", subject: subject, received: Day.at(day, at)!, snippet: snippet, kind: kind,
                     urgent: urgent, why: why, todo: todo, minutes: minutes, draft: draft, thingsID: things)
        }
        planner.mail = [
            mail("m1", "Kenny Ade", "Staging build for bank reconciliation", "09:42", .reply, urgent: true, why: "Kenny needs the staging build by Thursday and asks if anything is blocking it.",
                 draft: "Hi Kenny,\n\nNothing blocking. I'm packaging it today and it'll be on staging by Wednesday evening, so you'll have a day to test before Thursday.\n\nDivine",
                 snippet: "Hi Divine, can you get the staging build for bank reconciliation out by Thursday? Ops want to test end of week. Anything blocking?"),
            mail("m2", "Feyikemi Bello", "Internal reporting numbers", "08:15", .reply, why: "Asks which date range the internal reporting should cover.",
                 draft: "Hi Feyikemi,\n\nLet's use the last full quarter, July to September, and I'll add October as a comparison.\n\nDivine"),
            mail("m3", "Leke Martins", "Mixpanel → Metabase", "Yesterday".isEmpty ? "07:00" : "07:30", .todo, todo: "Share the Mixpanel export schema with Leke", minutes: 20, things: "t1"),
            mail("m4", "Tolu Ade", "Risk AC agenda", "07:05", .todo, urgent: true, todo: "Add the deposit numbers to the risk AC agenda", minutes: 15),
            mail("m5", "Martins Eze", "Offsite moved", "06:50", .fyi, why: "The team offsite moved to 4 December."),
        ]

        let dashboard = DashboardData(model: model)
        func shot(_ name: String, _ page: PlannerPage = .day) {
            Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: page).frame(width: 1380, height: 880), to: dir.appendingPathComponent("\(name).png"))
        }
        shot("planner-day")
        Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .mail).frame(width: 1080, height: 760), to: dir.appendingPathComponent("planner-narrow.png"))

        // The check-in: a question, then the draft.
        let qs = planner.questions(for: day, events: events, todos: todos)
        var c = CheckIn(target: day, phase: .asking, questions: qs)
        for q in qs { c.picks[q.key] = planner.defaultPicks(q) }
        c.picks[.classes] = ["ds"]
        c.windows = [.init(kind: .work, start: "07:30", end: "08:50"), .init(kind: .work, start: "11:50", end: "13:00"),
                     .init(kind: .work, start: "16:00", end: "18:00"), .init(kind: .study, start: "19:00", end: "20:30")]
        planner.checkIn = c
        shot("planner-question")
        c.step = qs.firstIndex { $0.key == .blocks } ?? 1
        planner.checkIn = c
        shot("planner-blocks")

        var review = DayReview(day: "2026-11-15")
        review.plannedFocus = 250; review.actualFocus = 205; review.studyMinutes = 70
        review.done = ["Write on rehab", "Find Veronica a time next week", "Review 24 flashcards"]
        review.slipped = [b(.focus, "Local MLX Gemma 4", "20:40", "21:40")]
        review.topApps = [("Ghostty", 142), ("Microsoft Teams", 96), ("Tide", 70), ("Safari", 41)]
        planner.checkIn = CheckIn(target: day, phase: .review, questions: qs, review: review)
        shot("planner-review")

        var draft = plan
        draft.approvedAt = nil
        let skipped = planner.fixedBlock(events[2])
        var removed = skipped; removed.state = .removed
        var instead = b(.focus, "Automatic flag of data patterns", "14:15", "15:30", note: "In place of Data Mining")
        instead.replaces = removed.id
        draft.blocks = (draft.blocks.map { var x = $0; x.state = .draft; return x } + events.filter { $0.id != "dm" }.map(planner.fixedBlock) + [removed, instead]).sorted { $0.start < $1.start }
        draft.reasoning = "Your two overdue tasks go first, before class, when you're freshest. Prep for risk AC sits just before the meeting. Study comes after dinner, as it has the last two weeks."
        draft.learned = ["Metabase tasks take you about 1.4× the first estimate."]
        c.phase = .ready
        c.draft = draft
        planner.checkIn = c
        shot("planner-draft")

        planner.checkIn = nil
        var prof = WrenProfile()
        prof.wake = "07:00"; prof.bed = "23:30"
        prof.morning = [.init(title: "Pray", minutes: 10), .init(title: "Shower", minutes: 15), .init(title: "Stretch", minutes: 10)]
        prof.windDown = [.init(title: "Phone away", minutes: 5), .init(title: "Read", minutes: 30)]
        prof.pantry = ["Rice", "Eggs", "Bread", "Plantain", "Oats", "Bananas", "Chicken", "Tomatoes", "Pasta"]
        prof.dishes = [.init(name: "Jollof rice and chicken", minutes: 45, notes: nil), .init(name: "Fried plantain and eggs", minutes: 20, notes: nil)]
        prof.cookingSkill = "Beginner, simple one-pot meals"
        prof.eatingGoal = "Eat more to gain weight. I tend to skip lunch."
        prof.snacks = 2; prof.maxGapHours = 3.5
        prof.training = .init(kind: "Gym, strength", minutes: 60, days: [2, 4, 6], when: .evening)
        planner.profile = prof
        for t in SettingsTab.allCases {
            ConnectionsPage.startTab = t
            shot("planner-settings-\(t.rawValue)", .connections)
        }
        var scout = Bot(name: "Scout", label: "Research", job: "Research anything I ask on the web and write it up as a short brief with sources in my Plain Bots folder.", color: 0x6FA8DC, symbol: "magnifyingglass")
        scout.rules = [.init(text: "Run ls…", effect: .allow, tool: "Bash", prefix: "ls"), .init(text: "Ask before anything touching Documents", effect: .ask)]
        let penny = Bot(name: "Penny", label: "Inbox", job: "Keep on top of my email.", color: 0xE07A64, symbol: "tray.full")
        let tidy = Bot(name: "Tidy", label: "Files", color: 0x8FBF7A, symbol: "folder")
        func ev(_ k: BotEvent.Kind, _ t: String, _ at: String, tool: String? = nil, detail: String? = nil, request: String? = nil, reason: String? = nil) -> BotEvent {
            var e = BotEvent(kind: k, text: t, at: Day.at(day, at)!, tool: tool, detail: detail, request: request)
            e.reason = reason
            return e
        }
        let thread: [BotEvent] = [
            ev(.user, "Compare Mixpanel's export API with Amplitude's for getting events into Metabase. Short brief, with costs.", "09:12"),
            ev(.tool, "Searched the web: Mixpanel raw export API limits 2026", "09:12", tool: "WebSearch"),
            ev(.tool, "Read developer.mixpanel.com", "09:12", tool: "WebFetch", detail: "https://developer.mixpanel.com/reference/raw-event-export"),
            ev(.tool, "Searched the web: Amplitude export API Metabase", "09:13", tool: "WebSearch"),
            ev(.tool, "Read amplitude.com", "09:13", tool: "WebFetch", detail: "https://amplitude.com/docs/apis/analytics/export"),
            ev(.tool, "Wrote mixpanel-vs-amplitude.md", "09:14", tool: "Write", detail: "/Users/you/Plain Bots/mixpanel-vs-amplitude.md"),
            ev(.text, "The brief is in **Plain Bots/mixpanel-vs-amplitude.md**. Short version: Mixpanel's raw export is simpler (one NDJSON call per day range) and free on your plan; Amplitude's needs a zip per hour and caps at 4 GB. For Metabase I'd pull Mixpanel nightly into Postgres.", "09:14"),
            ev(.result, "Done in 2m 4s", "09:14"),
            ev(.user, "Set that up as a nightly script", "09:20"),
            ev(.tool, "Wrote pull_mixpanel.py", "09:21", tool: "Write", detail: "/Users/you/Plain Bots/pull_mixpanel.py"),
            ev(.approval, "run a command", "09:21", tool: "Bash", detail: "pip install requests psycopg2-binary", request: "r1", reason: "Installs software."),
        ]
        var nightly = BotRoutine(title: "Morning research digest", instruction: "Check for news on the tools I use and write a three-line digest.", schedule: .init(time: "08:00", weekdays: Array(2...6)))
        nightly.runs = [.init(start: at("08:00"), end: at("08:02"), status: .succeeded, summary: "Three updates.")]
        func run(_ b: Bot, _ t: String, _ st: Harness.RunRecord.Status, _ at: String, _ sum: String = "") -> Harness.RunRecord {
            Harness.RunRecord(id: UUID().uuidString, bot: b.id, title: t, start: Day.at(day, at)!, status: st, cost: 0.4, summary: sum)
        }
        var handsBot = Bot(name: "Wren", label: "Voice", color: 0xF2C46D, symbol: "waveform"); handsBot.id = Harness.handsID
        let handsThread: [BotEvent] = [
            ev(.user, "What's taking up the most space on my Mac?", "17:20"),
            ev(.tool, "Ran a command", "17:20", tool: "Bash", detail: "du -sh ~/* | sort -rh | head"),
            ev(.tool, "Started a helper: look inside Library caches", "17:20", tool: "Task"),
            ev(.tool, "Ran a command", "17:21", tool: "Bash", detail: "find ~ -size +1G"),
            ev(.approval, "run a command", "17:21", tool: "Bash", detail: "rm -rf ~/Library/Caches/com.spotify.client", request: "r2", reason: "Deletes files."),
        ]
        Harness.shared.preview(bots: [scout, penny, tidy, handsBot], threads: [scout.id: thread, Harness.handsID: handsThread], routines: [scout.id: [nightly]], runs: [
            run(scout, "Set that up as a nightly script", .needsYou, "09:20", "Wants to install requests and psycopg2."),
            run(penny, "Draft replies to this morning's mail", .running, "09:18"),
            run(scout, "Compare Mixpanel's export API with Amplitude's", .done, "09:12", "The brief is in Plain Bots/mixpanel-vs-amplitude.md."),
            run(tidy, "Routine: Weekly Downloads tidy", .done, "08:30", "Proposed 41 moves into 5 folders."),
            run(penny, "Find the BCG application deadline", .failed, "08:05", "Gmail search needed the Mail app open."),
        ], working: [penny.id, scout.id, Harness.handsID])
        shot("planner-bots", .bots)
        shot("planner-tasks", .tasks)
        let group = Harness.shared.createGroup(name: "Scout, Penny and Tidy", members: [scout.id, penny.id, tidy.id])
        Harness.shared.add(group.id, BotEvent(kind: .user, text: "What should I tackle first tomorrow?"))
        Harness.shared.add(group.id, { var e = BotEvent(kind: .text, text: "Kenny's staging build is due Thursday and nothing else is close. I'd do that first, in the 9 o'clock block."); e.bot = penny.id; return e }())
        Harness.shared.add(group.id, { var e = BotEvent(kind: .text, text: "The Mixpanel brief is ready if you want it for the 11:15 with Kenny. @Tidy, can you file the old exports first?"); e.bot = scout.id; return e }())
        Harness.shared.add(group.id, { var e = BotEvent(kind: .text, text: "Done: 23 old exports moved to Downloads/Mixpanel exports. Nothing deleted."); e.bot = tidy.id; return e }())
        Harness.shared.selected = group.id
        shot("planner-group", .bots)
        Harness.shared.selected = nil
        shot("planner-newbot", .bots)
        var rep = DailyReport(day: "2026-11-16")
        rep.screenMinutes = 452; rep.focusMinutes = 236; rep.plannedFocus = 300; rep.studyMinutes = 70
        rep.first = at("07:48"); rep.last = at("21:10")
        rep.apps = [("Ghostty", 142), ("Microsoft Teams", 96), ("Safari", 61), ("Tide", 70), ("Things", 24), ("Mail", 22), ("Metabase", 19)].map { .init(name: $0.0, minutes: $0.1) }.sorted { $0.minutes > $1.minutes }
        rep.hours = [0,0,0,0,0,0,0,12,48,55,52,30,20,44,58,50,41,10,0,35,42,15,0,0]
        rep.blocks = [
            .init(title: "Integrating Mixpanel into Metabase", kind: "work", start: at("07:45"), planned: 65, done: 60, status: .kept),
            .init(title: "Package application for staging", kind: "focus", start: at("11:50"), planned: 50, done: 50, status: .kept),
            .init(title: "Prepare for risk AC", kind: "todo", start: at("13:25"), planned: 30, done: 14, status: .partly),
            .init(title: "Reply to Veronica, update Martins and Tolu", kind: "todo", start: at("17:00"), planned: 30, done: 0, status: .missed),
            .init(title: "Study", kind: "study", start: at("19:00"), planned: 90, done: 70, status: .kept),
        ]
        rep.thingsDone = ["Integrating Mixpanel into Metabase", "Package application for staging", "Lesson: Raft log replication", "Reply to Feyikemi"]
        rep.sessions = [.init(title: "Mixpanel into Metabase", category: "work", start: at("07:50"), minutes: 55), .init(title: "Package for staging", category: "work", start: at("11:52"), minutes: 48)]
        rep.mailHandled = 3
        rep.botRuns = ["Scout: Compare Mixpanel's export API with Amplitude's", "Tidy: Weekly Downloads tidy"]
        rep.note = "Most of the day went where you meant it to: the two Metabase blocks held, and study ran close to plan. Teams took an hour and a half in small bites through the afternoon, which is where the risk AC prep got squeezed. The 5 pm admin block slipped again; tomorrow I'll put it straight after lunch, when you've cleared it before."
        ReviewPage.preview = rep
        shot("planner-review-day", .review)
        for t in [PTheme.paper, .midnight, .hearth, .almanac, .console, .vibrancy, .nousDark] {
            ThemeStore.shared.theme = t
            shot("planner-theme-\(t.rawValue)", .day)
        }
        ThemeStore.shared.theme = .nous
        ConnectionsPage.startTab = .appearance
        shot("planner-settings-appearance", .connections)
        Snapshot.render(VoicePanelView(voice: VoiceController.shared, harness: Harness.shared).padding(20).background(Color(hex: 0x3a5068)), to: dir.appendingPathComponent("voice-panel.png"))
        ConnectionsPage.startTab = .calendars
        shot("planner-chat", .chat)
        shot("planner-mail", .mail)
        Snapshot.render(VStack(spacing: 12) {
            AgendaCard(model: model, now: at("07:58"))
            AgendaCard(model: model, now: at("12:58"))
        }.padding(16).frame(width: 368).background(Theme.bg), to: dir.appendingPathComponent("menu-agenda.png"))
        Snapshot.render(AgentSettings(planner: planner).frame(width: 720).padding(28).background(P.ink0), to: dir.appendingPathComponent("planner-agent.png"))
        Snapshot.render(YouSection(planner: planner).frame(width: 760).padding(.horizontal, 28).padding(.bottom, 20).background(P.ink0), to: dir.appendingPathComponent("planner-you.png"))
        Snapshot.render(TodoActions(planner: planner, todo: PlannerTodo(json: ["id": "mix", "title": "Integrating Mixpanel into Metabase", "deadline": "2026-11-09",
            "project": ["title": "Metabase"], "notes": "Leke asked for a way to bring Mixpanel into Metabase through the API."])!, day: day) {}, to: dir.appendingPathComponent("planner-todo-actions.png"))
        Snapshot.render(NudgeCard(planner: planner, block: plan.blocks[0]).padding(20).background(Color(hex: 0x3a5068)), to: dir.appendingPathComponent("planner-nudge.png"))
        todaySnapshots(planner: planner, model: model, dashboard: dashboard, dir: dir, todos: todos)
        print("Planner snapshots written to \(dir.path)")
    }

    /// The window's home, today as a ribbon: mid-afternoon with the morning ticked off, then a draft
    /// waiting for a yes, a light theme and a narrow window.
    static func todaySnapshots(planner: Planner, model: AppModel, dashboard: DashboardData, dir: URL, todos: [PlannerTodo]) {
        let today = Calendar.current.startOfDay(for: Date())
        func t(_ s: String) -> Date { Day.at(today, s)! }
        func b(_ k: BlockKind, _ title: String, _ a: String, _ e: String, note: String? = nil, things: String? = nil,
               items: [BlockItem]? = nil, done: Bool? = nil, started: Bool = false) -> PlanBlock {
            var x = PlanBlock(kind: k, title: title, start: t(a), end: t(e), note: note, thingsID: things, busy: k.busyByDefault, state: .kept)
            x.items = items; x.done = done; x.started = started
            return x
        }
        func i(_ id: String, _ title: String, _ m: Int, _ done: Bool? = nil) -> BlockItem { BlockItem(thingsID: id, title: title, minutes: m, done: done) }
        var plan = DayPlan(day: Day.key(today))
        plan.blocks = [
            b(.routine, "Morning routine", "06:00", "06:45", note: "Push-ups, pray, meditate, shower", done: true),
            b(.meal, "Breakfast: oats and bananas", "06:45", "07:05", done: true),
            b(.study, "Assessment centre prep", "07:10", "08:40", items: [i("star", "Draft STAR answers", 45, true), i("case", "Practise a case study", 45, true)], started: true),
            b(.rest, "Break", "08:40", "08:50"),
            b(.work, "Demo prep", "09:00", "10:30", items: [i("vid", "Record the demo video", 50, true), i("tabs", "Check tabs and screens", 20, true), i("eliz", "Message the team on Teams", 10)], started: true),
            b(.todo, "Register course for school", "11:00", "11:20", things: "reg"),
            b(.meal, "Lunch: fried plantain and eggs", "12:00", "12:40", done: true),
            b(.work, "Power BI and Metabase", "13:00", "14:50", note: "Bank reconciliation", items: [i("pbi", "Look into Power BI and Metabase integration", 60, true), i("mix", "Pull events from Mixpanel", 30), i("pkg", "Package application for staging", 20)], started: true),
            b(.rest, "Break", "14:50", "15:00"),
            b(.focus, "Prep the client demo", "15:00", "15:50", things: "dan"),
            b(.meal, "Snack: bread and a banana", "16:00", "16:15"),
            b(.workout, "Run", "17:30", "18:15", note: "Easy 5k"),
            b(.meal, "Dinner: pasta in tomato sauce", "18:30", "19:15"),
            b(.study, "Reading: risk and markets", "19:30", "20:20", items: [i("read", "Read up on Global Risk", 50)]),
            b(.routine, "Wind-down", "21:15", "22:00", note: "Phone away, read, meditate"),
        ]
        plan.approvedAt = t("05:50")
        let events = [CalendarEvent(id: "demo", title: "Demo meeting", start: t("10:30"), end: t("11:00"), location: "Teams", busy: true, source: .mac)]
        planner.preview(plan: plan, events: events, todos: todos, messages: planner.messages, day: today)
        let sessions = [
            CompletedSession(title: "Assessment centre prep", category: .study, start: t("07:12"), end: t("08:38"), minutes: 86, plannedMinutes: 90),
            CompletedSession(title: "Demo prep", category: .work, start: t("09:02"), end: t("10:25"), minutes: 83, plannedMinutes: 90),
            CompletedSession(title: "Power BI and Metabase", category: .work, start: t("13:02"), end: t("13:40"), minutes: 38, plannedMinutes: 50),
        ]
        model.preview(machine: SessionMachine(), now: t("13:42"), tasks: [], sessions: sessions)
        func shot(_ name: String, width: CGFloat = 1380, height: CGFloat = 880) {
            Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .day).frame(width: width, height: height),
                            to: dir.appendingPathComponent("\(name).png"))
        }
        UserDefaults.standard.set("ribbon", forKey: "todayLayout")
        UserDefaults.standard.set(false, forKey: "sidebarCollapsed")
        UserDefaults.standard.set(false, forKey: "wrenCollapsed")
        UserDefaults.standard.set(planner.messages.count, forKey: "wrenSeenMessages")
        shot("today-ribbon")
        // Both sides folded to rails, with something new from Wren.
        UserDefaults.standard.set(true, forKey: "sidebarCollapsed")
        UserDefaults.standard.set(true, forKey: "wrenCollapsed")
        UserDefaults.standard.set(max(0, planner.messages.count - 1), forKey: "wrenSeenMessages")
        shot("today-rails")
        UserDefaults.standard.set(false, forKey: "sidebarCollapsed")
        UserDefaults.standard.set(false, forKey: "wrenCollapsed")
        // A replan from the chat, waiting for a yes.
        var draft = plan
        draft.blocks.removeAll { $0.title == "Prep the client demo" }
        draft.blocks.append(b(.focus, "Prep the client demo", "15:20", "16:10", things: "dan"))
        draft.blocks.append(b(.todo, "Reply to Kenny about staging", "16:15", "16:30", things: "kenny"))
        draft.approvedAt = nil
        draft.didntFit = ["Tax paperwork"]
        planner.previewPending(draft)
        shot("today-draft")
        planner.previewPending(nil)
        // The briefs.
        typealias L = Briefs.Line
        planner.brief = Briefs.Brief(kind: .morning, day: Day.key(today), made: t("06:52"),
            lead: "Morning, Divine. First up: Assessment centre prep at 7:10. 2 emails waiting on you. 2 classes today.",
            sections: [
                Briefs.Section(title: "While you were away", symbol: "moon.zzz", lines: [
                    L(text: "3 new emails", detail: "Leke Ojo, Mistura, Junior Talent EMEA", source: "Mail"),
                    L(text: "14 messages in Economics set 2k27", detail: "Joyous: ECN 459 holds 4pm in R002 · Abidemi: register by Friday", source: "WhatsApp")]),
                Briefs.Section(title: "Yesterday", symbol: "clock.arrow.circlepath", lines: [
                    L(text: "Done: Job application site, Tide drills", source: "Plan"),
                    L(text: "2h 10m of focused time", source: "Timer"),
                    L(text: "Skipped lunch; plantain and eggs at 19:00", source: "Note")]),
                Briefs.Section(title: "Where you left off", symbol: "arrow.uturn.backward", lines: [
                    L(text: "You stopped at 1:21 am in Ghostty, Claude Code, Safari", source: "Mac"),
                    L(text: "Interview teleprompter overlay (hirevue)", detail: "last: make the overlay follow the active screen", source: "Claude Code"),
                    L(text: "Carried from yesterday: Message the team on Teams, Register course for school", source: "Plan")]),
                Briefs.Section(title: "Today", symbol: "sun.max", lines: [
                    L(text: "13 blocks, starting with Assessment centre prep at 7:10", source: "Plan"),
                    L(text: "5h 40m of focused work planned", source: "Plan"),
                    L(text: "10:30 Demo meeting", detail: "Teams", source: "Calendar")]),
                Briefs.Section(title: "Classes", symbol: "graduationcap", lines: [
                    L(text: "09:00 Distributed Systems", detail: "LT2", source: "WhatsApp"),
                    L(text: "14:00 Data Mining", detail: "moved to Lab 3", source: "WhatsApp", warn: true)]),
                Briefs.Section(title: "Mail and Teams", symbol: "tray", lines: [
                    L(text: "Kenny Ade: Staging build for bank reconciliation", detail: "Kenny needs the staging build by Thursday", source: "Mail", warn: true),
                    L(text: "Feyikemi Bello: Internal reporting numbers", detail: "Asks which date range to cover", source: "Mail"),
                    L(text: "Tolu: can we push the sync to 3?", source: "Teams")]),
                Briefs.Section(title: "Habits", symbol: "flame", lines: [
                    L(text: "Push-ups", detail: "10m, morning · 4-day streak", source: "Routine"),
                    L(text: "Run", detail: "30m, evening", source: "Routine")]),
                Briefs.Section(title: "Study", symbol: "book", lines: [
                    L(text: "Exams in 56 days", detail: "from about 2027-01-25", source: "School"),
                    L(text: "ECN 451: 60 min", detail: "timed past questions, marked against the scheme", source: "Study"),
                    L(text: "ECN 453: 45 min", detail: "review today's lecture notes, then write the key points from memory", source: "Study")]),
            ])
        DreamRecord.save(DreamRecord(day: Day.key(today), added: ["Skips lunch on long work days: plan lunch as a fixed block"], dropped: ["Until the BofA assessment on 25 Nov, BofA prep comes first every morning."], made: today))
        Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .brief).frame(width: 1380, height: 2700), to: dir.appendingPathComponent("brief-morning.png"))
        var cb1 = CheckBack(at: t("10:15"), note: "Regular look at the day: is the current block happening?"); cb1.fired = true; cb1.outcome = "Stayed quiet: all on track"
        var cb2 = CheckBack(at: t("12:15"), note: "did they cook the plantain or skip lunch?"); cb2.fired = true; cb2.outcome = "Lunch didn't happen, so I moved it to 13:00 and shortened the 451 block."; cb2.steps = ["Moved lunch to 13:00", "Shortened ECN 451 practice to 40 min"]
        let cb3 = CheckBack(at: t("16:30"), note: "did the ECN 451 practice happen? If not, move 45 min to the evening")
        CheckBacks.save([cb1, cb2, cb3])
        Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .schedule).frame(width: 1380, height: 880), to: dir.appendingPathComponent("schedule.png"))
        CheckBacks.save([])
        Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .school).frame(width: 1380, height: 880), to: dir.appendingPathComponent("school.png"))
        Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .memory).frame(width: 1380, height: 880), to: dir.appendingPathComponent("memory.png"))
        Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .todos).frame(width: 1380, height: 900), to: dir.appendingPathComponent("tasks.png"))
        Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .home).frame(width: 1380, height: 900), to: dir.appendingPathComponent("home.png"))
        planner.newChat()
        Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .chat).frame(width: 1380, height: 880), to: dir.appendingPathComponent("chat-empty.png"))
        planner.brief = Briefs.Brief(kind: .evening, day: Day.key(today), made: t("21:15"),
            lead: "6 things done today, 3h 27m focused. 2 left over.",
            sections: [
                Briefs.Section(title: "Done", symbol: "checkmark.circle", lines: [L(text: "Draft STAR answers", source: "Plan"), L(text: "Record the demo video", source: "Plan"), L(text: "3h 27m of focused time", detail: "Assessment centre prep, Demo prep", source: "Timer")]),
                Briefs.Section(title: "Didn't get done", symbol: "arrow.turn.down.right", lines: [L(text: "Message the team on Teams", source: "Plan", warn: true), L(text: "Register course for school", source: "Plan", warn: true)]),
                Briefs.Section(title: "Where the time went", symbol: "clock", lines: [L(text: "On the Mac 6:40 am – 9:10 pm, 10h 5m", source: "Mac"), L(text: "Xcode", detail: "3h 10m", source: "Mac"), L(text: "Microsoft Teams", detail: "58m", source: "Mac")]),
                Briefs.Section(title: "Tomorrow", symbol: "moon.stars", lines: [L(text: "Tomorrow isn't planned yet", detail: "plan it now, or I'll draft it at the check-in", source: "Plan"), L(text: "Wind down at 9:15 pm, bed by 22:00, up at 05:30", source: "Sleep")]),
            ], carry: [Briefs.CarryItem(title: "Message the team on Teams", thingsID: "msg"), Briefs.CarryItem(title: "Register course for school", thingsID: "reg")])
        Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .brief).frame(width: 1380, height: 880), to: dir.appendingPathComponent("brief-evening.png"))
        ConnectionsPage.startTab = .rhythm
        Snapshot.render(PlannerView(planner: planner, model: model, dashboard: dashboard, startPage: .connections).frame(width: 1380, height: 1100), to: dir.appendingPathComponent("settings-rhythm.png"))
        ConnectionsPage.startTab = .calendars
        ThemeStore.shared.theme = .paper
        shot("today-paper")
        ThemeStore.shared.theme = .ember
        shot("today-narrow", width: 1080, height: 760)
    }
}
