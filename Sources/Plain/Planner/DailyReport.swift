import Foundation

/// How a day went: time at the Mac by app, focus against the plan, what got done, and what the agents
/// did. Built from what Plain already keeps (app time, sessions, the plan, Things, Tide, mail, bots), so
/// it's there for any of the last five weeks. The evening one gets a few written lines and is saved.
struct DailyReport: Codable, Equatable {
    struct App: Codable, Equatable { var name: String; var minutes: Int }
    struct Block: Codable, Equatable {
        enum Status: String, Codable { case kept, partly, missed, ahead }
        var title: String
        var kind: String
        var start: Date
        var planned: Int
        var done: Int
        var status: Status
    }
    struct Session: Codable, Equatable { var title: String; var category: String; var start: Date; var minutes: Int }

    var day: String
    var screenMinutes = 0
    var apps: [App] = []
    /// Minutes at the Mac in each hour, 0–23, for the shape of the day.
    var hours: [Int] = Array(repeating: 0, count: 24)
    var first: Date?
    var last: Date?
    var plannedFocus = 0
    var focusMinutes = 0
    var studyMinutes = 0
    var sessions: [Session] = []
    var blocks: [Block] = []
    var thingsDone: [String] = []
    var mailHandled = 0
    var botRuns: [String] = []
    /// A few lines from the agent on how it went; written in the evening.
    var note: String?
    var made = Date()

    var keptBlocks: Int { blocks.filter { $0.status == .kept || $0.status == .ahead }.count }

    /// The day in plain lines for the evening review: what got done, what slipped, where the time went.
    static func reviewText(_ r: DailyReport) -> String {
        var l = ["Day: \(r.day)"]
        let kept = r.blocks.filter { $0.status == .kept || $0.status == .ahead }
        let slipped = r.blocks.filter { $0.status == .missed || $0.status == .partly }
        l.append("Done in Things: " + (r.thingsDone.isEmpty ? "nothing ticked off" : r.thingsDone.joined(separator: "; ")))
        l.append("Blocks kept: " + (kept.isEmpty ? "none" : kept.map { "\($0.title) (\($0.done)/\($0.planned) min)" }.joined(separator: "; ")))
        l.append("Blocks slipped: " + (slipped.isEmpty ? "none" : slipped.map { "\($0.title) at \(Day.hhmm($0.start)), \($0.status.rawValue), \($0.done)/\($0.planned) min" }.joined(separator: "; ")))
        l.append("Focus \(r.focusMinutes) min of \(r.plannedFocus) planned; study \(r.studyMinutes) min")
        l.append("At the Mac \(r.screenMinutes) min" + (r.first.map { ", \(Day.hhmm($0))" } ?? "") + (r.last.map { "–\(Day.hhmm($0))" } ?? "")
                 + (r.apps.isEmpty ? "" : "; most in " + r.apps.prefix(4).map { "\($0.name) \($0.minutes) min" }.joined(separator: ", ")))
        if !r.botRuns.isEmpty { l.append("Agents ran: " + r.botRuns.prefix(5).joined(separator: "; ")) }
        if let n = r.note, !n.isEmpty { l.append("Saved review note: \(n)") }
        return l.joined(separator: "\n")
    }
}

