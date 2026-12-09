import Foundation

/// The work the chats ask for, sized like a person would size it. A form to fill is a quarter of an hour of
/// admin, not ninety minutes of study; "check the comments on the PR" is half an hour, "raise a PR" an hour.
/// Several asks from one person (four messages from Kehinde about one PR) are one sitting, not four blocks.
/// An ask keeps the deadline it had when it came in (three days on), instead of a new one every time the plan
/// is made, and one nobody has touched for `staleDays` stops being planned: it's raised once as "still
/// open?", because most of them were done in a chat Plain can't see. Pure.
enum CaptureTasks {
    static let staleDays = 5

    struct Output {
        var tasks: [RangePlanner.Task] = []
        /// Asks old enough that Plain should ask whether they're still open instead of planning them.
        var stale: [PlanCapture.Item] = []
    }

    // MARK: Sizing

    private static let admin = ["fill", "form", "register", "registration", "sign up", "signup", "pay ", "payment", "rsvp", "vote",
                                "upload", "submit the form", "complete the form", "update your details", "confirm"]
    private static let quickReply = ["reply", "respond", "send me", "share with me", "let me know", "email me", "call ", "text "]
    private static let review = ["check", "review", "look at", "look into", "go through", "read through", "comment"]
    private static let build = ["raise", "pr ", "pull request", "fix", "implement", "build", "update the", "change", "regression",
                                "deploy", "migrate", "refactor", "write the", "set up", "prepare"]
    private static let big = ["assignment", "essay", "report", "presentation", "project", "proposal", "term paper", "dashboard", "deck"]
    private static let studyWords = ["read", "revise", "revision", "study", "chapter", "lecture", "notes", "past question", "practice", "test", "exam", "quiz"]

    /// What kind of work an ask is and how long it really takes (before padding).
    static func size(title: String, kind: PlanCapture.Item.Kind, agent: String) -> (BlockKind, Int) {
        let t = " " + title.lowercased() + " "
        let work = agent == "work"
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        if kind == .test { return (.study, 120) }
        if has(big) { return (work ? .work : .study, 120) }
        if has(admin) { return (.todo, 15) }
        if has(review) && !t.contains(" raise") { return (work ? .work : .todo, 30) }
        if has(build) { return (work ? .work : .todo, 60) }
        if has(quickReply) { return (work ? .work : .todo, 15) }
        if !work, has(studyWords) { return (.study, 60) }
        return kind == .deadline ? (work ? .work : .todo, 45) : (work ? .work : .todo, 30)
    }

    /// A reminder posted to a whole group ("to those who are yet to fill the form"), not to the owner.
    static func isBroadcast(_ c: PlanCapture.Item) -> Bool {
        guard c.chat != nil else { return false }
        let q = c.quote.lowercased()
        return ["those who are yet", "those yet to", "everyone", "all students", "gentle reminder", "kindly note", "dear all", "hello all", "good morning all"]
            .contains { q.contains($0) }
    }

    // MARK: Tasks

