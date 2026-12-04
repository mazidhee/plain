import Foundation

extension SelfTest {
    /// Private topics: the matching rules, redaction (text and JSON), the file and its defaults, the allow
    /// flag a harness call carries, the memory sinks that never keep one, and the prompt Claude would get.
    static func privateChecks() {
        let saved = PrivateTopics.override
        defer { PrivateTopics.override = saved }
        let M = PrivateTopics.marker

        // The file: missing means the defaults, [] means none, a list is used as given.
        PrivateTopics.override = nil
        let fm = FileManager.default
        try? fm.removeItem(at: PrivateTopics.url)
        check(PrivateTopics.topics == PrivateTopics.defaults, "private: no file means BofA, Bank of America, @bofa.com", "\(PrivateTopics.topics)")
        try? Data(#"{"topics":[]}"#.utf8).write(to: PrivateTopics.url)
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: PrivateTopics.url.path)
        check(PrivateTopics.topics.isEmpty && !PrivateTopics.matches("BofA onboarding"), "private: an explicit empty list means none")
        try? Data(#"{"topics":["Acme Corp"," "]}"#.utf8).write(to: PrivateTopics.url)
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: PrivateTopics.url.path)
        check(PrivateTopics.topics == ["Acme Corp"], "private: the file's list, blanks dropped", "\(PrivateTopics.topics)")
        try? Data(#"{"topics":[{"topic":"BofA","allow":["TIS"]},"Bank of America",{"topic":"Acme"},"Zeta"]}"#.utf8).write(to: PrivateTopics.url)
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(15)], ofItemAtPath: PrivateTopics.url.path)
        check(PrivateTopics.entries == [.init(topic: "BofA", allow: ["TIS"]), .init(topic: "Bank of America", allow: ["Career"]), .init(topic: "Acme", allow: []), .init(topic: "Zeta", allow: [])],
              "private: {topic, allow} entries; a bare pre-filled topic keeps Career, others allow no one", "\(PrivateTopics.entries)")
        try? fm.removeItem(at: PrivateTopics.url)
        check(PrivateTopics.entries == PrivateTopics.defaults.map { .init(topic: $0, allow: ["Career"]) }, "private: no file means the BofA topics with Career allowed", "\(PrivateTopics.entries)")

        PrivateTopics.override = PrivateTopics.defaults
        // Matching: whole words for words, substrings for addresses.
        check(PrivateTopics.matches("Your bofa onboarding starts Monday"), "private: BofA matches any case")
        check(PrivateTopics.matches("BofA's checklist") && PrivateTopics.matches("(BofA)"), "private: BofA next to punctuation")
        check(!PrivateTopics.matches("bofang tea") && !PrivateTopics.matches("xbofa"), "private: not inside another word")
        check(PrivateTopics.matches("Welcome to Bank  of\nAmerica"), "private: a phrase across spaces and lines")
        check(PrivateTopics.matches("from recruiter@bofa.com") && PrivateTopics.matches("ME@BOFA.COM"), "private: an address as a substring")
        check(!PrivateTopics.matches("Team sync at 10") && !PrivateTopics.matches(""), "private: other text passes")

        // Redaction: a short message block goes whole; in a list only the lines that name a topic go.
        let mail = "From: Kenny\nSubject: Lunch\nSee you at 1\n\nFrom: Dr Abiola\nSubject: BofA onboarding\nBring your ID and the forms on Monday."
        let r = PrivateTopics.redactLines(mail)
        check(r.contains("See you at 1") && r.contains(M) && !r.contains("ID and the forms") && !r.contains("Abiola"), "private: an email block goes whole", r)
        let list = "Mail waiting:\n- Kenny: lunch\n- Dr Abiola: BofA onboarding forms\n- Mum: call me"
        let l = PrivateTopics.redactLines(list)
        check(l.contains("- Kenny: lunch") && l.contains("- Mum: call me") && !l.contains("Abiola") && l.contains("- " + M), "private: in a list only that line goes", l)
        check(PrivateTopics.redactLines("Nothing private here.\n\nAt all.") == "Nothing private here.\n\nAt all.", "private: clean text is unchanged")
        let json = #"{"items":[{"from":"Kenny","subject":"Lunch"},{"from":"x@bofa.com","subject":"Start date"}],"note":"BofA call at 3","n":2}"#
        let j = PrivateTopics.redactLines(json)
        let parsed = (try? JSONSerialization.jsonObject(with: Data(j.utf8))) as? [String: Any]
        check(parsed != nil && ((parsed?["items"] as? [Any])?.count == 1) && (parsed?["note"] as? String) == M && (parsed?["n"] as? Int) == 2,
              "private: JSON stays JSON, the private item dropped", j)

