import Foundation

/// What Wren's tools need from the planner: editing blocks by name, the class channel, and today's
/// record of the Mac.
extension Planner {
    func removeTodo(_ id: String) { setTodos(todos.filter { $0.id != id }) }

    /// The WhatsApp chat that is the school class channel ("" means find it by name).
    var classChannel: String {
        get { UserDefaults.standard.string(forKey: "classChannel") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "classChannel"); objectWillChange.send() }
    }

    /// One of Wren's blocks on a day, by id or title words.
    func findBlock(_ q: String, in plan: DayPlan) -> PlanBlock? {
        let mine = plan.blocks.filter { !$0.isFixed && $0.state != .removed }
        if let b = mine.first(where: { $0.id == q }) { return b }
        if let b = mine.first(where: { $0.title.caseInsensitiveCompare(q) == .orderedSame }) { return b }
        let ranked = TaskSearch.rank(q, in: mine.map { ThingsTask(id: $0.id, title: $0.title, context: $0.note) })
        return ranked.first.flatMap { r in mine.first { $0.id == r.id } }
    }

    /// Changes one block on a day's plan (and its calendar event, if it has one). `change` returns a
    /// problem in words, or nil.
    func editBlock(_ q: String, on date: Date, _ change: (inout PlanBlock) -> String?) async -> ToolResult {
        let key = Day.key(date)
        guard var p = store.load(key) ?? (Day.key(day) == key ? plan : nil), let found = findBlock(q, in: p),
              let i = p.blocks.firstIndex(where: { $0.id == found.id }) else {
            return .fail("No block matching \"\(q)\" on \(Day.dayLabel(date)).")
        }
        if let why = change(&p.blocks[i]) { return .fail(why) }
        let b = p.blocks[i]
        // Whatever it now overlaps (other than events) moves out of the way.
        let others = p.blocks.enumerated().filter { $0.offset != i && !$0.element.isFixed && $0.element.state != .removed && $0.element.start < b.end && b.start < $0.element.end }
        if !others.isEmpty {
            var repair = repairer(for: date, now: Date())
            repair.walls = p.blocks.enumerated().filter { $0.offset == i || $0.element.isFixed && $0.element.busy && $0.element.state != .removed || $0.element.happened }.map(\.element)
            let moved = repair.place(others.map(\.element).filter { !$0.happened })
            let ids = Set(others.map(\.element.id))
            p.blocks = p.blocks.filter { !ids.contains($0.id) || $0.happened } + moved.placed
            p.blocks.sort { $0.start < $1.start }
        }
        if let id = b.eventID, let acct = writeAccount { try? await acct.update(id, b) }
        store.save(p)
        await MainActor.run { self.showSaved(p); self.rebuildAgenda() }
        return .done("Moved \(b.title) to \(Day.range(b.start, b.end))")
    }

    func removeBlock(_ q: String, on date: Date) async -> ToolResult {
        let key = Day.key(date)
        guard var p = store.load(key), let b = findBlock(q, in: p) else { return .fail("No block matching \"\(q)\" on \(Day.dayLabel(date)).") }
        p.blocks.removeAll { $0.id == b.id }
        if let id = b.eventID, let acct = writeAccount { try? await acct.delete(id) }
        store.save(p)
        await MainActor.run { self.showSaved(p); self.rebuildAgenda() }
        return .done("Took \(b.title) off \(Day.dayLabel(date))")
    }

    /// Wren's own layout of a day, checked and saved; the answer is what was saved, so Wren can't describe a
    /// different day from the one on the calendar.
    func setDay(_ date: Date, blocks: [DraftAnswer.Block], rules: [PlanRequirement]) async -> ToolResult {
        let key = Day.key(date)
        let evs = await events(on: date)
        let base = store.load(key) ?? DayPlan(day: key)
        var next = build(DraftAnswer(blocks: blocks), target: date, events: evs, answers: base.answers)
        next.answers = base.answers
        await MainActor.run { self.targetEvents = evs; self.planRules[key] = rules.isEmpty ? nil : rules; self.discardPending() }
        await approve(next, quiet: true)
        guard let saved = store.load(key) else { return .fail("The plan didn't save.") }
        let now = Date()
        let lines = saved.blocks.filter { $0.state != .removed && $0.end > (Calendar.current.isDateInToday(date) ? now : .distantPast) }
            .sorted { $0.start < $1.start }
            .map { "- \(Day.hhmm($0.start))–\(Day.hhmm($0.end)) \($0.title)\($0.isFixed ? " [calendar]" : "")" }
        let checks = await MainActor.run { self.planChecks[key] ?? [] }
        let missed = saved.didntFit.map { "\nDidn't fit: \($0.joined(separator: ", "))" } ?? ""
        return .done("Saved \(Day.dayLabel(date)): \(lines.count) blocks",
                     "SAVED \(Day.dayLabel(date)) (this is what's on the calendar now; describe only this):\n" + lines.joined(separator: "\n") + missed
                     + (checks.isEmpty ? "" : "\nChecks:\n" + checks.map { "- \($0)" }.joined(separator: "\n")))
    }

    /// Keep-awake while agents work, and tomorrow's wake alarm on the phone once the evening comes.
    func agentDuties(_ now: Date) {
        let working = ClaudeSessions.recent(since: now.addingTimeInterval(-5 * 60), limit: 6).filter { $0.isWorking(now: now) }.map { "Claude Code (\($0.project))" }
            + Harness.shared.bots.filter { Harness.shared.isWorking($0.id) }.map(\.name)
        KeepAwake.shared.tick(now: now, agentsWorking: working)
        let d = UserDefaults.standard
        if d.object(forKey: "wakeAlarm") as? Bool ?? true, !profile.morning.isEmpty || d.string(forKey: "wakeAlarmTime") != nil,
           let at = Briefs.eveningTime(self, on: now), now >= at, d.string(forKey: "wakeAlarmSet") != Day.key(now) {
            d.set(Day.key(now), forKey: "wakeAlarmSet")
            let wake = d.string(forKey: "wakeAlarmTime") ?? profile.wake
            Task { _ = await Alarms.shared.setWakeAlarm(wake: wake, for: Day.tomorrow(after: now)) }
        }
    }

    /// What drift looks like right now: the block or timer you're meant to be on, if any.
    var workingOn: String? {
        if let p = app?.plan, app?.isRunning == true, app?.phase == .focus { return p.displayTitle }
        if let b = current(), b.isFocusable, !b.isDone { return b.nextItem?.title ?? b.title }
        return nil
    }

    /// Fills in records for recent days that don't have one yet, from the app time, focus sessions,
    /// plans and Claude Code transcripts Plain already has.
    func journalBackfill(days: Int = 7, now: Date = Date()) async {
        let segs = await MainActor.run { app?.appUsage.allSegments(now: now) ?? [] }
        let sessions = await MainActor.run { app?.store.sessions ?? [] }
        for n in 1...max(1, days) {
            guard let d = Calendar.current.date(byAdding: .day, value: -n, to: now) else { continue }
            let key = Day.key(d)
            if let old = MacJournal.load(key), old.activeMinutes > 0 { continue }
            let since = Calendar.current.startOfDay(for: d)
            let claude = ClaudeSessions.recent(since: since, limit: 40).filter { $0.updated < since.addingTimeInterval(28 * 3600) }
            let r = MacJournal.build(day: d, segments: segs, sessions: sessions, plan: store.load(key), claude: claude, now: now)
            if r.activeMinutes > 0 || !r.focus.isEmpty { MacJournal.save(r) }
        }
    }

    /// Today's record of the Mac, built now and saved.
    func journalToday(now: Date = Date()) async -> DayRecord {
        let segs = await MainActor.run { app?.appUsage.allSegments(now: now) ?? [] }
        let sessions = await MainActor.run { app?.store.sessions ?? [] }
        // Before the owner's wake-up it's still the day before, as far as the Mac day goes.
        let day = Day.ownerDay(now)
        let claude = ClaudeSessions.recent(since: Calendar.current.startOfDay(for: day))
        let r = MacJournal.build(day: day, segments: segs, sessions: sessions, plan: store.load(Day.key(day)), claude: claude, now: now)
        MacJournal.save(r)
        return r
    }
}

