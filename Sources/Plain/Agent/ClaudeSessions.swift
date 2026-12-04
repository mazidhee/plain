import Foundation

/// The user's Claude Code sessions, read from Claude Code's own transcripts in ~/.claude/projects:
/// which project, what it's called, the last thing asked, the last thing said, and whether it's
/// still working. Read-only, and forgiving of a format Claude Code may change.
enum ClaudeSessions {
    struct Session: Equatable, Identifiable {
        var id: String
        var title: String
        var project: String
        var folder: String
        var branch: String?
        var lastPrompt: String
        var lastReply: String
        var updated: Date
        var started: Date?
        var turns: Int

        /// Written to in the last few minutes: an agent is likely still running.
        func isWorking(now: Date = Date()) -> Bool { now.timeIntervalSince(updated) < 3 * 60 }

        var line: String {
            var s = "\(title) — \(project)"
            if let b = branch, !b.isEmpty, b != "HEAD" { s += " (\(b))" }
            return s
        }
    }

    static var root: URL {
        if let p = ProcessInfo.processInfo.environment["PLAIN_CLAUDE_PROJECTS"], !p.isEmpty { return URL(fileURLWithPath: p) }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/projects")
    }

    /// Plain's own agent turns run through Claude Code (the app's `nod-claude-code-*` working folder, or
    /// anything under its data folder): they are Plain talking to itself, never the owner's work.
    static func isPlainOwn(folder: String) -> Bool {
        let last = (folder as NSString).lastPathComponent
        return last.hasPrefix("nod-claude-code") || folder.contains("/Library/Application Support/nod")
            || folder.contains("/Plain Bots") || folder.hasSuffix("Application Support/Plain") || folder.contains("/private/tmp/")
    }

    /// The same test on a ~/.claude/projects folder name, where every "/" became "-".
    static func isPlainOwn(projectDir: String) -> Bool {
        projectDir.contains("nod-claude-code") || projectDir.contains("-Library-Application-Support-nod")
    }

    /// Text that isn't something a person asked or a name for the work: a raw JSON payload Plain handed
    /// Claude Code, or Claude Code's own notice that it compacted the conversation.
    static func isNoise(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        if t.hasPrefix("{") || t.hasPrefix("[{") || t.hasPrefix("[\"") { return true }
        let low = t.lowercased()
        return low.hasPrefix("the conversation history before this point was compacted")
            || low.hasPrefix("this session is being continued from a previous conversation")
            || low.contains("conversation history before this point was compacted")
    }

    /// Sessions touched since `since`, newest first. Plain's own helper and agent runs are left out.
    static func recent(since: Date, limit: Int = 20) -> [Session] {
        let fm = FileManager.default
        guard let projects = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var files: [(URL, Date)] = []
        for p in projects where !isPlainOwn(projectDir: p.lastPathComponent) {
            guard let items = try? fm.contentsOfDirectory(at: p, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for f in items where f.pathExtension == "jsonl" {
                let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if m >= since { files.append((f, m)) }
            }
        }
        return files.sorted { $0.1 > $1.1 }.prefix(limit * 2).compactMap { read($0.0, modified: $0.1) }
            .filter { !isPlainOwn(folder: $0.folder) }
            .prefix(limit).map { $0 }
    }

    /// One transcript: its head for when it started and the first ask, its tail for everything recent.
    static func read(_ url: URL, modified: Date) -> Session? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: 0)
        let head = (try? h.read(upToCount: 96 * 1024)) ?? Data()
        let tailStart = size > 384 * 1024 ? size - 384 * 1024 : 0
        try? h.seek(toOffset: tailStart)
        let tail = (try? h.readToEnd()) ?? Data()

