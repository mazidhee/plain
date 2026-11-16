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
        print("Planner snapshots written to \(dir.path)")
    }
}
