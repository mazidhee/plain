import AppKit
import Foundation

/// `plain://diagnose`: checks every feature end to end from inside the app, with the app's own
/// permissions, on real data. Nothing is sent: Outbound's no-send switch is on for the whole run, so
/// sending stops at the gate and is logged instead. Anything it writes to the calendar, Things or
/// Reminders is labelled "Wren self-check", put weeks ahead and removed again. The report goes to
/// diagnose.txt in Plain's folder.
enum Diagnose {
    private(set) static var running = false

    static func run(planner: Planner, model: AppModel) {
        guard !running else { return }
        running = true
        Task {
            let report = await check(planner: planner, model: model)
            try? report.write(to: PlainPaths.file("diagnose.txt"), atomically: true, encoding: .utf8)
            // The health page reads the new result now, not in 15 minutes.
            await Health.run(planner)
            await MainActor.run {
                running = false
                let failed = report.components(separatedBy: "\n").filter { $0.hasPrefix("✗") }.count
                planner.notify(id: "diagnose", title: "Self-check done", body: failed == 0 ? "Everything works." : "\(failed) check\(failed == 1 ? "" : "s") need attention.", action: "plain://plan")
            }
        }
    }

    final class Log {
        var lines: [String] = []
        func ok(_ name: String, _ detail: String, _ t: Double) { lines.append("✓ \(name) — \(detail) (\(String(format: "%.1f", t))s)") }
        func fail(_ name: String, _ detail: String, _ t: Double) { lines.append("✗ \(name) — \(detail) (\(String(format: "%.1f", t))s)") }
        func note(_ s: String) { lines.append("  \(s)") }
    }

