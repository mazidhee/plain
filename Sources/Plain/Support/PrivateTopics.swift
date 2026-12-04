import Foundation

/// Topics the owner keeps private (by default their BofA onboarding): mail, chats, files and notes that
/// mention one stay out of everything Plain does on its own (briefs, triage, nudges, the nightly dream,
/// specialist agents) and are never sent to Claude, unless the owner asks about it directly in chat.
/// The list is private-topics.json beside Plain's other files, {"topics": [...]}, shared with the app's
/// Settings › Privacy & data. A missing or unreadable file means the defaults; an explicit [] means none.
enum PrivateTopics {
    static let defaults = ["BofA", "Bank of America", "@bofa.com"]
    static let marker = "[Left out: a private topic]"

    /// True only while running a call the owner asked directly about a private topic.
    @TaskLocal static var allowed = false

    /// Overrides the file (self-tests).
    nonisolated(unsafe) static var override: [String]?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: (stamp: Date?, read: Date, topics: [String], patterns: [NSRegularExpression])?

    static var url: URL { PlainPaths.file("private-topics.json") }

    static var topics: [String] { current().topics }

    private static func current() -> (topics: [String], patterns: [NSRegularExpression]) {
        if let o = override { return (o, o.compactMap(pattern)) }
        lock.lock(); defer { lock.unlock() }
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let c = cache, c.stamp == stamp, Date().timeIntervalSince(c.read) < 30 { return (c.topics, c.patterns) }
        let list = load()
        let made = (stamp: stamp, read: Date(), topics: list, patterns: list.compactMap(pattern))
        cache = made
        return (made.topics, made.patterns)
    }

    private static func load() -> [String] {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["topics"] as? [String] else { return defaults }
        return list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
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

    static func matches(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return current().patterns.contains { $0.firstMatch(in: text, range: range) != nil }
    }

    /// True when an item may be used: the owner asked directly, or none of its parts name a private topic.
    static func keep(_ parts: String?...) -> Bool {
        allowed || !parts.contains { $0.map(matches) ?? false }
    }

    /// Text with private topics left out, unless allowed. A blank-line-separated block that reads as one
    /// item (a message or email of up to 12 lines) goes whole when any line names a topic; in longer
    /// blocks (lists, one item a line) only the lines that name one go.
    static func redact(_ text: String) -> String { allowed ? text : redactLines(text) }

    /// Always redacts (memory and other stores keep nothing private, even when the owner asked).
    /// JSON stays JSON: list items that name a topic are dropped and other strings that do are replaced.
    static func redactLines(_ text: String) -> String {
        guard matches(text) else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
           let obj = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed]),
           let data = try? JSONSerialization.data(withJSONObject: redactJSON(obj), options: [.fragmentsAllowed, .withoutEscapingSlashes]),
           let out = String(data: data, encoding: .utf8) { return out }
        return redactText(text)
    }

    static func redactJSON(_ value: Any) -> Any {
        switch value {
        case let s as String: return matches(s) ? marker : s
        case let a as [Any]:
            return a.filter { item in
                guard item is [String: Any] || item is String,
                      let d = try? JSONSerialization.data(withJSONObject: item, options: [.fragmentsAllowed]),
                      let t = String(data: d, encoding: .utf8) else { return true }
                return !matches(t)
            }.map(redactJSON)
        case let d as [String: Any]: return d.mapValues(redactJSON)
        default: return value
        }
    }

    private static func redactText(_ text: String) -> String {
        let blocks = text.components(separatedBy: "\n\n")
        return blocks.map { block -> String in
            guard matches(block) else { return block }
            let lines = block.components(separatedBy: "\n")
            let hasList = lines.filter { let l = $0.trimmingCharacters(in: .whitespaces); return l.hasPrefix("- ") || l.hasPrefix("• ") || l.hasPrefix("* ") || l.first.map { $0.isNumber } == true }.count >= 2
            if lines.count <= 12 && !hasList { return marker }
            var out: [String] = []
            for l in lines {
                let r = matches(l) ? (l.prefix { $0 == " " || $0 == "-" || $0 == "•" || $0 == "*" }) + marker : l
                if out.last != r || r != marker { out.append(String(r)) }
            }
            return out.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    /// Lines for a store: the ones naming a private topic are dropped.
    static func clean(_ lines: [String]) -> [String] { lines.filter { !matches($0) } }
}