extension Planner {
    /// Plans a day from WHAT should happen (items with lengths and loose windows); code does the clock:
    /// fixed things (calendar, classes, routines, what's started) stay, the items flow into the free time,
    /// and the result is saved through the same checked path as every other plan.
    func placeDay(_ date: Date, items: [DayPlacer.Item]) async -> ToolResult {
        let key = Day.key(date), now = Date()
        let evs = await events(on: date)
        let old = store.load(key)
        let skeleton = build(DraftAnswer(blocks: []), target: date, events: evs, answers: old?.answers ?? .init())
        let today = Calendar.current.isDate(date, inSameDayAs: now)
        // What already happened or is under way stays where it is.
        let kept = (old?.blocks ?? []).filter { $0.source == .wren && $0.state != .removed && ($0.started || $0.done == true || (today && $0.start < now)) }
        let busy = (skeleton.blocks.filter { $0.state != .removed && ($0.busy || $0.kind == .class) } + kept).map { ($0.start, $0.end) }
        let bed = Day.at(date, profile.bed) ?? Day.at(date, 22)
        let windStart = profile.windDown.isEmpty ? bed : bed.addingTimeInterval(-Double(profile.windDownMinutes) * 60)
        let wake = Day.at(date, profile.wake) ?? Day.at(date, 7)
        var all = items.map { i -> DayPlacer.Item in
            // Meals near natural times: breakfast after the routine, lunch around 13:00, dinner around 19:00.
            guard i.kind == .meal, i.at == nil, i.target == nil else { return i }
            var m = i
            let t = i.title.lowercased()
            let after = wake.addingTimeInterval(Double(profile.morning.reduce(0) { $0 + $1.minutes }) * 60)
            m.target = t.contains("breakfast") ? after : t.contains("lunch") ? Day.at(date, 13) : (t.contains("dinner") || t.contains("supper")) ? Day.at(date, 19) : nil
            return m
        }
        // The morning routine and the wind-down are the day's edges, from the profile.
        let routineMin = profile.morning.reduce(0) { $0 + $1.minutes }
        if routineMin > 0, !items.contains(where: { $0.title.lowercased().contains("morning routine") }), wake > now {
            all.append(.init(title: "Morning routine: " + profile.morning.map { $0.title.lowercased() }.joined(separator: ", "), kind: .routine, minutes: routineMin, at: wake))
        }
        if !profile.windDown.isEmpty, windStart > now, !items.contains(where: { $0.title.lowercased().contains("wind") }) {
            all.append(.init(title: "Wind-down: " + profile.windDown.map { $0.title.lowercased() }.joined(separator: ", "), kind: .routine, minutes: Int(bed.timeIntervalSince(windStart) / 60), at: windStart))
        }
        var lo = wake
        if today { let soon = now.addingTimeInterval(5 * 60); lo = max(lo, Date(timeIntervalSince1970: (soon.timeIntervalSince1970 / 300).rounded(.up) * 300)) }
        let r = DayPlacer.place(all, busy: busy, lo: lo, hi: bed, on: date)
        let f = DateFormatter(); f.dateFormat = "HH:mm"; f.locale = Locale(identifier: "en_US_POSIX")
        // An item placed in parts is numbered, so each part is its own block ("… (1/2)").
        let parts = Dictionary(grouping: r.placed, by: \.item.title).mapValues(\.count)
        var seen: [String: Int] = [:]
        let blocks = r.placed.map { p -> DraftAnswer.Block in
            let n = parts[p.item.title] ?? 1
            seen[p.item.title, default: 0] += 1
            let title = n > 1 ? "\(p.item.title) (\(seen[p.item.title]!)/\(n))" : p.item.title
            return DraftAnswer.Block(kind: p.item.kind.rawValue, title: title, start: f.string(from: p.start), end: f.string(from: p.end),
                              note: p.item.note, thingsId: p.item.thingsID, busy: nil, items: nil, replaces: nil)
        }
        let saved = await setDay(date, blocks: blocks, rules: [])
        guard !r.unplaced.isEmpty else { return saved }
        let missing = r.unplaced.map { "- \($0.0.title) (\($0.0.minutes) min): \($0.1)" }.joined(separator: "\n")
        return .done((saved.step ?? "Saved") + " · \(r.unplaced.count) didn't fit", saved.text + "\nDIDN'T FIT (say so, and offer to drop something or move it to another day):\n" + missing)
    }
}
