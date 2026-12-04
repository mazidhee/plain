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
        try? fm.removeItem(at: PrivateTopics.url)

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
}