    /// The test, deadline and request captures (pending only) as plan tasks for `days`, the stale ones apart.
    static func tasks(_ captures: [PlanCapture.Item], days: [Date], now: Date) -> Output {
        let cal = Calendar.current
        var out = Output()
        let last = days.last.flatMap { cal.date(byAdding: .day, value: 1, to: $0) }
        let pending = captures.filter { $0.isPending && [.test, .deadline, .request].contains($0.kind) }.sorted { $0.at < $1.at }

        // Requests with no day of their own, by who asked and where: several from one person are one sitting.
        var groups: [String: [PlanCapture.Item]] = [:]
        var order: [String] = []

        for c in pending {
            let day = c.day.flatMap(Day.date)
            if c.kind == .request, day == nil {
                if now.timeIntervalSince(c.at) > Double(staleDays) * 86400 { out.stale.append(c); continue }
                let key = PlanSignals.name(c.from).lowercased() + "|" + c.app.lowercased()
                if groups[key] == nil { order.append(key) }
                groups[key, default: []].append(c)
                continue
            }
            // Ready the day before a test; anything else by the end of its day.
            let due = day.flatMap { d -> Date? in c.kind == .test ? cal.startOfDay(for: d) : cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: d)) }
            if let due, due <= now { continue }
            let (kind, minutes) = size(title: c.title, kind: c.kind, agent: c.agent)
            let broadcast = isBroadcast(c)
            let soon = due.map { $0.timeIntervalSince(now) < 3 * 86400 } ?? false
            let who = PlanSignals.name(c.from)
            out.tasks.append(.init(id: "capture-\(c.id)", title: c.kind == .test ? "Prepare for \(c.title)" : c.title, kind: kind, minutes: minutes,
                                   deadline: due, priority: broadcast ? 3 : soon ? 1 : 2, splittable: minutes > 60,
                                   reason: broadcast ? "Reminder to the group in \(PlanSignals.source(c))" : "\(who) on \(PlanSignals.source(c)): \"\(c.quote.prefix(90))\"",
                                   source: "capture", due: due.map { d in last.map { d <= $0 } ?? true } ?? false))
        }

        for key in order {
            guard let asks = groups[key], let first = asks.first else { continue }
            let who = PlanSignals.name(first.from)
            // Due three days after the first ask; never earlier than the end of today.
            let firstDue = cal.date(byAdding: .day, value: 3, to: cal.startOfDay(for: first.at))!
            let endOfToday = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
            let due = max(firstDue, endOfToday)
            let sizes = asks.map { size(title: $0.title, kind: $0.kind, agent: $0.agent) }
            let kind = sizes.contains { $0.0 == .work } ? BlockKind.work : sizes.contains { $0.0 == .study } ? .study : .todo
            // One sitting: the biggest ask, plus a little for each of the others, at most two hours.
            let minutes = min(120, (sizes.map(\.1).max() ?? 30) + 15 * (asks.count - 1))
            let what = asks.map { strip($0.title, who: first.from) }
            let title = asks.count == 1 ? first.title : "\(who): \(what.joined(separator: "; "))"
            let ids = asks.map(\.id).joined(separator: "+")
            out.tasks.append(.init(id: asks.count == 1 ? "capture-\(first.id)" : "capture-\(ids)", title: title, kind: kind, minutes: minutes,
                                   deadline: due, priority: due.timeIntervalSince(now) < 2 * 86400 ? 1 : 2, splittable: minutes > 60,
                                   reason: asks.count == 1 ? "\(who) on \(PlanSignals.source(first)): \"\(first.quote.prefix(90))\""
                                                           : "\(asks.count) asks from \(who) on \(PlanSignals.source(first)) since \(Day.dayLabel(first.at))",
                                   source: "capture", due: last.map { due <= $0 } ?? true))
        }
        return out
    }

    /// "Check the comments on the PR (Kehinde Ojewale)" → "check the comments on the PR".
    static func strip(_ title: String, who: String) -> String {
        var t = title.replacingOccurrences(of: " (\(who))", with: "")
        if let r = t.range(of: #"\s*\([^)]*\)\s*$"#, options: .regularExpression) { t.removeSubrange(r) }
        guard let f = t.first else { return t }
        return f.lowercased() + t.dropFirst()
    }

    /// A capture as a to-do the reconciler can check against what got done since it came in.
    static func asTodo(_ t: RangePlanner.Task) -> PlannerTodo? {
        PlannerTodo(json: ["id": t.id, "title": t.title, "type": "to-do", "status": "open"])
    }

    /// The stale asks as one question for the proposal.
    static func staleWarning(_ stale: [PlanCapture.Item]) -> RangePlanner.Warning? {
        guard !stale.isEmpty else { return nil }
        let byWho = Dictionary(grouping: stale) { PlanSignals.name($0.from) }
        let parts = byWho.keys.sorted().map { who -> String in
            let n = byWho[who]!.count
            return "\(n) from \(who)"
        }
        let oldest = stale.map(\.at).min()!
        return .init(id: "stale-asks", level: .check, title: "Still open? \(stale.count) ask\(stale.count == 1 ? "" : "s") from the chats",
                     detail: "\(parts.joined(separator: ", ")) since \(Day.dayLabel(oldest)): " + stale.prefix(4).map { "\"\($0.title)\"" }.joined(separator: ", ")
                        + ". I've stopped planning them because they're over \(staleDays) days old and most get done in the chat.",
                     fixes: [.init(label: "They're done", ask: "The asks from the chats older than \(staleDays) days are done: dismiss them"),
                             .init(label: "Add them to Things", ask: "Add the open asks from the chats to Things 4 so they're planned")])
    }
}
