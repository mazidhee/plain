import Foundation
import SQLite3

/// How the user texts, worked out on this Mac from their own sent iMessages and WhatsApp messages,
/// so Plain's assistant can text back the same way. Only counts leave this file: lengths, casing,
/// punctuation, emoji and slang shares. The messages themselves are never written anywhere.
/// Saved to harness/texting-style.json and refreshed at most once a day.
enum TextingStyle {
    struct Profile: Codable, Equatable {
        var updatedAt: Date
        var samples: Int
        var medianChars: Int
        var medianWords: Int
        var lowercaseStart: Double
        var endsWithPeriod: Double
        var exclamation: Double
        var question: Double
        var emojiShare: Double
        var topEmoji: [String]
        var slang: [String]
        var laugh: String?
        var bursts: Double
        var summary: String
    }

    static var file: URL { PlainPaths.directory.appendingPathComponent("harness/texting-style.json") }

    /// Words people text that say something about their register. Only these ever reach the profile.
    static let lexicon: Set<String> = [
        "lol", "lmao", "lmfao", "rofl", "haha", "hahaha", "hehe", "ngl", "tbh", "idk", "rn", "omg", "bro", "bruh", "fr",
        "ong", "gonna", "wanna", "gotta", "ya", "u", "ur", "k", "kk", "ok", "okay", "yh", "yeah", "yea", "yep", "yup", "nah",
        "nope", "abeg", "sha", "oya", "wahala", "omo", "dey", "na", "pls", "plz", "thx", "ty", "np", "btw", "imo", "smh",
        "tho", "cuz", "bc", "wyd", "hbu", "wbu", "ttyl", "brb", "sus", "lit", "dope", "bet", "aight", "ight", "mate", "cheers",
    ]

    static func refreshIfStale(force: Bool = false) {
        if !force, let saved = load(), Date().timeIntervalSince(saved.updatedAt) < 86_400 { return }
        DispatchQueue.global(qos: .utility).async {
            let since = Date().addingTimeInterval(-60 * 86_400)
            var sent = iMessageMine(since: since)
            sent += (Channels.whatsappMine(since: since, limit: 400) ?? []).map { ($0.text, $0.at) }
            guard let p = profile(sent) else { return }
            save(p)
        }
    }

    static func load() -> Profile? {
        guard let d = try? Data(contentsOf: file) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(Profile.self, from: d)
    }