        // keep(): allowed lets it through; otherwise any part naming a topic keeps it out.
        check(!PrivateTopics.keep("Dr Abiola", "BofA onboarding") && PrivateTopics.keep("Kenny", nil, "Lunch"), "private: keep filters items")
        check(PrivateTopics.$allowed.withValue(true) { PrivateTopics.keep("BofA") && PrivateTopics.redact(mail) == mail }, "private: the owner's direct question lets it through")
        check(PrivateTopics.redact(mail) != mail, "private: background reads are redacted by default")

        // The prompt Claude would get, outside and inside a direct question.
        let prompt = "Brief for today.\n\nMail:\n- Kenny: lunch\n- recruiter@bofa.com: offer letter"
        check(!ClaudeCLI.outgoing(prompt).contains("offer letter") && ClaudeCLI.outgoing(prompt).contains("Kenny"), "private: a background prompt leaves the topic out")
        check(PrivateTopics.$allowed.withValue(true) { ClaudeCLI.outgoing(prompt) } == prompt, "private: a direct question's prompt is whole")

        // Per-topic agents: Career (by name, any case, or as a word in its name) sees BofA in its own
        // work; TIS and Plain's own background work don't. Memory keeps none, even for Career.
        check(PrivateTopics.$agent.withValue("Career") { PrivateTopics.redact(mail) == mail && PrivateTopics.keep("Dr Abiola", "BofA onboarding") }, "private: Career sees BofA")
        check(PrivateTopics.$agent.withValue("career coach") { PrivateTopics.redact(mail) == mail }, "private: an agent named with Career in it sees it")
        check(PrivateTopics.$agent.withValue("TIS") { PrivateTopics.redact(mail) != mail && !PrivateTopics.keep("BofA") && PrivateTopics.hides("BofA") }, "private: TIS doesn't see BofA")
        check(PrivateTopics.$agent.withValue("Careers fair") { PrivateTopics.redact(mail) != mail }, "private: a name that only contains the word doesn't count")
        check(PrivateTopics.$agent.withValue(nil) { PrivateTopics.redact(mail) != mail }, "private: background work doesn't see BofA")
        check(PrivateTopics.$agent.withValue("Career") { ClaudeCLI.outgoing(prompt) } == prompt, "private: Career's prompt to Claude is whole")
        check(PrivateTopics.$agent.withValue("TIS") { !ClaudeCLI.outgoing(prompt).contains("offer letter") }, "private: TIS's prompt to Claude leaves it out")
        check(PrivateTopics.$agent.withValue("Career") { PrivateTopics.redactLines(mail) != mail && PrivateTopics.matches("BofA") && PrivateTopics.clean(["BofA x", "y"]) == ["y"] },
              "private: stores redact every topic, even in Career's work")
        let careerMemory = WrenMemory(url: fm.temporaryDirectory.appendingPathComponent("plain-private-career-\(UUID().uuidString).md"))
        defer { try? fm.removeItem(at: careerMemory.url) }
        PrivateTopics.$agent.withValue("Career") { careerMemory.learn(["Prefers mornings", "BofA onboarding starts 8 Dec"]) }
        check(careerMemory.lines == ["Prefers mornings"], "private: memory keeps nothing private from Career's work", "\(careerMemory.lines)")

        // A harness call: only `_private: "allow"` opens it, and the key isn't passed on.
        func harnessStyle(_ args: [String: Any]) -> (Bool, [String: Any]) {
            var a = args
            let open = a.removeValue(forKey: "_private") as? String == "allow"
            return PrivateTopics.$allowed.withValue(open) { (PrivateTopics.allowed, a) }
        }
        let (open1, rest) = harnessStyle(["_private": "allow", "query": "BofA"])
        let (open2, _) = harnessStyle(["_private": "yes", "query": "BofA"])
        let (open3, _) = harnessStyle(["query": "BofA"])
        check(open1 && rest["_private"] == nil && !open2 && !open3, "private: only _private=allow opens a tool call")
        func agentStyle(_ args: [String: Any]) -> (String?, [String: Any]) {
            var a = args
            let agent = a.removeValue(forKey: "_agent") as? String
            return PrivateTopics.$agent.withValue(agent) { (PrivateTopics.agent, a) }
        }
        let (career, careerArgs) = agentStyle(["_agent": "Career", "query": "BofA"])
        check(career == "Career" && careerArgs["_agent"] == nil && agentStyle(["query": "x"]).0 == nil, "private: _agent names the agent and isn't passed on")

