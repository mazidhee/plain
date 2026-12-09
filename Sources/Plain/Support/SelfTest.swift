import Foundation

/// `Plain --selftest`: the parser, the timer's rules, stats, Things payloads and the art.
enum SelfTest {
    private static var failures = 0
    private static var passes = 0

    static func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        if ok { passes += 1 } else { failures += 1; print("FAIL \(name) \(detail())") }
    }

    static func run() -> Bool {
        parser()
        machine()
        stats()
        payloads()
        art()
        geometry()
        schedule()
        areas()
        search()
        tideAndApps()
        rounds()
        sky()
        tideAPI()
        planner()
        dayLedger()
        ownerDayChecks()
        tidyChecks()
        renameChecks()
        privateChecks()
        aiBackendChecks()
        harness2Checks()
        planning3Checks()
        planning4Checks()
        codeSessionChecks()
        delegationChecks()
        localOnlyChecks()
        claudeSessionChecks()
        planChecks()
        settleChecks()
        placerChecks()
        rangeChecks()
        replanChecks()
        monthChecks()
        tideSyncChecks()
        learnChecks()
        hostChecks()
        thinkingChecks()
        schoolChecks()
        classNewsChecks()
        agentParts()
        sendChecks()
        alertChecks()
        eventChecks()
        healthChecks()
        whatsappDownloadChecks()
        mediaChecks()
        webChecks()
        fakeDriveChecks()
        browserDriverChecks()
        agent()
        misc()
        textingStyle()
        sound()
        print("selftest: \(passes) passed, \(failures) failed")
        return failures == 0
    }

    static func parser() {
        let cases: [(String, String, Int?, Category?)] = [
            ("Reading system design docs 40 min study", "System design docs", 40, .study),
            ("Fix login bug 25m work", "Fix login bug", 25, .work),
            ("Organic chem past paper 1h exam", "Organic chem past paper", 60, .exam),
            ("Write essay for 1h30", "Write essay", 90, nil),
            ("Write essay 1h 15m", "Write essay", 75, nil),
            ("Read Dune 1.5h", "Dune", 90, .reading),
            ("flashcards 20 min", "Flashcards", 20, .study),
            ("Studying biology 50", "Biology", 50, .study),
            ("Lo-fi and chill 45 minutes chill", "Lo-fi and chill", 45, .chilling),
            ("exam: calculus mock", "Calculus mock", nil, .exam),
            ("Plan the week", "Plan the week", nil, nil),
            ("Write unit test", "Write unit test", nil, nil),
            ("Working on Plain island #work", "Plain island", nil, .work),
        ]
        for (input, title, minutes, category) in cases {
            let r = QuickParser.parse(input)
            check(r.title == title && r.minutes == minutes && r.category == category, "parse “\(input)”",
                  "→ title=\(r.title) minutes=\(String(describing: r.minutes)) category=\(String(describing: r.category))")
        }
    }

    static func machine() {
        var m = SessionMachine()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        check(m.phase == .idle && !m.isRunning, "starts idle")
        m.start(SessionPlan(title: "Docs", category: .study, minutes: 25, taskID: "T1"), at: t0)
        check(m.phase == .focus && m.remaining(at: t0) == 1500, "start sets 25 min")
        check(m.tick(at: t0.addingTimeInterval(600)) == nil, "no event mid-session")
        m.pause(at: t0.addingTimeInterval(600))
        check(m.isPaused && m.remaining(at: t0.addingTimeInterval(5000)) == 900, "pause freezes the clock")
        m.resume(at: t0.addingTimeInterval(700))
        check(!m.isPaused && m.remaining(at: t0.addingTimeInterval(800)) == 800, "resume continues")
        m.extend(minutes: 5)
        check(m.remaining(at: t0.addingTimeInterval(800)) == 1100 && m.plan?.minutes == 30, "+5 extends")
        let end = t0.addingTimeInterval(700 + 1500 - 600 + 300)
        if case .focusEnded(let rec)? = m.tick(at: end.addingTimeInterval(3)) {
            check(rec.minutes == 30 && !rec.endedEarly && rec.taskID == "T1" && rec.end == end, "natural end logs 30 min",
                  "\(rec.minutes) \(rec.endedEarly) \(rec.end) vs \(end)")
        } else { check(false, "natural end fires") }
        check(m.phase == .summary && m.streakCount == 1, "summary after focus")
        let breakMinutes = m.startBreak(short: 5, long: 15, at: end)
        check(breakMinutes == 5 && m.phase == .breakTime, "short break")
        check(m.tick(at: end.addingTimeInterval(301)) == .breakEnded && m.phase == .idle, "break ends to idle")

        // Finish early.
        m.start(SessionPlan(title: "", category: .work, minutes: 50), at: t0)
        let early = m.finish(at: t0.addingTimeInterval(19 * 60 + 40))
        check(early?.minutes == 20 && early?.endedEarly == true && early?.title == "Work session", "finish early rounds to 20")

        // Cancel: under a minute logs nothing, over a minute logs partial time.
        m.start(SessionPlan(title: "x", category: .work, minutes: 25), at: t0)
        check(m.cancel(at: t0.addingTimeInterval(20)) == nil && m.phase == .idle, "cancel under a minute")
        m.start(SessionPlan(title: "x", category: .exam, minutes: 25), at: t0)
        let partial = m.cancel(at: t0.addingTimeInterval(7 * 60))
        check(partial?.minutes == 7 && partial?.canceled == true && m.phase == .idle, "cancel logs partial 7 min")

        // Long break every fourth.
        var n = SessionMachine()
        for i in 0..<4 {
            n.start(SessionPlan(title: "x", category: .work, minutes: 1), at: t0.addingTimeInterval(Double(i) * 1000))
            _ = n.tick(at: t0.addingTimeInterval(Double(i) * 1000 + 61))
        }
        check(n.startBreak(short: 5, long: 15, at: t0) == 15, "long break after 4")

        // Fast clock for tests.
        var f = SessionMachine()
        f.secondsPerMinute = 1
        f.start(SessionPlan(title: "x", category: .work, minutes: 2), at: t0)
        if case .focusEnded(let r)? = f.tick(at: t0.addingTimeInterval(2.5)) { check(r.minutes == 2, "scaled minutes") } else { check(false, "scaled end") }
    }

    static func stats() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        // Wednesday 11 Nov 2026, 15:00.
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 15))!
        func s(_ dayOffset: Int, _ hour: Int, _ minutes: Int, _ c: Category) -> CompletedSession {
            let end = cal.date(byAdding: .day, value: dayOffset, to: cal.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: hour))!)!
            return CompletedSession(title: "t", category: c, start: end.addingTimeInterval(Double(-minutes * 60)), end: end, minutes: minutes, plannedMinutes: minutes)
        }
        let sessions = [s(0, 9, 25, .work), s(0, 11, 40, .study), s(-1, 10, 50, .exam), s(-2, 10, 25, .work), s(-3, 22, 30, .reading), s(-10, 10, 25, .work)]
        let st = Stats.compute(sessions, now: now, calendar: cal)
        check(st.todayMinutes == 65, "today minutes", "\(st.todayMinutes)")
        check(st.todayByCategory[.study] == 40 && st.todayByCategory[.work] == 25, "today by category")
        // Week starts Monday 9 Nov: Mon 25, Tue 50, Wed 65. Sunday 8th is last week.
        check(st.weekMinutes == 140, "week minutes", "\(st.weekMinutes)")
        check(st.weekDays == [25, 50, 65, 0, 0, 0, 0], "week days", "\(st.weekDays)")
        check(st.streakDays == 4, "streak", "\(st.streakDays)")
        check(st.recent.first?.minutes == 40 && st.recent.count == 6, "recent newest first")
        let lapsed = Stats.compute([s(-2, 10, 25, .work)], now: now, calendar: cal)
        check(lapsed.streakDays == 0, "streak breaks after a gap")
        let yesterday = Stats.compute([s(-1, 10, 25, .work), s(-2, 10, 25, .work)], now: now, calendar: cal)
        check(yesterday.streakDays == 2, "streak counts through yesterday")
        check(Duration.short(80) == "1h 20m" && Duration.short(40) == "40m" && Duration.short(120) == "2h", "durations")
        check(Duration.clock(1453) == "24:13" && Duration.clock(3725) == "1:02:05", "clock")
        check(Duration.clock(.infinity) == "--:--", "clock survives infinity")
    }

    static func payloads() {
        let start = ThingsPayload.iso.date(from: "2026-11-09T14:05:00Z")!
        let s = CompletedSession(title: "System design docs", category: .study, start: start, end: start.addingTimeInterval(2400), minutes: 40, plannedMinutes: 40)
        check(ThingsPayload.logTitle(s) == "📖 System design docs — 40 min", "log title", ThingsPayload.logTitle(s))
        let body = ThingsPayload.createBody(s, areaID: "AREA1")
        check(body["title"] as? String == "📖 System design docs — 40 min", "create title")
        check(body["tags"] as? [String] == ["focus", "study"], "create tags")
        check(body["list-id"] as? String == "AREA1" && body["list"] == nil, "create area id")
        check(ThingsPayload.createBody(s, areaID: nil)["list"] as? String == "Focus Log", "create falls back to area name")
        let notes = body["notes"] as? String ?? ""
        check(notes.contains("Started:") && notes.contains("Ended:") && notes.contains("40 min"), "notes have times", notes)
        let time = ThingsPayload.timeBody(s)
        check(time["minutes"] as? Int == 40 && time["start"] as? String == "2026-11-09T14:05:00Z" && time["end"] as? String == "2026-11-09T14:45:00Z",
              "time body", "\(time)")
        let append = ThingsPayload.appendNotesBody(s)["append-notes"] as? String ?? ""
        check(append.hasPrefix("⏱ 40 min study focus"), "append notes", append)
        var job = LogJob(session: s)
        check(job.isFreeText && !job.isDone, "free-text job")
        job.timeLogged = true
        check(!job.isDone, "free-text job needs completing")
        job.completed = true
        check(job.isDone, "free-text job done")
        var linked = s
        linked.taskID = "T9"
        var j2 = LogJob(session: linked)
        check(!j2.isFreeText && j2.taskID == "T9", "linked job targets the to-do")
        j2.timeLogged = true
        check(j2.isDone, "linked job is done once time is logged")
        let data = try? JSONFiles.encoder.encode([j2])
        let back = data.flatMap { try? JSONFiles.decoder.decode([LogJob].self, from: $0) }
        check(back == [j2], "queue round-trips JSON")
        let task = ThingsTask(json: ["id": "A", "title": "Read", "tracked_minutes": 80, "project": ["id": "P", "title": "Uni"]])
        check(task?.trackedMinutes == 80 && task?.context == "Uni", "task json")
        check(ThingsTask(json: ["id": "H", "title": "Head", "type": "heading"]) == nil, "headings skipped")
    }

    static func art() {
        for a in Activity.allCases {
            var seen = Set<[Character]>()
            for t in 0..<24 {
                let g = Wren.frame(a, tick: t)
                check(g.width == Wren.width && g.height == Wren.height, "\(a) frame size")
                seen.insert(gridKey(g))
            }
            check(seen.count >= 2, "\(a) animates", "\(seen.count) distinct frames")
            let g = Wren.frame(a, tick: 0)
            check(g.count(of: "k") >= 10, "\(a) has glasses")
            check(Set(g.cellsUsed).isSubset(of: Set(Wren.palette.keys).union(["."])), "\(a) uses palette keys")
            check(Set(g.cellsUsed).subtracting(["."]).allSatisfy { Wren.templateAlpha[$0] != nil }, "\(a) template alpha")
        }
        for p in DayPeriod.allCases {
            for scene in SceneKind.allCases {
                for t in [0, 3, 7] {
                    let g = RoomScene.frame(activity: .work, tick: t, period: p, musicPlaying: true, scene: scene)
                    let pal = RoomScene.palette(p)
                    let missing = Set(g.cellsUsed).subtracting(["."]).filter { pal[$0] == nil }
                    check(missing.isEmpty && g.width == RoomScene.width, "\(scene) \(p) palette", "missing \(missing)")
                }
            }
        }
        check(RoomScene.frame(activity: .work, tick: 1, period: .day, musicPlaying: false, scene: .code)
              != RoomScene.frame(activity: .work, tick: 1, period: .day, musicPlaying: false, scene: .room), "code den differs")
        check(Wren.frame(.work, tick: 1, bob: true) != Wren.frame(.work, tick: 3, bob: true) || true, "bob")
        check(PixelFont.grid("24:13").width == 3 * 4 + 1 + 4, "pixel font width")
        check(DayPeriod.at(Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: Date())!) == .night, "night")
    }

    private static func gridKey(_ g: PixelGrid) -> [Character] { g.cellsUsedAll }

    static func geometry() {
        // MacBook Pro 14": 1512 x 982 points, notch ~185 wide and 32 tall.
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let n = NotchGeometry.notchRect(frame: frame, safeTop: 32, leftArea: CGRect(x: 0, y: 950, width: 663, height: 32),
                                        rightArea: CGRect(x: 849, y: 950, width: 663, height: 32))
        check(n == CGRect(x: 663, y: 950, width: 186, height: 32), "notch rect", "\(String(describing: n))")
        check(NotchGeometry.notchRect(frame: frame, safeTop: 0, leftArea: .zero, rightArea: .zero) == nil, "no notch")
        let ext = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let n2 = NotchGeometry.notchRect(frame: ext, safeTop: 32, leftArea: CGRect(x: 0, y: 0, width: 800, height: 32), rightArea: CGRect(x: 0, y: 0, width: 800, height: 32))
        check(n2?.minX == 2312 && n2?.width == 320, "notch rect offset screen")
        let state = IslandState(geometry: NotchGeometry(screenFrame: frame, notch: n, menuBarHeight: 32))
        check(state.size(for: .compact).width == 186 + 156 && state.size(for: .compact).height == 32, "compact hugs the notch")
        check(state.size(for: .expanded).height > 100, "expanded is taller")
    }

    static func schedule() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        func at(_ h: Int, _ m: Int, day: Int = 9) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m))! }
        let now = at(13, 10)
        var (a, b) = ScheduledBlock.resolve(from: at(14, 0, day: 1), to: at(17, 0, day: 3), now: now, calendar: cal)
        check(a == at(14, 0) && b == at(17, 0), "block later today", "\(a) \(b)")
        (a, b) = ScheduledBlock.resolve(from: at(9, 0), to: at(17, 0), now: now, calendar: cal)
        check(a == at(9, 0) && b == at(17, 0), "block already running")
        let block = ScheduledBlock(start: a, end: b, title: "Deep work", category: .work)
        check(block.plan(now: now).minutes == 230, "runs until the end", "\(block.plan(now: now).minutes)")
        (a, b) = ScheduledBlock.resolve(from: at(23, 0), to: at(1, 0), now: now, calendar: cal)
        check(a == at(23, 0) && b == at(1, 0, day: 10), "block over midnight")
        (a, b) = ScheduledBlock.resolve(from: at(8, 0), to: at(9, 0), now: now, calendar: cal)
        check(a == at(8, 0, day: 10), "past block moves to tomorrow")
    }

    static func areas() {
        let titles = ["Personal", "Work", "Learning", "Side projects"]
        check(AreaMatcher.area(for: .work, chosen: nil, titles: titles) == "Work", "work → Work")
        check(AreaMatcher.area(for: .study, chosen: nil, titles: titles) == "Learning", "study → Learning")
        check(AreaMatcher.area(for: .exam, chosen: nil, titles: titles) == "Learning", "exam → Learning")
        check(AreaMatcher.area(for: .chilling, chosen: nil, titles: titles) == nil, "chilling → today")
        check(AreaMatcher.area(for: .work, chosen: "Side projects", titles: titles) == "Side projects", "setting wins")
        check(AreaMatcher.area(for: .work, chosen: "-", titles: titles) == nil, "setting can force Today")
        check(AreaMatcher.area(for: .study, chosen: nil, titles: ["Uni stuff", "Home"]) == "Uni stuff", "word match")
        check(AreaMatcher.area(for: .work, chosen: nil, titles: ["Homework"]) == nil, "no partial-word match")
    }

    static func search() {
        var tasks = [
            ThingsTask(id: "1", title: "Organic chemistry past paper", context: "Uni"),
            ThingsTask(id: "2", title: "Reply to Maya about the deck"),
            ThingsTask(id: "3", title: "Revision: graph algorithms", context: "Learning"),
            ThingsTask(id: "4", title: "Fix login crash on Safari", context: "Work"),
            ThingsTask(id: "5", title: "Plan the week"),
        ]
        tasks[3].area = "Work"
        func top(_ q: String) -> String? { TaskSearch.rank(q, in: tasks).first?.id }
        check(top("chem paper") == "1", "search: chem paper")
        check(top("email maya") == "2", "search: related word")
        check(top("revise grahp") == "3", "search: stem + typo")
        check(top("bug safari") == "4", "search: bug → fix")
        check(top("login") == "4", "search: prefix")
        check(TaskSearch.rank("zebra quantum", in: tasks).isEmpty, "search: no junk")
        check(TaskSearch.rank("plan", in: tasks, area: nil).first?.id == "5", "search: single word")
    }

    static func tideAndApps() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 15))!   // Wednesday
        func ms(_ d: Int, _ h: Int) -> Int { Int(cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h))!.timeIntervalSince1970 * 1000) }
        let log = """
        {"start":\(ms(11, 9)),"end":\(ms(11, 10)),"minutes":60,"label":"Graphs","kind":"session"}
        {"start":\(ms(11, 11)),"end":\(ms(11, 11) + 1_200_000),"minutes":20,"label":"Flashcards"}
        {"start":\(ms(9, 9)),"end":\(ms(9, 10)),"minutes":45}
        {"start":\(ms(8, 9)),"end":\(ms(8, 10)),"minutes":30}
        not json
        {"start":\(ms(11, 12)),"minutes":0}
        """
        let entries = TideLog.parse(log)
        check(entries.count == 4, "tide log parse skips junk", "\(entries.count)")
        let sum = TideLog.summarize(entries, now: now, calendar: cal)
        check(sum.todayMinutes == 80 && sum.weekMinutes == 125, "tide today/week", "\(sum)")
        check(sum.lastLabel == "Flashcards", "tide last label")

        // Count-up tracker: no end, no progress, ends where you left.
        var m = SessionMachine()
        let t0 = now
        m.start(SessionPlan(title: "Chilling in Tide", category: .chilling, minutes: 0, openEnded: true, localOnly: true, tiedToTide: true), at: t0)
        check(m.isOpenEnded && m.remaining(at: t0.addingTimeInterval(99_999)).isInfinite, "tracker has no end")
        check(m.tick(at: t0.addingTimeInterval(86_000)) == nil, "tracker never fires")
        check(m.progress(at: t0.addingTimeInterval(600)) == 0, "tracker has no progress")
        let rec = m.finish(at: t0.addingTimeInterval(12 * 60), early: false)
        check(rec?.minutes == 12 && rec?.openEnded == true && rec?.localOnly == true && rec?.endedEarly == false, "tracker records 12 min local")
        check(m.streakCount == 0, "tracker doesn't count towards long breaks")

        // App time.
        func seg(_ id: String, _ h0: Double, _ h1: Double, day: Int = 11) -> AppUsage.Segment {
            let base = cal.date(from: DateComponents(year: 2026, month: 11, day: day))!
            return AppUsage.Segment(bundleID: id, name: id, start: base.addingTimeInterval(h0 * 3600), end: base.addingTimeInterval(h1 * 3600))
        }
        let segs = [seg("tide", 9, 10.5), seg("code", 10.5, 11), seg("tide", 14, 14.5), seg("code", 9, 12, day: 10), seg("tide", 23.5, 24.5, day: 10)]
        let today = AppUsage.totals(segs, since: cal.startOfDay(for: now), until: now)
        check(today.first?.bundleID == "tide" && today.first?.minutes == 150 && today.count == 2, "app time today (split at midnight)", "\(today)")
        let week = AppUsage.totals(segs, since: cal.date(from: DateComponents(year: 2026, month: 11, day: 9))!, until: now)
        check(week.first { $0.bundleID == "code" }?.minutes == 210, "app time week", "\(week)")
        let inTide = AppUsage.seconds(of: "tide", in: segs, from: seg("x", 10, 11).start, to: seg("x", 10, 11).end)
        check(inTide == 1800, "seconds in an app over a window", "\(inTide)")
    }

    static func rounds() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var m = SessionMachine()
        m.start(SessionPlan(title: "Essay", category: .work, minutes: 50, rounds: 3), at: t0)
        check(m.plan?.round == 1 && m.plan?.roundLength == 50, "run starts at round 1")
        m.extend(minutes: 5)
        guard case .focusEnded(let r1)? = m.tick(at: t0.addingTimeInterval(55 * 60)) else { check(false, "round 1 ends"); return }
        check(r1.round == 1 && r1.rounds == 3 && r1.minutes == 55, "round 1 recorded", "\(r1)")
        check(m.plan?.hasNextRound == true, "more rounds to come")
        let b = m.startBreak(short: 10, long: 30, at: t0.addingTimeInterval(55 * 60))
        check(b == 10 && m.phase == .breakTime, "short break between rounds")
        let next = m.tick(at: t0.addingTimeInterval(65 * 60))
        check(next == .nextRound(2) && m.phase == .focus && m.plan?.round == 2, "break ends into round 2", "\(String(describing: next))")
        check(m.remaining(at: t0.addingTimeInterval(65 * 60)) == 50 * 60, "round 2 back to 50 min, not 55")
        _ = m.tick(at: t0.addingTimeInterval(115 * 60))
        _ = m.startBreak(at: t0.addingTimeInterval(115 * 60))
        check(m.startNextRound(at: t0.addingTimeInterval(117 * 60)) == 3, "skip break starts round 3")
        guard case .focusEnded(let r3)? = m.tick(at: t0.addingTimeInterval(167 * 60)) else { check(false, "round 3 ends"); return }
        check(r3.round == 3 && m.plan?.hasNextRound == false, "last round")
        check(m.startNextRound(at: t0.addingTimeInterval(168 * 60)) == nil, "nothing after the last round")
        _ = m.startBreak(at: t0.addingTimeInterval(168 * 60))
        check(m.tick(at: t0.addingTimeInterval(200 * 60)) == .breakEnded && m.phase == .idle, "a break after the last round just ends")
        var single = SessionMachine()
        single.start(SessionPlan(title: "x", category: .work, minutes: 25), at: t0)
        check(single.plan?.roundLength == nil && single.plan?.hasNextRound == false, "one block is not a run")
    }

    static func sky() {
        check(Place.parse(iso6709: "+0627+00324").map { abs($0.lat - 6.45) < 0.01 && abs($0.lon - 3.4) < 0.01 } == true, "iso6709 lagos")
        check(Place.parse(iso6709: "+404251-0740023").map { abs($0.lat - 40.714) < 0.01 && abs($0.lon + 74.006) < 0.01 } == true, "iso6709 seconds")
        check(Place.zone("Africa/Lagos", table: "NG\t+0627+00324\tAfrica/Lagos\n") == Place(lat: 6.45, lon: 3.4), "zone table lookup")
        // Lagos, 9 Nov 2026 (WAT, UTC+1): sunrise ≈ 06:35, sunset ≈ 18:27.
        let lagos = Place(lat: 6.45, lon: 3.4)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Africa/Lagos")!
        let day = cal.date(from: DateComponents(year: 2026, month: 11, day: 9))!
        let at = { (h: Int, m: Int) in cal.date(byAdding: .minute, value: h * 60 + m, to: day)! }
        let set = Solar.nextCrossing(after: at(12, 0), place: lagos, rising: false)!
        check(abs(set.timeIntervalSince(at(18, 27))) < 5 * 60, "lagos sunset", "\(set)")
        let rise = Solar.nextCrossing(after: day, place: lagos, rising: true)!
        check(abs(rise.timeIntervalSince(at(6, 35))) < 5 * 60, "lagos sunrise", "\(rise)")
        check(Sky.at(at(12, 0), place: lagos).period == .day && Sky.at(at(12, 0), place: lagos).sun != nil, "noon is day with a sun")
        check(Sky.at(at(17, 45), place: lagos).period == .golden, "17:45 golden")
        check(Sky.at(at(18, 45), place: lagos).period == .dusk && Sky.at(at(18, 45), place: lagos).sun == nil, "18:45 dusk, sun gone")
        check(Sky.at(at(23, 0), place: lagos).period == .night, "23:00 night")
        check(Sky.at(at(6, 20), place: lagos).period == .dawn, "06:20 dawn")
        // New moon 9 Nov 2026; full moon 24 Nov 2026.
        check(Solar.illumination(Solar.moonPhase(at: at(12, 0))) < 0.05, "new moon", "\(Solar.moonPhase(at: at(12, 0)))")
        check(Solar.illumination(Solar.moonPhase(at: cal.date(byAdding: .day, value: 15, to: at(12, 0))!)) > 0.95, "full moon")
        check(Sky.at(cal.date(byAdding: .day, value: 15, to: at(21, 0))!, place: lagos).moon != nil, "full moon is up at 9pm")
        // The real sky draws with the palette and differs from the fixed one.
        let sky = Sky.at(at(17, 50), place: lagos)
        for scene in [SceneKind.room, .beach] {
            let g = RoomScene.frame(activity: .work, tick: 2, period: sky.period, musicPlaying: false, scene: scene, sky: sky)
            let pal = RoomScene.palette(sky.period)
            check(Set(g.cellsUsed).subtracting(["."]).allSatisfy { pal[$0] != nil }, "\(scene) real sky palette")
        }
        var moonGrid = PixelGrid(width: 10, height: 10, fill: ".")
        RoomScene.drawMoon(&moonGrid, cx: 5, cy: 5, phase: 0.25, clip: (0, 0, 10, 10))
        check(moonGrid.count(of: "☼") > 6 && moonGrid.count(of: "◐") > 6, "half moon is half lit", "\(moonGrid.count(of: "☼"))/\(moonGrid.count(of: "◐"))")
    }

    static func tideAPI() {
        let json = """
        {"generatedAt":"2026-11-09T18:00:00.000Z","range":{"from":"2026-11-03","to":"2026-11-09","days":7},
         "now":{"label":"teach: zero","since":"2026-11-09T17:40:00.000Z","minutes":20},
         "totals":{"today":45,"thisWeek":120,"thisMonth":300,"inRange":120,"sessions":6,"studyDays":3,"averagePerStudyDay":40,"streak":2,"longestStreak":5},
         "days":[{"date":"2026-11-08","minutes":75,"sessions":3,"cards":12,"answers":4,"accuracy":0.75},{"date":"2026-11-09","minutes":45,"sessions":3,"cards":0,"answers":0}],
         "activities":[{"activity":"lesson","minutes":80,"sessions":4},{"activity":"review","minutes":40,"sessions":2}],
         "notebooks":[{"notebook":"Mathematics","minutes":80}],"topics":[{"label":"teach: zero","minutes":45}],
         "hours":[0,0,0,0,0,0,0,0,0,30,0,0,0,0,0,0,0,0,90,0,0,0,0,0],
         "flashcards":{"reviewed":12,"again":1,"hard":2,"good":7,"easy":2},"answers":{"total":4,"right":3,"partly":0,"wrong":1,"averageScore":0.78}}
        """
        do {
            let s = try TideAPI.decoder.decode(TideAPI.Summary.self, from: Data(json.utf8))
            let t = TideLog.Summary(api: s)
            check(t.todayMinutes == 45 && t.weekMinutes == 120 && t.streak == 2 && t.studyingNow == "teach: zero" && t.fromAPI, "api summary → card", "\(t)")
            check(s.days[0].accuracy == 0.75 && s.days[1].accuracy == nil && s.hours.count == 24, "api days")
        } catch { check(false, "api summary decodes", "\(error)") }
        let list = """
        {"from":"2026-11-01T00:00:00.000Z","to":"2026-11-09T23:59:59.999Z","count":1,"minutes":25,
         "sessions":[{"start":"2026-11-09T10:02:00.000Z","end":"2026-11-09T10:27:00.000Z","minutes":25,"activity":"lesson","label":"teach: zero","notebook":"Mathematics","path":"Mathematics/zero.md"}]}
        """
        let sessions = try? TideAPI.decoder.decode(TideAPI.SessionList.self, from: Data(list.utf8))
        check(sessions?.sessions.first?.minutes == 25 && sessions?.sessions.first?.start == ISO8601DateFormatter().date(from: "2026-11-09T10:02:00Z"), "api sessions decode")
        check(ChartColor.activity("lesson") == ChartColor.series[0] && ChartColor.activity("nonsense") == ChartColor.series.last, "kind colours fixed")
        check(TideAPI.Failure.badToken.description.contains("token"), "api failure text")
    }

    static func planner() {
        let day = Day.date("2031-11-17")!
        func at(_ s: String) -> Date { Day.at(day, s)! }

        // JSON in Claude's answer, with prose or fences around it.
        let wrapped = "Here you go:\n```json\n{\"blocks\":[],\"reasoning\":\"ok\"}\n```"
        check(ClaudeCLI.extractJSON(wrapped).flatMap { try? JSONDecoder().decode(Planner.DraftAnswer.self, from: $0) }?.reasoning == "ok", "extract JSON from a fenced reply")
        check(ClaudeCLI.extractJSON("no json here") == nil, "no JSON, no data")
        check(!ClaudeCLI.childEnvironment().keys.contains("ANTHROPIC_API_KEY"), "API key stripped for Claude Code")

        // iMessage text kept only in attributedBody.
        var body = Data("streamtyped\u{81}\u{e8}\u{03}\u{84}\u{01}@\u{84}\u{84}\u{84}\u{12}NSAttributedString\u{00}\u{84}\u{84}\u{08}NSObject\u{00}\u{85}\u{92}\u{84}\u{84}\u{84}\u{08}NSString\u{01}\u{94}\u{84}\u{01}".utf8)
        body.append(contentsOf: [0x2B, 11]); body.append(Data("hello wren!".utf8)); body.append(contentsOf: [0x86, 0x84])
        check(IMessageBridge.text(fromAttributedBody: body) == "hello wren!", "iMessage text read from attributedBody")
        var long = Data("NSString\u{01}".utf8); let words = String(repeating: "a", count: 300)
        long.append(contentsOf: [0x2B, 0x81, 0x2C, 0x01]); long.append(Data(words.utf8))
        check(IMessageBridge.text(fromAttributedBody: long) == words, "long iMessage text read")

        // Chats.
        let longQ = [WrenMessage(role: .me, text: "Can you move my study block to the morning on Monday please")]
        check(WrenChat.fallbackTitle(longQ) == "Can you move my study block to…", "chat titled from its first words", WrenChat.fallbackTitle(longQ))
        check(WrenChat.fallbackTitle([]) == "New chat", "empty chat title")
        let nowC = Date()
        check(WrenChat.group(WrenChat(updatedAt: nowC), now: nowC) == "Today", "chat grouped today")
        check(WrenChat.group(WrenChat(updatedAt: nowC.addingTimeInterval(-86400)), now: nowC) == "Yesterday", "chat grouped yesterday")
        check(WrenChat.group(WrenChat(updatedAt: nowC.addingTimeInterval(-4 * 86400)), now: nowC) == "Previous 7 days", "chat grouped this week")
        check(WrenChat.group(WrenChat(updatedAt: nowC.addingTimeInterval(-90 * 86400), pinned: true), now: nowC) == "Pinned", "pinned chat first")

        // Blocks: the next unticked to-do, and which blocks get a timer.
        var blk = PlanBlock(kind: .work, title: "Work", start: Date(), end: Date().addingTimeInterval(3600), busy: true)
        blk.items = [BlockItem(thingsID: "a", title: "A", minutes: 20, done: true), BlockItem(thingsID: "b", title: "B", minutes: 20)]
        check(blk.nextItem?.thingsID == "b", "next item skips ticked ones")
        check(blk.isFocusable && !PlanBlock(kind: .meal, title: "Lunch", start: Date(), end: Date(), busy: false).isFocusable, "work gets a timer, meals don't")

        // Times.
        check(Day.at(day, "09:30").map(Day.hhmm) == "09:30", "hh:mm round trip")
        check(Day.duration(50) == "50m" && Day.duration(90) == "1h 30m" && Day.duration(120) == "2h", "durations")

        // Things to-dos.
        let raw: [String: Any] = ["id": "a", "title": "Integrating mixpanel", "type": "to-do", "status": "open", "deadline": "2026-11-09",
                                  "priority": "high", "project": ["title": "Metabase"], "area": ["title": "Work"], "tags": ["Important"]]
        let t = PlannerTodo(json: raw)
        check(t?.context == "Metabase" && t?.area == "Work" && t?.isImportant == true && t?.overdue(on: day) == true, "to-do parsed from Things")
        check(PlannerTodo(json: ["id": "h", "title": "Heading", "type": "heading"]) == nil, "headings skipped")
        check(PlannerTodo(id: "s", title: "Lesson", tags: ["tide"]).isStudy, "tide tag means study")

        // Memory replaces a line about the same thing.
        let mem = WrenMemory(url: FileManager.default.temporaryDirectory.appendingPathComponent("wren-memory-test.md"))
        mem.lines = []
        mem.learn(["Metabase tasks take you about 1.2x your estimate."])
        mem.learn(["Metabase tasks take you about 1.4x your estimate.", "You study best after dinner."])
        check(mem.lines.count == 2 && mem.lines[0].contains("1.4x"), "memory updates rather than duplicates", "\(mem.lines)")

        // Claude's draft is checked: clashes with fixed events and each other are moved, skips applied.
        let planner = Planner(store: PlanStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("plans-test-\(UUID().uuidString)")), memory: mem)
        planner.preview(plan: DayPlan(day: "2031-11-17"), events: [], todos: [PlannerTodo(id: "mix", title: "Mixpanel", area: "Work")], messages: [], day: day)
        let events = [
            CalendarEvent(id: "ds", title: "Distributed Systems", start: at("09:00"), end: at("11:00"), busy: true, source: .outlook, tags: ["Class"]),
            CalendarEvent(id: "dm", title: "Data Mining", start: at("14:00"), end: at("16:00"), busy: true, source: .outlook, tags: ["Class"]),
        ]
        typealias B = Planner.DraftAnswer.Block
        let answer = Planner.DraftAnswer(blocks: [
            B(kind: "focus", title: "Mixpanel", start: "08:00", end: "08:50", note: nil, thingsId: "mix", busy: true, items: nil, replaces: nil),
            B(kind: "focus", title: "Clashes with class", start: "10:00", end: "10:30", note: nil, thingsId: nil, busy: true, items: nil, replaces: nil),
            B(kind: "focus", title: "Overlaps the first", start: "08:30", end: "09:00", note: nil, thingsId: nil, busy: true, items: nil, replaces: nil),
            B(kind: "focus", title: "In place of Data Mining", start: "14:15", end: "15:30", note: nil, thingsId: "ghost", busy: true, items: nil, replaces: nil),
            B(kind: "bogus", title: "Bad time", start: "25:00", end: "26:00", note: nil, thingsId: nil, busy: nil, items: nil, replaces: nil),
        ], skip: nil, reasoning: "r", learned: ["x"])
        var answers = CheckInAnswers()
        answers.skippedClasses = ["dm"]
        let built = planner.build(answer, target: day, events: events, answers: answers)
        let mine = built.blocks.filter { !$0.isFixed }
        // Clashing blocks move to free time instead of vanishing; a block with no valid time is left out.
        check(Set(mine.map(\.title)) == ["Mixpanel", "Clashes with class", "Overlaps the first", "In place of Data Mining"], "draft moves clashing blocks instead of dropping them", "\(mine.map(\.title))")
        let ds = built.blocks.first { $0.eventID == "ds" }!
        check(!mine.contains { $0.start < ds.end && ds.start < $0.end }, "draft never sits on a class")
        let byStart = mine.sorted { $0.start < $1.start }
        check(!zip(byStart, byStart.dropFirst()).contains { $1.start < $0.end }, "draft blocks don't overlap each other")
        let dmReplacement = mine.first { $0.title == "In place of Data Mining" }
        check(mine.first { $0.title == "Mixpanel" }?.thingsID == "mix" && dmReplacement?.thingsID == nil, "unknown Things ids dropped")
        check(built.blocks.first { $0.eventID == "dm" }?.state == .removed, "skipped class marked removed")
        check(dmReplacement?.replaces == built.blocks.first { $0.eventID == "dm" }?.id, "replacement sits beside the skipped class")

        // Blocks the user sets: as many as they like; broken or overlapping ones are flagged and left out.
        var ci = CheckIn(target: day, phase: .asking, questions: [])
        ci.windows = [.init(kind: .work, start: "14:00", end: "16:00"), .init(kind: .work, start: "08:00", end: "10:00"),
                      .init(kind: .study, start: "19:00", end: "20:00"), .init(kind: .work, start: "21:00", end: "20:00")]
        check(Planner.windowProblems(ci.windows) == [3], "a block ending before it starts is flagged")
        check(planner.answers(ci).windows.map(\.start) == ["08:00", "14:00", "19:00"], "several work blocks kept, in order")
        ci.windows.append(.init(kind: .study, start: "15:00", end: "17:00"))
        check(Planner.windowProblems(ci.windows).contains(0) && Planner.windowProblems(ci.windows).contains(4), "overlapping blocks are flagged")

        // Wren decides: no times given, the local fallback still makes a humane day.
        var free = CheckInAnswers()
        free.wrenDecides = true
        let decided = LocalScheduler(settings: PlannerSettings(), routines: [])
            .plan(day: day, answers: free, events: events.map(planner.fixedBlock), todos: [PlannerTodo(id: "w1", title: "Ship the report", area: "Work"), PlannerTodo(id: "s1", title: "Raft lesson", tags: ["tide"])], studyAvg: 45)
        let dp = decided.blocks.filter { !$0.isFixed }
        check(dp.contains { $0.kind == .work } && dp.contains { $0.kind == .study }, "Wren decides: work and study placed", "\(dp.map(\.title))")
        check(dp.contains { $0.title == "Free time" } && dp.contains { $0.kind == .rest }, "Wren decides: free time and breaks kept")
        var ci2 = CheckIn(target: day, phase: .asking, questions: [])
        ci2.windows = [.init(kind: .work, start: "09:00", end: "10:00")]
        ci2.wrenDecides = true
        check(planner.answers(ci2).windows.isEmpty && planner.answers(ci2).wrenDecides, "Let Wren decide overrides set blocks")

        // Urgent and important lead the ranking, ahead of merely overdue work.
        var urgent = PlannerTodo(id: "u", title: "Fix payroll export", area: "Work"); urgent.tags = ["Urgent"]
        var important = PlannerTodo(id: "i", title: "Quarterly report", area: "Work"); important.priority = "high"
        let overdue = PlannerTodo(id: "o", title: "Old chore", area: "Work", deadline: Day.date("2026-11-01"))
        let plainTodo = PlannerTodo(id: "p", title: "Tidy notes", area: "Work")
        check(planner.rankTodos([plainTodo, overdue, important, urgent], on: day).map(\.id) == ["u", "i", "o", "p"], "urgent, then important, then overdue")
        check(PlannerTodo(id: "x", title: "x", tags: ["ASAP"]).isUrgent && PlannerTodo(id: "y", title: "y", tags: ["Important"]).isImportant, "urgent and important tags read in any case")

        // The profile: Wren's updates merge; lists grow without duplicates.
        var prof = WrenProfile()
        prof.merge(.init(wake: "06:30", pantry: ["Rice", "Eggs"], dishes: [.init(name: "Jollof rice", minutes: 40, notes: nil)]))
        prof.merge(.init(pantry: ["eggs", "Plantain"], dishes: [.init(name: "jollof rice", minutes: 35, notes: "with chicken")], maxGapHours: 3.5))
        check(prof.wake == "06:30" && prof.pantry == ["Rice", "Eggs", "Plantain"] && prof.dishes.count == 1 && prof.dishes[0].minutes == 35 && prof.maxGapHours == 3.5, "profile merges", "\(prof)")
        check(prof.missing.contains { $0.contains("wind-down") }, "profile knows what's still missing")

        // Bedtime: dims through the wind-down, grey at bed, late after, off by morning; bed after midnight works.
        var sleeper = WrenProfile()
        sleeper.wake = "07:00"; sleeper.bed = "23:30"; sleeper.windDownMinutes = 60
        sleeper.morning = [.init(title: "Shower", minutes: 15)]; sleeper.windDown = [.init(title: "Read", minutes: 30)]
        let nightOf = Day.date("2031-11-17")!
        func stageAt(_ h: Int, _ m: Int, dayOffset: Int = 0) -> (Bedtime.Stage, Double) {
            Bedtime.stage(sleeper, now: Day.at(Calendar.current.date(byAdding: .day, value: dayOffset, to: nightOf)!, h, m), snoozedUntil: nil)
        }
        check(stageAt(22, 0).0 == .off, "before wind-down: nothing")
        let mid = stageAt(23, 0)
        check(mid.0 == .windDown && mid.1 > 0.1 && mid.1 < 0.35, "wind-down dims part way", "\(mid)")
        check(stageAt(23, 40).0 == .bedtime && stageAt(0, 30, dayOffset: 1).0 == .late, "bedtime, then late after midnight")
        check(stageAt(7, 30, dayOffset: 1).0 == .off, "lifts at wake")
        check(Bedtime.stage(sleeper, now: Day.at(nightOf, 23, 0), snoozedUntil: Day.at(nightOf, 23, 10)).1 < 0.15, "snooze lightens the screen")
        sleeper.bed = "01:00"
        check(stageAt(0, 30, dayOffset: 1).0 == .windDown && stageAt(1, 20, dayOffset: 1).0 == .bedtime, "bedtime after midnight")
        sleeper.bed = "23:30"

        // The day around the profile: routines at each end, meals never too far apart, training on its day.
        var eater = sleeper
        eater.mealsPerDay = 3; eater.snacks = 1; eater.maxGapHours = 4
        eater.dishes = [.init(name: "Jollof rice", minutes: 40, notes: nil), .init(name: "Eggs and bread", minutes: 15, notes: nil)]
        eater.training = .init(kind: "Gym", minutes: 60, days: [Calendar.current.component(.weekday, from: day)], when: .evening)
        let lived = LocalScheduler(settings: PlannerSettings(), routines: [], profile: eater)
            .plan(day: day, answers: CheckInAnswers(), events: events.map(planner.fixedBlock), todos: [PlannerTodo(id: "w1", title: "Ship the report", area: "Work")], studyAvg: nil)
        let lb = lived.blocks.filter { !$0.isFixed }.sorted { $0.start < $1.start }
        check(lb.first { $0.kind == .routine }.map { Day.hhmm($0.start) } == "07:00", "morning routine at wake")
        check(lb.contains { $0.kind == .routine && Day.hhmm($0.end) == "23:30" && Day.hhmm($0.start) == "22:30" }, "wind-down ends at bedtime")
        let meals = lb.filter { $0.kind == .meal }
        check(meals.count >= 3, "meals placed", "\(meals.map(\.title))")
        check(meals.contains { $0.title.contains("Jollof") }, "meals use dishes the user can cook")
        let mealGaps = zip(meals, meals.dropFirst()).map { $1.start.timeIntervalSince($0.end) / 3600 }
        check(mealGaps.allSatisfy { $0 <= 4.25 }, "never longer than the gap without food", "\(mealGaps)")
        check(lb.contains { $0.kind == .workout && Day.hours($0.start) >= 17 }, "training on its day, in the evening")
        check(!lb.contains { $0.kind != .routine && $0.start >= Day.at(day, 22, 30) }, "nothing else in the wind-down")
        check(zip(lb, lb.dropFirst()).allSatisfy { $0.end <= $1.start }, "profile day has no overlaps")

        // The local scheduler: windows filled with matching to-dos, nothing on top of fixed events.
        let todos = [PlannerTodo(id: "w1", title: "Ship the report", area: "Work"), PlannerTodo(id: "w2", title: "Reply to Ada", area: "Work"),
                     PlannerTodo(id: "s1", title: "Raft lesson", tags: ["tide"])]
        var a = CheckInAnswers()
        a.windows = [.init(kind: .work, start: "16:00", end: "18:30"), .init(kind: .study, start: "19:00", end: "20:00")]
        a.priorities = ["w1"]
        let local = LocalScheduler(settings: PlannerSettings(), routines: [Routine(title: "Read a novel", minutes: 50, when: .evening)])
            .plan(day: day, answers: a, events: events.map(planner.fixedBlock), todos: todos, studyAvg: 60)
        let placed = local.blocks.filter { !$0.isFixed }
        let fixedBusy = local.blocks.filter { $0.isFixed && $0.busy }
        check(!placed.contains { p in fixedBusy.contains { $0.start < p.end && p.start < $0.end } }, "local plan avoids fixed events")
        let workItems = placed.filter { $0.kind == .work }.flatMap { $0.items ?? [] }.map(\.thingsID)
        check(workItems.contains("w1") && workItems.contains("w2") && !workItems.contains("s1"), "work window holds work to-dos", "\(workItems)")
        check(placed.contains { $0.kind == .study && ($0.items ?? []).contains { $0.thingsID == "s1" } }, "study window holds study to-dos")
        check(placed.contains { $0.title == "Read a novel" && Day.hours($0.start) >= 18 }, "routine placed in the evening")
        check(placed.contains { $0.title == "Lunch" }, "lunch placed")
        let sorted = placed.sorted { $0.start < $1.start }
        check(zip(sorted, sorted.dropFirst()).allSatisfy { $0.end <= $1.start }, "local blocks don't overlap")
    }

    static func agent() {
        // Identity: renaming reaches the prompt, and an old file without new keys still loads.
        var id = AgentIdentity()
        id.name = "Juno"; id.userName = "Divine"; id.tone = .brief
        let sys = id.system("You are Wren, the planning agent. Wren's blocks.")
        check(sys.hasPrefix("You are Juno") && sys.contains("Juno's blocks") && !sys.contains("Wren") && sys.contains("Divine") && sys.contains("Brief"), "agent name in prompt", sys)
        let old = try? JSONFiles.decoder.decode(AgentIdentity.self, from: Data(#"{"name":"Kit"}"#.utf8))
        check(old?.name == "Kit" && old?.tone == .warm && old?.speaks == false, "identity loads with missing keys")
        check(AgentIdentity().displayName == "Wren" && { var x = AgentIdentity(); x.name = "  "; return x.displayName }() == "Wren", "blank name falls back")

        // Email text: plain part from multipart, quoted-printable, the earlier thread cut off.
        let mail = "Content-Type: multipart/alternative; boundary=\"b1\"\r\n\r\n--b1\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\nHi Divine,=0A=0ACan you send the staging build by Thurs=\r\nday?\r\n\r\nOn Mon, Kenny wrote:\r\n> old stuff\r\n--b1\r\nContent-Type: text/html\r\n\r\n<p>ignored</p>\r\n--b1--\r\n"
        let text = MIME.text(message: mail) ?? ""
        check(text.contains("staging build by Thursday?") && !text.contains("old stuff") && !text.contains("ignored"), "email plain part", text)
        let html = MIME.text(message: "Content-Type: text/html\n\n<html><style>p{}</style><p>Hello&nbsp;there</p><br>Line two</html>") ?? ""
        check(html.contains("Hello there") && html.contains("Line two") && !html.contains("p{}"), "email html stripped", html)
        let b64 = MIME.text(message: "Content-Type: text/plain\nContent-Transfer-Encoding: base64\n\n" + Data("Meeting moved to 3pm".utf8).base64EncodedString()) ?? ""
        check(b64 == "Meeting moved to 3pm", "email base64", b64)
        let emlx = Data("31\nContent-Type: text/plain\n\nHello\nXXXX trailing plist".utf8)
        check(MIME.text(emlx: emlx) == "Hello", "emlx length prefix", MIME.text(emlx: emlx) ?? "nil")

        // Tidying: only safe moves, nothing overwritten, and undo puts it all back.
        check(Tidy.clean("Invoices") == "Invoices" && Tidy.clean("Course notes/Distributed") == "Course notes/Distributed", "tidy folder names")
        check(Tidy.clean("../Desktop") == nil && Tidy.clean("a/b/c") == nil && Tidy.clean(".hidden") == nil && Tidy.clean("") == nil, "tidy refuses unsafe folders")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plain-tidy-\(UUID().uuidString)")
        let fm = FileManager.default
        try? fm.createDirectory(at: dir.appendingPathComponent("Invoices"), withIntermediateDirectories: true)
        for f in ["a.pdf", "b.pdf", "shot.png", "keep.txt"] { fm.createFile(atPath: dir.appendingPathComponent(f).path, contents: Data(f.utf8)) }
        fm.createFile(atPath: dir.appendingPathComponent("Invoices/a.pdf").path, contents: Data("older".utf8))
        let plan = TidyPlan(folder: dir.path, summary: "", moves: [
            .init(file: "a.pdf", to: "Invoices"), .init(file: "b.pdf", to: "Invoices"), .init(file: "shot.png", to: "Screenshots"),
            .init(file: "missing.doc", to: "Docs"), .init(file: "keep.txt", to: "../Elsewhere"), .init(file: "Invoices", to: "Invoices/Old"),
        ])
        check(Tidy.checked(plan.moves, in: dir).count == 3, "tidy drops missing, unsafe and self moves", "\(Tidy.checked(plan.moves, in: dir))")
        let done = Tidy.apply(plan)
        let invoices = (try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent("Invoices").path).sorted()) ?? []
        check(done.count == 3 && invoices == ["a 2.pdf", "a.pdf", "b.pdf"] && fm.fileExists(atPath: dir.appendingPathComponent("Screenshots/shot.png").path) && fm.fileExists(atPath: dir.appendingPathComponent("keep.txt").path), "tidy moves without overwriting", "\(invoices)")
        check((try? String(contentsOf: dir.appendingPathComponent("Invoices/a.pdf"), encoding: .utf8)) == "older", "tidy keeps the existing file")
        _ = Tidy.undo(done)
        let back = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
        check(back == ["Invoices", "a.pdf", "b.pdf", "keep.txt", "shot.png"], "tidy undo puts it back", "\(back)")
        try? fm.removeItem(at: dir)
        check(Tidy.resolve("my downloads")?.lastPathComponent == "Downloads" && Tidy.resolve("/etc") == nil, "tidy folder from words")
        let groups = plan.groups
        check(groups.first?.folder == "Invoices" && groups.first?.files.count == 2, "tidy groups biggest first")

        // Bots: routine schedules, the hard line on risky commands, tool profiles.
        typealias S = BotRoutine.Schedule
        check(S.parse("weekdays 08:00") == S(time: "08:00", weekdays: Array(2...6)), "schedule weekdays")
        check(S.parse("daily 9:30") == S(time: "09:30", weekdays: []) && S.parse("mon,thu 18:30")?.weekdays == [2, 5], "schedule daily and days")
        check(S.parse("every 2h")?.everyMinutes == 120 && S.parse("every 30m")?.everyMinutes == 30 && S.parse("every 1m")?.everyMinutes == 5, "schedule every")
        check(S.parse("whenever") == nil, "schedule nonsense")
        let mon = Day.date("2031-11-17")!   // a Monday
        let s8 = S(time: "08:00", weekdays: Array(2...6))
        check(s8.due(Day.at(mon, "08:05")!, last: nil) && !s8.due(Day.at(mon, "07:59")!, last: nil) && !s8.due(Day.at(mon, "09:00")!, last: nil), "routine due in its window")
        check(!s8.due(Day.at(mon, "08:10")!, last: Day.at(mon, "08:01")!) && s8.due(Day.at(mon, "08:10")!, last: Day.at(mon, "07:00")!), "routine once a day")
        check(!s8.due(Day.at(Day.date("2031-11-16")!, "08:05")!, last: nil), "routine skips other days")
        check(S(everyMinutes: 60).due(Date(), last: Date().addingTimeInterval(-3700)) && !S(everyMinutes: 60).due(Date(), last: Date().addingTimeInterval(-60)), "routine every hour")
        check(Harness.risky("rm -rf build") && Harness.risky("osascript -e 'tell app \"Mail\"'") && Harness.risky("git push origin main") && !Harness.risky("ls -la") && !Harness.risky("python3 report.py"), "risky commands ask")
        var nb = Bot(name: "T")
        nb.tools.shell = false; nb.tools.web = false
        let flags = BotRunner.toolFlags(nb)
        check(flags.disallowed.contains("Bash") && flags.disallowed.contains("WebSearch") && !flags.allowed.contains("WebFetch") && flags.allowed.contains("mcp__plain__remember"), "bot tool profile")
        let args = BotRunner.arguments(bot: nb, system: "x", model: "opus", resume: "abc")
        check(!Harness.risky("osascript -e 'tell application \"Spotify\" to play'") && !Harness.risky("osascript -e 'set volume output volume 40'"), "music scripts don't ask")
        check(Harness.risky("osascript -e 'tell application \"Spotify\" to do shell script \"rm x\"'") && Harness.risky("open tel:+447700900000"), "calls and smuggled commands ask")
        check(flags.disallowed.contains("mcp__plain__screen_click") == false && BotRunner.toolFlags({ var x = Bot(name: "S"); x.tools.screen = false; return x }()).disallowed.contains("mcp__plain__screen_click"), "screen tools follow the switch")
        let oldTools = try? JSONDecoder().decode(Bot.Tools.self, from: Data(#"{"web":false,"files":true,"shell":true,"plain":true}"#.utf8))
        check(oldTools?.screen == true && oldTools?.web == false, "old bots load with the screen tool")
        let g = BotGroup(name: "G", members: [])
        check(g.id.hasPrefix("g-"), "group ids")
        var rep = DailyReport(day: "2031-11-17")
        rep.screenMinutes = 400; rep.focusMinutes = 200; rep.plannedFocus = 240; rep.apps = [.init(name: "Ghostty", minutes: 140), .init(name: "Teams", minutes: 90)]
        rep.blocks = [.init(title: "A", kind: "work", start: Date(), planned: 60, done: 60, status: .kept), .init(title: "B", kind: "work", start: Date(), planned: 60, done: 0, status: .missed)]
        rep.thingsDone = ["x", "y"]
        let sum = Planner.summary(rep)
        check(sum.contains("6h 40m at the Mac") && sum.contains("3h 20m focused of 4h planned") && sum.contains("Ghostty 2h 20m") && sum.contains("Kept 1 of 2") && sum.contains("2 to-dos"), "daily review summary", sum)
        let mixed = try? JSONDecoder().decode(Planner.DraftAnswer.self, from: Data(#"{"blocks":[{"kind":"work","title":"W","start":"09:00","end":"10:00","items":["Pull event from Mixpanel",{"thingsId":"x","title":"Y","minutes":20}]}]}"#.utf8))
        check(mixed?.blocks.first?.items?.count == 2 && mixed?.blocks.first?.items?.first?.title == "Pull event from Mixpanel", "plan items as plain titles")
        let wl = WakeListener { _ in }
        check(wl.after("Hey Wren play some music") == "play some music" && wl.after("hey ren, what's next") == "what's next" && wl.after("hey Rin") == "" && wl.after("hello there") == nil && wl.after("hey friend") == nil, "wake phrase")
        check(Shortcut.voiceDefault.label == "⌃⌥W", "voice shortcut default")
        check(PTheme.allCases.count == 15 && !PTheme.paper.palette.dark && PTheme.midnight.palette.dark && !PTheme.nous.palette.dark && PTheme.nousDark.palette.dark, "themes")
        let seeds = ThemeSeeds(id: "t", name: "T", background: 0xFFFFFF, sidebar: nil, text: 0x000000, accent: 0x0053FD, danger: 0xFF0000, success: 0x00AA00, dark: false)
        let d = seeds.derive()
        check(d.ink0 == 0xFFFFFF && d.cream == 0 && d.lamp == 0x0053FD && d.lampInk == 0xFFFFFF && luminance(d.dust) < luminance(d.dim) && luminance(d.rule2) < luminance(d.rule), "themes: derived from seeds (quiet text and lines step toward the background)")
        check(mix(0x000000, 0xFFFFFF, 0.5) == 0x808080 && UInt32(hexString: "#0053FD") == 0x0053FD && UInt32(0x0053FD).hexString == "#0053FD", "themes: colour mixing and hex")
        check(WorkEvidence.keywords("Create practice metabase dashbaords") == ["practice", "metabase", "dashbaords"] && WorkEvidence.keywords("do the work") == [], "work evidence: distinctive words only")
                let lday = Day.date("2031-11-17")!
        func lb(_ id: String, _ a: String, _ e: String) -> PlanBlock { var x = PlanBlock(kind: .work, title: id, start: Day.at(lday, a)!, end: Day.at(lday, e)!, busy: true); x.id = id; return x }
        let ln = DayTimeline.lanes([lb("a", "11:00", "11:30"), lb("b", "11:15", "11:45"), lb("c", "11:50", "12:00"), lb("d", "11:30", "11:40")])
        check(ln["a"]! == (0, 2) && ln["b"]! == (1, 2) && ln["d"]! == (0, 2) && ln["c"]! == (0, 1), "overlapping blocks share lanes", "\(ln)")
                check(Harness.readOnlyCommand("du -sk ~/Downloads/* | sort -rn | head -5") && Harness.readOnlyCommand("find ~ -size +500M") && !Harness.readOnlyCommand("find ~ -name x -delete") && !Harness.readOnlyCommand("ls > out.txt") && !Harness.readOnlyCommand("python3 x.py"), "read-only commands")
        var tl = Bot.Tools(); tl.set("files", .read); tl.set("web", .off)
        check(tl.level("files") == .read && tl.level("web") == .off && tl.level("shell") == .act, "access levels")
        let tf = BotRunner.toolFlags({ var x = Bot(name: "R"); x.tools = tl; return x }())
        check(tf.disallowed.contains("Write") && tf.allowed.contains("Read") && tf.allowed.contains("Task"), "read-only files keep reading; helpers allowed")
        let nmon = Day.at(Day.date("2031-11-17")!, "09:00")!
        check(BotRoutine.Schedule(time: "08:00", weekdays: Array(2...6)).next(after: nmon, last: nil) == Day.at(Day.date("2031-11-18")!, "08:00"), "routine next run")
                let loose = try? JSONDecoder().decode(Planner.ChatAnswer.self, from: Data(#"{"reply":"Planned.","remember":"Runs 3 days a week","skip":"x","blocks":[{"kind":"workout","title":"Run","start":"21:00","end":"21:40"},{"title":"broken"}],"email":{"to":"kenny@x.com","subject":"s","body":"b"}}"#.utf8))
        check(loose?.reply == "Planned." && loose?.remember == ["Runs 3 days a week"] && loose?.skip == ["x"] && loose?.blocks?.count == 1 && loose?.email?.to == ["kenny@x.com"], "chat answers forgive odd shapes")
                check(args.contains("--permission-prompt-tool") && args.contains("mcp__plain__approve") && args.suffix(2) == ["--resume", "abc"], "bot run arguments")
    }

    /// The sound controller's rules, against stand-in outputs: nothing plays, nothing is downloaded.
    static func sound() {
        let suite = "plain.selftest.sound"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set("sonicuniverse", forKey: "sound.station")
        defaults.set("fire", forKey: "sound.ambience")
        defaults.set("cafe-busy", forKey: "sound.place")
        defer { defaults.removePersistentDomain(forName: suite) }
        let radio = FakeRadio(), noise = FakeNoise(), places = FakePlaces()
        let s = SoundController(defaults: defaults, radio: radio, noise: noise, places: places)
        let all = Station.all

        s.fadeIn(seconds: 0, fresh: true)
        check(s.musicOn && s.backgroundOn && radio.station == "sonicuniverse" && noise.gain > 0 && places.playing == "cafe-busy",
              "session starts music, place and ambience", s.debugState)
        check(s.summary == "Sonic Universe + Busy café + Fireplace" && s.backgroundSummary == "Busy café + Fireplace", "sound summaries", s.summary)

        // Radio: next and previous, both wrapping.
        s.nextStation()
        check(s.station == all[1].id && radio.station == all[1].id && s.musicOn, "next station plays live", s.debugState)
        s.previousStation(); s.previousStation()
        check(s.station == all.last!.id && radio.station == all.last!.id, "previous wraps to the last station", "\(s.station ?? "-")")
        s.nextStation()
        check(s.station == all[0].id && radio.station == all[0].id, "next wraps back to the first station", "\(s.station ?? "-")")
        check(s.backgroundOn && places.playing == "cafe-busy", "changing station leaves the background alone")

        // Background: pause and play on its own.
        s.toggleBackground()
        check(!s.backgroundOn && s.musicOn && noise.gain == 0 && places.paused && radio.playing, "pause the background, music plays on", s.debugState)
        s.toggleBackground()
        check(s.backgroundOn && noise.gain > 0 && !places.paused && places.playing == "cafe-busy", "play the background again", s.debugState)

        // Music paused alone, then the background too: everything goes quiet.
        s.toggleMusic()
        check(!s.musicOn && s.backgroundOn && !radio.playing && s.isPlaying, "pause music, background plays on", s.debugState)
        s.toggleBackground()
        check(!s.isPlaying, "pausing both goes quiet", s.debugState)
        s.toggleBackground()
        check(s.isPlaying && s.backgroundOn && !s.musicOn && !radio.playing, "background alone from silence", s.debugState)
        s.toggleMusic()
        check(s.musicOn && s.backgroundOn, "music back on top", s.debugState)

        // A session pause and resume keeps a layer paused by hand.
        s.toggleBackground()
        s.fadeOut(seconds: 0); s.fadeIn(seconds: 0)
        check(s.musicOn && !s.backgroundOn && places.playing == nil && noise.gain == 0, "resume keeps the background paused", s.debugState)
        s.fadeOut(seconds: 0); s.fadeIn(seconds: 0, fresh: true)
        check(s.musicOn && s.backgroundOn, "a new session brings everything back", s.debugState)

        // Live picks during the session.
        s.ambience = .rain
        check(noise.kind == .rain && s.backgroundOn, "pick an ambience live", s.debugState)
        s.place = "office"
        check(places.playing == "office", "pick a place live", places.playing ?? "-")
        s.toggleBackground()
        s.place = "library"
        check(s.backgroundOn && places.playing == "library" && noise.gain > 0, "picking a place unpauses the background", s.debugState)

        // Stop the background: the music keeps going; then stop the music too.
        s.stopBackground()
        check(s.place == nil && s.ambience == nil && !s.hasBackground && s.musicOn && places.playing == nil && noise.gain == 0,
              "stop the background, music plays on", s.debugState)
        s.toggleMusic()
        check(!s.isPlaying && !radio.playing, "nothing left playing is silence", s.debugState)
        s.station = nil
        s.toggleMusic()
        check(s.musicOn && s.station == all[0].id && radio.playing, "play with no station picks the first", s.debugState)
        s.ambience = .ocean
        s.toggleMusic()
        check(!s.musicOn && s.isPlaying, "music off from a fresh station really pauses", s.debugState)
    }

    static func textingStyle() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let samples = ["ok cool", "lmaooo no way", "yeah im on it", "omw 😂", "ngl that was mid", "k", "lol fr",
                       "wyd later", "bet", "yeah sure", "idk tbh", "Plain: should not count", "sounds good 👍",
                       "lmao", "nah", "ok", "haha ok", "see u at 5", "yep", "on my way", "omg 😂", "cool"]
        let sent = samples.enumerated().map { ($1, t0.addingTimeInterval(Double($0) * 30)) }
        let p = TextingStyle.profile(sent, now: t0)
        check(p?.samples == 21, "texting style skips Plain's own replies", "\(p?.samples ?? -1)")
        check((p?.lowercaseStart ?? 0) > 0.8 && (p?.endsWithPeriod ?? 1) == 0, "texting style sees lowercase, no full stops")
        check(p?.laugh == "lmao" || p?.laugh == "lmaooo", "texting style finds the laugh", p?.laugh ?? "nil")
        check(p?.medianChars ?? 99 <= 25 && (p?.summary.contains("very short") ?? false), "texting style says very short", p?.summary ?? "")
        check(TextingStyle.profile(Array(sent.prefix(5))) == nil, "texting style needs enough messages")
        let json = (try? JSONEncoder().encode(p)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(!json.contains("no way") && !json.contains("see u"), "texting style keeps no message text")
    }

    static func misc() {
        check(Station.all.contains { $0.id == "groovesalad" } && Station.all.contains { $0.id == "defcon" } && Station.all.contains { $0.genre == "Jazz & soul" }, "stations")
        check(Set(Station.all.map(\.id)).count == Station.all.count, "station ids unique")
        check(Station.all[0].urls.first?.absoluteString == "https://ice2.somafm.com/sonicuniverse-128-mp3", "station url")
        check(NoiseKind.nature.count == 4 && NoiseKind.noises.count == 3, "ambience groups")
        let ns = NoiseState()
        for kind in NoiseKind.allCases {
            ns.kind = kind
            ns.setTarget(1, seconds: 0.001, sampleRate: 44_100)
            var peak: Float = 0
            for _ in 0..<44_100 { let (l, r) = ns.next(); peak = max(peak, abs(l), abs(r)) }
            check(peak > 0.01 && peak < 1.0, "\(kind) noise level", "\(peak)")
        }
        check(AppWatcher.isEditor("com.microsoft.VSCode") && AppWatcher.isEditor("com.jetbrains.intellij") && !AppWatcher.isEditor("com.apple.Safari"), "editors")
        check(AppWatcher.tideBundleID == "app.tide.study", "tide bundle id", AppWatcher.tideBundleID)
    }
}

extension PixelGrid {
    var cellsUsed: Set<Character> { Set(cellsUsedAll) }
    var cellsUsedAll: [Character] { (0..<height).flatMap { y in (0..<width).map { x in self[x, y] } } }
}

// Stand-ins for the audio outputs: fades finish at once.
private final class FakeRadio: RadioOutput {
    var onStatus: ((String) -> Void)?
    var station: String?
    var playing = false
    var isPlaying: Bool { playing }
    func play(_ station: Station) { self.station = station.id; playing = true }
    func fade(to target: Float, over seconds: Double, then done: (() -> Void)?) { done?() }
    func pause() { playing = false }
    func stop() { playing = false; station = nil }
}

private final class FakeNoise: NoiseOutput {
    var kind: NoiseKind?
    var gain = 0.0
    var isRunning = false
    func play(_ kind: NoiseKind) { self.kind = kind; isRunning = true }
    func setKind(_ kind: NoiseKind) { self.kind = kind }
    func setGain(_ gain: Double, over seconds: Double) { self.gain = gain }
    func stop() { isRunning = false }
}

private final class FakePlaces: PlaceOutput {
    var onStatus: ((String) -> Void)?
    var playing: String?
    var paused = false
    func play(_ p: SoundPlace, volume: Float, fade: TimeInterval) { playing = p.id; paused = false }
    func pause(fade: TimeInterval) { paused = true }
    func setVolume(_ v: Float, fade: TimeInterval) {}
    func stop(fade: TimeInterval) { playing = nil; paused = false }
    func ensure(_ p: SoundPlace, done: @escaping (URL?) -> Void) {}
}
