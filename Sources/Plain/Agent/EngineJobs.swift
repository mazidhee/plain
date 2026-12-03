import Foundation

/// One scheduler. Inside the Plain app, Plain's server owns every scheduled Claude turn: it takes this engine's
/// rituals and check-backs over as its own schedules, so each run shows in one list with its next run, last
/// result and an on/off switch. The engine keeps only data watchers (calendar, plan watch, mail, Tide, health)
/// and tools.
///
/// The handover never runs a job twice. The server writes scheduler.json ({"owner": "nod", "updatedAt": …})
/// before it takes anything and refreshes it every few minutes; while that is fresh the engine runs no ritual
/// and no check-back of its own. Each job it takes is marked here (a ritual is paused and records where it
/// went; a check-back is marked fired), so if the server stops for good the engine picks up only what was
/// never handed over, once the flag is 15 minutes stale.
enum SchedulerOwner {
    struct Flag: Codable { var owner: String; var updatedAt: Date }
    static var url: URL { PlainPaths.file("scheduler.json") }
    nonisolated(unsafe) static var now: () -> Date = Date.init
    static let stale: TimeInterval = 15 * 60

    /// The flag as the server wrote it (its dates carry milliseconds, which JSONFiles' decoder refuses).
    static var flag: Flag? {
        guard let data = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let owner = o["owner"] as? String, let at = o["updatedAt"] as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = f.date(from: at) ?? ISO8601DateFormatter().date(from: at) else { return nil }
        return Flag(owner: owner, updatedAt: date)
    }

    /// Plain's server runs the rituals and check-backs now.
    static var serverOwns: Bool {
        guard let f = flag, f.owner == "nod" else { return false }
        let age = now().timeIntervalSince(f.updatedAt)
        return age < stale && age > -stale
    }
}

enum EngineJobs {
    /// A cron line (minute hour day month weekday) for a ritual's rhythm. "Every N minutes" that cron can't
    /// say exactly becomes the nearest rhythm it can (every 45m runs every 30m); nil without a time.
    static func cron(_ s: BotRoutine.Schedule) -> String? {
        if let m = s.everyMinutes {
            if m < 60 {
                let n = [5, 10, 15, 20, 30].min { abs($0 - m) < abs($1 - m) }!
                return "*/\(n) * * * *"
            }
            let h = [1, 2, 3, 4, 6, 8, 12, 24].min { abs($0 * 60 - m) < abs($1 * 60 - m) }!
            return h == 24 ? "0 0 * * *" : h == 1 ? "0 * * * *" : "0 */\(h) * * *"
        }
        guard let time = s.time else { return nil }
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
        let days = Set(s.weekdays)
        let dow = days.isEmpty || days == Set(1...7) ? "*" : days.sorted().map { String($0 - 1) }.joined(separator: ",")
        return "\(parts[1]) \(parts[0]) * * \(dow)"
    }

    /// The engine's own loops, with when each last ran.
    static func loops(_ p: Planner) async -> [[String: Any]] {
        let (lastSync, lastMail, mailOn) = await MainActor.run { (p.lastSync, p.lastMailCheck, p.settings.mailTriage) }
        let iso = ISO8601DateFormatter()
        func row(_ id: String, _ label: String, _ every: String, _ last: Date?, _ detail: String, on: Bool = true) -> [String: Any] {
            var r: [String: Any] = ["id": id, "label": label, "every": every, "detail": detail, "on": on]
            if let last { r["lastRun"] = iso.string(from: last) }
            return r
        }
        return [
            row("calendar-refresh", "Calendar refresh", "every 5 minutes", lastSync, "Keeps today's calendar and to-dos current."),
            row("plan-watch", "Plan watch", "every 10 minutes while you're up", Replanner.loadWatch().lastCheck, "Checks the plan against the calendar, class chats and what happened; offers a revision, never applies it."),
            row("mail-triage", "Mail sorting", "every 10 minutes", lastMail, "Sorts new mail into reply, to-do, FYI or skip for mail_waiting.", on: mailOn),
            row("tide-sync", "Tide sync", "every 30 minutes", TideSync.load().pushedAt, "Tells Tide what's on the calendar and the free study time."),
            row("health", "Health check", "every 15 minutes", Health.load()?.checkedAt, "Checks every source and permission (no writes)."),
            row("reminders", "Heads-up and nudges", "every 30 seconds", nil, "Reminds you before a block starts and when one runs over."),
        ]
    }

    static func listText(_ p: Planner) async -> String {
        let iso = ISO8601DateFormatter()
        let rituals: [[String: Any]] = Rituals.load().map { r in
            let last = r.runs.first { $0.summary != "__run_now__" }
            var o: [String: Any] = ["id": r.id, "title": r.title, "instruction": r.instruction, "when": r.schedule.text, "paused": r.paused]
            if let c = cron(r.schedule) { o["cron"] = c }
            if let m = r.movedTo { o["movedTo"] = m }
            if let last { o["lastRun"] = ["at": iso.string(from: last.start), "status": last.status.rawValue, "summary": last.summary] }
            return o
        }
        let checkBacks: [[String: Any]] = CheckBacks.pending.map { ["id": $0.id, "at": iso.string(from: $0.at), "note": $0.note] }
        let out: [String: Any] = [
            "owner": SchedulerOwner.serverOwns ? "server" : "engine",
            "rituals": rituals,
            "checkBacks": checkBacks,
            "loops": await loops(p),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]), let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    /// Marks a ritual or check-back as now run by the server's schedule `to`.
    static func handoff(kind: String, id: String, to: String) -> ToolResult {
        switch kind {
        case "ritual":
            guard Rituals.load().contains(where: { $0.id == id }) else { return .fail("No ritual \(id).") }
            Rituals.update(id) { $0.paused = true; $0.movedTo = to }
            return .done("Moved a ritual to Plain's schedules", "{\"kind\":\"ritual\",\"id\":\"\(id)\",\"movedTo\":\"\(to)\"}")
        case "check_back":
            var all = CheckBacks.load()
            guard let i = all.firstIndex(where: { $0.id == id }) else { return .fail("No check-back \(id).") }
            all[i].fired = true
            all[i].outcome = "Moved to Plain's schedules (\(to))"
            CheckBacks.save(all)
            return .done("Moved a check-back to Plain's schedules", "{\"kind\":\"check_back\",\"id\":\"\(id)\",\"movedTo\":\"\(to)\"}")
        default:
            return .fail("kind is ritual or check_back.")
        }
    }

    static var tools: [WrenTool] {
        [
            WrenTool(name: "engine_jobs", summary: "Everything this Mac engine runs on a rhythm: its rituals (with cron and whether one moved to Plain's schedules), check-backs still waiting, and its data loops (calendar refresh, plan watch, mail sorting, Tide sync, health) with when each last ran. owner says who runs rituals and check-backs now: server or engine. Returns JSON.") { p, _ in
                .read(await listText(p))
            },
            WrenTool(name: "engine_jobs_handoff", summary: "Plain's server took a ritual or check-back over as its own schedule: the engine stops running it (a ritual is paused and points at the schedule; a check-back is marked done). Only for the server's scheduler.",
                     args: [("kind", "ritual or check_back"), ("id", "its id from engine_jobs"), ("to", "the server schedule's id")], effect: .write) { _, a in
                handoff(kind: a.s("kind"), id: a.s("id"), to: a.s("to"))
            },
        ]
    }
}
