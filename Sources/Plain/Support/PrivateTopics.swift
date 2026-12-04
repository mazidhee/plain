import Foundation

/// Topics the owner keeps private (by default their BofA onboarding): mail, chats, files and notes that
/// mention one stay out of everything Plain does on its own (briefs, triage, nudges, the nightly dream,
/// specialist agents) and are never sent to Claude, unless the owner asks about it directly in chat, or
/// the work is an agent's the topic allows (Career for BofA): that agent's own chat and work see it.
/// The list is private-topics.json beside Plain's other files, {"topics": [{"topic", "allow": [agent
/// names]}]}, shared with the app's Settings › Privacy & data; a bare string is a topic whose allowed
/// agents are the defaults (Career for the three pre-filled ones, none for others). A missing or
/// unreadable file means the defaults; an explicit [] means none. Memory never keeps any of them.
enum PrivateTopics {
    static let defaults = ["BofA", "Bank of America", "@bofa.com"]
    static let defaultAgents = ["Career"]
    static let marker = "[Left out: a private topic]"

    struct Entry: Equatable { var topic: String; var allow: [String] }

    /// True only while running a call the owner asked directly about a private topic.
    @TaskLocal static var allowed = false
    /// The agent whose work this is (the app's `_agent`): the topics it's allowed are let through.
    @TaskLocal static var agent: String?

    /// Overrides the file (self-tests): bare topics, with the default agents.
    nonisolated(unsafe) static var override: [String]?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: (stamp: Date?, read: Date, entries: [Entry], patterns: [NSRegularExpression?])?

    static var url: URL { PlainPaths.file("private-topics.json") }

    static var topics: [String] { current().entries.map(\.topic) }
    static var entries: [Entry] { current().entries }

    private static func current() -> (entries: [Entry], patterns: [NSRegularExpression?]) {
        if let o = override { let e = o.compactMap { entry($0) }; return (e, e.map { pattern($0.topic) }) }
        lock.lock(); defer { lock.unlock() }
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let c = cache, c.stamp == stamp, Date().timeIntervalSince(c.read) < 30 { return (c.entries, c.patterns) }
        let list = load()
        let made = (stamp: stamp, read: Date(), entries: list, patterns: list.map { pattern($0.topic) })
        cache = made
        return (made.entries, made.patterns)
    }

    /// One saved item: a bare topic, or {topic, allow}.
    static func entry(_ value: Any) -> Entry? {
        func isDefault(_ t: String) -> Bool { defaults.contains { $0.lowercased() == t.lowercased() } }
        if let s = value as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : Entry(topic: t, allow: isDefault(t) ? defaultAgents : [])
        }
        guard let d = value as? [String: Any], let raw = d["topic"] as? String else { return nil }
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let allow = (d["allow"] as? [Any]).map { $0.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        return Entry(topic: t, allow: allow ?? (isDefault(t) ? defaultAgents : []))
    }

    private static func load() -> [Entry] {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["topics"] as? [Any] else { return defaults.compactMap { entry($0) } }
        return list.compactMap { entry($0) }
    }

    /// Whether an agent is one a topic allows: the same name, or the allowed name as a whole word in it
    /// ("Career" allows "Career coach"), in any case.
    static func agentAllowed(_ allow: [String], _ agent: String?) -> Bool {
        guard let name = agent?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty else { return false }
        return allow.contains { a in
            let want = a.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !want.isEmpty else { return false }
            if want == name { return true }
            let source = "(?<![\\p{L}\\p{N}])" + want.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+") + "(?![\\p{L}\\p{N}])"
            return name.range(of: source, options: .regularExpression) != nil
        }
    }

    /// Every topic's pattern (what memory never keeps).
    private static var allPatterns: [NSRegularExpression] { current().patterns.compactMap { $0 } }
    /// The patterns still left out for the current work: all of them, less those its agent may see.
    private static var hiddenPatterns: [NSRegularExpression] {
        let c = current()
        guard let a = agent else { return c.patterns.compactMap { $0 } }
        return zip(c.entries, c.patterns).compactMap { agentAllowed($0.allow, a) ? nil : $1 }
    }

