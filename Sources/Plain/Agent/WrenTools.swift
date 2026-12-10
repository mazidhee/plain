import Foundation

/// Wren's tools: one registry used by the chat's tool loop and by the bots (over MCP). Each tool says
/// what it needs, whether it only reads or changes something, whether it can run right now, and does
/// the work, returning what really happened. Wren only reports what a tool returned.
struct WrenTool {
    enum Effect: String { case read, write }

    /// Real JSON Schema parameter type (so frontier models get strict typed schemas instead of string-only hacks).
    enum ParamType {
        case string
        case integer
        case boolean
        case stringArray
        case objectArray
        case object
        case enumeration([String])

        var schemaFragment: [String: Any] {
            switch self {
            case .string: return ["type": "string"]
            case .integer: return ["type": "integer"]
            case .boolean: return ["type": "boolean"]
            case .stringArray: return ["type": "array", "items": ["type": "string"]]
            case .objectArray: return ["type": "array", "items": ["type": "object"]]
            case .object: return ["type": "object"]
            case .enumeration(let vals): return ["type": "string", "enum": vals]
            }
        }
    }

    var name: String
    var summary: String
    /// Argument name → description; a trailing "?" on the name marks it optional.
    var args: [(String, String)] = []
    /// Optional explicit JSON Schema types per argument key (without trailing "?").
    var types: [String: ParamType] = [:]
    var effect: Effect = .read
    /// Nil when it can run; otherwise why not, in plain words.
    var unavailable: (Planner) -> String? = { _ in nil }
    var run: (Planner, Args) async -> ToolResult

    /// Infers a clean JSON Schema type when not explicitly overridden in `types`.
    static func inferredType(key: String, description: String) -> ParamType {
        let k = key.lowercased()
        let d = description.lowercased()
        if d.contains("json array") || k == "items" || k == "blocks" { return .objectArray }
        if k == "minutes" || k == "days" || k == "hours" || k == "limit" || k == "depth" || k == "max"
            || k == "index" || k == "risk" || k == "units" || k == "amount_cents" { return .integer }
        if k == "done" || k == "busy" || k == "fresh" || k == "cached" || k == "off" || k == "unread"
            || k == "going" || k == "confirmed" || k == "complete" || k == "on_device" || k == "open_in_mail" { return .boolean }
        if k == "format" && d.contains("json") { return .enumeration(["json", "words"]) }
        if k == "level" && d.contains("urgent") { return .enumeration(["normal", "important", "urgent"]) }
        if k == "sort" && d.contains("date") { return .enumeration(["date", "name", "size", "kind"]) }
        if k == "kind" && d.contains("morning") && d.contains("evening") { return .enumeration(["morning", "evening"]) }
        return .string
    }

    /// One line for the model: name(args): what it does.
    var signature: String {
        let a = args.map { "\($0.0): \($0.1)" }.joined(separator: "; ")
        let tier = SafetyGate.tier(for: name, effect: effect)
        let tag: String
        switch tier {
        case .read: tag = ""
        case .reversibleWrite: tag = " [changes things, undoable]"
        case .externalCommit: tag = " [requires explicit human approval]"
        case .financial: tag = " [requires Touch ID & spend-cap check]"
        }
        return "- \(name)(\(a))\(tag): \(summary)"
    }

    /// The JSON schema MCP clients and structured-output runners want.
    var schema: [String: Any] {
        var props: [String: Any] = [:], required: [String] = []
        for (k, d) in args {
            let key = k.hasSuffix("?") ? String(k.dropLast()) : k
            let ptype = types[key] ?? Self.inferredType(key: key, description: d)
            var prop = ptype.schemaFragment
            prop["description"] = d
            props[key] = prop
            if !k.hasSuffix("?") { required.append(key) }
        }
        return ["type": "object", "properties": props, "required": required]
    }
}

struct ToolResult {
    var ok: Bool
    /// What the model reads back.
    var text: String
    /// What the user sees as a step ("Moved Team sync to Monday 10:30"); nil for reads that aren't worth a line.
    var step: String?
    /// Optional inverse operation recorded in `PlainDB.action_journal` for 1-click Undo.
    var inverseTool: String? = nil
    var inverseArgs: [String: Any]? = nil

    static func done(_ step: String, _ text: String? = nil, undo tool: String? = nil, undoArgs: [String: Any]? = nil) -> ToolResult {
        ToolResult(ok: true, text: text ?? step, step: step, inverseTool: tool, inverseArgs: undoArgs)
    }
    static func read(_ text: String, step: String? = nil) -> ToolResult { ToolResult(ok: true, text: text, step: step) }
    static func fail(_ text: String) -> ToolResult { ToolResult(ok: false, text: text, step: nil) }
}

/// Arguments as the model sent them, read forgivingly (numbers as text, text as numbers).
struct Args {
    var raw: [String: Any]
    func s(_ k: String) -> String {
        if let v = raw[k] as? String { return v.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let v = raw[k] as? NSNumber { return v.stringValue }
        if let v = raw[k] as? [String] { return v.joined(separator: ", ") }
        return ""
    }
    func int(_ k: String) -> Int? { Int(s(k).filter { $0.isNumber || $0 == "-" }) }
    func bool(_ k: String, default d: Bool) -> Bool {
        if let b = raw[k] as? Bool { return b }
        let v = s(k).lowercased()
        return v.isEmpty ? d : ["true", "yes", "1", "done", "on"].contains(v)
    }
    func list(_ k: String) -> [String] {
        if let a = raw[k] as? [String] { return a }
        return s(k).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

enum WrenTools {
    static func named(_ name: String) -> WrenTool? { all.first { $0.name == name } }

    /// What the chat's system prompt lists.
    static func catalog(_ planner: Planner) -> String {
        all.map { t in t.signature + (t.unavailable(planner).map { " (not available now: \($0))" } ?? "") }.joined(separator: "\n")
    }

    /// Enforces Tier-2 external-commit gating inside model turns (`SafetyGate.humanApprovedID == nil`).
    /// Enabled during interactive agent turns (`AgentRuntime.inModelTurn`), while preserving direct tool tests.
    @TaskLocal static var enforceSafetyWall = false

    static func run(_ name: String, _ raw: [String: Any], planner: Planner, recordUndo: Bool = true) async -> ToolResult {
        guard let t = named(name) else { return .fail("There's no tool called \(name). Use tool_search to find available tools.") }
        if let why = t.unavailable(planner) { return .fail(why) }
        // Preflight: verify every required argument is present before executing.
        let required = t.args.compactMap { $0.0.hasSuffix("?") ? nil : $0.0 }
        let missing = required.filter { k in
            guard let v = raw[k] else { return true }
            if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return false
        }
        if !missing.isEmpty {
            return .fail("Missing required argument\(missing.count == 1 ? "" : "s") for \(name): \(missing.joined(separator: ", ")). Expected: \(t.signature)")
        }
        // Zero-secret-in-prompt guard on every tool call.
        let rawJSON = SafetyGate.canonicalJSON(raw)
        if SafetyGate.containsRawCardSecret(rawJSON) {
            return .fail("Refused: raw payment card numbers are never allowed in tool calls. Use an opaque vault:// instrument reference.")
        }
        // Tier 2 Structural Draft-vs-Commit Wall: inside an LLM turn, external sends NEVER execute directly.
        let tier = SafetyGate.tier(for: name, effect: t.effect)
        if enforceSafetyWall, tier == .externalCommit, SafetyGate.humanApprovedID == nil {
            let approval = SafetyGate.stageExternal(
                kind: name,
                title: "\(verb(name)) (\(Args(raw: raw).s("to").isEmpty ? name : Args(raw: raw).s("to")))",
                summary: Planner.argText(raw),
                payload: raw
            )
            return .done("Held for your approval (\(approval.id))",
                         "HELD FOR APPROVAL (id=\(approval.id), sha256=\(approval.payloadHash.prefix(12))). Nothing was sent or executed. Tell the owner it is ready in Needs You for their explicit approval.")
        }
        if Planner.testRun, t.effect == .write, ["add_event", "move_event", "delete_event", "add_todo", "tick_todo", "set_alarm", "cancel_alarm", "carry_over", "keep_awake", "teams_draft", "teams_send", "mail_send"].contains(name) {
            return .done("(test run) would \(name): \(Planner.argText(raw))")
        }
        var r = await t.run(planner, Args(raw: raw))
        r.text = PrivateTopics.redact(r.text)
        if recordUndo, r.ok, t.effect == .write {
            let invArgs = r.inverseArgs.map { SafetyGate.canonicalJSON($0) }
            let rec = PlainDB.shared.recordAction(
                tool: name, tier: tier.rawValue, summary: r.step ?? name,
                argsJSON: PrivateTopics.redact(rawJSON),
                afterJSON: SafetyGate.canonicalJSON(["text": String(r.text.prefix(500))]),
                inverseTool: r.inverseTool, inverseArgsJSON: invArgs
            )
            if r.inverseTool != nil && !r.text.contains("undo") && !r.text.contains("Undo") {
                r.text += " (action id \(rec.id); undo with undo_action)"
            }
        }
        ClaudeCLI.log("tool \(name) \(r.ok ? "ok" : "failed"): \(r.text.prefix(160).replacingOccurrences(of: "\n", with: " "))")
        return r
    }

    // MARK: Parsing

    static func day(_ s: String) -> Date? { s.isEmpty ? Calendar.current.startOfDay(for: Date()) : Planner.dayFrom(s) }

    /// "15:30", "3:30pm", "3pm", "9" → that time on `date`.
    static func time(_ s: String, on date: Date) -> Date? {
        let t = s.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ".", with: ":")
        guard !t.isEmpty else { return nil }
        let pm = t.hasSuffix("pm"), am = t.hasSuffix("am")
        let core = (pm || am) ? String(t.dropLast(2)) : t
        let parts = core.split(separator: ":").compactMap { Int($0) }
        guard var h = parts.first, (0...24).contains(h) else { return nil }
        let m = parts.count > 1 ? parts[1] : 0
        if pm && h < 12 { h += 12 }
        if am && h == 12 { h = 0 }
        return Day.at(date, h, m)
    }

    static func todo(_ q: String, in list: [PlannerTodo]) -> PlannerTodo? {
        if let t = list.first(where: { $0.id == q }) { return t }
        if let t = list.first(where: { $0.title.caseInsensitiveCompare(q) == .orderedSame }) { return t }
        let ranked = TaskSearch.rank(q, in: list.map { ThingsTask(id: $0.id, title: $0.title, context: $0.context) })
        return ranked.first.flatMap { r in list.first { $0.id == r.id } }
    }

    /// The calendar event meant by `q` (an id or words of its title) on `day`, or the next week when no day.
    enum Match { case success(CalendarEvent), failure(String) }

    static func event(_ q: String, day: Date?, planner: Planner) async -> Match {
        let days = day.map { [$0] } ?? (0..<8).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: Calendar.current.startOfDay(for: Date())) }
        var evs: [CalendarEvent] = []
        for d in days { evs += await planner.events(on: d) }
        if let e = evs.first(where: { $0.id == q }) { return .success(e) }
        let words = TaskSearch.words(q).filter { !TaskSearch.stopwords.contains($0) }
        let scored = evs.map { e -> (CalendarEvent, Double) in
            let tw = TaskSearch.words(e.title)
            return (e, words.reduce(0.0) { sum, w in sum + (tw.map { TaskSearch.score(w, $0) }.max() ?? 0) })
        }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        guard let best = scored.first else {
            return .failure("No event matching \"\(q)\"\(day.map { " on \(Day.dayLabel($0))" } ?? " in the next week"). Events: " + evs.prefix(12).map { "\($0.title) (\(Day.dayLabel($0.start)) \(Day.hhmm($0.start)))" }.joined(separator: "; "))
        }
        let ties = scored.filter { $0.1 == best.1 }
        if ties.count > 1, Set(ties.map { $0.0.title }).count > 1 {
            return .failure("More than one event matches \"\(q)\": " + ties.map { "\($0.0.title), \(Day.dayLabel($0.0.start)) \(Day.hhmm($0.0.start)) (id \($0.0.id))" }.joined(separator: "; ") + ". Ask which one, or use its id.")
        }
        return .success(best.0)
    }

    // MARK: The tools