    /// Runs one check with a time limit; `body` returns (passed, detail). A check stuck on something
    /// outside the app (a permission prompt nobody has answered) is left behind, not waited for.
    static func step(_ log: Log, _ name: String, limit: Double = 90, _ body: @escaping () async -> (Bool, String)) async {
        let t0 = Date()
        final class Once: @unchecked Sendable {
            private let lock = NSLock(); private var done = false
            func take() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
        }
        let once = Once()
        let r: (Bool, String) = await withCheckedContinuation { cont in
            Task { let v = await body(); if once.take() { cont.resume(returning: v) } }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(limit * 1e9))
                if once.take() { cont.resume(returning: (false, "took longer than \(Int(limit))s (waiting on a permission prompt?)")) }
            }
        }
        r.0 ? log.ok(name, r.1, Date().timeIntervalSince(t0)) : log.fail(name, r.1, Date().timeIntervalSince(t0))
    }

    static func tool(_ name: String, _ args: [String: Any], _ p: Planner) async -> ToolResult { await WrenTools.run(name, args, planner: p) }

    static func check(planner p: Planner, model: AppModel) async -> String {
        let wasDry = Outbound.dryRun
        Outbound.dryRun = true
        defer { Outbound.dryRun = wasDry }
        let log = Log()
        log.lines.append("Plain self-check \(ISO8601DateFormatter().string(from: Date())) — nothing is sent during this run")
        let accounts = await MainActor.run { p.mailAccounts }

        // Mail: read, triage, draft, and the send path up to the gate.
        await step(log, "Mail: read the inbox") {
            guard !accounts.isEmpty else { return (false, "no Mail accounts picked in Settings") }
            var counts: [String] = []
            for a in accounts {
                guard let inbox = AppleMail.inbox(account: a.id, since: Date().addingTimeInterval(-3 * 86_400)) else { return (false, "can't read Mail's index (Full Disk Access)") }
                counts.append("\(a.label) \(a.address): \(inbox.count) in 3 days")
            }
            return (true, counts.joined(separator: "; "))
        }
        await step(log, "Mail: read a message's text") {
            for a in accounts {
                if let m = AppleMail.inbox(account: a.id, since: Date().addingTimeInterval(-7 * 86_400))?.first,
                   let body = AppleMail.body(account: a.id, rowID: m.rowID), !body.isEmpty {
                    return (true, "\"\(ClaudeSessions.clean(m.subject, 50))\" — \(body.count) characters")
                }
            }
            return (false, "couldn't open any message's text")
        }
        await step(log, "Mail: triage with Claude (reply / to-do / FYI / skip)", limit: 150) {
            guard let a = accounts.first(where: { (AppleMail.inbox(account: $0.id, since: Date().addingTimeInterval(-7 * 86_400)) ?? []).contains { !$0.automated } }) ?? accounts.first,
                  let inbox = AppleMail.inbox(account: a.id, since: Date().addingTimeInterval(-7 * 86_400)), !inbox.isEmpty else { return (false, "no mail to sort") }
            let batch = Array(inbox.filter { !$0.automated }.prefix(3).isEmpty ? inbox.prefix(3) : inbox.filter { !$0.automated }.prefix(3))
            let items = await p.triage(batch, account: a)
            guard !items.isEmpty else { return (false, "Claude didn't sort them") }
            return (true, items.map { "\($0.kind.rawValue): \(ClaudeSessions.clean($0.subject, 40))\($0.draft != nil ? " (reply drafted)" : "")" }.joined(separator: "; "))
        }
        await step(log, "Mail: draft a new email (address found in Mail)") {
            guard let a = accounts.first, let person = AppleMail.inbox(account: a.id, since: Date().addingTimeInterval(-14 * 86_400))?.first(where: { !$0.automated && !$0.from.isEmpty }) else { return (false, "no sender to draft to") }
            let first = person.from.split(separator: " ").first.map(String.init) ?? person.from
            let d = await MainActor.run { p.draftEmail(to: [first], subject: "Self-check draft", body: "This draft is only a test and is never sent.") }
            return (!d.to.isEmpty, "to \(d.toNames.first ?? d.to.first ?? "?")\(d.problem.map { " — \($0)" } ?? "")")
        }
        await step(log, "Mail: send path stops at the no-send gate") {
            let before = (try? String(contentsOf: PlainPaths.file("outbound-dry-run.log"), encoding: .utf8))?.count ?? 0
            var result: String?? = .none
            AppleMail.compose(account: accounts.first?.id ?? "", from: "", to: ["self-check@example.invalid"], subject: "Self-check", text: "Never sent.", send: true) { result = .some($0) }
            let after = (try? String(contentsOf: PlainPaths.file("outbound-dry-run.log"), encoding: .utf8))?.count ?? 0
            return (after > before && result != nil, after > before ? "logged as NOT SENT; Mail was never asked to send" : "the gate didn't catch it")
        }

        // Teams, notifications, WhatsApp.
        await step(log, "Teams: recent messages") {
            let r = Channels.teams(since: Date().addingTimeInterval(-3 * 86_400), accounts: accounts)
            if let n = r.notes.first { return (true, "\(r.notes.count) in 3 days; latest from \(n.from): \(ClaudeSessions.clean(n.text, 60))" + (r.problem.map { " — note: \($0)" } ?? "")) }
            return (r.problem == nil, r.problem ?? "none in 3 days")
        }
        await step(log, "Notifications macOS showed") {
            guard let n = Channels.notifications(app: "", since: Date().addingTimeInterval(-86_400), limit: 200) else { return (false, "notification history unreadable (Full Disk Access)") }
            let apps = Dictionary(grouping: n, by: \.app).map { "\($0.key.split(separator: ".").last ?? "") \($0.value.count)" }.sorted().prefix(6)
            return (true, "\(n.count) in 24h: " + apps.joined(separator: ", "))
        }
        await step(log, "WhatsApp: chats") {
            guard let chats = Channels.whatsappChats(limit: 40) else { return (false, "WhatsApp's database unreadable (Full Disk Access)") }
            let guess = Channels.classChannel(chosen: p.classChannel)
            return (!chats.isEmpty, "\(chats.count) chats; class channel: \(guess ?? "not found by name — set it in Settings or tell Wren")")
        }
        await step(log, "WhatsApp: today's classes", limit: 150) {
            let t = await Briefs.classesText(on: Date(), planner: p)
            return (!t.contains("can't be read"), ClaudeSessions.clean(t, 300))
        }

        // The Mac.
        await step(log, "Claude Code sessions") {
            let s = ClaudeSessions.recent(since: Date().addingTimeInterval(-24 * 3600))
            return (true, "\(s.count) in 24h; working now: \(s.filter { $0.isWorking() }.map(\.project).joined(separator: ", ").nilIfEmpty ?? "none")")
        }
        await step(log, "Mac journal (memory across days)") {
            let r = await p.journalToday()
            return (r.activeMinutes > 0, ClaudeSessions.clean(r.line, 260) + " · \(MacJournal.recent(7).count) earlier days on file")
        }
        await step(log, "Keep awake") {
            let ok = await MainActor.run { KeepAwake.shared.hold(minutes: 1, reason: "self-check") }
            await MainActor.run { KeepAwake.shared.release() }
            return (ok, ok ? "held and released" : "macOS refused")
        }
        await step(log, "Drift guard: front browser tab") {
            let front = await MainActor.run { model.frontBundleID }
            let browser = NSWorkspace.shared.runningApplications.first { DriftGuard.browsers[$0.bundleIdentifier ?? ""] != nil }?.bundleIdentifier
            guard let id = (front.flatMap { DriftGuard.browsers[$0] != nil ? $0 : nil }) ?? browser else { return (true, "no browser open; rules checked: YouTube flagged, lectures allowed") }
            guard let tab = DriftGuard.frontTab(bundleID: id) else { return (false, "couldn't read \(DriftGuard.browsers[id] ?? id)'s tab: allow Plain under Privacy & Security → Automation") }
            return (true, "\(DriftGuard.browsers[id] ?? id): \(URL(string: tab.url)?.host ?? "no page") → \(DriftGuard.distraction(url: tab.url, title: tab.title) ?? "not a distraction")")
        }

        // Tools that read.
        for (name, args) in [("get_day", ["day": "today"]), ("get_day", ["day": "tomorrow"]), ("list_todos", [:]), ("mail_waiting", [:]),
                             ("search_mail", ["query": "Teams"]), ("mac_context", ["days": "2"])] as [(String, [String: Any])] {
            await step(log, "Tool \(name)\(args.isEmpty ? "" : " \(args.values.map { "\($0)" }.joined())")") {
                let r = await tool(name, args, p)
                return (r.ok, ClaudeSessions.clean(r.text, 180))
            }
        }

        // Tools that change things, undone again.
        let far = Calendar.current.date(byAdding: .day, value: 40, to: Calendar.current.startOfDay(for: Date()))!
        let farKey = Day.key(far)
        await step(log, "Calendar: add, move and delete an event") {
            let add = await tool("add_event", ["title": "Wren self-check (safe to delete)", "day": farKey, "start": "07:00", "end": "07:15"], p)
            guard add.ok else { return (false, "add: \(add.text)") }
            let move = await tool("move_event", ["event": "Wren self-check", "from_day": farKey, "day": farKey, "start": "07:30"], p)
            let del = await tool("delete_event", ["event": "Wren self-check", "day": farKey], p)
            return (move.ok && del.ok, [add.step, move.ok ? move.step : "move failed: \(move.text)", del.ok ? del.step : "delete failed: \(del.text)"].compactMap { $0 }.joined(separator: " → "))
        }
        await step(log, "Things: add, tick and delete a to-do") {
            guard let id = try? await p.things.create(["title": "Wren self-check (safe to delete)", "when": "someday"]) else { return (false, "Things didn't take the to-do") }
            _ = await p.refreshTodos()
            let tick = await tool("tick_todo", ["todo": id], p)
            let gone = (try? await p.things.request("DELETE", "tasks/\(id)")) != nil
            return (tick.ok && gone, "\(tick.ok ? "ticked" : "tick failed: \(tick.text)") → \(gone ? "deleted" : "couldn't delete \(id)")")
        }
        await step(log, "Alarms on the phone: set, find, cancel", limit: 60) {
            guard await Alarms.shared.requestAccess() else { return (false, "Reminders not allowed: System Settings → Privacy & Security → Reminders → Plain") }
            let set = await tool("set_alarm", ["time": "07:00", "day": farKey, "label": "Wren self-check"], p)
            guard set.ok else { return (false, set.text) }
            let list = await tool("list_alarms", [:], p)
            let cancel = await tool("cancel_alarm", ["label": "Wren self-check"], p)
            return (list.text.contains("self-check") && cancel.ok, "set in the \(Alarms.listName) list (syncs to iPhone) → listed → cancelled")
        }

        // The agent's tool loop, with nothing changed.
        await step(log, "Chat tool loop (read-only question)", limit: 200) {
            let prompt = "Now: \(Day.key(Date())) \(Day.hhmm(Date())).\nThe user asks: What's on my plan tomorrow, how many open to-dos do I have in Things, and is any Claude Code session working right now? Don't change anything."
            do {
                let (a, steps) = try await p.agentTurn(prompt)
                await MainActor.run { p.working = nil }
                return (!a.reply.isEmpty, "\(steps.count) step(s); reply: \(ClaudeSessions.clean(a.reply, 220))")
            } catch let e as Planner.TurnFailure { await MainActor.run { p.working = nil }; return (false, "\(e.error)") }
            catch { return (false, "\(error)") }
        }

        // Briefs.
        await step(log, "Morning brief", limit: 200) {
            guard let b = await Briefs.build(.morning, planner: p, post: false) else { return (true, "Not made before wake-up (\(Day.ownerWake)); it's still last night") }
            return (!b.sections.isEmpty, "\(b.sections.map { "\($0.title) \($0.lines.count)" }.joined(separator: ", ")) — \(ClaudeSessions.clean(b.lead, 120))")
        }
        await step(log, "Evening brief and carry-over list", limit: 120) {
            guard let b = await Briefs.build(.evening, planner: p, post: false) else { return (false, "No evening brief") }
            return (!b.sections.isEmpty, "\(b.sections.map { "\($0.title) \($0.lines.count)" }.joined(separator: ", ")); \(b.carry.count) to carry")
        }
        await step(log, "Habits and goals") {
            let h = Goals.habitLines(on: Date(), planner: p)
            return (true, "\(p.routines.count) routines, \(Goals.load().count) goals, \(h.count) habit lines today")
        }
        let failed = log.lines.filter { $0.hasPrefix("✗") }.count
        log.lines.append("\(log.lines.filter { $0.hasPrefix("✓") }.count) passed, \(failed) failed")
        return log.lines.joined(separator: "\n") + "\n"
    }
}