extension Planner {
    static var reviewsDir: URL {
        let d = PlainPaths.directory.appendingPathComponent("reviews", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func savedReport(_ day: String) -> DailyReport? { JSONFiles.load(DailyReport.self, from: Self.reviewsDir.appendingPathComponent("\(day).json")) }

    /// Builds the report for a day from what Plain keeps. Things' completed list is asked for when reachable.
    func report(for date: Date, now: Date = Date()) async -> DailyReport {
        let cal = Calendar.current
        let start = cal.startOfDay(for: date)
        let end = min(now, cal.date(byAdding: .day, value: 1, to: start)!)
        let key = Day.key(date)
        var r = DailyReport(day: key)

        // The Mac: app by app, and hour by hour.
        let segs = (app?.appUsage.allSegments(now: now) ?? []).filter { $0.end > start && $0.start < end }
        r.apps = AppUsage.totals(segs, since: start, until: end).prefix(10).map { .init(name: $0.name, minutes: $0.minutes) }
        r.screenMinutes = AppUsage.totals(segs, since: start, until: end).reduce(0) { $0 + $1.minutes }
        for s in segs {
            var t = max(s.start, start)
            let stop = min(s.end, end)
            while t < stop {
                let h = cal.component(.hour, from: t)
                let hourEnd = min(stop, cal.date(byAdding: .hour, value: 1, to: cal.date(bySetting: .minute, value: 0, of: t) ?? t) ?? stop)
                r.hours[h] += Int(hourEnd.timeIntervalSince(t) / 60)
                t = hourEnd
            }
        }
        r.hours = r.hours.map { min(60, $0) }
        r.first = segs.map { max($0.start, start) }.min()
        r.last = segs.map { min($0.end, end) }.max()

        // Focus sessions and study.
        let sessions = (app?.store.sessions ?? []).filter { $0.start >= start && $0.start < end && !$0.canceled }
        r.sessions = sessions.map { .init(title: $0.title, category: $0.category.rawValue, start: $0.start, minutes: $0.minutes) }
        let tide = (try? await TideAPI.sessions(from: start)) ?? []
        r.studyMinutes = tide.filter { cal.isDate($0.start, inSameDayAs: date) }.reduce(0) { $0 + $1.minutes }
        r.focusMinutes = sessions.reduce(0) { $0 + $1.minutes } + r.studyMinutes

        // Things finished that day.
        let completed = (try? await things.request("GET", "tasks", query: ["status": "completed", "completed-since": key, "limit": "200"]) as? [[String: Any]]) ?? []
        let doneIDs = Set(completed.compactMap { $0["id"] as? String })
        r.thingsDone = completed.filter { t in
            guard let s = t["completed_at"] as? String ?? t["stop_date"] as? String, let d = ISO8601DateFormatter().date(from: s) else { return true }
            return cal.isDate(d, inSameDayAs: date)
        }.compactMap { $0["title"] as? String }

        // The plan against what happened.
        if let p = store.load(key) {
            for b in p.blocks where b.source == .wren && [.work, .focus, .study, .todo].contains(b.kind) && b.state != .removed {
                r.plannedFocus += b.minutes
                let did = Int(sessions.reduce(0.0) { sum, s in sum + max(0, min(s.end, b.end).timeIntervalSince(max(s.start, b.start))) } / 60)
                let ids = [b.thingsID].compactMap { $0 } + (b.items ?? []).map(\.thingsID)
                let finished = !ids.isEmpty && ids.allSatisfy(doneIDs.contains)
                let status: DailyReport.Block.Status
                if b.start > now { continue }
                else if finished || did >= Int(Double(b.minutes) * 0.8) { status = .kept }
                else if did >= b.minutes / 3 { status = .partly }
                else { status = .missed }
                r.blocks.append(.init(title: b.title, kind: b.kind.rawValue, start: b.start, planned: b.minutes, done: min(did, b.minutes), status: status))
            }
        }

        // What the agents did.
        r.mailHandled = mail.filter { $0.state == .sent && $0.handled.map { cal.isDate($0, inSameDayAs: date) } == true }.count
        r.botRuns = Harness.shared.runs.filter { $0.status == .done && cal.isDate($0.start, inSameDayAs: date) }.compactMap { run in
            Harness.shared.bot(run.bot).map { "\($0.name): \(run.title)" }
        }
        r.note = savedReport(key)?.note
        return r
    }

    /// The evening review: once a day, at the start of wind-down (or 9:30 pm), written up, saved,
    /// posted in the chat and sent to the phone if away.
    func dailyReviewIfDue(_ now: Date) {
        // Up past midnight, the review is still for the day before.
        let day = Day.ownerDay(now)
        let key = Day.key(day)
        let flag = "review-\(key)"
        guard settings.dailyReview, !UserDefaults.standard.bool(forKey: flag), !reviewing else { return }
        let at: Date? = profile.windDown.isEmpty ? Day.at(day, "21:30") : Day.at(day, profile.bed)?.addingTimeInterval(-Double(profile.windDownMinutes) * 60)
        guard let at, now >= at, now.timeIntervalSince(at) < 3 * 3600 else { return }
        UserDefaults.standard.set(true, forKey: flag)
        reviewing = true
        Task {
            var r = await report(for: day, now: now)
            PlanningCalibration.ingest(report: r)
            r.note = await writeNote(r)
            JSONFiles.save(r, to: Self.reviewsDir.appendingPathComponent("\(key).json"))
            let text = Self.summary(r)
            await MainActor.run {
                self.reviewing = false
                self.say(text + (r.note.map { "\n\n\($0)" } ?? ""))
                self.notify(id: "review-\(key)", title: "Your day in review", body: text, action: "plain://review")
                if AppUsage.secondsIdle() > 300 { self.remoteNotify(text) }
            }
        }
    }

    /// One plain paragraph of numbers.
    static func summary(_ r: DailyReport) -> String {
        var parts: [String] = []
        parts.append("Today: \(Day.duration(r.screenMinutes)) at the Mac, \(Day.duration(r.focusMinutes)) focused" + (r.plannedFocus > 0 ? " of \(Day.duration(r.plannedFocus)) planned." : "."))
        if !r.apps.isEmpty { parts.append("Most time in " + r.apps.prefix(3).map { "\($0.name) \(Day.duration($0.minutes))" }.joined(separator: ", ") + ".") }
        if !r.blocks.isEmpty { parts.append("Kept \(r.keptBlocks) of \(r.blocks.count) blocks.") }
        if !r.thingsDone.isEmpty { parts.append("Finished \(r.thingsDone.count) to-do\(r.thingsDone.count == 1 ? "" : "s").") }
        return parts.joined(separator: " ")
    }

    func writeNote(_ r: DailyReport) async -> String? {
        let apps: String = r.apps.map { "\($0.name) \($0.minutes)m" }.joined(separator: ", ")
        let blocks: String = r.blocks.map { "\($0.title) \($0.done)/\($0.planned)m \($0.status.rawValue)" }.joined(separator: "; ")
        let done: String = r.thingsDone.isEmpty ? "nothing" : r.thingsDone.joined(separator: "; ")
        let first: String = r.first.map(Day.hhmm) ?? "-"
        let last: String = r.last.map(Day.hhmm) ?? "-"
        let busy: [String] = r.hours.enumerated().sorted { $0.element > $1.element }.prefix(3).map { "\($0.offset):00" }
        var lines: [String] = [Self.summary(r)]
        lines.append("Apps: \(apps)")
        lines.append("Blocks: \(blocks)")
        lines.append("Done in Things: \(done)")
        lines.append("First at the Mac \(first), last \(last)")
        lines.append("Busiest hours: \(busy.joined(separator: ", "))")
        let facts = lines.joined(separator: "\n")
        let system = identity.system("""
        You are Wren, writing the user's end-of-day note. Three or four short sentences: where their time really went, \
        what they got done against the plan, one honest pattern you notice, and one small suggestion for tomorrow. \
        Plain, warm, no hype, no lists, British spelling. Use only the facts given.
        """)
        return try? await ClaudeCLI.ask(facts, system: system, model: "sonnet", timeout: 90, purpose: "report")
    }
}