        // Memory never keeps it, even when the owner asked.
        let dir = fm.temporaryDirectory.appendingPathComponent("plain-private-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let memory = WrenMemory(url: dir.appendingPathComponent("wren-memory.md"))
        PrivateTopics.$allowed.withValue(true) {
            memory.learn(["Studies after 23:00", "Onboarding at BofA starts 8 Dec"])
            memory.lines = memory.lines + ["Bank of America start date is 8 Dec"]
        }
        check(memory.lines == ["Studies after 23:00"] && memory.sources["Onboarding at BofA starts 8 Dec"] == nil, "private: memory keeps no private line", "\(memory.lines)")
        check(PrivateTopics.clean(["a", "BofA b", "c"]) == ["a", "c"], "private: clean drops private lines")
    }

    /// Local-only for the app window: the rule list, what it lets through, privacy.json and the block log.
    static func localOnlyChecks() {
        let json = LocalOnly.ruleListJSON()
        let rules = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]]
        check(rules?.first.map { ($0["action"] as? [String: String])?["type"] == "block" } == true && (rules?.count ?? 0) > 3, "local-only: rules start by blocking everything", json)
        check(rules?.allSatisfy { (($0["trigger"] as? [String: Any])?["url-filter"] as? String).flatMap { try? NSRegularExpression(pattern: $0) } != nil } == true, "local-only: every filter is a valid pattern")
        for u in ["http://127.0.0.1:5173/", "http://127.0.0.1:5173/api/x?y=1", "http://localhost:3000/a.png", "ws://127.0.0.1:5173/socket", "http://[::1]:8080/", "data:image/png;base64,AA", "blob:http://127.0.0.1:5173/abc", "about:blank"] {
            check(!LocalOnly.blocks(u, rules: json), "local-only: \(u) loads")
        }
        for u in ["https://tile.openstreetmap.org/1/2/3.png", "https://us.i.posthog.com/e/", "https://127.0.0.1.evil.com/x", "http://localhost.evil.io/", "wss://ws.example.com/", "https://fonts.gstatic.com/x.woff2", "file:///etc/hosts"] {
            check(LocalOnly.blocks(u, rules: json), "local-only: \(u) is blocked")
        }
        check(LocalOnly.isLocal(URL(string: "http://127.0.0.1:5173/")!) && !LocalOnly.isLocal(URL(string: "https://example.com")!) && LocalOnly.isLocal(URL(string: "about:blank")!), "local-only: navigations to this Mac only")
        let fm = FileManager.default
        try? fm.removeItem(at: PlainPaths.file("privacy.json"))
        check(LocalOnly.on, "local-only: on when privacy.json is missing")
        try? Data(#"{"localOnly":false}"#.utf8).write(to: PlainPaths.file("privacy.json"))
        check(!LocalOnly.on, "local-only: privacy.json turns it off")
        try? fm.removeItem(at: PlainPaths.file("privacy.json"))
        let log = fm.temporaryDirectory.appendingPathComponent("plain-egress-\(UUID().uuidString).jsonl")
        defer { try? fm.removeItem(at: log) }
        let t = Date()
        let a = LocalOnly.logBlocked(host: "Tile.OpenStreetMap.org", now: t, file: log)
        let b = LocalOnly.logBlocked(host: "tile.openstreetmap.org", now: t.addingTimeInterval(30), file: log)
        let c = LocalOnly.logBlocked(host: "tile.openstreetmap.org", now: t.addingTimeInterval(61), file: log)
        let d = LocalOnly.logBlocked(host: "localhost", now: t, file: log)
        let lines = ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n")
        let first = lines.first.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String] }
        check(a && !b && c && !d && lines.count == 2, "local-only: a host is logged at most once a minute, never this Mac", "\(lines)")
        check(first?["host"] == "tile.openstreetmap.org" && first?["via"] == "app window" && first?["at"].flatMap { ISO8601DateFormatter().date(from: $0) } != nil, "local-only: a log line is time, host and app window", "\(first ?? [:])")
    }
}
