import AVFoundation
import AppKit

let args = CommandLine.arguments

func argument(after flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

// Only these start something; anything else (like --help) prints the flags and exits, so a stray run
// from a terminal never opens the old window or starts its own loops against the owner's real data.
let knownFlags: Set<String> = ["--mcp", "--selftest", "--snapshot", "--planner-snapshot", "--engine", "--serve-tools"]
if args.count > 1, args.dropFirst().first.map({ $0.hasPrefix("-") && !knownFlags.contains($0) && !$0.hasPrefix("-NS") && !$0.hasPrefix("-Apple") }) == true {
    print("""
    Plain: native macOS personal agent and planner.
      (no flags)       launch Plain (window + menu bar)
      --engine         run as the app's engine (started by Plain)
      --selftest       run the self-tests (use PLAIN_DATA_DIR)
      --mcp <bot>      serve Plain's tools over MCP stdio
      --snapshot <dir> render screenshots
      --planner-snapshot <dir>  render the planner's screenshots
      --serve-tools    answer tool calls only, no loops (for tests; use PLAIN_DATA_DIR)
    """)
    exit(args.contains("--help") || args.contains("-h") ? 0 : 2)
}

if let bot = argument(after: "--mcp") {
    // Plain's tools for a bot's Claude Code session, on stdio.
    MCPBridge.serve(bot: bot)
} else if args.contains("--selftest") {
    exit(SelfTest.run() ? 0 : 1)
} else if let dir = argument(after: "--snapshot") {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Snapshot.run(to: URL(fileURLWithPath: dir))
    exit(0)
} else if let dir = argument(after: "--planner-snapshot") {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    PlannerSnapshot.run(to: URL(fileURLWithPath: dir))
    exit(0)
} else if args.contains("--agent-check") {
    // The agent's local senses on real data, read-only: Claude Code sessions, news, keep-awake, the day's
    // journal from app time, the drift rules and the tool list. Saves nothing.
    _ = NSApplication.shared
    let done = DispatchSemaphore(value: 0)
    var ok = true
    func line(_ s: String) { print(s) }
    Task {
        let sessions = ClaudeSessions.recent(since: Date().addingTimeInterval(-24 * 3600))
        line("Claude Code, last 24h: \(sessions.count) session(s)")
        for s in sessions.prefix(5) { line("  · \(s.line) — \(s.isWorking() ? "working now" : "updated " + Day.hhmm(s.updated)) — asked: \(ClaudeSessions.clean(s.lastPrompt, 70))") }
        let news = await News.top(4)
        line("News: \(news.count) headline(s)"); for n in news { line("  · [\(n.source ?? "")] \(n.text)") }
        if news.isEmpty { ok = false }
        let held = KeepAwake.shared.hold(minutes: 1, reason: "agent-check")
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["-g", "assertions"]
        let pipe = Pipe(); p.standardOutput = pipe; try? p.run(); p.waitUntilExit()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let seen = out.contains("Plain: agent-check")
        KeepAwake.shared.release()
        line("Keep-awake: assertion \(held ? "created" : "FAILED"), visible in pmset: \(seen)")
        if !held || !seen { ok = false }
        let usage = AppUsage()
        let rec = MacJournal.build(day: Date(), segments: usage.allSegments(now: Date()), sessions: SessionStore().sessions,
                                   plan: PlanStore().load(Day.key(Date())), claude: sessions)
        line("Journal today: \(rec.line)")
        line("  left off in: \(rec.leftOff.joined(separator: ", "))")
        let y = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        let ry = MacJournal.build(day: y, segments: usage.allSegments(now: Date()), sessions: SessionStore().sessions, plan: PlanStore().load(Day.key(y)), claude: ClaudeSessions.recent(since: Calendar.current.startOfDay(for: y)))
        line("Journal yesterday: \(ry.line)")
        let drift = [("https://www.youtube.com/watch?v=x", "Funny cats compilation"), ("https://www.youtube.com/watch?v=y", "MIT 6.824 Lecture 3: GFS"), ("https://github.com", "")]
        line("Drift rules: " + drift.map { "\($0.0.prefix(28))… → \(DriftGuard.distraction(url: $0.0, title: $0.1) ?? "fine")" }.joined(separator: "; "))
        line("Tools: \(WrenTools.all.count) (\(WrenTools.all.filter { $0.effect == .write }.count) change things); MCP lists \(MCPBridge.tools.count)")
        done.signal()
    }
    done.wait()
    exit(ok ? 0 : 1)
} else if args.contains("--dream") {
    // Dreams about yesterday (or --dream YYYY-MM-DD): writes the daily note and memory changes. Use PLAIN_DATA_DIR on a copy.
    _ = NSApplication.shared
    let planner = Planner.shared
    var finished = false
    Task {
        let d = argument(after: "--dream").flatMap(Day.date) ?? Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!
        let before = planner.memory.lines
        if let a = await Dream.dream(about: d, planner: planner) {
            print("NOTE:\n\(a.note)\n\nADD: \(a.add ?? [])\nDROP: \(a.drop ?? [])")
            print("memory: \(before.count) → \(planner.memory.lines.count) lines")
        } else { print("dream failed") }
        finished = true
    }
    while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    exit(0)
} else if let task = argument(after: "--worked-on") {
    // Signs of work on a task in the last week, read-only.
    let t0 = Date()
    let hits = WorkEvidence.find(task)
    print("keywords: \(WorkEvidence.keywords(task)) · \(WorkEvidence.corpus(days: 7).count) items scanned in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s")
    for h in hits.prefix(12) { print("\(Day.key(h.when)) \(Day.hhmm(h.when)) [\(h.source)] \(ClaudeSessions.clean(h.text, 110))") }
    if hits.isEmpty { print("no signs of work") }
    exit(0)
} else if let path = argument(after: "--capture-read") {
    // How Plain reads one thing sent from the phone (no Wren turn).
    let item = Capture.read(URL(fileURLWithPath: path))
    print("[\(item.kind)] sent \(Day.key(item.sent)) \(Day.hhmm(item.sent))\n\(item.text.prefix(600))")
    exit(0)
} else if args.contains("--capture-check") {
    // Runs Wren on whatever is in the (test) Plain Inbox, then prints the chat. Use with PLAIN_DATA_DIR.
    _ = NSApplication.shared
    let planner = Planner.shared
    planner.app = AppModel.shared
    var finished = false
    Task {
        await planner.refresh()
        await MainActor.run { planner.captureTick() }
        while await MainActor.run(body: { planner.capturing }) { try? await Task.sleep(nanoseconds: 300_000_000) }
        for m in planner.messages.suffix(2) { print("\(m.role == .me ? "YOU" : "WREN") [\(m.via ?? "")]: \(m.text)"); for st in m.steps { print("  step: \(st)") } }
        finished = true
    }
    while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    exit(0)
} else if let name = argument(after: "--wa-find") {
    // Who a name means in WhatsApp (numbers shortened). Read-only.
    for (n, d) in WhatsAppSend.find(name).prefix(5) { print("\(n) +\(d.prefix(4))…\(d.suffix(2))") }
    exit(0)
} else if let out = argument(after: "--menubar-icon") {
    // The menu bar image, drawn large on white and dark, to check it reads.
    let img = BustArt.template
    let big = NSImage(size: NSSize(width: 200, height: 100))
    big.lockFocus()
    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 100, height: 100).fill()
    NSColor(white: 0.15, alpha: 1).setFill(); NSRect(x: 100, y: 0, width: 100, height: 100).fill()
    img.draw(in: NSRect(x: 10, y: 10, width: 80, height: 80))
    let tinted = img.copy() as! NSImage
    tinted.lockFocus(); NSColor.white.set(); NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop); tinted.unlockFocus()
    tinted.draw(in: NSRect(x: 110, y: 10, width: 80, height: 80))
    big.unlockFocus()
    try? NSBitmapImageRep(data: big.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    print("size \(img.size), reps \(img.representations.map { "\($0.pixelsWide)x\($0.pixelsHigh)" })")
    exit(0)
} else if let question = argument(after: "--answer-check") {
    // Wren drafting a Teams reply from your work, on a copy (PLAIN_DATA_DIR). Nothing is sent.
    _ = NSApplication.shared
    let planner = Planner.shared
    planner.app = AppModel.shared
    var finished = false
    Task {
        await MainActor.run { planner.answerFromWork(from: "Leke Ojo", text: question, at: Date()) }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        while await MainActor.run(body: { planner.working != nil }) { try? await Task.sleep(nanoseconds: 300_000_000) }
        if let m = planner.messages.last(where: { $0.teams != nil }) {
            print("WREN: \(m.text)\nWHY: \(m.why ?? "")\nTO: \(m.teams!.to) \(m.teams!.email ?? "(no email)")\nREPLY:\n\(m.teams!.text)")
        } else { print("no draft; last: \(planner.messages.last?.text ?? "")") }
        finished = true
    }
    while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    exit(0)
} else if let day = argument(after: "--place-check") {
    // place_day on a copy (PLAIN_DATA_DIR), with a typical list: prints what was saved.
    _ = NSApplication.shared
    let planner = Planner.shared
    var finished = false
    Task {
        let d = Day.date(day) ?? Day.tomorrow()
        var study = DayPlacer.Item(title: "ECN 451 past questions", kind: .study, minutes: 120, window: .morning, priority: 1); study.splittable = true
        let items: [DayPlacer.Item] = [
            study,
            .init(title: "Breakfast: oats and bananas", kind: .meal, minutes: 20, window: .morning),
            .init(title: "Job site: sign-up flow", kind: .work, minutes: 90, window: .afternoon, priority: 2),
            .init(title: "Lunch: rice and eggs", kind: .meal, minutes: 30, window: .midday),
            .init(title: "Evening run", kind: .workout, minutes: 30, window: .evening),
            .init(title: "Dinner: pasta with canned fish", kind: .meal, minutes: 40, window: .evening),
        ]
        let r = await planner.placeDay(d, items: items)
        print(r.text)
        finished = true
    }
    while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    exit(0)
} else if let tool = argument(after: "--tool-check") {
    // One of Wren's tools on a copy (PLAIN_DATA_DIR), without starting the engine's loops:
    // `--tool-check plan_range '{"days":"7"}'`. Prints what the tool returned. Test runs never write the calendar.
    _ = NSApplication.shared
    let planner = Planner.shared
    let raw = (args.firstIndex(of: tool).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
    var finished = false
    Task {
        let r = await WrenTools.run(tool, raw, planner: planner)
        print(r.ok ? r.text : "FAILED: \(r.text)")
        finished = true
    }
    while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    exit(0)
} else if args.contains("--serve-tools") {
    // The app's tool calls answered on a copy (PLAIN_DATA_DIR), for testing the app against a scratch engine:
    // the manifest and the request folder, nothing else (no mail triage, reminders, check-backs or sends).
    guard ProcessInfo.processInfo.environment["PLAIN_DATA_DIR"] != nil else { print("--serve-tools needs PLAIN_DATA_DIR."); exit(1) }
    _ = NSApplication.shared
    let planner = Planner.shared
    MCPBridge.writeManifest()
    if ProcessInfo.processInfo.environment["PLAIN_EVENT_WATCH"] == "1" { EngineEvents.start() }
    Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
        for r in MCPBridge.pending() {
            var raw = (try? JSONSerialization.jsonObject(with: Data(r.args.utf8)) as? [String: Any]) ?? [:]
            let open = raw.removeValue(forKey: "_private") as? String == "allow"
            let agent = raw.removeValue(forKey: "_agent") as? String
            Task { [raw] in
                let p = Planner.shared
                let key = raw["_session"] as? String
                let result = WrenTools.named(r.tool) == nil ? ToolResult.fail("No tool \(r.tool).") : await ArdiaCLI.$sessionKey.withValue(key) { await PrivateTopics.$agent.withValue(agent) { await PrivateTopics.$allowed.withValue(open) { await WrenTools.run(r.tool, raw, planner: p) } } }
                MCPBridge.answer(r.id, result.text, error: !result.ok)
            }
        }
    }
    RunLoop.main.run()
} else if args.contains("--repair-check") {
    // The launch repair on a copy (PLAIN_DATA_DIR): prints today's classes before and after.
    _ = NSApplication.shared
    let planner = Planner.shared
    var finished = false
    Task {
        let key = Day.key(Date())
        func show(_ t: String) { print(t, (PlanStore().load(key)?.blocks ?? []).filter { $0.kind == .class && $0.state != .removed }.map { "\(Day.hhmm($0.start)) \($0.title.prefix(12))" }) }
        show("before:")
        await planner.repairClasses()
        show("after:")
        finished = true
    }
    while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    exit(0)
} else if let key = argument(after: "--classes-check") {
    // A fresh reading of the class chat and course groups for a day (updates the saved reading only).
    _ = NSApplication.shared
    let planner = Planner.shared
    var finished = false
    Task {
        print(await Briefs.classesText(on: Day.date(key)!, planner: planner, fresh: true))
        finished = true
    }
    while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    exit(0)
} else if let key = argument(after: "--lock-check") {
    // Runs the class lock on a saved day and prints the result. Writes nothing.
    var p = PlanStore().load(key) ?? DayPlan(day: key)
    let d = Day.date(key)!
    print("slots:", School.load().map { t in School.slots(t, on: d).map { "\($0.course.code) \($0.slot.start)" } } ?? [])
    let notes = PlanCheck.lockClasses(&p, on: d)
    print(notes.joined(separator: "\n"))
    for b in p.blocks where b.state != .removed { print(Day.hhmm(b.start), b.kind.rawValue, b.title.prefix(50)) }
    exit(0)
} else if args.contains("--look") {
    // What Wren gathers before planning a day, on real data. Reads only (the class chat summary is cached).
    _ = NSApplication.shared
    let planner = Planner.shared
    planner.app = AppModel.shared
    var finished = false
    Task {
        await planner.refresh()
        let d = argument(after: "--look").flatMap(Planner.dayFrom) ?? Calendar.current.startOfDay(for: Date())
        print(await DayLook.text(d, planner: planner))
        finished = true
    }
    while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    exit(0)
} else if let question = argument(after: "--wren-ask") {
    // One turn of Wren's tool loop from the terminal: prints each tool call's result and the reply.
    // Use with PLAIN_DATA_DIR pointing at a copy, and PLAIN_NO_SEND=1.
    _ = NSApplication.shared
    let planner = Planner.shared
    planner.app = AppModel.shared
    var finished = false
    var ok = false
    Task {
        await planner.refresh()
        let prompt = "Now: \(Day.key(Date())) \(Day.hhmm(Date())).\n" + planner.context(target: Date(), events: planner.events, studyAvg: nil)
            + "\n\n" + MacJournal.context(days: 3) + "\n\nThe user asks: \(question)"
        do {
            let (a, steps) = try await planner.agentTurn(prompt)
            for st in steps { print("step: \(st)") }
            print("reply: \(a.reply)")
            ok = !a.reply.isEmpty
        } catch let e as Planner.TurnFailure { print("failed: \(e.error); steps: \(e.steps)") } catch { print("failed: \(error)") }
        finished = true
    }
    // The tool loop needs the main thread, so keep it turning instead of blocking it.
    while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    exit(ok ? 0 : 1)
} else if args.contains("--tick-check") {
    // Reads a day's saved plan and Things 4, and prints what tick sync and a clean replan would change.
    // Writes nothing. `--tick-check 2026-11-18` for another day.
    let key = argument(after: "--tick-check").flatMap { Day.date($0) != nil ? $0 : nil } ?? Day.key(Date())
    let store = PlanStore(), things = ThingsClient()
    let done = DispatchSemaphore(value: 0)
    var ok = false
    Task {
        defer { done.signal() }
        guard let plan = store.load(key) else { print("no plan saved for \(key)"); return }
        do {
            let since = Day.key(Calendar.current.date(byAdding: .day, value: -1, to: Day.date(key)!)!)
            let completed = Set((try await things.request("GET", "tasks", query: ["status": "completed", "completed-since": since, "limit": "500"]) as? [[String: Any]] ?? []).compactMap { $0["id"] as? String })
            let open = Set((try await things.request("GET", "tasks", query: ["status": "open", "limit": "1000"]) as? [[String: Any]] ?? []).compactMap { $0["id"] as? String })
            let r = TickSync.reconcile(plan, completed: completed, open: open)
            let linked = plan.blocks.flatMap(\.thingsIDs)
            print("\(key): \(plan.blocks.count) blocks, \(linked.count) linked to-dos; Things has \(completed.count) done since \(since), \(open.count) open")
            print("before sync: \(plan.blocks.filter(\.isDone).count) blocks done; after: \(r.plan.blocks.filter(\.isDone).count)")
            for t in r.ticked { print("  ✓ ticked from Things: \(t)") }
            for t in r.reopened { print("  ↺ reopened in Things: \(t)") }
            for b in r.plan.blocks where !b.isFixed {
                let items = (b.items ?? []).map { "\($0.done == true ? "☑" : "☐") \($0.title.prefix(28))" }.joined(separator: ", ")
                print("  \(Day.hhmm(b.start))–\(Day.hhmm(b.end)) \(b.isDone ? "☑" : b.thingsID != nil && b.items == nil ? "☐" : "·") \(b.title.prefix(44))\(items.isEmpty ? "" : "  [\(items)]")")
            }
            // What a clean replan from the plan's own blocks would keep (the stacked copies go).
            let titles = Dictionary(grouping: plan.blocks.filter { !$0.isFixed }, by: \.title).filter { $0.value.count > 1 }
            if !titles.isEmpty { print("repeated titles on the saved day: " + titles.map { "\($0.key) ×\($0.value.count)" }.sorted().joined(separator: ", ")) }
            ok = true
        } catch { print("Things 4: \(error)") }
    }
    done.wait()
    exit(ok ? 0 : 1)
} else if args.contains("--plan-check") {
    // Drafts tomorrow from the real Things list with Claude, and prints it. Writes nothing.
    let planner = Planner.shared
    let done = DispatchSemaphore(value: 0)
    Task {
        let target = Day.tomorrow()
        let todos = await planner.loadTodos() ?? []
        print("Things: \(todos.count) open to-dos")
        planner.preview(plan: DayPlan(day: Day.key(target)), events: [], todos: todos, messages: [], day: target)
        var a = CheckInAnswers()
        a.windows = [.init(kind: .work, start: "09:00", end: "12:00"), .init(kind: .study, start: "19:00", end: "20:30")]
        a.priorities = Array(planner.rankTodos(todos, on: target).prefix(2).map(\.id))
        a.note = "Friend coming over around 5pm for an hour. I want to read a novel in the evening."
        if args.contains("--decide") { a = CheckInAnswers(); a.wrenDecides = true }
        if args.contains("--life") {
            var p = WrenProfile()
            p.wake = "07:00"; p.bed = "23:30"; p.windDownMinutes = 45
            p.morning = [.init(title: "Pray", minutes: 10), .init(title: "Shower", minutes: 15), .init(title: "Stretch", minutes: 10)]
            p.windDown = [.init(title: "Phone away", minutes: 5), .init(title: "Read", minutes: 30), .init(title: "Plan check", minutes: 10)]
            p.pantry = ["rice", "eggs", "bread", "plantain", "oats", "bananas", "chicken", "tomatoes", "pasta"]
            p.dishes = [.init(name: "Jollof rice and chicken", minutes: 45, notes: nil), .init(name: "Fried plantain and eggs", minutes: 20, notes: nil),
                        .init(name: "Oats with banana", minutes: 10, notes: nil), .init(name: "Pasta with tomato sauce", minutes: 25, notes: nil)]
            p.cookingSkill = "Beginner: simple one-pot meals"
            p.eatingGoal = "Eat more to gain weight; I tend to skip lunch"
            p.mealsPerDay = 3; p.snacks = 2; p.maxGapHours = 3.5
            p.training = .init(kind: "Gym, strength", minutes: 60, days: [1, 2, 3, 4, 5, 6, 7], when: .evening)
            planner.profile = p
        }
        let t0 = Date()
        do {
            let p = try await planner.draftWithClaude(target: target, answers: a, events: [], studyAvg: 45, review: nil)
            print("Claude answered in \(Int(Date().timeIntervalSince(t0)))s")
            for b in p.blocks { print("  \(Day.hhmm(b.start))–\(Day.hhmm(b.end)) [\(b.kind.rawValue)] \(b.title)\(b.items.map { " ← " + $0.map(\.title).joined(separator: "; ") } ?? "")") }
            print("Reasoning: \(p.reasoning)")
        } catch { print("Claude failed: \(error)") }
        done.signal()
    }
    while done.wait(timeout: .now() + 0.1) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    exit(0)
} else if let path = argument(after: "--make-icon") {
    AppIcon.write(to: URL(fileURLWithPath: path))
    exit(0)
} else if args.contains("--sky") {
    // The sky the scene draws now, and today's sunrise and sunset here.
    let now = Date(), place = Place.current, sky = Sky.at(now)
    let sun = Solar.sun(at: now, lat: place.lat, lon: place.lon)
    let start = Calendar.current.startOfDay(for: now)
    let t = { (d: Date?) in d?.formatted(date: .omitted, time: .shortened) ?? "-" }
    print("place \(String(format: "%.2f, %.2f", place.lat, place.lon)) (\(TimeZone.current.identifier))")
    print("sun \(String(format: "%.1f", sun.elevation))° · \(sky.period) · sunrise \(t(Solar.nextCrossing(after: start, rising: true))) · sunset \(t(Solar.nextCrossing(after: start, rising: false)))")
    print("moon \(Int(Solar.illumination(sky.moonPhase) * 100))% lit, \(sky.moonPhase < 0.5 ? "waxing" : "waning"), \(sky.moon == nil ? "below the horizon" : "up")")
    exit(0)
} else if args.contains("--tide-check") {
    // Reads Tide's study data API with the saved token (or PLAIN_TIDE_TOKEN) and prints the headline numbers.
    let done = DispatchSemaphore(value: 0)
    var ok = false
    Task {
        do {
            let s = try await TideAPI.summary(days: 30)
            let sessions = try await TideAPI.sessions(from: Date().addingTimeInterval(-7 * 86_400))
            print("today \(s.totals.today)m · week \(s.totals.thisWeek)m · month \(s.totals.thisMonth)m · streak \(s.totals.streak) (longest \(s.totals.longestStreak))")
            print("kinds: \(s.activities.map { "\($0.activity) \($0.minutes)m" }.joined(separator: ", "))")
            print("notebooks: \(s.notebooks.prefix(5).map { "\($0.notebook) \($0.minutes)m" }.joined(separator: ", "))")
            print("days \(s.days.count) · topics \(s.topics.count) · cards \(s.flashcards.reviewed) · answers \(s.answers.total) · sessions this week \(sessions.count)")
            if let now = s.now { print("now: \(now.label) (\(now.minutes)m)") }
            ok = true
        } catch {
            print("Tide API: \(error)")
        }
        done.signal()
    }
    done.wait()
    exit(ok ? 0 : 1)
} else if args.contains("--geometry") {
    _ = NSApplication.shared
    print(NotchGeometry.describe())
    exit(0)
} else if args.contains("--radio-check") {
    _ = NSApplication.shared
    var ok = true
    let only = Set(args.drop { $0 != "--radio-check" }.dropFirst())
    for station in Station.all where only.isEmpty || only.contains(station.id) {
        let result = RadioPlayer.check(station)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        print("\(station.name): \(result) — \(station.urls[0].absoluteString)")
        if result != "playing" { ok = false }
    }
    exit(ok ? 0 : 1)
} else if args.contains("--mail-check") {
    // Reads the work inbox from Apple Mail and prints what triage would see. Sends nothing.
    let accounts = AppleMail.accounts()
    for a in accounts { print("account \(a.kind) \(a.name) \(a.email.isEmpty ? "" : "<\(a.email.prefix(2))…>") \(a.id)") }
    for a in accounts where a.kind == "Exchange" || a.name == "Google" {
        guard let inbox = AppleMail.inbox(account: a.id, since: Date().addingTimeInterval(-3 * 86_400)) else { print("can't read Mail"); exit(1) }
        print("\(a.label): \(inbox.count) in the last 3 days; last received \(AppleMail.lastReceived(account: a.id).map { "\($0)" } ?? "-")")
        for m in inbox.prefix(8) {
            print("  \(m.rowID) cat \(m.category) auto \(m.automated) replied \(m.replied) · \(m.from.prefix(28)) · \(m.subject.prefix(40))")
        }
        let people = inbox.filter { $0.flagged || $0.category == 0 || (!$0.automated && $0.category == -1) }
        print("  \(people.count) would be sorted")
        if let m = people.first ?? inbox.first {
            let body = AppleMail.body(account: a.id, rowID: m.rowID)
            print("  body of \(m.rowID): \(body.map { "\($0.count) chars" } ?? "not found")")
        }
    }
    exit(0)
} else if args.contains("--shortcut-check") {
    // Which of a few shortcuts Plain could claim right now, and why not.
    _ = NSApplication.shared
    import_check: do {
        let tries: [(String, UInt32, UInt32)] = [("⌥Space", 49, 0x800), ("⌘Space", 49, 0x100), ("⌃⌥W", 13, 0x1800), ("⌃⌥Space", 49, 0x1800)]
        for (label, key, mods) in tries {
            let s = Shortcut(keyCode: key, modifiers: mods, label: label)
            if let c = s.conflict { print("\(label): \(c)"); continue }
            let hk = HotKey(keyCode: key, modifiers: mods) {}
            print("\(label): \(hk == nil ? "taken by another app" : "free")")
        }
    }
    exit(0)
} else if let id = argument(after: "--place-check") {
    // Downloads one place and loads it, without playing it aloud.
    _ = NSApplication.shared
    guard let p = SoundPlace.named(id) else { print("no place \(id)"); exit(1) }
    let pl = PlacePlayer()
    pl.onStatus = { if !$0.isEmpty { print($0) } }
    var done = false
    pl.ensure(p) { url in
        if let url, let a = try? AVAudioPlayer(contentsOf: url) { print("ok: \(url.lastPathComponent), \(Int(a.duration))s") } else { print("failed") }
        done = true
    }
    let t0 = Date()
    while !done && Date().timeIntervalSince(t0) < 120 { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }
    exit(done ? 0 : 1)
} else if let text = argument(after: "--chat-check") {
    // One message through Wren's chat, start to finish, in whatever data folder is set. Prints the answer.
    _ = NSApplication.shared
    let p = Planner.shared
    p.send(text)
    let t0 = Date()
    while (p.working != nil || p.messages.last?.role != .wren) && Date().timeIntervalSince(t0) < 240 { RunLoop.main.run(until: Date().addingTimeInterval(0.5)) }
    while (p.working != nil || p.autoPlanning) && Date().timeIntervalSince(t0) < 400 { RunLoop.main.run(until: Date().addingTimeInterval(0.5)) }
    for m in p.messages where m.role == .wren { print("steps: \(m.steps)\nanswer: \(m.text)\n") }
    print("pending change: \(p.pending.map { "\($0.blocks.count) blocks" } ?? "none")")
    if let t = p.store.load(Day.key(Day.tomorrow())) {
        print("tomorrow: \(t.blocks.filter { !$0.isFixed }.count) blocks, approved \(t.isApproved)")
        for b in t.blocks where !b.isFixed { print("  \(Day.hhmm(b.start))–\(Day.hhmm(b.end)) \(b.title)") }
    } else { print("tomorrow: nothing saved") }
    exit(0)
} else if args.contains("--hands-check") {
    // The hands bot on a real, read-only job: the biggest things in Downloads.
    _ = NSApplication.shared
    let h = Harness.shared
    h.start(planner: Planner.shared)
    let b = h.hands()
    var answer = ""
    h.whenDone(b.id) { ok, t in answer = (ok ? "" : "FAILED: ") + t }
    h.send("Find the 5 biggest files or folders in ~/Downloads and tell me their sizes.", to: b.id)
    let t0 = Date()
    while answer.isEmpty && Date().timeIntervalSince(t0) < 300 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        if let card = (h.threads[b.id] ?? []).first(where: { $0.kind == .approval && $0.decision == nil }), let rid = card.request {
            print("asked: \(card.text) — \(card.detail ?? "")"); h.decide(rid, allow: false)
        }
    }
    for e in h.threads[b.id] ?? [] where e.kind == .tool { print("step: \(e.text) \(e.detail.map { "· " + $0.prefix(90) } ?? "")") }
    print("answer: \(answer.prefix(600))")
    exit(0)
} else if args.contains("--group-check") {
    // A scratch group: one message to everyone, then one that @mentions a single bot.
    _ = NSApplication.shared
    let h = Harness.shared
    h.start(planner: Planner.shared)
    let a = h.create(name: "Ada", job: "Arithmetic. Answer sums in one line.")
    let b = h.create(name: "Ben", job: "Geography. Answer capital-city questions in one line.")
    let g = h.createGroup(name: "Quiz", members: [a.id, b.id])
    func wait() { let t = Date(); repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.5)) } while (h.groupWorking(g.id) || Date().timeIntervalSince(t) < 2) && Date().timeIntervalSince(t) < 240 }
    h.sendGroup("What's the capital of Ghana?", to: g.id); wait()
    h.sendGroup("@Ada what is 12 times 12? Then ask @Ben for the capital of Kenya.", to: g.id); wait()
    for e in h.threads[g.id] ?? [] { print("[\(e.kind.rawValue)] \(e.bot.flatMap { h.bot($0)?.name } ?? "you"): \(e.text.prefix(120))") }
    exit(0)
} else if args.contains("--handoff-check") {
    // Two scratch bots: one asks the other, and the answer comes back to the first. Then a routine runs.
    _ = NSApplication.shared
    let h = Harness.shared
    h.start(planner: Planner.shared)
    let a = h.create(name: "Ada", job: "Coordinates.")
    let b = h.create(name: "Ben", job: "Answers arithmetic questions in one line.")
    h.send("Use send_to_bot to ask Ben what 17 times 23 is. When his answer comes back, reply to me with it in one line.", to: a.id)
    let start = Date()
    while Date().timeIntervalSince(start) < 300 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let done = !h.isWorking(a.id) && !h.isWorking(b.id) && (h.threads[a.id] ?? []).contains { $0.kind == .handoff }
        if done && (h.threads[a.id] ?? []).last?.kind == .result { break }
    }
    for (n, id) in [("Ada", a.id), ("Ben", b.id)] { for e in h.threads[id] ?? [] { print("\(n) [\(e.kind.rawValue)] \(e.text.prefix(140))") } }
    h.addRoutine(b.id, BotRoutine(title: "Hello", instruction: "Say hello in five words.", schedule: .init(time: "09:00")))
    h.runRoutine(b.id, h.routines[b.id]![0].id)
    let r0 = Date()
    while Date().timeIntervalSince(r0) < 120 && h.routines[b.id]![0].runs.first?.status == .running { RunLoop.main.run(until: Date().addingTimeInterval(0.5)) }
    print("routine: \(h.routines[b.id]![0].runs.first.map { "\($0.status.rawValue): \($0.summary.prefix(80))" } ?? "none")")
    exit(0)
} else if args.contains("--bot-check") {
    // A live run of a scratch bot through Claude Code: Plain's tools over MCP, a safe command, and a risky
    // one that has to ask (answered "deny" here). Use with PLAIN_DATA_DIR pointing somewhere disposable.
    _ = NSApplication.shared
    let h = Harness.shared
    h.start(planner: Planner.shared)
    let b = h.create(name: "Checker", job: "Testing Plain's harness.")
    h.selected = b.id
    h.send("""
    Do these in order: 1) remember the line "Test fact: likes jollof". 2) Run the shell command `pwd`.     3) Run the shell command `rm -f plain-check-nothing.txt`. 4) Make a routine titled "Check" that runs "daily 09:00"     with the instruction "Say hello". Then reply with one line saying which steps worked.
    """, to: b.id)
    let start = Date()
    var denied = false
    while Date().timeIntervalSince(start) < 300 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        if let card = (h.threads[b.id] ?? []).first(where: { $0.kind == .approval && $0.decision == nil }), let rid = card.request {
            print("approval asked: \(card.text) — \(card.detail ?? "") (\(card.reason ?? ""))")
            h.decide(rid, allow: false); denied = true
        }
        if !h.isWorking(b.id) && Date().timeIntervalSince(start) > 3 { break }
    }
    for e in h.threads[b.id] ?? [] { print("[\(e.kind.rawValue)] \(e.text.prefix(160))\(e.detail.map { " · " + $0.prefix(80) } ?? "")\(e.decision.map { " → " + $0 } ?? "")") }
    print("memory: \(h.memory(b.id).trimmingCharacters(in: .whitespacesAndNewlines))")
    print("routines: \((h.routines[b.id] ?? []).map { "\($0.title) · \($0.schedule.text)" })")
    print("session: \(h.bot(b.id)?.sessionID ?? "none") · denied a risky step: \(denied) · cost $\(h.runs.first?.cost ?? 0)")
    exit(0)
} else if args.contains("--things-check") {
    _ = NSApplication.shared
    exit(ThingsCheck.run() ? 0 : 1)
} else if RelayLink.isRelayHere {
    // In the agent's own Mac user: pass texts between its iMessage and the owner's Plain.
    RelayHost.run()
} else if Host.isHost {
    // The one app: Plain in front, Wren's engine behind it. Run inside another app's bundle, the engine
    // reads the settings Plain saved (calendar, class channel, iMessage, people) as well as its own.
    if Bundle.main.bundleIdentifier != "com.mazidhee.plain" { UserDefaults.standard.addSuite(named: "com.mazidhee.plain") }
    let app = NSApplication.shared
    let delegate = HostDelegate()
    app.delegate = delegate
    app.run()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