        var s = Session(id: url.deletingPathExtension().lastPathComponent, title: "", project: "", folder: "", branch: nil,
                        lastPrompt: "", lastReply: "", updated: modified, started: nil, turns: 0)
        var firstPrompt = "", custom = "", ai = ""
        func lines(_ d: Data) -> [[String: Any]] {
            String(decoding: d, as: UTF8.self).split(separator: "\n").compactMap {
                (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
            }
        }
        for o in lines(head) {
            if s.started == nil, let t = o["timestamp"] as? String { s.started = iso(t) }
            if firstPrompt.isEmpty, o["type"] as? String == "user", let t = userText(o) { firstPrompt = t }
            if s.folder.isEmpty, let c = o["cwd"] as? String { s.folder = c }
        }
        for o in lines(tail) {
            switch o["type"] as? String {
            case "custom-title": if let t = o["customTitle"] as? String, !isNoise(t) { custom = t }
            case "ai-title": if let t = o["aiTitle"] as? String, !isNoise(t) { ai = t }
            case "last-prompt": if let t = o["lastPrompt"] as? String, !isNoise(t) { s.lastPrompt = t }
            case "user":
                if let t = userText(o) { s.lastPrompt = t; s.turns += 1 }
            case "assistant":
                if let text = assistantText(o) { s.lastReply = text }
            default: break
            }
            if let c = o["cwd"] as? String { s.folder = c }
            if let b = o["gitBranch"] as? String, !b.isEmpty { s.branch = b }
            if let t = o["timestamp"] as? String, let d = iso(t) { s.updated = max(s.updated, d) }
        }
        if s.folder.isEmpty || isPlainOwn(folder: s.folder) { return nil }
        // A name the user gave beats the one Claude Code made up.
        s.title = custom.isEmpty ? ai : custom
        if s.title.isEmpty { s.title = String((firstPrompt.isEmpty ? s.lastPrompt : firstPrompt).prefix(60)) }
        if s.title.isEmpty { return nil }
        s.project = projectName(s.folder)
        s.lastPrompt = clean(s.lastPrompt, 220)
        s.lastReply = clean(s.lastReply, 320)
        return s
    }

    /// "~/Documents/code/rank-monitoring" → "rank-monitoring"; worktrees name their repo.
    static func projectName(_ folder: String) -> String {
        let parts = folder.split(separator: "/").map(String.init)
        if parts.contains("chiefs") { return "Chief" }
        if let i = parts.firstIndex(of: "worktrees"), i + 1 < parts.count { return parts[i + 1] }
        return parts.last ?? folder
    }

    private static func userText(_ o: [String: Any]) -> String? {
        guard o["isSidechain"] as? Bool != true, let m = o["message"] as? [String: Any] else { return nil }
        if let s = m["content"] as? String { return meaningful(s) }
        if let parts = m["content"] as? [[String: Any]] {
            // Tool results come back as user turns; only typed text counts.
            let texts = parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
            return meaningful(texts.joined(separator: " "))
        }
        return nil
    }

    private static func meaningful(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.hasPrefix("<"), !t.hasPrefix("Caveat:"), !t.hasPrefix("[Request interrupted"), !isNoise(t) else { return nil }
        return t
    }

    private static func assistantText(_ o: [String: Any]) -> String? {
        guard o["isSidechain"] as? Bool != true, let m = o["message"] as? [String: Any], let parts = m["content"] as? [[String: Any]] else { return nil }
        let t = parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: " ")
        return t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : t
    }

    static func clean(_ s: String, _ n: Int) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
        return one.count > n ? String(one.prefix(n - 1)) + "…" : one
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    static func iso(_ s: String) -> Date? { isoFormatter.date(from: s) ?? ISO8601DateFormatter().date(from: s) }

    /// For Wren: what's running and what was last worked on.
    static func summary(_ list: [Session], now: Date = Date()) -> String {
        guard !list.isEmpty else { return "No Claude Code sessions in that time." }
        return list.map { s in
            let when = s.isWorking(now: now) ? "working now" : "last active \(Day.dayLabel(s.updated)) \(Day.time.string(from: s.updated))"
            return "- \(s.line), \(when). Last asked: \"\(clean(s.lastPrompt, 140))\"" + (s.lastReply.isEmpty ? "" : ". Last said: \"\(clean(s.lastReply, 160))\"")
        }.joined(separator: "\n")
    }
}
