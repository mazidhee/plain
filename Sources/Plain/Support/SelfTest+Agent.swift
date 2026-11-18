import Foundation

/// The agent's pure parts: reading tool calls, times, habits, carry-over, drift, news and Teams emails.
extension SelfTest {
    static func agentParts() {
        let day = Day.date("2031-11-18")!
        check(WrenTools.time("15:30", on: day) == Day.at(day, 15, 30), "time: 24-hour")
        check(WrenTools.time("3:30pm", on: day) == Day.at(day, 15, 30) && WrenTools.time("3 pm", on: day) == Day.at(day, 15, 0), "time: am/pm")
        check(WrenTools.time("12am", on: day) == Day.at(day, 0, 0) && WrenTools.time("nonsense", on: day) == nil, "time: midnight, and nonsense refused")
        let a = Args(raw: ["n": NSNumber(value: 25), "s": " hi ", "b": "yes", "l": "a, b"])
        check(a.int("n") == 25 && a.s("s") == "hi" && a.bool("b", default: false) && a.list("l") == ["a", "b"], "tool args read forgivingly")
        let answer = #"{"reply":"","actions":[{"tool":"get_day","args":{"day":"tomorrow"}},{"name":"list_todos","input":{}}]}"#
        let acts = Planner.actions(in: Data(answer.utf8))
        check(acts.map(\.tool) == ["get_day", "list_todos"] && acts[0].args["day"] as? String == "tomorrow", "tool calls read from an answer", "\(acts.map(\.tool))")
        check(Planner.actions(in: Data(#"{"reply":"Done."}"#.utf8)).isEmpty, "no actions means a final answer")
        check(WrenTools.named("move_event")?.effect == .write && WrenTools.named("get_day")?.effect == .read, "tools say whether they change things")
        check(Set(WrenTools.all.map(\.name)).count == WrenTools.all.count, "tool names are unique")
        check(MCPBridge.tools.contains { $0.name == "move_event" } && Set(MCPBridge.tools.map(\.name)).count == MCPBridge.tools.count, "bots get Wren's tools over MCP, once each")
        let schema = WrenTools.named("set_alarm")!.schema
        check((schema["required"] as? [String]) == ["time"], "tool schema marks optional arguments", "\(schema["required"] ?? "")")

        let habits = Goals.parseHabits("Push-ups|10|morning; Run|30|evening|2,4,6 ; Meditate")
        check(habits.map(\.title) == ["Push-ups", "Run", "Meditate"] && habits[1].days == [2, 4, 6] && habits[1].when == .evening && habits[2].minutes == 20,
              "habits parsed into routines", "\(habits.map { "\($0.title) \($0.minutes) \($0.when) \($0.days)" })")

        func at(_ s: String) -> Date { Day.at(day, s)! }
        var plan = DayPlan(day: "2031-11-18")
        var w = PlanBlock(kind: .work, title: "Work", start: at("09:00"), end: at("10:00"), busy: true, state: .kept)
        w.items = [BlockItem(thingsID: "a", title: "Done one", minutes: 30, done: true), BlockItem(thingsID: "b", title: "Open one", minutes: 30)]
        var never = PlanBlock(kind: .focus, title: "Never started", start: at("11:00"), end: at("11:30"), thingsID: "c", busy: true, state: .kept)
        never.started = false
        let meal = PlanBlock(kind: .meal, title: "Lunch", start: at("12:00"), end: at("12:30"), busy: false, state: .kept)
        let later = PlanBlock(kind: .focus, title: "Later", start: at("18:00"), end: at("19:00"), thingsID: "d", busy: true, state: .kept)
        plan.blocks = [w, never, meal, later]
        let carry = Briefs.unfinished(plan, now: at("13:00"))
        check(carry.map(\.title) == ["Open one", "Never started"], "carry-over: open to-dos and blocks that never happened, not meals or later blocks", "\(carry.map(\.title))")

        check(DriftGuard.distraction(url: "https://www.youtube.com/watch?v=1", title: "Best fails") == "youtube.com", "drift: YouTube during work")
        check(DriftGuard.distraction(url: "https://m.youtube.com/watch?v=1", title: "Distributed systems lecture 4") == nil, "drift: a lecture is fine")
        check(DriftGuard.distraction(url: "https://docs.swift.org", title: "") == nil && DriftGuard.distraction(url: "https://notyoutube.com.evil.io") == nil, "drift: other sites are fine")

        let rss = #"<rss><channel><title>Feed</title><item><title>Headline one</title><description><![CDATA[Short summary]]></description><link>https://bbc.co.uk/1</link></item><item><title>Two</title></item></channel></rss>"#
        let items = News.parse(Data(rss.utf8))
        check(items.map(\.title) == ["Headline one", "Two"] && items[0].summary == "Short summary" && items[0].link == "https://bbc.co.uk/1", "news: RSS items read", "\(items.map(\.title))")

        let teams = "Elizabeth Rotimi sent a message\nCan you send the PRD by Friday?\nReply in Teams\nhttps://teams.microsoft.com/l/x\nUnsubscribe"
        check(Channels.teamsText(teams) == "Elizabeth Rotimi sent a message Can you send the PRD by Friday?", "Teams emails: the message without the boilerplate", Channels.teamsText(teams))
        check(ClaudeSessions.projectName("/Users/x/.caveman-code/worktrees/plain/rebuild-1") == "plain" && ClaudeSessions.projectName("/Users/x/code/recon") == "recon", "Claude Code: project names")
        check(Channels.coreDate("0") == Date(timeIntervalSinceReferenceDate: 0), "WhatsApp dates count from 2001")

        var rec = DayRecord(day: "2031-11-18")
        rec.firstActive = at("08:00"); rec.lastActive = at("23:10"); rec.activeMinutes = 600
        rec.apps = [.init(name: "Xcode", minutes: 200)]; rec.done = ["Ship it"]; rec.slipped = ["Read"]
        check(rec.line.contains("08:00–23:10") && rec.line.contains("done: Ship it") && rec.line.contains("slipped: Read"), "journal: one line a day for Wren", rec.line)
        Outbound.dryRun = true
        check(!Outbound.allow("Mail", to: "x@example.invalid", "test"), "no-send switch stops outgoing messages")
        Outbound.dryRun = false
    }
}