    /// Letters, digits and spaces match whole words ("BofA" not "bofang"); anything else is a substring.
    static func pattern(_ topic: String) -> NSRegularExpression? {
        let t = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let wordy = t.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == " " }
        let source: String
        if wordy {
            source = "\\b" + t.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+") + "\\b"
        } else {
            source = NSRegularExpression.escapedPattern(for: t)
        }
        return try? NSRegularExpression(pattern: source, options: [.caseInsensitive])
    }

    /// Names any private topic (for memory and other stores, whoever is asking).
    static func matches(_ text: String) -> Bool { matches(text, allPatterns) }

    /// Names a topic the current work isn't allowed to see.
    static func hides(_ text: String) -> Bool { matches(text, hiddenPatterns) }

    private static func matches(_ text: String, _ patterns: [NSRegularExpression]) -> Bool {
        guard !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return patterns.contains { $0.firstMatch(in: text, range: range) != nil }
    }

    /// True when an item may be used: the owner asked directly, or none of its parts name a topic this
    /// work may not see.
    static func keep(_ parts: String?...) -> Bool {
        allowed || !parts.contains { $0.map(hides) ?? false }
    }

    /// Text with private topics left out, unless allowed (an allowed agent keeps its topics). A
    /// blank-line-separated block that reads as one item (a message or email of up to 12 lines) goes
    /// whole when any line names a topic; in longer blocks (lists, one item a line) only the lines that
    /// name one go.
    static func redact(_ text: String) -> String { allowed ? text : redactLines(text, hiddenPatterns) }

    /// Always redacts every topic (memory and other stores keep nothing private, even when the owner
    /// asked). JSON stays JSON: list items that name a topic are dropped and other strings that do are
    /// replaced.
    static func redactLines(_ text: String) -> String { redactLines(text, allPatterns) }

    private static func redactLines(_ text: String, _ patterns: [NSRegularExpression]) -> String {
        guard matches(text, patterns) else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
           let obj = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed]),
           let data = try? JSONSerialization.data(withJSONObject: redactJSON(obj, patterns), options: [.fragmentsAllowed, .withoutEscapingSlashes]),
           let out = String(data: data, encoding: .utf8) { return out }
        return redactText(text, patterns)
    }

    static func redactJSON(_ value: Any) -> Any { redactJSON(value, allPatterns) }

    private static func redactJSON(_ value: Any, _ patterns: [NSRegularExpression]) -> Any {
        switch value {
        case let s as String: return matches(s, patterns) ? marker : s
        case let a as [Any]:
            return a.filter { item in
                guard item is [String: Any] || item is String,
                      let d = try? JSONSerialization.data(withJSONObject: item, options: [.fragmentsAllowed]),
                      let t = String(data: d, encoding: .utf8) else { return true }
                return !matches(t, patterns)
            }.map { redactJSON($0, patterns) }
        case let d as [String: Any]: return d.mapValues { redactJSON($0, patterns) }
        default: return value
        }
    }

    private static func redactText(_ text: String, _ patterns: [NSRegularExpression]) -> String {
        let blocks = text.components(separatedBy: "\n\n")
        return blocks.map { block -> String in
            guard matches(block, patterns) else { return block }
            let lines = block.components(separatedBy: "\n")
            let hasList = lines.filter { let l = $0.trimmingCharacters(in: .whitespaces); return l.hasPrefix("- ") || l.hasPrefix("• ") || l.hasPrefix("* ") || l.first.map { $0.isNumber } == true }.count >= 2
            if lines.count <= 12 && !hasList { return marker }
            var out: [String] = []
            for l in lines {
                let r = matches(l, patterns) ? (l.prefix { $0 == " " || $0 == "-" || $0 == "•" || $0 == "*" }) + marker : l
                if out.last != r || r != marker { out.append(String(r)) }
            }
            return out.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    /// Lines for a store: the ones naming a private topic are dropped.
    static func clean(_ lines: [String]) -> [String] { lines.filter { !matches($0) } }
}
