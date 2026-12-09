import Foundation

/// The plan keeps itself current: every ten minutes while the user is up, Plain looks at the plan still ahead
/// against the calendar, classes, deadlines and what happened, and when something broke it makes a revised
/// plan (Replanner) and offers it. Nothing goes on the calendar until the user accepts it, unless they turned on
/// moving small things by themselves (planning.json: autoApplySmallMoves, off by default). It reads the
/// class chats and Teams for test dates, deadlines and requests to add to the plan (PlanCapture), the same way.
enum PlanWatch {
    /// One look at a time.
    nonisolated(unsafe) static var busy = false
    nonisolated(unsafe) static var lastCapture: Date?
}

extension Planner {
    /// The plan being kept current (the newest proposal still ahead that isn't a revision waiting for a yes),
    /// and a revision of it waiting for the user, if there is one.
    static func watchedPlan(now: Date) -> (base: RangeProposal, pending: RangeProposal?)? {
        let today = Day.key(now)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: ProposalStore.directory.path)) ?? []).filter { $0.hasPrefix("p-") }.sorted(by: >)
        var pending: [RangeProposal] = []
        for n in names {
            guard let p = ProposalStore.load(String(n.dropLast(5))), p.isLive else { continue }
            if p.revisionState == "pending" { pending.append(p); continue }
            guard p.to >= today else { return nil }
            return (p, pending.first { $0.revisionOf == p.id })
        }
        return nil
    }

    /// Up and about: after waking and before bed.
    func awake(_ now: Date) -> Bool {
        guard let wake = Day.at(now, dayStart), let bed = Day.at(now, profile.bed) ?? Day.at(now, dayEnd) else { return true }
        return bed > wake ? (now >= wake && now < bed) : (now >= wake || now < bed)
    }

    func planWatchTick(_ now: Date) {
        monthTick(now)
        guard !isPreview, !PlanWatch.busy, awake(now) else { return }
        let s = Replanner.loadWatch()
        if let last = s.lastCheck, now.timeIntervalSince(last) < 10 * 60, now >= last { return }
        PlanWatch.busy = true
        Task {
            await self.captureScan(now: now)
            // Study blocks just over: Tide's minutes say how they went, before the plan is looked at.
            let checked = await self.studyCheckIns(now: now)
            _ = await self.revisePlan(now: now)
            // Tide hears what's on the calendar and how it went (every half hour, or when a block was checked).
            if !checked.isEmpty || TideSync.load().pushedAt.map({ now.timeIntervalSince($0) > 1800 }) ?? true {
                await self.syncTide(now: now)
                // And the free study time, only when it changed (or it's a new day).
                await self.syncAvailability(now: now)
            } else if TideSync.load().availabilityDay != Day.key(now) { await self.syncAvailability(now: now) }
            PlanWatch.busy = false
        }
    }

    // MARK: Revising

    /// Looks at the plan and, when something broke and the change has settled, saves a revision and says so.
    /// `force` skips the waiting (the user asked to re-check); `missed` looks back at the day for missed blocks
    /// now rather than at the day's end. Returns the revision waiting for the user, if any.
    @discardableResult
    func revisePlan(now: Date = Date(), force: Bool = false, missed: Bool = false) async -> RangeProposal? {
        var s = Replanner.loadWatch()
        s.lastCheck = now
        defer { Replanner.saveWatch(s) }
        guard let (base, pending) = Self.watchedPlan(now: now), let baseFrom = Day.date(base.from), let baseTo = Day.date(base.to) else { return nil }
        let cal = Calendar.current
        let today = cal.startOfDay(for: now), yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let rules = RangePlanner.Rules.load()

        // Missed blocks: looked at once at the day's end (the wind-down), or the next morning if that didn't happen.
        let bed = Day.at(now, profile.bed) ?? Day.at(now, dayEnd) ?? Day.at(now, 22)
        let windDown = profile.windDown.isEmpty ? bed : bed.addingTimeInterval(-Double(profile.windDownMinutes) * 60)
        var missedSince: Date?, missedUntil: Date?, missedDay: String?
        if missed || (now >= windDown && s.missedDone != Day.key(today)) {
            missedSince = s.missedDone == Day.key(yesterday) || missed ? today : yesterday; missedUntil = now; missedDay = Day.key(today)
        } else if (s.missedDone ?? "") < Day.key(yesterday) { missedSince = yesterday; missedUntil = today; missedDay = Day.key(yesterday) }
        if let since = missedSince, since < baseFrom { missedSince = baseFrom }

        let from = max(today, baseFrom)
        var to = baseTo
        if missedSince != nil { to = max(to, cal.date(byAdding: .day, value: rules.catchUpDays, to: today)!) }
        guard from <= to else { return nil }
        let r = await gatherRange(from: from, to: to, fresh: false, now: now)

        // What the user did to the accepted blocks themselves: moved on the calendar, or took off.
        var c = Replanner.Context(now: now)
        c.openThings = r.openThings
        c.tideMinutes = r.tideDays
        c.examFrom = r.windowStart
        c.missedSince = missedSince
        c.missedUntil = missedUntil
        c.catchUpDays = rules.catchUpDays
        let look = (missedSince ?? today)
        // Study Tide logged inside a block is that block happening, whatever the day's total says.
        let tideSessions = (try? await TideAPI.sessions(from: look)) ?? []
        var d = look
        while d <= to {
            let key = Day.key(d)
            if let plan = store.load(key) {
                for b in plan.blocks where b.happened { c.happened.insert(b.id) }
                for b in plan.blocks where TideSync.isStudy(b) && TideSync.studied(start: b.start, end: b.end, sessions: tideSessions) * 2 >= max(1, b.minutes) { c.happened.insert(b.id) }
                let accepted = base.blocks.filter { $0.day == key && $0.state == .accepted }
                if !accepted.isEmpty, d >= today {
                    let evs = await events(on: d)
                    for a in accepted {
                        guard let stored = plan.blocks.first(where: { $0.id == a.id }), stored.state != .removed else {
                            if base.applied.contains(key) { c.gone.insert(a.id) }
                            continue
                        }
                        let ev = stored.eventID.flatMap { id in evs.first { $0.id == id } }
                        let (s0, s1) = ev.map { ($0.start, $0.end) } ?? (stored.start, stored.end)
                        if abs(s0.timeIntervalSince(a.start)) > 60 || abs(s1.timeIntervalSince(a.end)) > 60 { c.handMoved[a.id] = DateInterval(start: s0, end: max(s1, s0)) }
                    }
                }
            }
            d = cal.date(byAdding: .day, value: 1, to: d)!
        }

        // Only what's from the look-back day on is looked at; older blocks stay as they were.
        let lookKey = Day.key(look)
        let older = base.blocks.filter { $0.day < lookKey }
        let current = base.blocks.filter { $0.day >= lookKey }
        // New work counts only when it's due inside the plan's own days (not the catch-up days added for missed work).
        let newUntil = cal.date(byAdding: .day, value: 1, to: baseTo)!
        let tasks = r.tasks.filter { t in current.contains { $0.taskID == t.id } || (t.deadline ?? .distantFuture) <= newUntil || !t.due }
        // Tide Learn apart: School and the rest are revised first, then Learn goes into what's left (School is
        // never dropped for it), against Tide's latest week: Tide moves WHAT was missed, Plain places WHEN.
        let learnBase = current.filter { $0.taskID.hasPrefix("learn-") }
        let learnIDs = Set(learnBase.map(\.id))
        let others = current.filter { !$0.taskID.hasPrefix("learn-") }
        let fixedNoLearn = r.fixed.filter { !($0.kind == .planned && $0.id.map(learnIDs.contains) == true) }
        var rev = Replanner.revise(base: others, tasks: tasks, fixed: fixedNoLearn, frames: r.frames, rules: rules, context: c)
        if !learnBase.isEmpty || r.learn != nil {
            let buf = Double(rules.buffer) * 60
            let mine = Set(current.map(\.id))
            var taken = fixedNoLearn.filter { !($0.kind == .planned && $0.id.map(mine.contains) == true) }
                .map { $0.buffered ? ($0.start.addingTimeInterval(-buf), $0.end.addingTimeInterval(buf)) : ($0.start, $0.end) }
            taken += rev.blocks.map { $0.anchor ? ($0.start, $0.end) : ($0.start.addingTimeInterval(-buf), $0.end.addingTimeInterval(buf)) }
            var school: [String: Int] = [:]
            for b in rev.blocks where b.kind == .study { school[b.day, default: 0] += b.minutes }
            let lr = LearnPlanner.revise(base: learnBase, week: r.learn, frames: r.frames, taken: taken, study: school, rules: rules,
                                         focus: r.focus, exams: r.examWindow, context: c)
            rev.blocks = (rev.blocks + lr.keep + lr.fresh).sorted { $0.start < $1.start }
            rev.changes = (rev.changes + lr.changes).sorted { ($0.to ?? $0.from ?? .distantPast) < ($1.to ?? $1.from ?? .distantPast) }
            rev.drops += lr.drops
            for b in lr.fresh {
                guard let i = rev.loads.firstIndex(where: { $0.day == b.day }) else { continue }
                rev.loads[i].study += b.minutes; rev.loads[i].planned += b.minutes
            }
        }

        // What a message changed (a class cancelled, a meeting moved) is said with the revision, once: only
        // messages found since the plan was made.
        let fresh = Set(PlanCapture.load().filter { ($0.found ?? $0.at) > base.made }.map { PlanSignals.source($0) })
        let told = r.signalChanges.filter { c in fresh.contains { c.why.contains($0) } }
        if !told.isEmpty, !rev.changes.isEmpty || told.contains(where: { $0.kind == .removed }) {
            rev.changes = (rev.changes + told).sorted { ($0.to ?? $0.from ?? .distantPast) < ($1.to ?? $1.from ?? .distantPast) }
        }
        if rev.changes.isEmpty {
            s.pendingKey = nil; s.pendingSince = nil
            if let missedDay { s.missedDone = missedDay }
            // What the waiting revision fixed has gone away (the meeting was cancelled): it goes too.
            if var p = pending { p.revisionState = "superseded"; ProposalStore.save(p) }
            return nil
        }
        let key = Replanner.key(rev.changes)
        if let p = pending, Replanner.key(p.changes ?? []) == key { if let missedDay { s.missedDone = missedDay }; return p }
        let soon = now.addingTimeInterval(2 * 3600)
        let urgent = !told.isEmpty || rev.changes.contains { ($0.from ?? $0.to ?? .distantFuture) < soon && ($0.from ?? $0.to ?? .distantPast) > now }
        guard force || Replanner.decide(&s, key: key, now: now, urgent: urgent || missedSince != nil) else { return pending }
        if force { s.lastKey = key; s.lastAt = now }
        if let missedDay { s.missedDone = missedDay }

        var triggers: [String] = []
        for ch in rev.changes where ch.kind != .added {
            let t = ch.missed == true ? "Missed: \(ch.title)" : ch.why.replacingOccurrences(of: "; no room for it before its deadline", with: "")
            if !triggers.contains(t) { triggers.append(t) }
        }
        if rev.changes.contains(where: { $0.kind == .added }) { triggers.append("New work due in these days") }
        let headline = Replanner.headline(rev.changes)
        let study = base.warnings.filter { $0.id.hasPrefix("pace-") || $0.id.hasPrefix("behind-") || $0.id == "courses" }
        var seen = Set<String>()
        let warnings = (r.warnings + study + rev.warnings).filter { seen.insert($0.id).inserted }
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
        let work = (older + rev.blocks).filter { !$0.anchor }
        var revision = RangeProposal(id: "p-\(f.string(from: now))-\(UUID().uuidString.prefix(4).lowercased())", made: now, from: base.from, to: Day.key(to), keptExisting: true,
                                     blocks: older + rev.blocks, fixed: r.fixed.filter { $0.kind != .planned }, warnings: warnings, days: rev.loads, later: rev.later,
                                     study: base.study, sources: r.sources, problems: r.problems, fingerprint: r.fingerprint, applied: base.applied,
                                     summary: "Revised: \(work.count) block\(work.count == 1 ? "" : "s"), \(rev.changes.count) change\(rev.changes.count == 1 ? "" : "s")")
        revision.revisionOf = base.id
        revision.revisionState = "pending"
        revision.changes = rev.changes
        revision.triggers = triggers
        revision.headline = headline
        revision.drops = rev.drops
        revision.flow = Self.flow(frames: r.frames, fixed: r.fixed, blocks: older + rev.blocks, rules: rules)
        if var p = pending { p.revisionState = "superseded"; ProposalStore.save(p) }
        ProposalStore.save(revision)
        ClaudeCLI.log("plan revised: \(headline)")
        if TideSync.mayWrite { Task { await self.syncAvailability(now: now, force: true) } }

        // Small moves within a day, when the user allowed them: done, and said.
        if rules.autoApplySmallMoves, !force, Replanner.isSmall(rev.changes) {
            _ = await applyProposal(revision.id, day: nil, ids: [], now: now)
            revision = ProposalStore.load(revision.id) ?? revision
            revision.headline = headline.replacingOccurrences(of: "^I ", with: "I already ", options: .regularExpression) + " (you let me move small things)"
            ProposalStore.save(revision)
        }
        if !Host.isEngine, !Self.testRun {
            notify(id: "replan", title: "Plan revised", body: revision.headline ?? headline, action: "plain://plan")
        }
        return revision
    }

    /// Reads the chats for things to add to the plan, at most every half hour.
    func captureScan(now: Date = Date(), force: Bool = false) async {
        if !force, let last = PlanWatch.lastCapture, now.timeIntervalSince(last) < 30 * 60 { return }
        PlanWatch.lastCapture = now
        let old = PlanCapture.load()
        let since = old.map(\.at).max().map { max($0, now.addingTimeInterval(-3 * 86400)) } ?? now.addingTimeInterval(-3 * 86400)
        let found = await PlanCapture.scan(planner: self, since: since.addingTimeInterval(-60), now: now)
        // What Things already has (same course and day, or the same words) isn't offered again.
        let todos = await loadTodos() ?? []
        let fresh = found.filter { i in
            !todos.contains { t in
                let title = t.title.lowercased()
                if let c = i.course?.lowercased(), title.contains(c) || title.contains(c.replacingOccurrences(of: " ", with: "")),
                   let d = i.day, t.deadline.map(Day.key) == d { return true }
                return title == i.title.lowercased()
            }
        }
        let merged = PlanCapture.merge(old, fresh, now: now)
        if merged != old { PlanCapture.save(merged) }
    }

    /// Adds a captured item where it belongs: a to-do (with its deadline) in Things, or an event on the calendar.
    func acceptCapture(_ id: String) async -> ToolResult {
        var all = PlanCapture.load()
        guard let i = all.firstIndex(where: { $0.id == id }) else { return .fail("There's nothing called \(id) to add.") }
        let item = all[i]
        guard item.isPending else { return .done("Already \(item.state ?? "handled")") }
        let source = "From \(item.app)\(item.chat.map { " (\($0))" } ?? ""), \(item.from), \(Day.dayLabel(item.at)) \(Day.hhmm(item.at)): \"\(item.quote)\""
        var did: String
        switch item.kind {
        case .meetingMove:
            did = "Noted: \(item.title). The plan goes around the new time"
        case .classChange:
            guard item.cancelled != true else { did = "Noted: \(item.title)"; break }
            guard let d = item.day.flatMap(Day.date), let t = item.time, let s = Day.at(d, t) else { return .fail("It doesn't say when, so there's no time to put on the calendar.") }
            let e = s.addingTimeInterval(2 * 3600)
            if Self.testRun { did = "(test run) would add \(item.title) on \(Day.dayLabel(s)), \(Day.range(s, e))"; break }
            guard let acct = writeAccount else { return .fail("No calendar to write to.") }
            let b = PlanBlock(kind: .class, title: [item.course, item.place].compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? item.title, start: s, end: e,
                              note: source, source: .wren, busy: true, state: .kept)
            do { _ = try await acct.create(b); did = "Added \(b.title) on \(Day.dayLabel(s)), \(Day.range(s, e))" }
            catch { return .fail("The calendar wouldn't take it: \(error.localizedDescription)") }
        case .test, .deadline, .request:
            let title = item.kind == .test ? "Prepare for \(item.title)" : item.title
            var body: [String: Any] = ["title": title, "notes": source]
            if let d = item.day { body["deadline"] = d }
            if Self.testRun { did = "(test run) would add \(title) to Things" + (item.day.map { ", due \($0)" } ?? ""); break }
            do { _ = try await things.create(body); _ = await refreshTodos(); did = "Added \(title) to Things" + (item.day.flatMap(Day.date).map { ", due \(Day.dayLabel($0))" } ?? "") }
            catch { return .fail("Things didn't take it: \(error)") }
        }
        all[i].state = "accepted"
        PlanCapture.save(all)
        return .done(did)
    }

    func dismissCapture(_ id: String) -> ToolResult {
        var all = PlanCapture.load()
        guard let i = all.firstIndex(where: { $0.id == id }) else { return .fail("There's nothing called \(id).") }
        all[i].state = "dismissed"
        PlanCapture.save(all)
        return .done("Left out \(all[i].title)")
    }

    func dismissRevision(_ id: String) -> ToolResult {
        guard var p = ProposalStore.load(id), p.isRevision else { return .fail("There's no revised plan \(id).") }
        p.revisionState = "dismissed"
        ProposalStore.save(p)
        var s = Replanner.loadWatch()
        s.dismissed = Array(((s.dismissed ?? []) + [Replanner.key(p.changes ?? [])]).suffix(30))
        Replanner.saveWatch(s)
        return .done("Kept the plan as it was")
    }

    /// Missed blocks re-paced lately, in a line for the brief: "ECN 451 study didn't happen yesterday; moved to Fri 18:00."
    static func missedNote(now: Date = Date()) -> String? {
        let cal = Calendar.current
        let since = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))!
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: ProposalStore.directory.path)) ?? []).filter { $0.hasPrefix("p-") }.sorted(by: >)
        for n in names.prefix(12) {
            guard let p = ProposalStore.load(String(n.dropLast(5))), p.isRevision, p.isLive, p.made >= since else { continue }
            let missed = (p.changes ?? []).filter { $0.missed == true }
            guard !missed.isEmpty else { continue }
            let parts = missed.prefix(3).map { c -> String in
                c.kind == .moved ? "\(c.title) → \(c.to.map { "\(Day.dayLabel($0)) \(Day.hhmm($0))" } ?? "")" : "\(c.title) (no room yet)"
            }
            let pending = p.revisionState == "pending"
            return "Didn't happen, so re-paced\(pending ? " (waiting for your OK)" : ""): " + parts.joined(separator: "; ") + (missed.count > 3 ? " and \(missed.count - 3) more" : "") + "."
        }
        return nil
    }

    // MARK: Words

    /// Suppresses pending email/submission/deadline captures that already match a real Sent Email,
    /// so assignments you already emailed stop reappearing in `plan_changes` and Today.
    static func activeCaptures(_ captures: [PlanCapture.Item], sentMail: [WorkEvidence.Hit]? = nil) -> [PlanCapture.Item] {
        let pending = captures.filter(\.isPending)
        guard !pending.isEmpty else { return [] }
        let sent = sentMail ?? WorkEvidence.sentMail(Date().addingTimeInterval(-7 * 86400))
        guard !sent.isEmpty else { return pending }
        return pending.filter { c in
            let hay = [c.title, c.course ?? "", c.how ?? "", c.quote].joined(separator: " ").lowercased()
            let emailRelated = hay.contains("email") || hay.contains("mail") || hay.contains("submit") || hay.contains("assignment") || hay.contains("send")
            guard emailRelated else { return true }
            let course = c.course?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let keywords = WorkEvidence.keywords(c.title).filter { !["email", "mail", "class", "school"].contains($0) }
            let alreadySent = sent.contains { hit in
                let text = hit.text.lowercased()
                if !course.isEmpty && text.contains(course) { return true }
                if !keywords.isEmpty && keywords.allSatisfy({ text.contains($0) }) { return true }
                return false
            }
            return !alreadySent
        }
    }

    /// What's waiting about the plan, for the app's proactive check and the assistant: a revision to accept,
    /// and things from the chats to add. Stable while nothing changes.
    static func changesText(revision: RangeProposal?, captures: [PlanCapture.Item]) -> String {
        var out: [String] = []
        if let p = revision, p.revisionState == "pending" {
            let kinds = Set((p.changes ?? []).map { Replanner.bucketAgent($0.blockKind) })
            let agent = kinds.count == 1 ? kinds.first! : nil
            out.append("REVISED PLAN \(p.id), waiting for the owner (nothing is on the calendar until they accept): \(p.headline ?? "")" + (agent.map { " [agent: \($0)]" } ?? ""))
            out.append((p.changes ?? []).map { "- " + Replanner.line($0) }.joined(separator: "\n"))
            out.append("Accept or see it on the Calendar page (plain://plan). Accepting calls plan_apply with id \(p.id); turning it down calls plan_dismiss.")
        } else {
            out.append("The plan is up to date: nothing to revise.")
        }
        let open = activeCaptures(captures)
        if !open.isEmpty {
            out.append("FOUND IN CHATS, to add to the plan (not added yet; the owner decides each with capture_accept or capture_dismiss):\n" + open.prefix(12).map { "- " + PlanCapture.describe($0) }.joined(separator: "\n"))
        }
        return out.joined(separator: "\n\n")
    }

    static func changesJSON(revision: RangeProposal?, captures: [PlanCapture.Item], missed: String?) -> String {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        struct Out: Encodable { var revision: RangeProposal?; var captures: [PlanCapture.Item]; var missed: String? }
        return (try? e.encode(Out(revision: revision, captures: activeCaptures(captures), missed: missed))).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

extension Replanner {
    /// Whose job a changed block is: study to the school agent, work to the work agent.
    static func bucketAgent(_ k: BlockKind) -> String {
        switch k {
        case .study, .class: return "school"
        case .work, .focus: return "work"
        default: return "personal"
        }
    }
}

extension WrenTools {
    static let replanning: [WrenTool] = [
        WrenTool(name: "plan_changes", summary: "What changed about the plan that needs the owner: a REVISED plan Plain made because something moved (a meeting on a study block, a class moved, a deadline earlier, a block that didn't happen), with each change and why, waiting for Accept (plan_apply with its id) or Not now (plan_dismiss); and test dates, deadlines, class moves and requests found in the class chats and Teams, to add to the plan (capture_accept / capture_dismiss). Nothing here is written anywhere.",
                 args: [("format?", "json for the app; default words")]) { _, a in
            let revision = Planner.watchedPlan(now: Date())?.pending
            let captures = PlanCapture.load()
            if a.s("format") == "json" { return .read(Planner.changesJSON(revision: revision, captures: captures, missed: Planner.missedNote())) }
            return .read(Planner.changesText(revision: revision, captures: captures))
        },
        WrenTool(name: "plan_recheck", summary: "Look at the plan now against the calendar, classes, deadlines and what happened, and make a revised plan if something broke (the owner asked to re-check, or said something moved). Returns the revision (nothing is written) or says the plan still holds.",
                 args: [("missed?", "true to also look back at today's blocks that didn't happen"), ("format?", "json for the app; default words")]) { p, a in
            await p.captureScan(force: true)
            let rev = await p.revisePlan(now: Date(), force: true, missed: a.bool("missed", default: false))
            if a.s("format") == "json" { return .read(Planner.changesJSON(revision: rev, captures: PlanCapture.load(), missed: Planner.missedNote())) }
            return .read(rev.map { Planner.describe($0) } ?? "The plan still holds: nothing on it broke.", step: "Re-checked your plan")
        },
        WrenTool(name: "plan_dismiss", summary: "Turn down a revised plan: the plan stays as it was and that change isn't offered again. Only when the owner said no to it.",
                 args: [("id", "the revised plan's id")], effect: .write) { p, a in
            p.dismissRevision(a.s("id"))
        },
        WrenTool(name: "capture_accept", summary: "Add something found in the chats to the plan: a test or deadline becomes a Things to-do with its deadline, a request a to-do, a moved class an event at its new time. Only after the owner said yes to it.",
                 args: [("id", "its id, from plan_changes")], effect: .write) { p, a in
            await p.acceptCapture(a.s("id"))
        },
        WrenTool(name: "capture_dismiss", summary: "Leave something found in the chats out of the plan.",
                 args: [("id", "its id, from plan_changes")], effect: .write) { p, a in
            p.dismissCapture(a.s("id"))
        },
    ]
}