    static func save(_ p: Profile) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        guard let d = try? enc.encode(p) else { return }
        try? d.write(to: file, options: .atomic)
    }

    /// The user's own iMessages, newest first, read-only, skipping Plain's own replies.
    static func iMessageMine(since: Date, limit: Int = 400) -> [(String, Date)] {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Messages/chat.db")
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return [] }
        defer { sqlite3_close(db) }
        let sql = """
        SELECT text, attributedBody, date FROM message
        WHERE is_from_me = 1 AND item_type = 0 AND associated_message_type = 0 AND date > ?
        ORDER BY date DESC LIMIT \(limit)
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(since.timeIntervalSinceReferenceDate * 1e9))
        var out: [(String, Date)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var text = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            if text.isEmpty, let blob = sqlite3_column_blob(stmt, 1) {
                text = IMessageBridge.text(fromAttributedBody: Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 1)))) ?? ""
            }
            let raw = sqlite3_column_int64(stmt, 2)
            let date = Date(timeIntervalSinceReferenceDate: raw > 1_000_000_000_000 ? Double(raw) / 1e9 : Double(raw))
            out.append((text, date))
        }
        return out
    }

    static func isEmoji(_ c: Character) -> Bool {
        c.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000) }
    }

    /// Counts only. Returns nil with too few messages to say anything.
    static func profile(_ sent: [(String, Date)], now: Date = Date()) -> Profile? {
        let own = sent
            .map { ($0.0.trimmingCharacters(in: .whitespacesAndNewlines), $0.1) }
            .filter { !$0.0.isEmpty && !$0.0.hasPrefix("Plain:") && !$0.0.hasPrefix("Wren:") && !$0.0.contains("http") }
        guard own.count >= 20 else { return nil }
        let texts = own.map(\.0)
        let n = Double(texts.count)
        func share(_ f: (String) -> Bool) -> Double { (Double(texts.filter(f).count) / n * 100).rounded() / 100 }
        func median(_ xs: [Int]) -> Int { let s = xs.sorted(); return s[s.count / 2] }
        let chars = median(texts.map(\.count))
        let words = median(texts.map { $0.split(whereSeparator: \.isWhitespace).count })
        let lower = share { t in t.first(where: \.isLetter).map { $0.isLowercase } ?? false }
        let period = share { $0.hasSuffix(".") && !$0.hasSuffix("..") }
        let bang = share { $0.contains("!") }
        let ask = share { $0.contains("?") }
        let emoji = share { $0.contains(where: isEmoji) }
        var emojiCount: [String: Int] = [:]
        var slangCount: [String: Int] = [:]
        for t in texts {
            for c in t where isEmoji(c) { emojiCount[String(c), default: 0] += 1 }
            let tokens = t.lowercased().split { !$0.isLetter }.map(String.init)
            for w in Set(tokens) {
                let base = w.replacingOccurrences(of: "(.)\\1{2,}$", with: "$1", options: .regularExpression)
                if lexicon.contains(w) { slangCount[w, default: 0] += 1 }
                else if base != w, lexicon.contains(base) || ["lmao", "haha", "lol"].contains(where: { base.hasPrefix($0) }) { slangCount[w.hasPrefix("lmao") ? "lmaooo" : w.hasPrefix("haha") ? "hahaha" : base, default: 0] += 1 }
            }
        }
        let topEmoji = emojiCount.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.prefix(5).map(\.key)
        let slang = slangCount.filter { Double($0.value) >= max(2, n * 0.02) }.sorted { $0.value > $1.value }.prefix(8).map(\.key)
        let laughs = ["lmao", "lmaooo", "lol", "haha", "hahaha", "lmfao"].compactMap { k in slangCount[k].map { (k, $0) } }
        let laugh = laughs.max { $0.1 < $1.1 }.map(\.0) ?? (emojiCount["😂", default: 0] + emojiCount["🤣", default: 0] >= 3 ? "😂" : nil)
        let ordered = own.map(\.1).sorted()
        let quick = zip(ordered, ordered.dropFirst()).filter { $1.timeIntervalSince($0) < 45 }.count
        let bursts = (Double(quick) / max(1, n - 1) * 100).rounded() / 100

        var notes: [String] = []
        notes.append(chars <= 25 ? "very short texts (about \(words) words)" : chars <= 60 ? "short texts (about \(words) words)" : "fairly full texts (about \(words) words)")
        if lower >= 0.6 { notes.append("mostly lowercase") } else if lower <= 0.2 { notes.append("capitalises the first word") }
        if period <= 0.15 { notes.append("rarely ends with a full stop") } else if period >= 0.5 { notes.append("ends sentences with full stops") }
        if bang >= 0.2 { notes.append("uses ! a fair bit") }
        notes.append(emoji >= 0.3 ? "emoji often\(topEmoji.isEmpty ? "" : " (\(topEmoji.prefix(3).joined(separator: " ")))")" : emoji >= 0.08 ? "emoji now and then\(topEmoji.isEmpty ? "" : " (\(topEmoji.prefix(3).joined(separator: " ")))")" : "almost no emoji")
        if let laugh { notes.append("laughs with \(laugh)") }
        if !slang.isEmpty { notes.append("says \(slang.prefix(5).joined(separator: ", "))") }
        if bursts >= 0.3 { notes.append("often sends a few texts in a row instead of one long one") }

        return Profile(updatedAt: now, samples: texts.count, medianChars: chars, medianWords: words, lowercaseStart: lower,
                       endsWithPeriod: period, exclamation: bang, question: ask, emojiShare: emoji, topEmoji: Array(topEmoji),
                       slang: Array(slang), laugh: laugh, bursts: bursts, summary: notes.joined(separator: "; "))
    }
}