    static let all: [WrenTool] = [
        WrenTool(name: "calendar_range", summary: "Structured calendar for a range of days (for a month view): each day's plan blocks and calendar events as JSON.",
                 args: [("from", "YYYY-MM-DD"), ("to", "YYYY-MM-DD, at most 62 days after from")]) { p, a in
            guard let from = Day.date(a.s("from")), let to = Day.date(a.s("to")), to >= from,
                  to.timeIntervalSince(from) <= 62 * 86400 else { return .fail("Give from and to as YYYY-MM-DD, at most 62 days apart.") }
            let end = Calendar.current.date(byAdding: .day, value: 1, to: to)!
            var all: [CalendarEvent] = []
            for acct in p.accounts { if let e = try? await acct.events(from: from, to: end) { all += e } }
            all = Planner.dedupe(all)
            let iso = ISO8601DateFormatter()
            var days: [[String: Any]] = []
            var d = from
            while d <= to {
                let dayDate = d
                let key = Day.key(dayDate)
                let next = Calendar.current.date(byAdding: .day, value: 1, to: dayDate)!
                let evs = all.filter { $0.start < next && $0.end > dayDate }
                let timed = evs.filter { !$0.isAllDay }
                let plan = await MainActor.run { Calendar.current.isDate(dayDate, inSameDayAs: p.day) ? (p.pending ?? p.plan) : (p.store.load(key) ?? DayPlan(day: key)) }
                let blocks = await MainActor.run { p.merged(plan, timed) }.filter { $0.state != .removed }
                var items: [[String: Any]] = blocks.map { b in
                    var o: [String: Any] = ["id": b.id, "title": b.title, "kind": b.kind.rawValue, "start": iso.string(from: b.start), "end": iso.string(from: b.end),
                                            "fromCalendar": b.eventID != nil && b.source != .wren, "planned": b.source == .wren]
                    if let n = b.note { o["note"] = n }
                    return o
                }
                // The flow: what's planned and proposed, with the gaps between labelled (breaks, transitions, free
                // time), from waking to bed, so the day reads as one continuous plan.
                let (wakeAt, bedAt) = await MainActor.run { (p.profile.isEmpty ? p.settings.dayStart : p.profile.wake, p.profile.isEmpty ? p.settings.dayEnd : p.profile.bed) }
                if d >= Calendar.current.startOfDay(for: Date()), let wake = Day.at(d, wakeAt), let bed = Day.at(d, bedAt) {
                    var busy = blocks.map { DayFlow.Busy(title: $0.title, start: $0.start, end: $0.end, focus: [.study, .work, .focus, .class].contains($0.kind)) }
                    if let prop = ProposalStore.latest(covering: key) {
                        busy += prop.blocks.filter { $0.day == key && $0.state == .proposed && $0.conflict == nil }
                            .map { DayFlow.Busy(title: $0.title, start: $0.start, end: $0.end, focus: [.study, .work, .focus].contains($0.kind)) }
                    }
                    let rules = RangePlanner.Rules.load()
                    for f in DayFlow.fill(busy, from: wake, to: bed, buffer: rules.buffer, breakAfter: rules.breakAfter, breakMinutes: rules.breakMinutes) {
                        items.append(["id": "flow-\(key)-\(Int(f.start.timeIntervalSince1970))", "title": f.title, "kind": f.kind.rawValue, "start": iso.string(from: f.start),
                                      "end": iso.string(from: f.end), "fill": true, "fromCalendar": false, "planned": false])
                    }
                }
                items += evs.filter(\.isAllDay).map { ["id": $0.id, "title": $0.title, "kind": "allday", "start": iso.string(from: $0.start), "end": iso.string(from: $0.end), "allDay": true, "fromCalendar": true, "planned": false] }
                days.append(["day": key, "items": items])
                d = next
            }
            var body: [String: Any] = ["days": days]
            if let why = await MainActor.run(body: { p.calendarProblem() }) { body["calendarProblem"] = why }
            let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
            return .read(String(decoding: data, as: UTF8.self))
        },
        WrenTool(name: "get_day", summary: "The plan and calendar for a day: each block and event with its id, time, to-dos and whether they're done.",
                 args: [("day?", "today, tomorrow, a weekday or YYYY-MM-DD")]) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day \"\(a.s("day"))\".") }
            let evs = await p.events(on: d)
            let plan = await MainActor.run { Calendar.current.isDate(d, inSameDayAs: p.day) ? (p.pending ?? p.plan) : (p.store.load(Day.key(d)) ?? DayPlan(day: Day.key(d))) }
            let blocks = await MainActor.run { p.merged(plan, evs) }.filter { $0.state != .removed }
            guard !blocks.isEmpty else { return .read("\(Day.dayLabel(d)): nothing planned and nothing on the calendar.") }
            let lines = blocks.map { b -> String in
                var l = "- \(Day.hhmm(b.start))–\(Day.hhmm(b.end)) \(b.isFixed ? "event id=\(b.eventID ?? b.id)" : "block id=\(b.id) [\(b.kind.rawValue)]") \(b.title)"
                if b.isDone { l += " ✓done" } else if b.skipped { l += " (skipped)" }
                if let items = b.items, !items.isEmpty { l += " — to-dos: " + items.map { "\($0.title)\($0.done == true ? " ✓" : "") (thingsId \($0.thingsID))" }.joined(separator: "; ") }
                return l
            }
            return .read("\(Day.dayLabel(d)) (\(Day.key(d))), \(plan.isApproved ? "plan approved" : "no approved plan"):\n" + lines.joined(separator: "\n"))
        },
        WrenTool(name: "list_todos", summary: "Open to-dos in Things 4, most pressing first, with ids. query narrows it.",
                 args: [("query?", "words to look for")]) { p, a in
            guard let all = await p.loadTodos() else { return .fail("Things 4 isn't answering. Is it open?") }
            var list = await MainActor.run { p.rankTodos(all, on: Date()) }
            if !a.s("query").isEmpty {
                let ranked = TaskSearch.rank(a.s("query"), in: list.map { ThingsTask(id: $0.id, title: $0.title, context: $0.context) }, limit: 15)
                list = ranked.compactMap { r in list.first { $0.id == r.id } }
            }
            guard !list.isEmpty else { return .read("No open to-dos\(a.s("query").isEmpty ? "" : " matching \"\(a.s("query"))\"").") }
            let lines: [String] = list.prefix(25).map { t in
                var l = "- id=\(t.id) \"\(t.title)\""
                if let c = t.context { l += " in \(c)" }
                if let d = t.deadline { l += " due \(Day.key(d))" }
                if t.isUrgent { l += " URGENT" } else if t.isImportant { l += " IMPORTANT" }
                return l
            }
            return .read(lines.joined(separator: "\n"))
        },
        WrenTool(name: "tick_todo", summary: "Mark a to-do done (or not done) in Things 4 and on the plan.",
                 args: [("todo", "its id or title"), ("done?", "true (default) or false to reopen")], effect: .write) { p, a in
            guard let all = await p.loadTodos() else { return .fail("Things 4 isn't answering. Is it open?") }
            let doneNow = a.bool("done", default: true)
            var target = todo(a.s("todo"), in: all)
            if target == nil, !doneNow, let done = try? await p.things.request("GET", "tasks", query: ["status": "completed", "q": a.s("todo"), "limit": "5"]) as? [[String: Any]],
               let first = done.first, let id = first["id"] as? String { target = PlannerTodo(id: id, title: first["title"] as? String ?? a.s("todo")) }
            guard let t = target else { return .fail("No to-do matching \"\(a.s("todo"))\" in Things.") }
            do {
                if doneNow { try await p.things.complete(t.id) } else { try await p.things.request("POST", "tasks/\(t.id)/reopen") }
                await MainActor.run { p.applyDone(t.id, done: doneNow); if doneNow { p.removeTodo(t.id) } }
                return .done(doneNow ? "Ticked off \(t.title)" : "Reopened \(t.title)",
                             undo: "tick_todo", undoArgs: ["todo": t.id, "done": !doneNow])
            } catch { return .fail("Things wouldn't \(doneNow ? "complete" : "reopen") \(t.title): \(error)") }
        },
        WrenTool(name: "add_todo", summary: "Add a to-do to Things 4. For work an agent takes on (\"do this for me\"), set agent to who does it (Plain, Work, School, Career, or a coding session: Claude Code, Codex) and link to the chat it came from, so the owner can follow it in Things 4; then task_progress as it goes. Answers with the to-do's id.",
                 args: [("title", "starts with a verb"), ("when?", "today, tomorrow, evening, or empty for the inbox"), ("notes?", "details"),
                        ("agent?", "who does it, when it isn't the owner"), ("link?", "the chat it came from, e.g. nod://chats/<id>"), ("deadline?", "YYYY-MM-DD")], effect: .write) { p, a in
            var body: [String: Any] = ["title": a.s("title")]
            if !a.s("notes").isEmpty { body["notes"] = a.s("notes") }
            if ["today", "tomorrow", "evening", "anytime", "someday"].contains(a.s("when").lowercased()) { body["when"] = a.s("when").lowercased() }
            if !a.s("agent").isEmpty { body["agent"] = a.s("agent") }
            if !a.s("link").isEmpty { body["link"] = a.s("link") }
            // The due date, however it came ("deadline", "due", an ISO time): never silently dropped.
            let rawDue = ["deadline", "due", "due_date", "dueDate"].map { a.s($0) }.first { !$0.isEmpty } ?? ""
            var note = ""
            if !rawDue.isEmpty {
                let day = String(rawDue.prefix(10))
                if Day.date(day) != nil { body["deadline"] = day } else { note = " It has no due date: \"\(rawDue)\" isn't a YYYY-MM-DD date, so tell the owner or add it again with one." }
            }
            // A date in when (YYYY-MM-DD) schedules it for that day instead of the inbox.
            if body["when"] == nil, Day.date(String(a.s("when").prefix(10))) != nil { body["when"] = String(a.s("when").prefix(10)) }
            do {
                let id = try await p.things.create(body); _ = await p.refreshTodos()
                let due = (body["deadline"] as? String).map { ", due \($0)" } ?? ""
                let place = (body["when"] as? String).map { " for \($0)" } ?? " in the Inbox"
                return .done("Added \(a.s("title")) to Things\(place)\(due) (id \(id))\(a.s("agent").isEmpty ? "" : " for \(a.s("agent"))").\(note)")
            }
            catch { return .fail("Things didn't take it: \(error)") }
        },
        WrenTool(name: "task_progress", summary: "How an agent's to-do in Things 4 is going, so the owner can follow it there: start (it's being worked on), ask (a question the owner answers in the task's thread; it shows as waiting on them), note (an update), or finish (done, with a one-line result; review true leaves it open as \"ready for your review\").",
                 args: [("id", "the to-do's id"), ("step", "start, ask, note or finish"), ("text?", "the question, update or result"), ("review?", "true to leave it open for the owner to check"),
                        ("agent?", "who is speaking, so Things shows their face: Plain, Work, School, Career")], effect: .write) { _, a in
            let id = a.s("id"), text = a.s("text")
            let who: [String: Any] = a.s("agent").isEmpty ? [:] : ["agent": a.s("agent")]
            guard !id.isEmpty else { return .fail("Say which to-do (its id).") }
            let c = ThingsClient()
            do {
                switch a.s("step").lowercased() {
                case "start": try await c.request("POST", "tasks/\(id)/start", body: who); return .done("Started it in Things.")
                case "ask":
                    guard !text.isEmpty else { return .fail("Say the question.") }
                    try await c.request("POST", "tasks/\(id)/comments", body: who.merging(["text": text, "kind": "question"]) { $1 }); return .done("Asked in Things; it's waiting on the owner.")
                case "note":
                    guard !text.isEmpty else { return .fail("Say the update.") }
                    try await c.request("POST", "tasks/\(id)/comments", body: who.merging(["text": text, "kind": "update"]) { $1 }); return .done("Noted on the to-do.")
                case "finish":
                    var body: [String: Any] = who.merging(["summary": text.isEmpty ? "Done." : text]) { $1 }
                    if a.s("review").lowercased() == "true" { body["review"] = true }
                    try await c.request("POST", "tasks/\(id)/finish", body: body); return .done(body["review"] != nil ? "Ready for the owner's review in Things." : "Finished in Things.")
                default: return .fail("step is start, ask, note or finish.")
                }
            } catch { return .fail("Things didn't take it: \(error)") }
        },
        WrenTool(name: "add_event", summary: "Put an event on the user's calendar. Put links, meeting IDs and passcodes in notes.",
                 args: [("title", "the event"), ("day", "today, tomorrow, a weekday or YYYY-MM-DD"), ("start", "HH:MM"), ("end?", "HH:MM, an hour after start if not said"),
                        ("notes?", "links and details"), ("busy?", "true (default) or false")], effect: .write,
                 unavailable: { p in p.writeAccount == nil ? "No calendar to write to: pick one in Settings → Calendars (\"Wren adds blocks to\")." : nil }) { p, a in
            guard let d = day(a.s("day")), let s = time(a.s("start"), on: d) else { return .fail("I couldn't tell when: day \"\(a.s("day"))\", start \"\(a.s("start"))\".") }
            let e = time(a.s("end"), on: d).flatMap { $0 > s ? $0 : nil } ?? s.addingTimeInterval(3600)
            guard let acct = p.writeAccount else { return .fail("No calendar to write to.") }
            let b = PlanBlock(kind: .personal, title: a.s("title"), start: s, end: e, note: a.s("notes").isEmpty ? nil : a.s("notes"), source: .wren, busy: a.bool("busy", default: true), state: .kept)
            do { let id = try await acct.create(b); await p.refresh()
                return .done("Added \(a.s("title")) on \(Day.dayLabel(s)), \(Day.range(s, e))", "Added. Event id \(id).",
                             undo: "delete_event", undoArgs: ["event": id, "day": Day.key(s)]) }
            catch { return .fail("The calendar wouldn't take it: \(error.localizedDescription)") }
        },
        WrenTool(name: "move_event", summary: "Move a calendar event to another day or time. Keeps its notes, links and invitees.",
                 args: [("event", "its id (from get_day) or words of its title"), ("from_day?", "the day it's on now, if known"), ("day", "the new day"),
                        ("start", "new start HH:MM"), ("end?", "new end HH:MM; keeps its length if not given")], effect: .write,
                 unavailable: { p in p.mac.isConnected ? nil : "Wren can only move events through the Mac's Calendar; connect it in Settings → Calendars." }) { p, a in
            let from = a.s("from_day").isEmpty ? nil : day(a.s("from_day"))
            switch await event(a.s("event"), day: from, planner: p) {
            case .failure(let why): return .fail(why)
            case .success(let ev):
                guard let d = day(a.s("day")), let s = time(a.s("start"), on: d) else { return .fail("I couldn't read the new time.") }
                let e = time(a.s("end"), on: d).flatMap { $0 > s ? $0 : nil } ?? s.addingTimeInterval(ev.end.timeIntervalSince(ev.start))
                do { _ = try p.mac.move(ev.id, start: s, end: e); await p.refresh()
                    return .done("Moved \(ev.title) to \(Day.dayLabel(s)), \(Day.range(s, e))",
                                 undo: "move_event", undoArgs: ["event": ev.id, "from_day": Day.key(s), "day": Day.key(ev.start), "start": Day.hhmm(ev.start), "end": Day.hhmm(ev.end)]) }
                catch { return .fail("Couldn't move \(ev.title): \(error)") }
            }
        },
        WrenTool(name: "delete_event", summary: "Remove an event from the calendar (one occurrence of a repeating event). Only when the user asked for it.",
                 args: [("event", "its id (from get_day) or words of its title"), ("day?", "the day it's on")], effect: .write,
                 unavailable: { p in p.mac.isConnected ? nil : "Wren can only remove events through the Mac's Calendar; connect it in Settings → Calendars." }) { p, a in
            switch await event(a.s("event"), day: a.s("day").isEmpty ? nil : day(a.s("day")), planner: p) {
            case .failure(let why): return .fail(why)
            case .success(let ev):
                do { try p.mac.remove(ev.id); await p.refresh(); return .done("Removed \(ev.title) (\(Day.dayLabel(ev.start)) \(Day.time.string(from: ev.start)))") }
                catch { return .fail("Couldn't remove \(ev.title): \(error)") }
            }
        },
        WrenTool(name: "move_block", summary: "Move or resize one of Wren's plan blocks.",
                 args: [("block", "its id (from get_day) or title"), ("day?", "the day it's on, default today"), ("start", "HH:MM"), ("end?", "HH:MM; keeps its length if not given")], effect: .write) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day.") }
            return await p.editBlock(a.s("block"), on: d) { b in
                guard let s = time(a.s("start"), on: d) else { return "I couldn't read the start time." }
                let e = time(a.s("end"), on: d).flatMap { $0 > s ? $0 : nil } ?? s.addingTimeInterval(b.end.timeIntervalSince(b.start))
                b.start = s; b.end = e
                return nil
            }
        },
        WrenTool(name: "remove_block", summary: "Take one of Wren's blocks off the plan.",
                 args: [("block", "its id or title"), ("day?", "default today")], effect: .write) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day.") }
            return await p.removeBlock(a.s("block"), on: d)
        },
        WrenTool(name: "set_day", summary: "Save YOUR layout of a day: the blocks you give replace the rest of that day (done and started blocks stay), are checked against the requirements and bedtime, and go on the calendar. Returns exactly what was saved.",
                 args: [("day", "today, tomorrow, a weekday or YYYY-MM-DD"),
                        ("blocks", "JSON array of {kind: work|focus|study|todo|meal|routine|personal|workout|rest, title, start: HH:MM, end: HH:MM, note?, thingsId?}, in order, no overlaps with calendar events"),
                        ("must?", "every time requirement, one per line: \"90m Daniel demo prep before 12:00\"")], effect: .write) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day.") }
            var raw: Any? = a.raw["blocks"]
            if let text = raw as? String, let data = text.data(using: .utf8) { raw = try? JSONSerialization.jsonObject(with: data) }
            guard let list = raw as? [[String: Any]], !list.isEmpty,
                  let data = try? JSONSerialization.data(withJSONObject: list),
                  let parsed = try? JSONDecoder().decode([Planner.Lenient<Planner.DraftAnswer.Block>].self, from: data) else {
                return .fail("I couldn't read the blocks. Send a JSON array of {kind, title, start, end}.")
            }
            let blocks = parsed.compactMap(\.value)
            let rules = a.s("must").split(whereSeparator: { $0 == "\n" || $0 == ";" }).compactMap { PlanRequirement.parse(String($0), on: d) }
            return await p.setDay(d, blocks: blocks, rules: rules)
        },
        WrenTool(name: "place_day", summary: "THE way to plan or replan a day: give WHAT should happen and Plain works out the times in code, around the calendar, classes (timetable plus class chat), the morning routine and wind-down, and anything already started or done. Each item has a length and a loose window, never a clock time unless it truly is fixed. Returns exactly what was saved, what didn't fit and any free time.",
                 args: [("day", "today, tomorrow, a weekday or YYYY-MM-DD"),
                        ("items", "JSON array, in your order of importance, of {title, kind: work|focus|study|todo|meal|personal|workout|rest, minutes, window?: morning|midday|afternoon|evening|any, at?: HH:MM (only for something truly fixed: a call booked at 17:05, a run at 18:00), notBefore?: HH:MM, deadline?: HH:MM (must be finished by), priority?: 1-3 (1 most important), mustToday?: bool (default true), splittable?: bool (long study or project work: true), minChunk?, maxChunk? (minutes, default 30/90), note?, thingsId?}. Include the day's meals as items (kind meal, window or at). Don't include classes, calendar events, the morning routine or wind-down: Plain adds those.")], effect: .write) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day.") }
            var raw: Any? = a.raw["items"]
            if let text = raw as? String, let data = text.data(using: .utf8) { raw = try? JSONSerialization.jsonObject(with: data) }
            guard let list = raw as? [[String: Any]], !list.isEmpty else { return .fail("Send items as a JSON array of {title, kind, minutes, window}.") }
            func time(_ v: Any?) -> Date? { (v as? String).flatMap { Day.at(d, $0) } }
            func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0) } }
            let items: [DayPlacer.Item] = list.compactMap { x in
                guard let title = x["title"] as? String, !title.isEmpty, let m = int(x["minutes"]), m > 0 else { return nil }
                var i = DayPlacer.Item(title: title, kind: BlockKind(rawValue: x["kind"] as? String ?? "") ?? .focus, minutes: min(m, 600))
                i.window = DayPlacer.Window(rawValue: (x["window"] as? String ?? "any").lowercased()) ?? .any
                i.at = time(x["at"]); i.notBefore = time(x["notBefore"]); i.deadline = time(x["deadline"])
                i.priority = int(x["priority"]) ?? 2
                i.mustToday = x["mustToday"] as? Bool ?? true
                i.splittable = x["splittable"] as? Bool ?? false
                i.minChunk = int(x["minChunk"]) ?? 30; i.maxChunk = int(x["maxChunk"]) ?? 90
                i.note = x["note"] as? String; i.thingsID = x["thingsId"] as? String
                return i
            }
            guard !items.isEmpty else { return .fail("None of the items had a title and minutes.") }
            return await p.placeDay(d, items: items)
        },
        WrenTool(name: "plan_day", summary: "Plan a whole day into time blocks from the calendar, to-dos, routines and the note, and put it on the calendar. Done and started blocks stay.",
                 args: [("day", "today, tomorrow, a weekday or YYYY-MM-DD"), ("note?", "what the user said about that day"),
                        ("must?", "every hard requirement they gave, one per line, with length and window: \"90m Daniel demo prep before 12:00\", \"2h interview prep after 07:10\", \"30m run at 21:00\". These are checked and placed if the plan misses them.")], effect: .write) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day.") }
            let rules = a.s("must").split(whereSeparator: { $0 == "\n" || $0 == ";" }).compactMap { PlanRequirement.parse(String($0), on: d) }
            await p.autoPlanDay(d, note: a.s("note").isEmpty ? "Planned because the user asked." : a.s("note"), quiet: true, rules: rules)
            let plan = p.store.load(Day.key(d))
            let mine = (plan?.blocks ?? []).filter { !$0.isFixed && $0.kind != .rest && $0.state != .removed }
            let missed = plan?.didntFit.map { " No room for: \($0.joined(separator: ", "))." } ?? ""
            let checks = await MainActor.run { p.planChecks[Day.key(d)] ?? [] }
            return .done("Planned \(Day.dayLabel(d)): \(mine.count) blocks", "Planned \(Day.dayLabel(d)):\n" + mine.map { "- \(Day.hhmm($0.start))–\(Day.hhmm($0.end)) \($0.title)" }.joined(separator: "\n") + missed
                + (checks.isEmpty ? "" : "\nChecks (tell the user about any ✗ and any free time, honestly):\n" + checks.map { "- \($0)" }.joined(separator: "\n")))
        },
        WrenTool(name: "carry_over", summary: "Carry unfinished to-dos to tomorrow: they move to Tomorrow in Things and come first in tomorrow's plan.",
                 args: [("todos?", "comma-separated ids or titles; empty means everything that slipped today")], effect: .write) { p, a in
            let moved = await Briefs.carry(a.list("todos"), planner: p)
            return moved.isEmpty ? .fail("Nothing to carry over.") : .done("Carried \(moved.count) to tomorrow: \(moved.joined(separator: ", "))")
        },
        WrenTool(name: "set_alarm", summary: "Set an alarm that rings on the user's iPhone (a reminder with an alarm in Reminders, list \"Wren\").",
                 args: [("time", "HH:MM or 6:30am"), ("day?", "default today, or tomorrow if the time has passed"), ("label?", "what it's for")], effect: .write) { _, a in
            var d = day(a.s("day")) ?? Calendar.current.startOfDay(for: Date())
            guard var at = time(a.s("time"), on: d) else { return .fail("I couldn't read the time \"\(a.s("time"))\".") }
            if a.s("day").isEmpty, at <= Date() { d = Day.tomorrow(); at = time(a.s("time"), on: d) ?? at }
            let label = a.s("label").isEmpty ? "Alarm" : a.s("label")
            do { _ = try await Alarms.shared.set(label, at: at); return .done("Set \(label) for \(Day.dayLabel(at)) at \(Day.time.string(from: at)), on your phone too") }
            catch { return .fail("\(error)") }
        },
        WrenTool(name: "cancel_alarm", summary: "Cancel Wren's alarms whose label matches.", args: [("label", "words of the label")], effect: .write) { _, a in
            let n = await Alarms.shared.remove(matching: a.s("label"))
            return n == 0 ? .fail("No alarm matching \"\(a.s("label"))\".") : .done("Cancelled \(n) alarm\(n == 1 ? "" : "s")")
        },
        WrenTool(name: "list_alarms", summary: "Alarms Wren has set that haven't rung yet.") { _, _ in
            let list = await Alarms.shared.upcoming()
            return .read(list.isEmpty ? "No alarms set." : list.map { "- \($0.title ?? "Alarm") at \($0.dueDateComponents?.date.map { "\(Day.dayLabel($0)) \(Day.hhmm($0))" } ?? "?")" }.joined(separator: "\n"))
        },
        WrenTool(name: "keep_awake", summary: "Keep the Mac awake (idle sleep) for a while, or stop. Closing the lid still sleeps it unless plugged in with an external display.",
                 args: [("minutes?", "how long; empty for until turned off"), ("off?", "true to stop")], effect: .write) { _, a in
            if a.bool("off", default: false) { await MainActor.run { KeepAwake.shared.release() }; return .done("The Mac can sleep again") }
            let m = a.int("minutes")
            let ok = await MainActor.run { KeepAwake.shared.hold(minutes: m, reason: "Asked to stay awake") }
            return ok ? .done(m.map { "Keeping the Mac awake for \(Day.duration($0))" } ?? "Keeping the Mac awake until you say stop", KeepAwake.lidNote) : .fail("macOS refused the keep-awake request.")
        },
        WrenTool(name: "claude_sessions", summary: "The user's Claude Code sessions: project, title, last ask, last answer, and which are working now.",
                 args: [("hours?", "how far back, default 24")]) { _, a in
            .read(ClaudeSessions.summary(ClaudeSessions.recent(since: Date().addingTimeInterval(-Double(a.int("hours") ?? 24) * 3600))))
        },
        WrenTool(name: "mac_context", summary: "What happened on the Mac on recent days: hours on it, main apps, focus, done and slipped, Claude Code work, where they left off.",
                 args: [("days?", "how many days back, default 3")]) { p, a in
            await p.journalBackfill(days: a.int("days") ?? 3)
            let today = await p.journalToday()
            return .read("Today so far: \(today.line)\n" + MacJournal.context(days: a.int("days") ?? 3))
        },
        WrenTool(name: "day_review", summary: "How a day went, for the evening review: the plan's blocks kept, partly kept or missed (planned and done minutes), to-dos finished in Things, focus and study time, hours at the Mac and the main apps, and the saved review's note. Today (up past midnight, the day before) unless a day is given.",
                 args: [("day?", "today, yesterday or YYYY-MM-DD; default the day being lived")]) { p, a in
            let d: Date
            if a.s("day").isEmpty || a.s("day").lowercased() == "today" { d = Day.ownerDay() }
            else if let x = day(a.s("day")) { d = x } else { return .fail("I couldn't read the day \"\(a.s("day"))\".") }
            let r = await p.report(for: d)
            return .read(DailyReport.reviewText(r), step: "Looked back at \(Day.dayLabel(d))")
        },
        WrenTool(name: "mail_waiting", summary: "Email waiting on the user (work and personal): who, what, why, any drafted reply, with ids. Refreshed first when older than 30 minutes; says when it was last checked.") { p, _ in
            let last = await MainActor.run { p.lastMailCheck }
            if Date().timeIntervalSince(last ?? .distantPast) > 30 * 60 {
                MailKeeper.ensureRunning()
                await p.checkMail()
            }
            let checked = await MainActor.run { p.lastMailCheck }
            let t = await MainActor.run { p.mailContext() }
            let stamp = checked.map { "(checked \(Day.dayLabel($0)) \(Day.hhmm($0)))\n" } ?? ""
            if !t.isEmpty { return .read(stamp + t) }
            return .read(t.isEmpty ? "Nothing in their mail is waiting on them." : t)
        },
        WrenTool(name: "inbox", summary: "Everything that arrived in the user's inboxes (every Mail account: work and personal), newest first: time, sender, subject, unread/flagged/replied, and an id for read_email. Use this for \"did I get any email/messages\". Say which accounts and time span you checked.",
                 args: [("hours?", "how far back, default 24"), ("account?", "work, personal, or empty for all"), ("unread?", "true for unread only")]) { p, a in
            let accounts = await MainActor.run { p.mailAccounts }
            guard !accounts.isEmpty else { return .fail("No Mail accounts are set up in Apple Mail on this Mac.") }
            let hours = a.int("hours") ?? 24
            let since = Date().addingTimeInterval(-Double(hours) * 3600)
            let want = a.s("account").lowercased()
            let unreadOnly = a.bool("unread", default: false)
            var sections: [String] = []
            var failed: [String] = []
            for acct in accounts where want.isEmpty || acct.label.lowercased() == want || acct.address.lowercased().contains(want) {
                guard let list = AppleMail.inbox(account: acct.id, since: since, limit: 80) else { failed.append(acct.label); continue }
                let shown = list.filter { !unreadOnly || !$0.read }.filter { !$0.automated || !unreadOnly }
                let lines = shown.map { m -> String in
                    var flags: [String] = []
                    if !m.read { flags.append("unread") }
                    if m.flagged { flags.append("flagged") }
                    if m.replied { flags.append("replied") }
                    if m.automated { flags.append("automated") }
                    return "- [\(Day.dayLabel(m.received)) \(Day.hhmm(m.received))] \(m.from) — \(m.subject)\(flags.isEmpty ? "" : " (" + flags.joined(separator: ", ") + ")") id \(acct.id):\(m.rowID)"
                }
                sections.append("## \(acct.label) (\(acct.address)): \(shown.count) in the last \(hours)h\n" + (lines.isEmpty ? "(nothing)" : lines.joined(separator: "\n")))
            }
            if sections.isEmpty && !failed.isEmpty { return .fail("Mail can't be read: Plain needs Full Disk Access.") }
            if let last = MailKeeper.lastSynced(), Date().timeIntervalSince(last) > 2 * 3600 {
                MailKeeper.ensureRunning()
                sections.insert("WARNING: Apple Mail last synced \(Day.dayLabel(last)) \(Day.hhmm(last)), so this is out of date. Plain has started Mail in the background; check again in a minute and tell the user plainly that the list was stale.", at: 0)
            }
            if !failed.isEmpty { sections.append("Couldn't read: \(failed.joined(separator: ", ")).") }
            return .read(sections.joined(separator: "\n\n"))
        },
        WrenTool(name: "search_mail", summary: "Search the user's mail in Apple Mail by a name, address or subject words. Matches senders AND recipients (so mail the user sent to someone is found), newest first, one line per email with ids for read_email. Search one name at a time; use a large days value (e.g. 1500) for old history.",
                 args: [("query", "a name, address or subject words"), ("days?", "how far back, default 30")]) { p, a in
            let accounts = await MainActor.run { p.mailAccounts }
            guard let hits = MailSearch.find(a.s("query"), days: a.int("days") ?? 30, accounts: accounts) else { return .fail("Mail can't be read: Plain needs Full Disk Access.") }
            return .read(hits.isEmpty ? "No mail matching \"\(a.s("query"))\"." : hits.map { "- id=\($0.id) \(Day.key($0.received)) \(Day.hhmm($0.received)) from \($0.from): \($0.subject)" }.joined(separator: "\n"))
        },
        WrenTool(name: "read_email", summary: "The text of one email (id from search_mail or mail_waiting).", args: [("id", "the email id")]) { p, a in
            let accounts = await MainActor.run { p.mailAccounts }
            guard let text = MailSearch.read(a.s("id"), accounts: accounts) else { return .fail("I couldn't open that email.") }
            return .read(String(text.prefix(3000)))
        },
        WrenTool(name: "teams_messages", summary: "Recent Microsoft Teams messages to the user (from Teams notifications and Teams emails).",
                 args: [("hours?", "how far back, default 24")]) { p, a in
            let accounts = await MainActor.run { p.mailAccounts }
            let r = Channels.teams(since: Date().addingTimeInterval(-Double(a.int("hours") ?? 24) * 3600), accounts: accounts)
            if r.notes.isEmpty { return .read("No Teams messages in that time." + (r.problem.map { " (\($0))" } ?? "")) }
            return .read(r.notes.prefix(25).map { "- \(Day.dayLabel($0.at)) \(Day.hhmm($0.at)) \($0.from): \($0.text)" }.joined(separator: "\n"))
        },
        WrenTool(name: "look_at_day", summary: "Everything that shapes a day in one go, before planning it: calendar and plan, classes from the class chat, Tide study, to-dos, work waiting (mail, Teams), food at home and meals, sleep, how the last days went, and check-backs set.",
                 args: [("day?", "today, tomorrow, a weekday or YYYY-MM-DD")]) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day \"\(a.s("day"))\".") }
            return .read(await DayLook.text(d, planner: p), step: "Looked at your calendar, classes, Tide, to-dos, work and food")
        },
        WrenTool(name: "check_back", summary: "Set a time to come back, look at how the day is really going, and nudge, ask or fix the plan. A check-back that finds all is well stays quiet.",
                 args: [("at", "\"14:30\", \"2:30pm\" or \"in 90m\""), ("note", "what to check, written to yourself (\"did they cook the jollof or skip lunch?\")")], effect: .write) { _, a in
            guard let at = CheckBacks.when(a.s("at")) else { return .fail("I couldn't read the time \"\(a.s("at"))\".") }
            guard !a.s("note").isEmpty else { return .fail("Say what to check.") }
            CheckBacks.add(at: at, note: a.s("note"))
            return .done("I'll check back at \(Day.hhmm(at))", "Check-back set for \(Day.dayLabel(at)) \(Day.hhmm(at)): \(a.s("note"))")
        },
        WrenTool(name: "recall", summary: "Search your daily notes (one per past day: what was planned, what happened, what they ate, studied and said) for words.",
                 args: [("query", "words to look for; empty for the latest days")]) { _, a in
            let hits = DailyNotes.search(a.s("query"))
            guard !hits.isEmpty else { return .read("No daily notes\(a.s("query").isEmpty ? " yet" : " mention \"\(a.s("query"))\"").") }
            return .read(hits.map { "\($0.day):\n" + $0.lines.map { "  \($0)" }.joined(separator: "\n") }.joined(separator: "\n"))
        },
        WrenTool(name: "cancel_check_back", summary: "Drop a check-back you set (id from look_at_day).", args: [("id", "its id")], effect: .write) { _, a in
            CheckBacks.cancel(a.s("id"))
            return .done("Dropped a check-back")
        },
        WrenTool(name: "school", summary: "The user's semester: every course they're taking (units, style, risk to their grade, lecturers, when it meets, notes from the class chat), exam dates, their grade goal, and the study split for a day.",
                 args: [("day?", "for the day's timetable and study split; default today")]) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day.") }
            return .read(School.full() + "\n\n" + (School.text(on: d, store: p.store) ?? ""))
        },
        WrenTool(name: "school_file", summary: "Read one of the user's school notes (Markdown in their school folder: standing, registration plan, course notes, past-question analyses). name: a file name or part of one.",
                 args: [("name", "e.g. standing, semester-7-registration, courses/ECN451")]) { _, a in
            guard let t = School.read(a.s("name")) else {
                let names = School.load().map(School.files) ?? []
                return .fail("No school note matching \"\(a.s("name"))\". Notes: " + names.prefix(20).joined(separator: ", "))
            }
            return .read(t)
        },
        WrenTool(name: "set_course", summary: "Add or change a course: exam date when the exam timetable is out, a moved slot, a note (attendance rule, outline insight). Only what you're told or read.",
                 args: [("code", "e.g. ECN 451"), ("exam?", "YYYY-MM-DD HH:MM"), ("note?", "one line to add"), ("risk?", "1-3"), ("title?", "for a new course"), ("units?", "for a new course"), ("style?", "analytical, essay or mixed")], effect: .write) { _, a in
            guard var t = School.load() else { return .fail("No semester saved yet.") }
            let code = a.s("code")
            var i = t.courses.firstIndex { School.names($0.code, code) && School.names(code, $0.code) }
            if i == nil {
                guard !a.s("title").isEmpty else { return .fail("No course \(code). To add one, give its title and units.") }
                t.courses.append(SchoolTerm.Course(code: code, title: a.s("title"), units: a.int("units") ?? 2, compulsory: false, style: a.s("style").isEmpty ? "mixed" : a.s("style"), risk: a.int("risk") ?? 2, lecturers: nil, slots: [], notes: [], exam: nil))
                i = t.courses.count - 1
            }
            if !a.s("exam").isEmpty { t.courses[i!].exam = a.s("exam") }
            if !a.s("note").isEmpty { t.courses[i!].notes.append(a.s("note")) }
            if let r = a.int("risk") { t.courses[i!].risk = max(1, min(3, r)) }
            if !a.s("style").isEmpty { t.courses[i!].style = a.s("style") }
            School.save(t)
            return .done("Updated \(t.courses[i!].code)")
        },
        WrenTool(name: "skip_class", summary: "The user isn't going to a class (or is going again). One day, or a standing rule: always, sometimes (decide each time), never. Their time is then free to plan.",
                 args: [("code", "the course, e.g. ECN 455"), ("day?", "today, tomorrow, a weekday or YYYY-MM-DD; empty with rule for a standing choice"), ("rule?", "always, sometimes or never"), ("going?", "true to undo a skip")], effect: .write) { _, a in
            let going = a.bool("going", default: false)
            let rule = a.s("rule").lowercased()
            var d: Date? = nil
            if !a.s("day").isEmpty { guard let x = day(a.s("day")) else { return .fail("I couldn't read the day.") }; d = x }
            if d == nil && rule.isEmpty && !going { d = day("") }
            guard let c = School.setSkip(a.s("code"), day: d, skip: !going, always: rule.isEmpty ? nil : rule) else { return .fail("No course \(a.s("code")) in the semester.") }
            let what = d.map { "\(going ? "Going to" : "Not going to") \(c.code) \(Day.dayLabel($0))" } ?? "\(c.code): goes to class \(rule)"
            let warn = going ? nil : School.attendanceWarning(c)
            return .done(what, what + (warn.map { ". Careful, the notes say: \($0) Tell them once, then respect it." } ?? "."))
        },
        WrenTool(name: "worked_on", summary: "Whether the user has already worked on something, and when: their Claude Code sessions, git commits, terminal, pages visited (Metabase, docs) and files changed in the last days. Check before planning or reminding a task.",
                 args: [("task", "the task in a few words"), ("days?", "how far back, default 7")]) { _, a in
            let hits = WorkEvidence.find(a.s("task"), days: a.int("days") ?? 7)
            guard !hits.isEmpty else { return .read("No sign of work on \"\(a.s("task"))\" in the last \(a.int("days") ?? 7) days.") }
            return .read(hits.prefix(12).map { "- \(Day.dayLabel($0.when)) \(Day.hhmm($0.when)) · \($0.source): \(ClaudeSessions.clean($0.text, 140))" }.joined(separator: "\n"))
        },
        WrenTool(name: "create_ritual", summary: "Make a ritual: something you'll do for them on a rhythm, each run a quiet turn in the chat.",
                 args: [("title", "a short name"), ("instruction", "what to do each run, written to yourself"), ("schedule", "\"weekdays 07:30\", \"daily 21:00\", \"mon,thu 18:30\", \"every 2h\"")], effect: .write) { _, a in
            guard let s = BotRoutine.Schedule.parse(a.s("schedule")) else { return .fail("I couldn't read the schedule \"\(a.s("schedule"))\". Use \"weekdays 07:30\", \"daily 21:00\", \"mon,thu 18:30\" or \"every 2h\".") }
            let r = Rituals.add(title: a.s("title"), instruction: a.s("instruction"), schedule: s)
            return .done("Ritual: \(r.title), \(s.text)")
        },
        WrenTool(name: "list_rituals", summary: "The rituals you run for them, with when each runs next and what the last run did.") { _, _ in
            let all = Rituals.load()
            guard !all.isEmpty else { return .read("No rituals yet.") }
            return .read(all.map { r in "- id=\(r.id.prefix(8)) \(r.title): \(r.schedule.text)\(r.paused ? " (paused)" : ""). \(r.instruction)" + (r.runs.first.map { " Last: \($0.summary.prefix(120))" } ?? "") }.joined(separator: "\n"))
        },
        WrenTool(name: "whatsapp_contacts", summary: "Find someone in the user's WhatsApp chats by name, to message them (only one-to-one chats).", args: [("name", "as they might appear")]) { _, a in
            let hits = WhatsAppSend.find(a.s("name"))
            guard !hits.isEmpty else { return .read("No WhatsApp chat matches \"\(a.s("name"))\".") }
            return .read(hits.prefix(6).map { "- \($0.0.isEmpty ? "(no name)" : $0.0): +\($0.1)" }.joined(separator: "\n"))
        },
        WrenTool(name: "search_code_sessions", summary: "What the user and Claude said about something in their Claude Code sessions over the last days (their real work: analyses, numbers, decisions), best matches first.",
                 args: [("query", "the topic in a few words"), ("days?", "how far back, default 10")]) { _, a in
            let hits = ClaudeSessions.search(a.s("query"), days: a.int("days") ?? 10)
            guard !hits.isEmpty else { return .read("Nothing about \"\(a.s("query"))\" in the code sessions.") }
            return .read(hits.map { "[\($0.project), \(Day.dayLabel($0.at)) \(Day.hhmm($0.at)), \($0.role == "user" ? "user" : "Claude")] \($0.text)" }.joined(separator: "\n\n"))
        },
        WrenTool(name: "who_is", summary: "Find a person the user knows (by name, or how they call them: \"Mom\", \"my manager\"): how to reach them and what you know.",
                 args: [("name", "a name or alias")]) { p, a in
            let mail = await MainActor.run { p.mail }
            if People.load().isEmpty { People.refresh(mail: mail) }
            let hits = People.find(a.s("name"))
            guard !hits.isEmpty else { return .read("Nobody called \"\(a.s("name"))\" yet. Ask who they are, then remember_person.") }
            return .read(hits.prefix(5).map(People.line).joined(separator: "\n"))
        },
        WrenTool(name: "remember_person", summary: "Remember who someone is to the user: an alias (\"Mom\"), the relation, or a note.",
                 args: [("name", "their name as in WhatsApp, mail or Teams"), ("alias?", "what the user calls them"), ("relation?", "who they are to the user"), ("note?", "one line worth knowing")], effect: .write) { _, a in
            let p = People.upsert(name: a.s("name"), alias: a.s("alias"), relation: a.s("relation"), note: a.s("note"))
            return .done("Remembered \(p.name)\(p.aliases.isEmpty ? "" : " (\(p.aliases.joined(separator: ", ")))")")
        },
        WrenTool(name: "my_work", summary: "What the user has been working on lately: Claude Code sessions by project, commits, terminal and the sites they spent time on.",
                 args: [("hours?", "how far back, default 24")]) { _, a in
            let s = WorkContext.summary(hours: a.int("hours") ?? 24)
            return .read(s.isEmpty ? "Nothing recorded in that time." : s)
        },
        WrenTool(name: "browser_tabs", summary: "The tabs open in Ardia (AppleScript; for Dia use web_look tab list), with ids.",
                 unavailable: { _ in ArdiaBrowser.installed ? nil : "Ardia isn't installed" }) { _, _ in .read(ArdiaBrowser.tabs()) },
        WrenTool(name: "browser_open", summary: "Open a page in a new tab of the user's own browser (Ardia, already signed in) and read it: its text and numbered controls.",
                 args: [("url", "the address")], unavailable: { _ in ArdiaBrowser.installed ? nil : "Ardia isn't installed" }) { _, a in
            let r = ArdiaBrowser.open(a.s("url"))
            return r.ok ? .read("Opened (tab id \(r.id)).\n\n" + r.text, step: "Opened \(a.s("url")) in Ardia") : .fail(r.text)
        },
        WrenTool(name: "browser_read", summary: "Read a tab of the user's browser again: text and numbered controls. tab: an id, or empty for the one in front.",
                 args: [("tab?", "tab id")], unavailable: { _ in ArdiaBrowser.installed ? nil : "Ardia isn't installed" }) { _, a in
            .read(ArdiaBrowser.read(a.s("tab")))
        },
        WrenTool(name: "browser_do", summary: "Act on a control in the user's browser by its number from browser_read: click, type (text), select (option text) or enter. Clicks that submit, pay, register, send or delete need the user's yes first: then pass confirmed=true.",
                 args: [("index", "the control's number"), ("action", "click, type, select or enter"), ("text?", "what to type or which option"), ("tab?", "tab id, empty for the front one"), ("confirmed?", "true only after the user said yes to a committing click")],
                 effect: .write, unavailable: { _ in ArdiaBrowser.installed ? nil : "Ardia isn't installed" }) { _, a in
            let r = ArdiaBrowser.act(a.s("tab"), index: a.int("index") ?? -1, action: a.s("action").lowercased(), text: a.s("text"), confirmed: a.bool("confirmed", default: false))
            return r.ok ? .done("\(a.s("action").capitalized) in Ardia", r.text) : .fail(r.text)
        },
        WrenTool(name: "web_look", summary: "Look at the web in the user's own browser (Dia or Ardia, whichever Settings › Agent › Browser picks; signed in to all their accounts), in a tab of your own. One browser command (agent-browser's commands, as `ardia browse` takes them) that only looks (or several, one per line): open <url> --read, read, read -s <selector>, read --scroll -s <list or panel>, snapshot -i (controls with refs like @e12), form (every field with its ref and the submit button), links <pattern>, query <css>, tab list, back, scroll, wait. web_act already returns the page after acting, so look again only when you need text it didn't show.",
                 args: [("command", "the command as you'd type it after `ardia browse` or `agent-browser`, e.g. open https://portal.example.edu --read, or read --scroll -s '[aria-label=Transcript]'")],
                 unavailable: { _ in Browser.problem }) { _, a in
            let raw = a.raw["command"] ?? a.raw["args"] ?? a.raw["commands"] ?? a.raw["cmd"]
            var commands: [[String]] = ArdiaSteps.lines(raw).map(ArdiaSteps.words)
            if commands.count > 1, let w = raw as? [Any], ArdiaSteps.isOneCommand(w.map { "\($0)" }) == false, w.allSatisfy({ !"\($0)".contains(" ") }) {
                commands = [w.map { "\($0)" }]
            }
            commands = commands.map { c in
                // A bare address means open it.
                if let f = c.first, f.contains("://") || f.hasPrefix("www.") { return ["open"] + c }
                return c
            }
            guard !commands.isEmpty else { return .fail("Give the command, e.g. open https://example.com --read, or snapshot -i.") }
            if let bad = commands.first(where: { !ArdiaCLI.looks.contains($0.first?.lowercased() ?? "") }) {
                return .fail("web_look only runs commands that look (open, read, snapshot, form, links, query, tab, back, scroll, wait); \(bad.first ?? "that") changes the page, so use web_act for it.")
            }
            let r = ArdiaSteps.look(commands)
            return r.ok ? .read(r.text, step: "Looking in \(Browser.name)") : .fail(r.text)
        },
        WrenTool(name: "web_act", summary: "Act in the user's own browser (Dia or Ardia, signed in) in your own tab, several steps in one call: browser steps one per line, using refs from the last page you saw (click @e10, fill @e11 \"text\", select @e12 Option, check @e13, press Enter, upload @e14 /path, find role button click --name Play, wait 1000, read -s <sel>). It answers with what each step changed and the page's controls afterwards, so you don't need to look again; a ref that went stale is retried on the fresh page by itself. Pack every step you can name into one call. When a control you need is disabled or missing, first try the obvious step that would bring it up (press Play on a video, expand a section, scroll, close a dialog or banner, wait for the page to load), and only then report it as a blocker. Steps that submit, register, pay, send or delete only after the user said yes to exactly that.",
                 args: [("steps", "the steps, one per line (a list of lines works too)"), ("why?", "what this does, in a few words, for the user")],
                 effect: .write, unavailable: { _ in Browser.problem }) { _, a in
            let steps = ArdiaSteps.lines(a.raw["steps"] ?? a.raw["step"] ?? a.raw["commands"] ?? a.raw["command"] ?? a.raw["actions"] ?? a.raw["args"])
            guard !steps.isEmpty else { return .fail("Give the steps, one per line, e.g. click @e6 then read -s main.") }
            let r = ArdiaSteps.act(steps)
            return r.ok ? .done(a.s("why").isEmpty ? "Did it in \(Browser.name)" : a.s("why"), r.text) : .fail(r.text)
        },
        WrenTool(name: "media_transcribe", summary: "The transcript of a video or audio recording, with timestamps, in one call. For a Google Drive link it reads Drive's own transcript in the owner's signed-in browser (opens it, plays it muted, opens Transcript, reads the whole panel), which takes seconds: don't do those steps yourself. When Drive has none, or with on_device=true, it downloads the file through their browser and transcribes it on this Mac with Apple's on-device speech, plus frames every few minutes and the names read on screen (meeting tiles, slides). A file path on the Mac works too. Nothing leaves the Mac. Results are kept, so asking again is instant.",
                 args: [("source", "the recording's link (Google Drive or another page the owner can open) or a file path on the Mac"), ("every?", "minutes between frames, default 2"),
                        ("on_device?", "true to download and transcribe on the Mac even when Drive has a transcript (for names on screen and frames)")]) { _, a in
            let r = await Media.transcribe(a.s("source"), everyMinutes: Double(a.s("every")) ?? 2, onDevice: a.bool("on_device", default: false))
            guard let result = r.result else { return .fail(r.problem ?? "Couldn't transcribe it.") }
            return .read(Media.format(result), step: result.engine == Media.driveEngine ? "Read Drive's transcript" : "Transcribed the recording")
        },
        WrenTool(name: "whatsapp_read", summary: "Read a WhatsApp chat or group by name (the user's own WhatsApp on this Mac): its recent messages, oldest first.",
                 args: [("chat", "the chat or group name, or part of it"), ("days?", "how far back, default 3")]) { _, a in
            guard let chat = Channels.whatsappChat(named: a.s("chat")) else {
                return Channels.whatsappChats(limit: 1) == nil ? .fail("WhatsApp can't be read: Plain needs Full Disk Access.") : .fail("No WhatsApp chat matches \"\(a.s("chat"))\".")
            }
            let since = Date().addingTimeInterval(-Double(a.int("days") ?? 3) * 86400)
            guard let notes = Channels.whatsapp(chat: chat, since: since, limit: 200) else { return .fail("WhatsApp can't be read: Plain needs Full Disk Access.") }
            if notes.isEmpty { return .read("\(chat): no messages in that time.") }
            return .read("\(chat):\n" + notes.map { "[\(Day.dayLabel($0.at)) \(Day.hhmm($0.at))] \($0.from): \($0.text)" }.joined(separator: "\n"))
        },
        WrenTool(name: "study", summary: "The owner's studying, from Tide (the study app they use): exam window and exam dates per course, school deadlines, the revision blocks of Tide's exam plan, and what they actually studied in the last days (minutes per day, notebook and topic, flashcards, quiz accuracy). Use before planning study, and to check real progress against the plan.",
                 args: [("days?", "how many past days of studying, default 14")]) { _, a in
            let days = max(1, min(90, a.int("days") ?? 14))
            let key = DateFormatter(); key.dateFormat = "yyyy-MM-dd"; key.locale = Locale(identifier: "en_US_POSIX")
            let today = key.string(from: Date())
            let ahead = key.string(from: Date().addingTimeInterval(120 * 86400))
            async let ex = try? TideAPI.exams()
            async let dl = try? TideAPI.deadlines()
            async let bl = try? TideAPI.blocks(from: today, to: ahead)
            async let sm = try? TideAPI.summary(days: days)
            let (exams, deadlines, blocks, summary) = await (ex, dl, bl, sm)
            guard exams != nil || summary != nil else { return .fail("Tide isn't answering: it needs to be open, with Tools › Study API on.") }
            var out: [String] = []
            if let e = exams {
                var lines = ["## Exams" + (e.window.map { " (window \($0.start) to \($0.end))" } ?? "")]
                lines += e.exams.map { "- \($0.course) \($0.title ?? "")\($0.units.map { ", \($0) units" } ?? ""): " + ($0.date.map { "exam \($0)" } ?? "date not set yet") }
                out.append(lines.joined(separator: "\n"))
            }
            if let d = deadlines, !d.deadlines.isEmpty {
                out.append("## Deadlines\n" + d.deadlines.map { "- \($0.date)\($0.end.map { " to \($0)" } ?? ""): \($0.title)" }.joined(separator: "\n"))
            }
            if let b = blocks {
                if b.blocks.isEmpty { out.append("## Tide's revision plan\nNo revision plan accepted in Tide yet.") }
                else {
                    let left = b.blocks.filter { !$0.done }
                    out.append("## Tide's revision plan (\(b.blocks.count) blocks, \(left.count) to do)\n" + left.prefix(30).map { "- \($0.date) \($0.start ?? "") \($0.minutes) min \($0.course ?? "") \($0.topic ?? $0.kind ?? "")" }.joined(separator: "\n"))
                }
            }
            if let s = summary {
                var lines = ["## Studied, last \(days) days: \(s.totals.inRange) min over \(s.totals.studyDays) days (today \(s.totals.today) min, streak \(s.totals.streak))"]
                if let now = s.now { lines.append("Studying right now: \(now.label), \(now.minutes) min so far.") }
                let recent = s.days.suffix(7).map { "\($0.date.suffix(5)) \($0.minutes)m" }
                lines.append("Last 7 days: " + recent.joined(separator: " · "))
                if !s.notebooks.isEmpty { lines.append("By notebook: " + s.notebooks.prefix(8).map { "\($0.notebook) \($0.minutes)m" }.joined(separator: ", ")) }
                if !s.topics.isEmpty { lines.append("By topic: " + s.topics.prefix(10).map { "\($0.label) \($0.minutes)m" }.joined(separator: ", ")) }
                if s.flashcards.reviewed > 0 { lines.append("Flashcards: \(s.flashcards.reviewed) reviewed, \(s.flashcards.again) again.") }
                if s.answers.total > 0 { lines.append("Quiz answers: \(s.answers.right) right, \(s.answers.partly) partly, \(s.answers.wrong) wrong of \(s.answers.total).") }
                out.append(lines.joined(separator: "\n"))
            }
            if let t = try? await TideAPI.topics(), t.courses.contains(where: { !$0.topics.isEmpty }) {
                var lines = ["## Topics, weakest first (Tide's syllabus weights" + (t.model == true ? " against what Tide's learner model says is mastered)" : ")")]
                for c in t.courses where !c.topics.isEmpty {
                    lines.append("- \(c.course)" + (c.mastery.map { " (\(Int($0 * 100))% mastered)" } ?? "") + ": " + c.topics.prefix(5).map { $0.title + ($0.why.map { " (\($0))" } ?? "") }.joined(separator: "; ") + (c.scope.map { " · scope \($0)" } ?? ""))
                }
                out.append(lines.joined(separator: "\n"))
            }
            if let w = try? await TideAPI.learnWeek(date: today) {
                var lines = ["## Tide Learn this week (Tide decides what, Plain places when; School comes first)"]
                for d in w.days where d.date >= today {
                    let open = d.items.filter { !$0.done }
                    lines.append("- \(d.date) (budget \(d.budget) min): " + (open.isEmpty ? "all done" : open.map { "\($0.title) \($0.minutes)m [\($0.kind)\($0.area.map { ", \($0)" } ?? "")\($0.peak == true ? ", focus" : "")]" }.joined(separator: "; ")))
                }
                out.append(lines.joined(separator: "\n"))
            } else { out.append("## Tide Learn\nOff (or Tide isn't answering): only School is planned.") }
            let sync = TideSync.load()
            if let at = sync.pushedAt { out.append("## Synced\nTide last heard Plain's study blocks \(Day.dayLabel(at)) \(Day.hhmm(at))" + (sync.problem.map { "; last try failed: \($0)" } ?? ".")) }
            if let at = sync.availabilityAt { out.append("Tide last heard the free study time \(Day.dayLabel(at)) \(Day.hhmm(at))" + (sync.availabilityProblem.map { "; last try failed: \($0)" } ?? ".")) }
            out.append("## Opening Tide\nPut a Tide link in a study block's notes so it opens there: tide://session?mode=teach&topic=<topic> (learn), mode=quiz or mode=recall (revise), tide://exam?topic=<topic>&questions=5&minutes=45 (a timed past-question style exam), tide://practice (practice). Add scope=folder:School/<CODE> (the course's scope above) so the session opens in that course. URL-encode every value.")
            return .read(out.joined(separator: "\n\n"), step: "Checked Tide: exams, deadlines and your studying")
        },
        WrenTool(name: "study_now", summary: "Today's studying in one look: what Tide is open on right now and today's minutes, the study block on now and the next one (each with its tide:// link to start it in Tide), and how today's study blocks went by Tide's logged minutes (done or missed).",
                 args: [("format?", "json for the app; default words")]) { p, a in
            let n = await p.studyNow()
            if a.s("format") == "json" { return .read(TideSync.json(n)) }
            var out = [n.line]
            if let c = n.current { out.append("On now: \(c.title) \(Day.range(c.start, c.end)), \(Day.duration(c.studied)) of \(Day.duration(c.planned)) in Tide" + (c.link.map { " · \($0)" } ?? "")) }
            if let x = n.next { out.append("Next: \(x.title) \(Day.range(x.start, x.end))" + (x.link.map { " · \($0)" } ?? "")) }
            for o in n.over { out.append("\(o.title) \(Day.range(o.start, o.end)): \(o.state), Tide logged \(Day.duration(o.studied)) of \(Day.duration(o.planned))") }
            if let why = n.problem { out.append("Tide: \(why)") }
            return .read(out.joined(separator: "\n"), step: "Checked your studying today")
        },
        WrenTool(name: "whatsapp_photos", summary: "Reads the photos shared in a WhatsApp chat or group (handwritten notes, course outlines, slides, timetables): transcribes each one, handwriting included, newest first. Use when someone sent notes or an outline as pictures.",
                 args: [("chat", "the chat or group name, or part of it"), ("days?", "how far back, default 14"), ("limit?", "most photos to read, default 40")]) { _, a in
            guard let chat = Channels.whatsappChat(named: a.s("chat")) else { return .fail("No WhatsApp chat matches \"\(a.s("chat"))\".") }
            let since = Date().addingTimeInterval(-Double(a.int("days") ?? 14) * 86400)
            guard let files = Channels.whatsappFiles(chat: chat, since: since, limit: 200) else { return .fail("WhatsApp can't be read: Plain needs Full Disk Access.") }
            let photos = files.filter { f in f.path.map { ["jpg", "jpeg", "png", "heic", "webp"].contains(($0 as NSString).pathExtension.lowercased()) } ?? false }
            let missing = files.filter { $0.path == nil }.count
            let pick = Array(photos.prefix(a.int("limit") ?? 40)).reversed()
            if pick.isEmpty { return .read("\(chat): no photos on this Mac in that time" + (missing > 0 ? " (\(missing) not downloaded yet: whatsapp_files lists them, and whatsapp_download fetches one)." : ".")) }
            let read = await Documents.transcribe(pick.compactMap(\.path))
            let byPath = Dictionary(read.map { ($0.path, $0.text) }, uniquingKeysWith: { a, _ in a })
            var out = ["\(chat): \(pick.count) photos, \(read.count) read" + (missing > 0 ? ", \(missing) not downloaded" : "")]
            for (i, f) in pick.enumerated() {
                out.append("### Photo \(i + 1) (\(f.from.allSatisfy(\.isNumber) ? chat : f.from), \(Day.dayLabel(f.at)) \(Day.hhmm(f.at)))\n" + (f.path.flatMap { byPath[$0] } ?? "(couldn't read this one)"))
            }
            return .read(out.joined(separator: "\n\n"), step: "Read \(read.count) photos from \(chat)")
        },
        WrenTool(name: "whatsapp_files", summary: "Files shared in a WhatsApp chat or group (course outlines, PDFs, Word files, images), newest first, with the path on this Mac to open with docs_read. A file not downloaded yet comes with the whatsapp_download call that fetches it.",
                 args: [("chat", "the chat or group name, or part of it"), ("days?", "how far back, default 60")]) { _, a in
            guard let chat = Channels.whatsappChat(named: a.s("chat")) else { return .fail("No WhatsApp chat matches \"\(a.s("chat"))\".") }
            let since = Date().addingTimeInterval(-Double(a.int("days") ?? 60) * 86400)
            guard let files = Channels.whatsappFiles(chat: chat, since: since) else { return .fail("WhatsApp can't be read: Plain needs Full Disk Access.") }
            if files.isEmpty { return .read("\(chat): no files shared in that time.") }
            return .read("\(chat):\n" + files.map { f in
                "- \(f.title) (\(f.from), \(Day.dayLabel(f.at)))" + (f.path.map { "\n  path: \($0)" }
                    ?? "\n  not downloaded to this Mac yet: call \(WhatsAppDownload.call(chat: chat, file: f.title, message: f.message)), then docs_read the path it returns")
            }.joined(separator: "\n"))
        },
        WrenTool(name: "whatsapp_search", summary: "Search all the user's WhatsApp chats and groups: chat and contact names (a person's one-to-one chat, whatever its age, with its latest messages) and message text.",
                 args: [("text", "words to find"), ("days?", "how far back, default 30")]) { _, a in
            let since = Date().addingTimeInterval(-Double(a.int("days") ?? 30) * 86400)
            guard let hits = Channels.whatsappSearch(a.s("text"), since: since) else { return .fail("WhatsApp can't be read: Plain needs Full Disk Access.") }
            if hits.isEmpty { return .read("Nothing in WhatsApp mentions \"\(a.s("text"))\" in that time.") }
            return .read(hits.map { "[\($0.chat) · \(Day.dayLabel($0.note.at)) \(Day.hhmm($0.note.at))] \($0.note.from): \($0.note.text)" }.joined(separator: "\n"))
        },
        WrenTool(name: "whatsapp_recent", summary: "What came in on WhatsApp across all chats and groups recently (not the user's own messages), grouped by chat, so you can spot what needs the user.",
                 args: [("hours?", "how far back, default 12")]) { _, a in
            let since = Date().addingTimeInterval(-Double(a.int("hours") ?? 12) * 3600)
            guard let chats = Channels.whatsappRecent(since: since) else { return .fail("WhatsApp can't be read: Plain needs Full Disk Access.") }
            if chats.isEmpty { return .read("Nothing new on WhatsApp in that time.") }
            return .read(chats.map { c in
                "## \(c.chat)\(c.group ? " (group)" : "")\n" + c.notes.map { "[\(Day.hhmm($0.at))] \($0.from): \($0.text)" }.joined(separator: "\n")
            }.joined(separator: "\n\n"))
        },
        WrenTool(name: "whatsapp_send", summary: "Send a WhatsApp message from the user's own WhatsApp to one person (a one-to-one chat), through the WhatsApp app on this Mac. Only after the user approved this exact text.",
                 args: [("to", "the person's chat name"), ("text", "the exact message")], effect: .write) { _, a in
            guard let match = WhatsAppSend.find(a.s("to")).first else { return .fail("No one-to-one WhatsApp chat matches \"\(a.s("to"))\".") }
            let text = a.s("text")
            guard !text.isEmpty else { return .fail("The message is empty.") }
            return await withCheckedContinuation { c in
                DispatchQueue.main.async {
                    WhatsAppSend.send(WhatsAppDraft(name: match.0, phone: match.1, text: text)) { ok, msg in
                        c.resume(returning: ok ? .done(msg) : .fail(msg))
                    }
                }
            }
        },
        WrenTool(name: "whatsapp_download", summary: "Download a file shared in a WhatsApp chat that isn't on this Mac yet, so docs_read can read it. Use the chat and file (and message id when given) exactly as whatsapp_files lists them. If it's already here it just returns the path; otherwise it opens the chat in the WhatsApp app (search only: it never types in the message box or sends anything), presses the file's download button and waits up to a minute. Returns JSON with path.",
                 args: [("chat", "the chat or group name as whatsapp_files shows it (or its jid)"), ("file", "the file's name as whatsapp_files lists it"), ("message?", "the message id from whatsapp_files, when given")]) { _, a in
            await WhatsAppDownload.run(chat: a.s("chat"), message: a.s("message"), file: a.s("file"))
        },
        WrenTool(name: "alert", summary: "Get something in front of the owner now. level normal: a notification. important: a time-sensitive notification and a sound. urgent: also a loud alarm repeating and a card over every app (through Focus and quiet hours) until they press Acknowledge or Snooze 5 min, or you call alert_ack; it stops by itself after 30 minutes. The same key never rings twice at once: raising it again updates the words. Returns JSON {key, level, state, shown}.",
                 args: [("title", "short headline"), ("body", "what happened and what to do"), ("level?", "normal, important or urgent; default normal"), ("key?", "your id for this alert, to update, check or stop it"), ("link?", "a link the card's Open button opens")], effect: .write) { _, a in
            Alerts.raiseTool(a)
        },
        WrenTool(name: "alert_ack", summary: "Stop an alert that's ringing (or snoozed), e.g. when the owner acknowledged it elsewhere. Without key, stops every ringing alert. Returns JSON with the alert's state.",
                 args: [("key?", "the alert's key")], effect: .write) { _, a in
            Alerts.ackTool(a)
        },
        WrenTool(name: "alert_status", summary: "Whether an alert is ringing, snoozed, acknowledged (when and by whom: owner, remote or timeout) or just shown. Without key, the recent alerts. Returns JSON.",
                 args: [("key?", "the alert's key")]) { _, a in
            Alerts.statusTool(a)
        },
        WrenTool(name: "teams_draft", summary: "Type a Teams message into a chat or channel without sending it: opens it in the Teams app (Teams on the web in Ardia if the app can't), types the text, turns each @Name listed in mentions into a real mention tag picked from Teams' list, and reads the message box back. Returns a draft id. Nothing is sent; teams_send sends it after the owner approves. Read how the owner wrote to them before (teams_messages) and match it.",
                 args: [("to", "the person, group chat or channel name as Teams shows it"), ("text", "the exact message; write @Full Name where a mention goes"), ("mentions?", "names to tag, comma-separated, each written as @Name in text")], effect: .write) { _, a in
            await TeamsSend.draft(to: a.s("to"), text: a.s("text"), mentions: a.list("mentions"))
        },
        WrenTool(name: "teams_send", summary: "Send the Teams message teams_draft typed and read back, from the owner's own account. Only after the owner approved this exact text. It checks the box still holds it, sends, and looks for it in the thread.",
                 args: [("draft", "the draft id from teams_draft"), ("to", "the same to as the draft"), ("text", "exactly the draft's text")], effect: .write) { _, a in
            await TeamsSend.send(draft: a.s("draft"), to: a.s("to"), text: a.s("text"))
        },
        WrenTool(name: "mail_draft", summary: "Draft an email without sending it: stages an immutable approval card (with SHA-256 verification) and optionally opens a pre-filled compose window in Apple Mail for the owner to review and send. Never sends automatically.",
                 args: [("to", "email addresses or names, comma-separated"), ("subject", "the subject"), ("body", "the exact email text"),
                        ("from?", "Work, Personal or email address; default work"), ("open_in_mail?", "true to also open a compose window in Apple Mail (still unsent)")], effect: .write) { p, a in
            let draft = await MainActor.run { p.draftEmail(to: a.list("to"), subject: a.s("subject"), body: a.s("body"), from: a.s("from").isEmpty ? nil : a.s("from")) }
            let to = draft.to.filter { $0.contains("@") }
            guard !to.isEmpty else { return .fail(draft.problem ?? "No valid recipient email address found. Look it up with search_mail or who_is.") }
            let approval = SafetyGate.stageExternal(
                kind: "mail_send",
                title: "Email \(draft.toNames.joined(separator: ", ")): \(draft.subject)",
                summary: "To: \(to.joined(separator: ", ")) · Subject: \(draft.subject)",
                payload: ["to": to.joined(separator: ", "), "subject": draft.subject, "body": draft.body, "from": a.s("from")]
            )
            if a.bool("open_in_mail", default: false) {
                await MainActor.run { p.openEmail(draft) }
                return .done("Opened draft in Mail (held as \(approval.id))", "Draft opened in Apple Mail (not sent) and staged for approval as \(approval.id).")
            }
            return .done("Drafted email to \(draft.toNames.joined(separator: ", ")) (\(approval.id))",
                         "Draft staged for approval (id=\(approval.id), nothing sent). To: \(to.joined(separator: ", ")) | Subject: \(draft.subject)")
        },
        WrenTool(name: "mail_send", summary: "Send a new email through Apple Mail from one of its accounts on this Mac (never another connected account), ONLY after the owner approved this exact email. During model turns, calling this stages an approval card instead of sending.",
                 args: [("to", "email addresses, comma-separated (find them with search_mail)"), ("cc?", "email addresses, comma-separated"), ("subject", "the subject"), ("body", "the exact email"), ("from?", "the account: Work, Personal or its address; default work")], effect: .write) { p, a in
            let accounts = await MainActor.run { p.mailAccounts }
            switch MailSend.plan(to: a.list("to"), cc: a.list("cc"), subject: a.s("subject"), body: a.s("body"), from: a.s("from"), accounts: accounts) {
            case .no(let why): return .fail("Not sent: \(why)")
            case .ok(let plan): return await MailSend.send(plan)
            }
        },
        WrenTool(name: "save_brief", summary: "Save today's brief for the Today page and Things 4's Home and Brief page (nothing is sent to anyone). brief is JSON: {\"summary\": one warm sentence about the day, \"focus\": [{\"title\", \"why\", \"ask\": what to tell the assistant to start it}] (1-3, the things that matter most), \"needsYou\": [{\"from\", \"what\", \"source\": mail|whatsapp|teams|school}], \"comingUp\": [{\"when\": YYYY-MM-DD, \"what\"}] (next 14 days), \"note\"?: anything else, \"letter\": Dee's short letter for Home in Things 4: one or two short paragraphs in plain words, the one thing to sort out today and what's coming up in a sentence; no lists, no headings, nothing invented}.",
                 args: [("brief", "the JSON"), ("day?", "YYYY-MM-DD, default today")]) { _, a in
            let raw = a.raw["brief"]
            let obj: Any? = (raw as? [String: Any]) ?? (raw as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
            guard var brief = obj as? [String: Any], brief["summary"] is String else { return .fail("brief must be JSON with at least a summary.") }
            let day = a.s("day").isEmpty ? Day.key(Date()) : a.s("day")
            brief["day"] = day
            brief["madeAt"] = ISO8601DateFormatter().string(from: Date())
            let dir = PlainPaths.directory.appendingPathComponent("briefs-today", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard let d = try? JSONSerialization.data(withJSONObject: brief, options: [.prettyPrinted]) else { return .fail("Couldn't save the brief.") }
            try? d.write(to: dir.appendingPathComponent("\(day).json"), options: .atomic)
            let shown = await BriefToThings.send(brief, day: day)
            return .read("Saved the brief for \(day). It's on the Today page\(shown ? " and on Home in Things 4" : "")." )
        },
        WrenTool(name: "code_handoff", summary: "Hand work to Claude Code in the background, on the user's own Claude login and Claude Code permission settings: continue one of their sessions (by id, title or project; if it's open in their terminal right now this works on a copy so nothing collides), or start a new session in a folder (made if missing). Returns a job id; the result arrives later (code_jobs). Only after the user said yes to this exact hand-off.",
                 args: [("instruction", "what Claude Code should do, complete and standalone"), ("session?", "the session to continue: id, title or project"), ("folder?", "for a new session: the folder, e.g. ~/Documents/code/new-thing"), ("title?", "a short name for the job")],
                 effect: .write) { p, a in
            let instruction = a.s("instruction")
            guard !instruction.isEmpty else { return .fail("Say what Claude Code should do.") }
            var resume: ClaudeSessions.Session?
            var folder = a.s("folder")
            if !a.s("session").isEmpty {
                guard let s = CodeJobs.session(a.s("session")) else { return .fail("No Claude Code session matches \"\(a.s("session"))\". Check claude_sessions.") }
                resume = s
                folder = s.folder
            }
            guard !folder.isEmpty else { return .fail("Give a session to continue or a folder for a new one.") }
            let title = a.s("title").isEmpty ? String(instruction.prefix(60)) : a.s("title")
            switch CodeJobs.start(title: title, folder: folder, instruction: instruction, resume: resume, notify: { j in
                p.notify(id: "code-\(j.id)", title: j.ok == true ? "Claude Code finished: \(j.title)" : "Claude Code stopped: \(j.title)",
                         body: String((j.result ?? "").prefix(180)), action: "plain://")
            }) {
            case .success(let j):
                return .done("Started Claude Code: \(title)", "Job \(j.id) is running in \(j.folder)\(resume == nil ? "" : (j.forked ? " on a copy of the open session" : ", continuing the session")). Check it with code_jobs.")
            case .failure(let f):
                return .fail(f.why)
            }
        },
        WrenTool(name: "code_jobs", summary: "Claude Code jobs handed off from here: running and finished, with their results and how to continue each in the terminal.",
                 args: [("id?", "one job's id")]) { _, a in
            if !a.s("id").isEmpty {
                guard let j = CodeJobs.load(a.s("id")) else { return .fail("No job \(a.s("id")).") }
                return .read(CodeJobs.describe(j))
            }
            let jobs = CodeJobs.all().prefix(12)
            return .read(jobs.isEmpty ? "No Claude Code jobs yet." : jobs.map(CodeJobs.describe).joined(separator: "\n\n"))
        },
        WrenTool(name: "my_messages", summary: "The user's own recently sent messages (WhatsApp, and sent mail from each Mail account), to learn exactly how they write: tone, length, greetings, sign-offs, punctuation, slang.",
                 args: [("source?", "whatsapp, mail or both (default both)"), ("days?", "how far back, default 14")]) { _, a in
            let since = Date().addingTimeInterval(-Double(a.int("days") ?? 14) * 86400)
            let src = a.s("source").lowercased()
            var out: [String] = []
            if src.isEmpty || src == "both" || src == "whatsapp" {
                if let mine = Channels.whatsappMine(since: since, limit: 60) {
                    out.append("## WhatsApp (yours)\n" + mine.map { "[\($0.chat)] \($0.text)" }.joined(separator: "\n"))
                }
            }
            if src.isEmpty || src == "both" || src == "mail" {
                for acct in AppleMail.accounts() {
                    guard let sent = AppleMail.sent(account: acct.id, since: since, limit: 8), !sent.isEmpty else { continue }
                    let bodies = sent.prefix(6).map { m -> String in
                        let body = (AppleMail.body(account: acct.id, rowID: m.rowID) ?? "").components(separatedBy: "\nOn ").first ?? ""
                        return "To \(m.to) — \(m.subject)\n\(body.prefix(700))"
                    }
                    out.append("## Sent mail (\(acct.label))\n" + bodies.joined(separator: "\n---\n"))
                }
            }
            return .read(out.isEmpty ? "No sent messages found in that time." : out.joined(separator: "\n\n"))
        },
        WrenTool(name: "docs_learn", summary: "Read a folder of the user's documents (PDF, Word, text, notes) and remember what each is about, so you know their notes without being asked. Runs in the background; only new or changed files are read again. Use for ~/Documents/school, a project folder, etc.",
                 args: [("folder", "e.g. ~/Documents/school"), ("max?", "most files to read, default 120")]) { p, a in
            let folder = a.s("folder")
            guard !folder.isEmpty, FileManager.default.fileExists(atPath: (folder as NSString).expandingTildeInPath) else { return .fail("No folder \(folder).") }
            let max = a.int("max") ?? 120
            Task.detached {
                let (learned, skipped, total) = await Documents.learn(folder, max: max)
                await MainActor.run {
                    p.notify(id: "docs-\(folder)", title: "Read \(learned) document\(learned == 1 ? "" : "s")", body: "In \(folder): \(total) files looked at, \(skipped) couldn't be read.", action: "plain://")
                }
            }
            return .read("Reading \(folder) in the background (up to \(max) files). Ask docs_recall about it any time; it fills in as files are read.")
        },
        WrenTool(name: "docs_recall", summary: "Find the user's documents about something: what each is about (from docs_learn) and Spotlight full-text matches. Then docs_read the ones that matter.",
                 args: [("query", "what you're looking for"), ("folder?", "limit to a folder")]) { _, a in
            .read(Documents.recall(a.s("query"), folder: a.s("folder").isEmpty ? nil : a.s("folder")))
        },
        WrenTool(name: "docs_read", summary: "Read the text of one of the user's documents (PDF, Word, text, Markdown, Pages).",
                 args: [("path", "the file's path")]) { _, a in
            guard let t = Documents.text(a.s("path")) else {
                let path = (a.s("path") as NSString).expandingTildeInPath
                if !FileManager.default.fileExists(atPath: path) {
                    if path.contains("group.net.whatsapp") {
                        return .fail("\(path) isn't on this Mac: that WhatsApp file hasn't been downloaded. Call whatsapp_download with its chat and file name (whatsapp_files lists both, with the exact call), then docs_read the path it returns.")
                    }
                    return .fail("There's no file at \(path). If it was shared on WhatsApp, whatsapp_files lists it and whatsapp_download fetches it to this Mac.")
                }
                return .fail("Couldn't read \(a.s("path")).")
            }
            return .read(t)
        },
        WrenTool(name: "save_recap", summary: "Save the week's recap as a report for Plain's Recap page (only Plain's own page; nothing is sent). recap is JSON: {\"title\": e.g. \"Divine's Week Recap\", \"lead\": one strong sentence, \"summary\": a short paragraph, \"days\": [{\"name\": \"Monday — Cleared the decks\", \"items\": [{\"title\": the thing, \"tag\"?: school|work|project|life, \"detail\": first sentence is the point, then context}]}], \"next\"?: [{\"title\", \"detail\"}] for the week ahead}.",
                 args: [("recap", "the JSON"), ("week?", "YYYY-MM-DD of that week's Monday, default this week")]) { _, a in
            let raw = a.raw["recap"]
            let obj: Any? = (raw as? [String: Any]) ?? (raw as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
            guard var recap = obj as? [String: Any], recap["title"] is String else { return .fail("recap must be JSON with at least a title.") }
            let cal = Calendar(identifier: .iso8601)
            let monday = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())) ?? Date()
            let week = a.s("week").isEmpty ? Day.key(monday) : a.s("week")
            recap["week"] = week
            recap["madeAt"] = ISO8601DateFormatter().string(from: Date())
            let dir = PlainPaths.directory.appendingPathComponent("recaps", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard let d = try? JSONSerialization.data(withJSONObject: recap, options: [.prettyPrinted]) else { return .fail("Couldn't save the recap.") }
            try? d.write(to: dir.appendingPathComponent("\(week).json"), options: .atomic)
            return .read("Saved the recap for the week of \(week). It's on the Recap page.")
        },
        WrenTool(name: "save_review", summary: "Save the weekly brief (Fridays) or the monthly brief (the 1st) to Things 4's Briefs page (nothing is sent to anyone). review is JSON: {\"letter\": the week or month in one or two short paragraphs, honest about what slipped, \"stats\": [{\"value\": \"34 / 41\", \"label\": \"to-dos done\", \"change\"?: \"+6\" or \"−3.5h\" against the last period}] (at most 4, each from a read: Things done, focused time, Tide study, Tide streak), \"sections\": [{\"name\": Rank|School|Personal|Career, \"minutes\"}] (time by section, only from logged focus, Tide and the calendar), \"feedback\": [{\"agent\": Dee|Work|School|Career, \"text\": that agent's honest note on its area, with facts}], \"next\"?: only the owner's own words about what matters next, never a guess}. Leave out any number you didn't read.",
                 args: [("kind", "weekly or monthly"), ("review", "the JSON"), ("period?", "weekly: YYYY-Www (default this week); monthly: YYYY-MM (default this month)")], effect: .write) { _, a in
            let kind = a.s("kind").lowercased()
            guard kind == "weekly" || kind == "monthly" else { return .fail("kind is weekly or monthly.") }
            let raw = a.raw["review"]
            let obj: Any? = (raw as? [String: Any]) ?? (raw as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
            guard var review = obj as? [String: Any], let letter = review["letter"] as? String, !letter.isEmpty else { return .fail("review must be JSON with at least a letter.") }
            let cal = Calendar(identifier: .iso8601), now = Date()
            let period = !a.s("period").isEmpty ? a.s("period") : kind == "weekly"
                ? String(format: "%04d-W%02d", cal.component(.yearForWeekOfYear, from: now), cal.component(.weekOfYear, from: now))
                : String(Day.key(now).prefix(7))
            let pattern = kind == "weekly" ? #"^\d{4}-W\d{2}$"# : #"^\d{4}-\d{2}$"#
            guard period.range(of: pattern, options: .regularExpression) != nil else { return .fail("period is \(kind == "weekly" ? "YYYY-Www" : "YYYY-MM").") }
            review["kind"] = kind; review["period"] = period
            review["madeAt"] = ISO8601DateFormatter().string(from: now)
            let dir = PlainPaths.directory.appendingPathComponent("reviews", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let d = try? JSONSerialization.data(withJSONObject: review, options: [.prettyPrinted]) {
                try? d.write(to: dir.appendingPathComponent("\(kind)-\(period).json"), options: .atomic)
            }
            let shown = await BriefToThings.sendReview(kind: kind, period: period, review: review)
            return .read("Saved the \(kind) brief for \(period)\(shown ? "; it's under Briefs in Things 4" : ", but Things 4 didn't take it (closed or older); it's kept on the Mac").")
        },
        WrenTool(name: "todo_update", summary: "Update one Things 4 to-do you're working on: append a progress line (shown to the user as Plain's progress), set its status, add checklist steps, log time spent, or complete it. Use the Things 4 id.",
                 args: [("id", "the Things 4 id"), ("progress?", "one short line about what just happened"), ("state?", "backlog, todo, in-progress, waiting or done"), ("steps?", "checklist steps to add, one per line"), ("minutes?", "time you spent on it"), ("complete?", "true when it's done")],
                 effect: .write) { p, a in
            let id = a.s("id")
            guard !id.isEmpty else { return .fail("Give the to-do's Things 4 id.") }
            do {
                guard let current = try await p.things.request("GET", "/tasks/\(id)") as? [String: Any] else { return .fail("No to-do \(id) in Things 4.") }
                var body: [String: Any] = [:]
                let line = a.s("progress")
                if !line.isEmpty {
                    let marker = "— Plain’s progress —"
                    let notes = (current["notes"] as? String) ?? ""
                    let stamp = "[\(Day.hhmm(Date()))] \(line.replacingOccurrences(of: "\n", with: " "))"
                    body["notes"] = notes.contains(marker) ? notes + "\n" + stamp : (notes.isEmpty ? "" : notes + "\n\n") + marker + "\n" + stamp
                }
                if !a.s("state").isEmpty { body["state"] = a.s("state") }
                let steps = a.s("steps").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if !steps.isEmpty { body["append-checklist-items"] = steps }
                if !body.isEmpty { _ = try await p.things.request("PATCH", "/tasks/\(id)", body: body) }
                if let m = a.int("minutes"), m > 0 { _ = try await p.things.addTime(id, ["minutes": m, "note": line.isEmpty ? "Plain" : line]) }
                if a.bool("complete", default: false) { try await p.things.complete(id) }
                return .done("Updated \"\((current["title"] as? String) ?? id)\" in Things 4")
            } catch { return .fail("Things 4 didn't take it: \(error)") }
        },
        WrenTool(name: "class_schedule", summary: "The user's classes on a day, from the school class channel on WhatsApp and the calendar.",
                 args: [("day?", "default today")]) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day.") }
            // Asked for directly: read the chats again now, not a saved reading.
            return .read(await Briefs.classesText(on: d, planner: p, fresh: true))
        },
        WrenTool(name: "whatsapp_chats", summary: "WhatsApp chat names, most recent first (to find the class channel).") { _, _ in
            guard let chats = Channels.whatsappChats(limit: 30) else { return .fail("WhatsApp can't be read: Plain needs Full Disk Access.") }
            return .read(chats.map { "- \($0.name) (last message \(Day.dayLabel($0.last)))" }.joined(separator: "\n"))
        },
        WrenTool(name: "set_class_channel", summary: "Remember which WhatsApp chat is the school class channel.", args: [("name", "the chat's name")], effect: .write) { p, a in
            await MainActor.run { p.classChannel = a.s("name") }
            return .done("The class channel is \(a.s("name"))")
        },
        WrenTool(name: "brief", summary: "Build the morning or evening brief now and show it.", args: [("kind", "morning or evening")]) { p, a in
            guard let b = await Briefs.build(a.s("kind").lowercased().hasPrefix("e") ? .evening : .morning, planner: p, post: false) else {
                return .read("It's still last night (before the \(Day.ownerWake) wake-up), so there's no morning brief yet. The evening brief covers the day that's ending.")
            }
            return .read(b.text)
        },
        WrenTool(name: "add_routine", summary: "Add something regular to the user's days (push-ups, meditation, a run).",
                 args: [("title", "what"), ("minutes", "how long"), ("when?", "morning, afternoon, evening or any"), ("days?", "weekday numbers 1=Sun…7=Sat, comma-separated; empty for every day")], effect: .write) { p, a in
            let r = Routine(title: a.s("title"), minutes: max(5, a.int("minutes") ?? 20), when: Routine.When(rawValue: a.s("when").lowercased()) ?? .any,
                            days: a.list("days").compactMap { Int($0) }.filter { (1...7).contains($0) })
            await MainActor.run { p.routines.removeAll { $0.title.lowercased() == r.title.lowercased() }; p.routines.append(r) }
            return .done("Added \(r.title): \(Day.duration(r.minutes)), \(r.when.rawValue), \(r.days.isEmpty ? "every day" : r.days.map { TimetableClass.dayNames[$0] }.joined(separator: " "))")
        },
        WrenTool(name: "set_goal", summary: "Set a goal (bulk up, run a 10k, sleep by 23:00) with the habits that get there; habits become routines Wren plans in.",
                 args: [("goal", "the goal in the user's words"), ("target?", "a number to hit, if any"), ("habits?", "habits as 'title|minutes|when|days' separated by ';'")], effect: .write) { p, a in
            let g = await Goals.set(a.s("goal"), target: a.s("target"), habits: a.s("habits"), planner: p)
            return .done("Goal: \(g.title)\(g.habits.isEmpty ? "" : " with \(g.habits.count) habit\(g.habits.count == 1 ? "" : "s")")")
        },
        WrenTool(name: "meal_plan", summary: "Make a meal plan for the coming days from the user's goal, food at home and what they can cook.",
                 args: [("days?", "how many days, default 7"), ("note?", "anything to take into account")], effect: .write) { p, a in
            do { let plan = try await Goals.mealPlan(days: a.int("days") ?? 7, note: a.s("note"), planner: p)
                return .done("Made a \(plan.days.count)-day meal plan", plan.text) }
            catch { return .fail("Couldn't make the meal plan: \(error)") }
        },
        WrenTool(name: "remember", summary: "Save one lasting fact about the user or how they work.", args: [("line", "one short line"), ("kind?", "preference, rule, fact, lesson or goal"), ("scope?", "shared, school, work or career")], effect: .write) { p, a in
            let line = a.s("line")
            await MainActor.run { p.memory.learn([line]) }
            let kind = PlainDB.MemoryFact.Kind(rawValue: a.s("kind").lowercased()) ?? .fact
            let scope = a.s("scope").isEmpty ? "shared" : a.s("scope").lowercased()
            _ = PlainDB.shared.upsertFact(text: line, kind: kind, scope: scope, source: "chat")
            return .done("Remembered: \(line)")
        },
    ] + planning + replanning + classNews + Health.tools + EngineJobs.tools + harnessCoreTools + planning3Tools + horizonTools + codeTools + pageTools + databaseTools + meetingTools

    // MARK: Planning 3.0 & Proactivity 4.0 Tools

    static let planning3Tools: [WrenTool] = [
        WrenTool(name: "calibration", summary: "Plain's empirical self-calibration from your last 30 days (actual vs planned multipliers, learned peak focus hours per weekday from Tide + focus sessions, realistic daily capacity).",
                 args: [("days?", "lookback days, default 30")]) { _, a in
            let days = max(7, min(90, a.int("days") ?? 30))
            let samples = PlainDB.shared.calibrationSamples(days: days)
            let tideHours = (try? await TideAPI.summary(days: days))?.hours ?? []
            let prof = PlanningCalibration.compute(samples: samples, tideHours: tideHours)
            var lines = ["Empirical calibration (\(prof.sampleCount) samples, last \(days) days):"]
            if !prof.multipliers.isEmpty {
                lines.append("Duration multipliers: " + prof.multipliers.sorted(by: { $0.key < $1.key }).map { "\($0.key) \(String(format: "%.2fx", $0.value))" }.joined(separator: ", "))
            }
            if !prof.capacityMinutes.isEmpty {
                lines.append("Realistic weekday capacity: " + prof.capacityMinutes.sorted(by: { $0.key < $1.key }).map { "\(TimetableClass.dayNames[$0.key]) \(Day.duration($0.value))" }.joined(separator: ", "))
            }
            if !prof.insights.isEmpty { lines += prof.insights.map { "• \($0)" } }
            if lines.count == 1 { lines.append("Still gathering baseline samples—defaults apply until a few days of reports/Tide logs accumulate.") }
            return .read(lines.joined(separator: "\n"), step: "Checked your empirical calibration")
        },
        WrenTool(name: "study_rebalance", summary: "Dynamically redistributes today's Tide study shortfall (or surplus) across the rest of the week weighted by each remaining day's real free study room, respecting daily caps.",
                 args: [("target_minutes?", "today's study goal in minutes (e.g. 360 for 6h); defaults to your study cap"), ("days?", "remaining days to spread across, default 5")]) { p, a in
            let rules = RangePlanner.Rules.load()
            let target = max(30, a.int("target_minutes") ?? rules.studyMaxPerDay)
            let span = max(1, min(14, a.int("days") ?? 5))
            let todayActual = (try? await TideAPI.summary(days: 1))?.totals.today ?? 0
            let cal = Calendar.current
            let start = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
            let end = cal.date(byAdding: .day, value: span - 1, to: start)!
            let inputs = await p.gatherRange(from: start, to: end, fresh: false)
            let slots: [StudyPacer.DaySlot] = inputs.frames.map { f in
                let key = Day.key(f.day)
                let busy = inputs.fixed.filter { Day.key($0.start) == key && $0.kind != .planned }.map { ($0.start, $0.end) }
                let freeMin = DayPlacer.free(busy, lo: f.lo, hi: f.hi).reduce(0) { $0 + RangePlanner.mins($1.0, $1.1) }
                return StudyPacer.DaySlot(day: key, baseMinutes: inputs.keptStudy[key] ?? 0, freeRoomMinutes: freeMin, capMinutes: rules.studyTotalMaxPerDay)
            }
            let plan = StudyPacer.rebalance(todayTarget: target, todayActual: todayActual, remainingDays: slots)
            let detail = plan.allocations.map { "- \($0.day): base \(Day.duration($0.baseMinutes)) \($0.addedMinutes >= 0 ? "+" : "")\(Day.duration($0.addedMinutes)) → \(Day.duration($0.totalMinutes))" }.joined(separator: "\n")
            return .read(plan.summary + (detail.isEmpty ? "" : "\n" + detail), step: "Rebalanced your study hours across the week")
        },
        WrenTool(name: "morning_questions", summary: "Generates 1–3 sharp contextual morning planning questions (personal errands/laundry, uncertain classes, study shortfall) before locking today's plan.",
                 args: [("day?", "default today")]) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day.") }
            let evs = await p.events(on: d)
            let school = School.load()
            let uncertain = (school.map { School.slots($0, on: d) } ?? []).filter { $0.course.attend == "sometimes" }.map(\.course.code)
            let rules = RangePlanner.Rules.load()
            let tideToday = (try? await TideAPI.summary(days: 1))?.totals.today ?? 0
            let qs = MorningCheckIn.questions(day: d, fixedCount: evs.count, uncertainClasses: uncertain,
                                              studyShortfallMinutes: max(0, rules.studyMaxPerDay - tideToday),
                                              overloaded: evs.count >= 5, alreadyAnswered: AnswerLog.context())
            guard !qs.isEmpty else { return .read("Nothing left to ask—today's inputs are already settled.") }
            return .read(qs.map(\.asText).joined(separator: "\n\n"))
        },
        WrenTool(name: "slot_personal", summary: "Parses natural-language personal additions (like 'I want to do the laundry today and gym 1h evening') and slots them into the day around classes, events and meals.",
                 args: [("text", "what the owner wants to fit in"), ("day?", "default today")], effect: .write) { p, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day.") }
            let items = MorningCheckIn.parsePersonalItems(from: a.s("text"), on: d)
            guard !items.isEmpty else { return .fail("Couldn't find any personal tasks to slot from \"\(a.s("text"))\".") }
            return await p.placeDay(d, items: items)
        },
        WrenTool(name: "check_slip", summary: "Live intra-day slip check: spots unstarted work/study blocks past their start time and computes a minimal reflow for the rest of today.",
                 args: [("grace_minutes?", "minutes past start before counting as slipped, default 20")]) { p, a in
            let now = Date()
            let key = Day.key(now)
            let plan = await MainActor.run { p.store.load(key) ?? p.plan }
            let evs = await p.events(on: now)
            let (profile, activeID) = await MainActor.run { (p.profile, p.current(now)?.id) }
            let bed = Day.at(now, profile.bed) ?? Day.at(now, 22)
            let wind = profile.windDown.isEmpty ? bed : bed.addingTimeInterval(-Double(profile.windDownMinutes) * 60)
            let tideSessions = (try? await TideAPI.sessions(from: Calendar.current.startOfDay(for: now))) ?? []
            let tideDone = Set(plan.blocks.filter { TideSync.isStudy($0) && TideSync.studied(start: $0.start, end: $0.end, sessions: tideSessions) >= 10 }.map(\.id))
            guard let slip = IntraDayRipple.detect(plan: plan, fixed: evs.filter(\.busy).map { ($0.start, $0.end) }, now: now, windDown: wind,
                                                   activeBlockID: p.app?.isRunning == true ? activeID : nil, tideStudiedBlockIDs: tideDone,
                                                   graceMinutes: a.int("grace_minutes") ?? 20) else {
                return .read("Everything planned for today is on track—no slipped blocks right now.")
            }
            var lines = [slip.headline]
            for m in slip.moves { lines.append("- Move \(m.title): \(Day.range(m.oldStart, m.oldEnd)) → \(Day.range(m.newStart, m.newEnd))") }
            if !slip.pushedToTomorrow.isEmpty { lines.append("Overflow to tomorrow: " + slip.pushedToTomorrow.joined(separator: ", ")) }
            return .read(lines.joined(separator: "\n"), step: "Checked today's plan for mid-day slips")
        },
        WrenTool(name: "context_check", summary: "Compares what you're supposed to be working on right now against actual Mac activity (apps, Tide, active Claude sessions) to spot productive pivots or drift.") { p, _ in
            let now = Date()
            guard let active = await MainActor.run(body: { p.current(now) }) else {
                return .read("No active focus or study block right now.")
            }
            let since = now.addingTimeInterval(-25 * 60)
            let segs = await MainActor.run { p.app?.appUsage.allSegments(now: now) ?? [] }
            let totals = AppUsage.totals(segs, since: since, until: now).map { ($0.name, $0.minutes) }
            let tideNow = (try? await TideAPI.summary(days: 1))?.now?.label
            let codeProj = ClaudeSessions.recent(since: since, limit: 3).first(where: { $0.isWorking(now: now) })?.project
            switch MacContextWatch.assess(activeBlock: active, appMinutes: totals, tideStudyingNow: tideNow, activeCodeProject: codeProj) {
            case .onTrack:
                return .read("On track for \"\(active.title)\" (\(Day.range(active.start, active.end))).")
            case .productivePivot(let actual, _, let prompt, _):
                return .read("PRODUCTIVE PIVOT (in \(actual)): \(prompt)")
            case .distraction(let what, _, let prompt):
                return .read("DRIFT (\(what)): \(prompt)")
            }
        },
        WrenTool(name: "prep_next", summary: "Builds a 15-minute walk-in prep card for the next upcoming meeting, class, or study block: weakest Tide topic, relevant open loops, and matching notes/docs.") { p, _ in
            let now = Date()
            let nextBlock = await MainActor.run { p.blocks.filter { $0.start >= now.addingTimeInterval(-5 * 60) && $0.state != .removed && !$0.isDone }.sorted { $0.start < $1.start }.first }
            guard let block = nextBlock else { return .read("Nothing upcoming on today's schedule to prep for.") }
            let mem = await MainActor.run { p.memory.lines }
            PlainDB.shared.syncLocalStores(memoryLines: mem)
            let card = PreSessionPrep.build(for: block)
            var out = ["Walk-in prep for \(card.title) at \(Day.hhmm(card.startsAt)):"] + card.bullets.map { "• \($0)" }
            if let link = card.deepLink { out.append("Open: \(link)") }
            return .read(out.joined(separator: "\n"), step: "Prepared walk-in card for \(card.title)")
        },
        WrenTool(name: "weekly_brief", summary: "Builds and saves your Weekly Briefing: last week's real throughput & empirical calibration, Tide study pacing, next 14 days' deadlines, stale open loops, and neglected contacts.") { p, _ in
            let now = Date()
            let cal = Calendar.current
            var reports: [DailyReport] = []
            for offset in 1...7 {
                if let d = cal.date(byAdding: .day, value: -offset, to: now) {
                    if let saved = await MainActor.run(body: { p.savedReport(Day.key(d)) }) { reports.append(saved) }
                }
            }
            let tideHours = (try? await TideAPI.summary(days: 30))?.hours ?? []
            let calibration = PlanningCalibration.compute(samples: PlainDB.shared.calibrationSamples(days: 30), tideHours: tideHours)
            let proposal = ProposalStore.latest()
            let study = proposal?.study ?? []
            let deadlines: [MonthPlanner.Deadline] = (MonthPlanner.load()?.days ?? []).flatMap { d in
                guard let dt = Day.date(d.day) else { return [MonthPlanner.Deadline]() }
                return d.deadlines.map { MonthPlanner.Deadline(day: dt, title: $0.title, kind: $0.kind, source: $0.source ?? "plan") }
            }
            let report = WeeklyBrief.build(reports: reports, calibration: calibration, study: study,
                                           deadlines: deadlines, loops: PlainDB.shared.listLoops(status: .open),
                                           people: People.load(), now: now)
            return .read(report.text, step: "Built your weekly briefing")
        },
    ]

    // MARK: Frontier Harness Core Tools (Search, Open Loops, Undo, Approvals, Payment Staging, Discovery)

    static let harnessCoreTools: [WrenTool] = [
        WrenTool(name: "tool_search", summary: "Find additional Plain tools by keyword when the tool you need isn't in the current turn's shortlist.",
                 args: [("query", "words describing what you want to do (e.g. 'whatsapp photos', 'tidy', 'browser', 'alarm')")]) { p, a in
            let words = PlainDB.tokens(a.s("query"))
            let hits = all.map { t -> (WrenTool, Int) in
                let hay = (t.name + " " + t.summary + " " + t.args.map { $0.0 + " " + $0.1 }.joined(separator: " ")).lowercased()
                return (t, words.filter { hay.contains($0) }.count)
            }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(10)
            guard !hits.isEmpty else { return .read("No tools match \"\(a.s("query"))\".") }
            return .read(hits.map { t, _ in t.signature + (t.unavailable(p).map { " (unavailable: \($0))" } ?? "") }.joined(separator: "\n"))
        },
        WrenTool(name: "search_everything", summary: "Unified fast local search (FTS5 + fuzzy rerank) across daily notes, indexed documents, people, memory facts and open loops in one call.",
                 args: [("query", "what you're looking for"), ("kinds?", "comma-separated filter: daily_note, document, person, memory, open_loop"), ("limit?", "max hits, default 10")]) { p, a in
            let mem = await MainActor.run { p.memory.lines }
            PlainDB.shared.syncLocalStores(memoryLines: mem)
            let kinds = a.list("kinds")
            let hits = PlainDB.shared.search(a.s("query"), kinds: kinds.isEmpty ? nil : kinds, limit: min(max(a.int("limit") ?? 10, 1), 30))
            guard !hits.isEmpty else { return .read("Nothing in Plain's unified index matches \"\(a.s("query"))\".") }
            return .read(hits.map { "[\($0.kind)] \($0.title) (\(Day.dayLabel($0.updatedAt))): \($0.snippet)" + ($0.ref.isEmpty ? "" : " · ref: \($0.ref)") }.joined(separator: "\n"), step: "Searched your notes, docs, people and memory")
        },
        WrenTool(name: "open_loops", summary: "List open loops: what you owe others (owed_by_me), what others owe you (waiting_on_them), active projects and follow-ups.",
                 args: [("kind?", "owed_by_me, waiting_on_them, project or follow_up; empty for all"), ("limit?", "default 20")]) { _, a in
            let k = PlainDB.OpenLoop.Kind(rawValue: a.s("kind").lowercased())
            let loops = PlainDB.shared.listLoops(status: .open, kind: k, limit: a.int("limit") ?? 20)
            guard !loops.isEmpty else { return .read("No open loops recorded right now.") }
            return .read(loops.map { l in
                let due = l.dueAt.map { " · due \(Day.dayLabel($0))" } ?? ""
                let who = l.person.map { " · with \($0)" } ?? ""
                return "- id=\(l.id) [\(l.kind.rawValue)] \(l.title)\(who)\(due)" + (l.notes.isEmpty ? "" : " — \(l.notes)")
            }.joined(separator: "\n"))
        },
        WrenTool(name: "track_loop", summary: "Record an open loop so nothing slips: something you promised someone (owed_by_me) or something you're waiting on someone else for (waiting_on_them).",
                 args: [("kind", "owed_by_me, waiting_on_them, project or follow_up"), ("title", "short description"), ("person?", "who is involved"), ("due?", "YYYY-MM-DD or today/tomorrow/weekday"), ("notes?", "context or link")], effect: .write) { _, a in
            let kind = PlainDB.OpenLoop.Kind(rawValue: a.s("kind").lowercased()) ?? .owedByMe
            let now = Date()
            let id = "loop-" + UUID().uuidString.prefix(8).lowercased()
            let loop = PlainDB.OpenLoop(
                id: id, kind: kind, title: a.s("title"),
                person: a.s("person").isEmpty ? nil : a.s("person"),
                source: "chat", sourceRef: nil,
                dueAt: a.s("due").isEmpty ? nil : day(a.s("due")),
                lastTouched: now, status: .open, notes: a.s("notes"), createdAt: now
            )
            guard PlainDB.shared.upsertLoop(loop) != nil else { return .fail("Couldn't save that open loop (check private topic rules).") }
            return .done("Tracked open loop: \(loop.title)", "Tracked \(loop.kind.rawValue) id=\(loop.id): \(loop.title)",
                         undo: "resolve_loop", undoArgs: ["id": loop.id, "status": "dismissed"])
        },
        WrenTool(name: "resolve_loop", summary: "Mark an open loop done, snoozed or dismissed.",
                 args: [("id", "the loop id from open_loops"), ("status?", "done (default), snoozed or dismissed")], effect: .write) { _, a in
            let st = PlainDB.OpenLoop.Status(rawValue: a.s("status").lowercased()) ?? .done
            guard PlainDB.shared.setLoopStatus(id: a.s("id"), status: st) else { return .fail("No open loop matching \"\(a.s("id"))\".") }
            return .done("Marked loop \(a.s("id")) \(st.rawValue)")
        },
        WrenTool(name: "recent_actions", summary: "List recent actions Plain took, with action ids and which ones can be undone in one step.",
                 args: [("limit?", "default 15")]) { _, a in
            let list = PlainDB.shared.recentActions(limit: a.int("limit") ?? 15)
            guard !list.isEmpty else { return .read("No actions logged yet.") }
            return .read(list.map { r in
                let undoable = r.status == .committed && r.inverseTool != nil ? " [undoable]" : ""
                return "- id=\(r.id) \(Day.hhmm(r.createdAt)) [T\(r.tier)/\(r.status.rawValue)] \(r.summary)\(undoable)"
            }.joined(separator: "\n"))
        },
        WrenTool(name: "undo_action", summary: "Undo a previous reversible write action by its action id (from recent_actions or the action receipt).",
                 args: [("id", "the action id (e.g. act-...)")], effect: .write) { p, a in
            await SafetyGate.undo(actionID: a.s("id"), planner: p)
        },
        WrenTool(name: "pending_approvals", summary: "List external actions (emails, messages, payments) currently staged and waiting for the owner's explicit approval.",
                 args: [("limit?", "default 15")]) { _, a in
            let list = PlainDB.shared.listApprovals(status: .pending, limit: a.int("limit") ?? 15)
            guard !list.isEmpty else { return .read("No pending approvals waiting.") }
            return .read(list.map { "- id=\($0.id) [Tier \($0.tier) · \($0.kind)] \($0.title) — \($0.summary) (expires \(Day.hhmm($0.expiresAt)))" }.joined(separator: "\n"))
        },
        WrenTool(name: "payment_request", summary: "Stage a payment for explicit Touch ID approval and hard spend-cap verification. Never executes on its own and never accepts raw card numbers (use vault:// instrument IDs only).",
                 args: [("merchant", "who is being paid"), ("amount_cents", "amount in minor units (e.g. 1250 for 12.50)"), ("currency", "3-letter code matching policy, e.g. USD"),
                        ("instrument", "opaque vault:// reference (never a card number)"), ("memo?", "what this payment is for")], effect: .write) { _, a in
            guard let cents = a.int("amount_cents") else { return .fail("amount_cents must be an integer in minor currency units.") }
            switch SafetyGate.stagePayment(merchant: a.s("merchant"), amountCents: cents, currency: a.s("currency"), memo: a.s("memo"), vaultInstrumentID: a.s("instrument")) {
            case .failure(let why): return .fail(why)
            case .success(let apr):
                return .done("Staged payment \(apr.id) for Touch ID",
                             "STAGED FOR TOUCH ID APPROVAL (id=\(apr.id), sha256=\(apr.payloadHash.prefix(12))). \(apr.title). Nothing has been charged; the owner must approve with Touch ID in Needs You.")
            }
        },
        WrenTool(name: "delegated_tasks", summary: "List Things 4 tasks delegated to Plain ('For Plain' / tagged plain, wren, agent, or [Plain] prefix) alongside their current run status.") { p, _ in
            let todos = await MainActor.run { p.todos }
            let (_, forPlain) = ThingsDelegation.partition(todos)
            let runs = Dictionary(ThingsDelegation.load().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            if forPlain.isEmpty && runs.isEmpty {
                return .read("No Things 4 tasks are currently delegated to Plain.")
            }
            var lines: [String] = []
            for t in forPlain {
                let st = runs[t.id]?.state.rawValue ?? "queued"
                let due = t.deadline.map { " · due \(Day.dayLabel($0))" } ?? ""
                lines.append("- id=\(t.id) [\(st)] \(ThingsDelegation.cleanTitle(t.title))\(due)")
            }
            for r in ThingsDelegation.load().prefix(8) where !forPlain.contains(where: { $0.id == r.id }) {
                lines.append("- id=\(r.id) [\(r.state.rawValue)] \(r.title)" + (r.summary.isEmpty ? "" : " — \(r.summary.prefix(100))"))
            }
            return .read(lines.joined(separator: "\n"), step: "Checked tasks delegated to Plain")
        },
        WrenTool(name: "run_delegated_task", summary: "Run a Things 4 task delegated to Plain through the safety-walled runner, syncing progress and time back to Things 4.",
                 args: [("id", "the Things 4 task id from delegated_tasks")], effect: .write) { p, a in
            let id = a.s("id")
            var resolved = try? await p.things.task(id)
            if resolved == nil {
                resolved = await MainActor.run {
                    p.todos.first(where: { $0.id == id }).map {
                        ThingsTask(id: $0.id, title: $0.title, trackedMinutes: $0.trackedMinutes, context: $0.context, list: nil, notes: $0.notes, area: $0.area, tags: $0.tags, assignee: $0.assignee)
                    }
                }
            }
            guard let task = resolved else {
                return .fail("No Things 4 task found with id \"\(id)\".")
            }
            let run = await ThingsDelegation.execute(task, planner: p)
            return .done("Delegated task \(run.state.rawValue): \(run.title)",
                         "Task \(run.id) (\(run.title)) finished with state=\(run.state.rawValue).\n\(run.summary)")
        },
        WrenTool(name: "reconcile_tasks", summary: "Check open Things 4 tasks against real completion evidence across the entire Mac and ALL coding agents (Sent Mail, GitHub PRs/comments, git & worktrees, Antigravity, Codex, Claude Code, Plain bots/subagents, browser, files). Only reports: it never ticks anything. Use reconcile_apply to tick the verified-done ones.",
                 args: [("days?", "lookback days, default 5"), ("format?", "json for structured app response; default words")], effect: .read) { p, a in
            let todos = await MainActor.run { p.todos }
            let days = min(max(a.int("days") ?? 5, 1), 21)
            let matches = await TaskReconciler.reconcile(todos: todos, planner: p, autoTick: false, days: days)
            return reconcileReport(matches, checked: todos.count, json: a.s("format") == "json")
        },
        WrenTool(name: "reconcile_apply", summary: "Tick off in Things 4 the open tasks reconcile_tasks finds verified done (with 1-click Undo in Needs You), so finished tasks are never scheduled again. Only verified_done tasks are ticked; likely_done and in_progress never are.",
                 args: [("ids?", "Things task ids to tick, each only if it's verified_done; omit to tick every verified_done task"), ("days?", "lookback days, default 5"), ("format?", "json for structured app response; default words")],
                 types: ["ids": .stringArray], effect: .write) { p, a in
            let todos = await MainActor.run { p.todos }
            let days = min(max(a.int("days") ?? 5, 1), 21)
            let ids = a.list("ids")
            let matches = await TaskReconciler.reconcile(todos: todos, planner: p, autoTick: true, ids: ids.isEmpty ? nil : Set(ids), days: days)
            return reconcileReport(matches, checked: todos.count, json: a.s("format") == "json")
        },
    ]

    /// reconcile_tasks' report (also reconcile_apply's): JSON matches, or the words callers parse.
    static func reconcileReport(_ matches: [TaskReconciler.Match], checked: Int, json: Bool) -> ToolResult {
        if json {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            let json = (try? enc.encode(matches)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            return .read(json)
        }
        guard !matches.isEmpty else {
            return .read("Checked \(checked) open tasks across Sent Mail, GitHub PRs, git, Antigravity, Codex, Claude Code & browsers — none show completion evidence yet.")
        }
        let ticked = matches.filter(\.autoTicked)
        let rest = matches.filter { !$0.autoTicked }
        var lines: [String] = []
        if !ticked.isEmpty {
            lines.append("Auto-ticked in Things 4 (\(ticked.count), undoable in Needs You):")
            lines += ticked.map { "✓ \($0.title) — \($0.reason)" }
        }
        if !rest.isEmpty {
            lines.append("Detected work / likely done (\(rest.count)):")
            lines += rest.map { "• [\($0.confidence.rawValue)] \($0.title) (id=\($0.todoID)) — \($0.reason)" }
        }
        return .done("Reconciled \(matches.count) task\(matches.count == 1 ? "" : "s") (\(ticked.count) auto-ticked)", lines.joined(separator: "\n"))
    }

    // MARK: Planning 2.0

    /// "today", "tomorrow", a weekday or YYYY-MM-DD; `days` counts from `from` when `to` is empty.
    static func range(_ a: Args, defaultDays: Int = 7) -> (Date, Date)? {
        guard let from = day(a.s("from")) else { return nil }
        if !a.s("to").isEmpty { guard let to = day(a.s("to")), to >= from, to.timeIntervalSince(from) <= 21 * 86400 else { return nil }; return (from, to) }
        let n = max(1, min(21, a.int("days") ?? defaultDays))
        return (from, Calendar.current.date(byAdding: .day, value: n - 1, to: from)!)
    }

    static let planning: [WrenTool] = [
        WrenTool(name: "plan_range", summary: "THE way to plan days (one or several): Plain plans them in code from the calendar, classes, routines, meals, Tide's exams and revision plan and real study, Tide Learn's week (placed after School, in Tide's order), Things to-dos with deadlines, and mail waiting. Work is ranked by deadline slack and priority, padded 20%, chunked with breaks, kept inside allowed hours; study is spaced backwards from the exams with a Tide link in each block. Returns a PROPOSAL (nothing is written) with an id, blocks with reasons, what's at risk and what didn't fit, with fixes. Show it, then plan_apply after a yes.",
                 args: [("from?", "first day: today, tomorrow, a weekday or YYYY-MM-DD (default today)"), ("to?", "last day, at most 21 days on"), ("days?", "or how many days from 'from', default 7"),
                        ("fresh?", "true to replan the days from scratch (blocks already planned that haven't started are replaced); default keeps them"),
                        ("format?", "json for the app; default words")]) { p, a in
            guard let (from, to) = range(a) else { return .fail("Give from and to as days (at most 21 days), or from and days.") }
            let proposal = await p.planRange(from: from, to: to, fresh: a.bool("fresh", default: false))
            return a.s("format") == "json" ? .read(Planner.json(proposal)) : .read(Planner.describe(proposal), step: "Planned \(Day.dayLabel(from)) to \(Day.dayLabel(to)) as a proposal")
        },
        WrenTool(name: "plan_month", summary: "Plan the month with foresight: the next 7 days in full detail as a proposal (every minute from waking to bed accounted for: work, study, classes, travel, meals, breaks, free time), and the whole month as an outline: each day's classes, meetings, holidays (Christmas, New Year, Nigerian public holidays, the university's break), deadlines (Things, Tide School, the chats, the exams) and budgets for study, Tide Learn, work and personal time, lighter on holidays and ramping up into the exams. Nothing is written to the calendar; the detailed days are accepted on the Calendar page (plan_apply). cached:true returns the saved month without planning again.",
                 args: [("from?", "first day, default today"), ("days?", "how many days, default 30"), ("fresh?", "true to replan the detailed days from scratch"),
                        ("cached?", "true: the saved month plan as it is"), ("format?", "json for the app; default words")]) { p, a in
            if a.bool("cached", default: false) {
                guard let o = MonthPlanner.load() else { return a.s("format") == "json" ? .read("null") : .read("No month plan yet. Make one with plan_month.") }
                return a.s("format") == "json" ? .read(MonthPlanner.json(o)) : .read(MonthPlanner.describe(o))
            }
            let from = a.s("from").isEmpty ? Date() : (day(a.s("from")) ?? Date())
            let (o, proposal) = await p.planMonth(from: from, days: Int(a.s("days")) ?? 30, fresh: a.bool("fresh", default: false))
            return a.s("format") == "json" ? .read(MonthPlanner.json(o))
                : .read(MonthPlanner.describe(o) + "\n\nTHE DETAILED DAYS:\n" + Planner.describe(proposal), step: "Planned the month from \(Day.dayLabel(from))")
        },
        WrenTool(name: "plan_proposal", summary: "The latest plan proposal (or one by id, or the newest covering a day), checked against the calendar now: says if it's stale and which blocks now clash.",
                 args: [("id?", "proposal id"), ("day?", "a day it should cover"), ("format?", "json for the app; default words")]) { p, a in
            let found = !a.s("id").isEmpty ? ProposalStore.load(a.s("id")) : ProposalStore.latest(covering: a.s("day").isEmpty ? nil : day(a.s("day")).map(Day.key))
            guard let found else { return a.s("format") == "json" ? .read("null") : .read("No plan proposal yet. Make one with plan_range.") }
            let checked = await p.checkProposal(found)
            return a.s("format") == "json" ? .read(Planner.json(checked)) : .read(Planner.describe(checked))
        },
        WrenTool(name: "plan_apply", summary: "Put an approved proposal on the calendar and the day plans: all of it, one day, or chosen blocks. Only after the user said yes to it. Re-checks the calendar and says exactly what was written and what moved.",
                 args: [("id", "the proposal id"), ("day?", "only this day, YYYY-MM-DD"), ("ids?", "only these block ids, comma-separated")], effect: .write) { p, a in
            await p.applyProposal(a.s("id"), day: a.s("day").isEmpty ? nil : day(a.s("day")).map(Day.key), ids: a.list("ids"))
        },
        WrenTool(name: "workload", summary: "How full the coming days are: free hours against the work, study and personal time they need, and what's at risk. Reads only; nothing is planned or saved.",
                 args: [("days?", "how many days from today, default 7"), ("from?", "first day, default today")]) { p, a in
            guard let (from, to) = range(a) else { return .fail("Give days as a number up to 21.") }
            let inputs = await p.gatherRange(from: from, to: to, fresh: false)
            return .read(Planner.workloadText(Planner.propose(inputs, from: from, to: to, now: Date(), fresh: false)), step: "Checked your workload")
        },
        WrenTool(name: "files_list", summary: "List a folder in the owner's home folder (Downloads, Desktop, Documents, ~/Documents/school…): totals, kinds, then each file and subfolder with kind, size and date, capped for big folders. Reads only. Refuses folders outside home and Library or hidden folders.",
                 args: [("folder", "Downloads, Desktop, Documents, a path like ~/Documents/school, or a full path inside the home folder"),
                        ("depth?", "1 to 3: how far into subfolders, default 1"), ("sort?", "date (newest first, default), name, size or kind")]) { _, a in
            do {
                let url = try Tidy.safeFolder(a.s("folder"), allowHome: true)
                return .read(Tidy.listText(url, depth: min(max(a.int("depth") ?? 1, 1), 3), sort: a.s("sort")), step: "Looked through \(url.lastPathComponent)")
            } catch { return .fail((error as? Tidy.Refusal)?.text ?? "\(error)") }
        },
        WrenTool(name: "tidy_plan", summary: "Propose tidying a folder (Downloads, Desktop…): loose files grouped into folders by school, work or kind (installers, images, videos, documents, archives, other), folders already there reused, files from the last two days and every existing subfolder left alone; flags duplicates, old installers and big files. Never deletes or renames. Returns a plan with an id and move ids; nothing moves until tidy_apply.",
                 args: [("folder", "the folder: Downloads, Desktop, ~/Documents/school or a full path in the home folder")]) { _, a in
            do {
                let r = try Tidy.plan(a.s("folder"))
                return .read(Tidy.planText(r), step: "Planned a tidy of \(r.plan.name)")
            } catch { return .fail((error as? Tidy.Refusal)?.text ?? "\(error)") }
        },
        WrenTool(name: "tidy_apply", summary: "Do a tidy plan the owner approved: moves only (no renames, no deletes, nothing overwritten; a name already taken is skipped), never into or out of folders' contents beyond the plan. Writes an undo log. Only after the owner said yes to this plan.",
                 args: [("id", "the plan id from tidy_plan"), ("ids?", "only these: move ids (m1,m4), file names or folder names, comma-separated; default all")], effect: .write) { _, a in
            do {
                let (r, moved, skipped) = try Tidy.applyPlan(a.s("id"), ids: a.list("ids"))
                let into = Dictionary(grouping: moved, by: { (($0.to as NSString).deletingLastPathComponent as NSString).lastPathComponent }).map { "\($0.key) \($0.value.count)" }.sorted()
                var text = "Moved \(moved.count) file\(moved.count == 1 ? "" : "s") in \(r.plan.name)" + (into.isEmpty ? "." : ": " + into.joined(separator: ", ") + ".") + " Nothing deleted or renamed."
                if !skipped.isEmpty { text += "\nSkipped \(skipped.count): " + skipped.prefix(15).joined(separator: "; ") }
                if !moved.isEmpty { text += "\nUndo with tidy_undo {id: \"\(r.id)\"}." }
                return ToolResult(ok: true, text: text, step: "Tidied \(r.plan.name): moved \(moved.count) file\(moved.count == 1 ? "" : "s")",
                                  inverseTool: moved.isEmpty ? nil : "tidy_undo", inverseArgs: moved.isEmpty ? nil : ["id": r.id])
            } catch { return .fail((error as? Tidy.Refusal)?.text ?? "\(error)") }
        },
        WrenTool(name: "tidy_undo", summary: "Undo a tidy: every file it moved goes back where it was (when that place is still free), and the folders it made are removed if empty.",
                 args: [("id", "the tidy's id")], effect: .write) { _, a in
            do {
                let (r, back, stuck, removed) = try Tidy.undoPlan(a.s("id"))
                var text = "Put back \(back) file\(back == 1 ? "" : "s") in \(r.plan.name)."
                if !removed.isEmpty { text += " Removed the empty folders it made: " + removed.joined(separator: ", ") + "." }
                if !stuck.isEmpty { text += "\nCouldn't put back \(stuck.count): " + stuck.prefix(15).joined(separator: "; ") }
                return ToolResult(ok: true, text: text, step: "Undid the tidy of \(r.plan.name)")
            } catch { return .fail((error as? Tidy.Refusal)?.text ?? "\(error)") }
        },
        WrenTool(name: "files_rename", summary: "Rename files in the owner's home folder, each in its own folder (a new name only, never a move). Never overwrites: a name already taken is skipped. Refuses Library, hidden folders and files, apps and symlinks. Writes an undo log (files_rename_undo). Common case: a finished download left as name.pdf.crdownload or name.pdf.download; leave out to and the suffix comes off, but only when the file's own bytes show a complete PDF, Word, Excel, PowerPoint or Pages file, zip or image.",
                 args: [("items", "JSON array of {path, to?}: path like ~/Downloads/Offer.pdf.crdownload (or a full path in home), to the new file name in the same folder (leave out to take a .crdownload/.download suffix off)")], effect: .write) { _, a in
            guard let items = Tidy.renameItems(a.raw["items"]), !items.isEmpty else { return .fail("Send items as a JSON array of {path, to}.") }
            do {
                let (r, renamed, skipped) = try Tidy.rename(items)
                var text = renamed.isEmpty ? "Renamed nothing." : "Renamed \(renamed.count) file\(renamed.count == 1 ? "" : "s"):\n" + renamed.prefix(30).map { "- \(($0.from as NSString).lastPathComponent) → \(($0.to as NSString).lastPathComponent)" }.joined(separator: "\n")
                if renamed.count > 30 { text += "\n- and \(renamed.count - 30) more" }
                if !skipped.isEmpty { text += "\nSkipped \(skipped.count): " + skipped.prefix(15).joined(separator: "; ") }
                if !renamed.isEmpty { text += "\nNothing was overwritten, moved or deleted. Undo with files_rename_undo {id: \"\(r.id)\"}." }
                return ToolResult(ok: !renamed.isEmpty || skipped.isEmpty, text: text, step: "Renamed \(renamed.count) file\(renamed.count == 1 ? "" : "s")",
                                  inverseTool: renamed.isEmpty ? nil : "files_rename_undo", inverseArgs: renamed.isEmpty ? nil : ["id": r.id])
            } catch { return .fail((error as? Tidy.Refusal)?.text ?? "\(error)") }
        },
        WrenTool(name: "files_rename_undo", summary: "Undo a files_rename: every file it renamed gets its old name back (when that name is still free).",
                 args: [("id", "the rename's id")], effect: .write) { _, a in
            do {
                let (_, back, stuck) = try Tidy.undoRename(a.s("id"))
                var text = "Gave \(back) file\(back == 1 ? "" : "s") back \(back == 1 ? "its" : "their") old name\(back == 1 ? "" : "s")."
                if !stuck.isEmpty { text += "\nCouldn't undo \(stuck.count): " + stuck.prefix(15).joined(separator: "; ") }
                return ToolResult(ok: true, text: text, step: "Undid the rename")
            } catch { return .fail((error as? Tidy.Refusal)?.text ?? "\(error)") }
        },
    ]
}

/// Searching Mail's index for the tools (read-only).
enum MailSearch {
    struct Hit { var id: String; var from: String; var subject: String; var received: Date }

    static func find(_ q: String, days: Int, accounts: [AppleMail.Account]) -> [Hit]? {
        guard let index = AppleMail.index else { return nil }
        let like = "%\(q)%"
        guard let rows = AppleMail.rows(index, """
            SELECT MIN(m.ROWID), IFNULL(a.comment,''), IFNULL(a.address,''), IFNULL(s.subject,''), m.date_received, MIN(mb.url),
                   IFNULL((SELECT GROUP_CONCAT(IFNULL(NULLIF(ra.comment,''), ra.address), ', ') FROM recipients r JOIN addresses ra ON ra.ROWID = r.address WHERE r.message = MIN(m.ROWID) AND r.type = 0), '')
            FROM messages m
            LEFT JOIN addresses a ON a.ROWID = m.sender LEFT JOIN subjects s ON s.ROWID = m.subject JOIN mailboxes mb ON mb.ROWID = m.mailbox
            WHERE m.deleted = 0 AND m.date_received > ? AND (a.comment LIKE ? OR a.address LIKE ? OR s.subject LIKE ?
                  OR m.ROWID IN (SELECT r.message FROM recipients r JOIN addresses ra ON ra.ROWID = r.address WHERE ra.address LIKE ? OR ra.comment LIKE ?))
            GROUP BY m.date_received, s.subject, a.address
            ORDER BY m.date_received DESC LIMIT 25
            """, [String(Int(Date().addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970)), like, like, like, like, like]) else { return nil }
        return rows.filter { $0.count == 7 }.map { r in
            let acct = accounts.first { r[5].contains($0.id) }?.id ?? ""
            let from = r[1].isEmpty ? r[2] : "\(r[1]) <\(r[2])>"
            return Hit(id: "\(acct):\(r[0])", from: r[6].isEmpty ? from : "\(from) to \(r[6])", subject: r[3], received: Date(timeIntervalSince1970: Double(r[4]) ?? 0))
        }.filter { PrivateTopics.keep($0.from, $0.subject) }
    }

    /// "account:rowid" from search, or a triaged mail item's id.
    static func read(_ id: String, accounts: [AppleMail.Account]) -> String? {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        if parts.count == 2, let row = Int64(parts[1]) {
            return AppleMail.body(account: parts[0].isEmpty ? (accounts.first?.id ?? "") : parts[0], rowID: row)
        }
        let items = JSONFiles.load([MailItem].self, from: PlainPaths.file("mail.json")) ?? []
        guard let m = items.first(where: { $0.id == id || $0.id.hasPrefix(id) }), PrivateTopics.keep(m.from, m.address, m.subject, m.snippet) else { return nil }
        return AppleMail.body(account: m.account ?? accounts.first?.id ?? "", rowID: m.rowID) ?? m.snippet
    }
}

extension WrenTools {
    /// What the chat shows while a tool runs.
    static func verb(_ tool: String) -> String {
        switch tool {
        case "get_day": return "Looking at your day"
        case "look_at_day": return "Looking at everything for your day"
        case "plan_range", "plan_proposal": return "Planning your days"
        case "plan_apply": return "Putting the plan on your calendar"
        case "plan_changes", "plan_recheck": return "Checking your plan"
        case "study_now": return "Checking your studying"
        case "plan_dismiss": return "Keeping your plan as it was"
        case "capture_accept", "capture_dismiss": return "Updating your plan"
        case "workload": return "Checking your workload"
        case "check_back", "cancel_check_back": return "Setting a check-in"
        case "recall": return "Looking through your notes"
        case "browser_tabs", "browser_open", "browser_read", "browser_do": return "Using your browser"
        case "search_code_sessions", "my_work": return "Looking at your work"
        case "who_is", "remember_person": return "Checking who that is"
        case "worked_on": return "Checking what you've already done"
        case "create_ritual", "list_rituals": return "Setting up a ritual"
        case "school", "school_file", "set_course", "skip_class": return "Checking your courses"
        case "list_todos", "tick_todo", "add_todo": return "Checking Things"
        case "add_event", "move_event", "delete_event": return "Updating your calendar"
        case "move_block", "remove_block": return "Moving blocks"
        case "plan_day", "set_day", "place_day": return "Planning the day"
        case "carry_over": return "Carrying things over"
        case "set_alarm", "cancel_alarm", "list_alarms": return "Setting alarms"
        case "keep_awake": return "Keeping the Mac awake"
        case "claude_sessions": return "Reading your Claude Code sessions"
        case "mac_context": return "Looking back at your days"
        case "mail_waiting", "search_mail", "read_email": return "Reading your mail"
        case "teams_messages": return "Checking Teams"
        case "whatsapp_download": return "Downloading it from WhatsApp"
        case "alert", "alert_ack", "alert_status": return "Alerting you"
        case "teams_draft": return "Typing it in Teams"
        case "teams_send": return "Sending on Teams"
        case "mail_draft": return "Drafting the email"
        case "mail_send": return "Sending the email"
        case "tool_search": return "Finding the right tool"
        case "search_everything": return "Searching across your notes and memory"
        case "open_loops", "track_loop", "resolve_loop": return "Checking open loops"
        case "recent_actions", "undo_action": return "Checking recent actions"
        case "pending_approvals": return "Checking pending approvals"
        case "payment_request": return "Staging payment for Touch ID"
        case "delegated_tasks": return "Checking delegated tasks"
        case "run_delegated_task": return "Running delegated Things 4 task"
        case "reconcile_tasks": return "Checking completed work across your agents, mail & PRs"
        case "reconcile_apply": return "Ticking off finished tasks in Things"
        case "calibration": return "Checking your calibration"
        case "study_rebalance": return "Rebalancing your study week"
        case "morning_questions": return "Preparing morning check-in"
        case "slot_personal": return "Slotting personal tasks into your day"
        case "check_slip": return "Checking for mid-day slips"
        case "context_check": return "Checking your Mac context"
        case "prep_next": return "Building walk-in prep card"
        case "weekly_brief": return "Building your weekly briefing"
        case "class_schedule", "class_news", "whatsapp_chats", "set_class_channel": return "Checking your class channel"
        case "brief": return "Putting the brief together"
        case "meal_plan": return "Planning meals"
        default: return "Working on it"
        }
    }
}
