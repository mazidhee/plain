import Foundation

extension SelfTest {
    /// Plain's own Claude Code turns never reach the owner's brief, journal or work evidence, and a title that
    /// is a JSON payload or a compaction notice falls back to the first real prompt or is dropped.
    static func claudeSessionChecks() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("plain-claude-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root); unsetenv("PLAIN_CLAUDE_PROJECTS") }
        func session(_ dir: String, _ id: String, cwd: String, lines: [[String: Any]]) {
            let d = root.appendingPathComponent(dir, isDirectory: true)
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
            let ts = ISO8601DateFormatter().string(from: Date())
            let body = lines.map { l -> String in
                var o = l; o["cwd"] = cwd; o["timestamp"] = ts
                return String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data(), as: UTF8.self)
            }.joined(separator: "\n")
            try? body.write(to: d.appendingPathComponent("\(id).jsonl"), atomically: true, encoding: .utf8)
        }
        func user(_ t: String) -> [String: Any] { ["type": "user", "message": ["role": "user", "content": [["type": "text", "text": t]]]] }
        let json = "{\"timeZone\":\"Africa/Lagos\",\"standingInstruction\":\"Tell me as soon as\"}"
        let compacted = "The conversation history before this point was compacted into a summary."
        // Plain's own agent turns, by folder name and by cwd.
        session("-private-var-folders-T-nod-claude-code-501", "own1", cwd: "/private/var/folders/xx/T/nod-claude-code-501", lines: [user(json)])
        session("-Users-me-Library-Application-Support-nod-agent", "own2", cwd: "/Users/me/Library/Application Support/nod/agent", lines: [user("Plan my day")])
        session("-elsewhere", "own3", cwd: "/var/folders/T/nod-claude-code-777", lines: [user("hello")])
        // The owner's: one whose AI title is a JSON payload, one titled by a compaction notice, one with only noise.
        session("-Users-me-Documents-code-rank", "mine1", cwd: "/Users/me/Documents/code/rank",
                lines: [user("Fix the gender filter on the dashboard"), ["type": "ai-title", "aiTitle": json], user(compacted)])
        session("-Users-me-Documents-code-tide", "mine2", cwd: "/Users/me/Documents/code/tide",
                lines: [user("Ship the study streak"), ["type": "custom-title", "customTitle": compacted], ["type": "last-prompt", "lastPrompt": json]])
        session("-Users-me-Documents-code-junk", "mine3", cwd: "/Users/me/Documents/code/junk", lines: [user(json), user(compacted)])
        setenv("PLAIN_CLAUDE_PROJECTS", root.path, 1)

        let list = ClaudeSessions.recent(since: Date().addingTimeInterval(-3600), limit: 20)
        let ids = Set(list.map(\.id))
        check(!ids.contains("own1") && !ids.contains("own2") && !ids.contains("own3"), "claude sessions: Plain's own runs are left out", "\(ids.sorted())")
        let rank = list.first { $0.id == "mine1" }
        check(rank?.title == "Fix the gender filter on the dashboard", "claude sessions: a JSON title falls back to the first real prompt", rank?.title ?? "missing")
        check(rank.map { !ClaudeSessions.isNoise($0.lastPrompt) } ?? false, "claude sessions: a compaction notice is never the last prompt", rank?.lastPrompt ?? "")
        let tide = list.first { $0.id == "mine2" }
        check(tide?.title == "Ship the study streak" && tide?.lastPrompt == "Ship the study streak", "claude sessions: a compaction title and JSON last-prompt are ignored", "\(tide?.title ?? "missing") / \(tide?.lastPrompt ?? "")")
        check(!ids.contains("mine3"), "claude sessions: a session with nothing but noise is dropped")
        check(!list.contains { ClaudeSessions.isNoise($0.title) || $0.title.hasPrefix("{") }, "claude sessions: no title is JSON or a compaction notice")
        let evidence = WorkEvidence.claude(Date().addingTimeInterval(-3600))
        check(!evidence.contains { $0.text.contains("nod-claude-code") || $0.text.contains("standingInstruction") || $0.text.contains("compacted") },
              "claude sessions: work evidence carries no own runs or noise", evidence.map(\.text).joined(separator: " | "))
        let summary = ClaudeSessions.summary(list)
        check(!summary.contains("standingInstruction") && !summary.contains("nod-claude-code"), "claude sessions: the claude_sessions tool sees none of it", summary)
        check(ClaudeSessions.isPlainOwn(folder: "/private/var/folders/dt/T/nod-claude-code-501") && !ClaudeSessions.isPlainOwn(folder: "/Users/me/Documents/code/nod"),
              "claude sessions: the nod repo itself is the owner's work, Plain's run folder is not")
    }
}
