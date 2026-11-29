import Foundation

/// Signs the user has already worked on something, so Wren doesn't plan or nag a task that's done:
/// Claude Code sessions, git commits, terminal commands, pages visited (a Metabase dashboard, a doc) and
/// files changed, over the last days. Read-only and local; everything is gathered once every few
/// minutes and matched by the task's distinctive words.
enum WorkEvidence {
    struct Hit: Equatable {
        var when: Date
        var source: String      // "Claude Code", "git", "Terminal", "Safari", "Zen", "Ardia", "Files"
        var text: String
    }

    private static var cache: (made: Date, days: Int, items: [Hit])?
    private static let lock = NSLock()

    /// What looks like work on `task` in the last `days` days, newest first.
    static func find(_ task: String, days: Int = 7, now: Date = Date()) -> [Hit] {
        let words = keywords(task)
        guard !words.isEmpty else { return [] }
        let need = min(2, words.count)
        var seen = Set<String>()
        return corpus(days: days, now: now).filter { h in
            let t = h.text.lowercased()
            // A long word also matches on its first five letters, so "dashbaords" finds "dashboard".
            return words.filter { t.contains($0) || ($0.count >= 6 && t.contains($0.prefix(5))) }.count >= need
        }
        .sorted { $0.when > $1.when }
        .filter { seen.insert($0.source + "|" + ClaudeSessions.clean($0.text, 80)).inserted }
    }

    /// The words that tell a task apart ("engagement", "dashboard", "metabase"), not "the", "work", "do".
    static func keywords(_ task: String) -> [String] {
        let stop: Set<String> = ["the", "and", "for", "with", "from", "into", "this", "that", "work", "task", "todo", "make", "create", "build",
                                 "finish", "start", "check", "send", "write", "update", "review", "prep", "about", "some", "team", "need"]
        let w = task.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 4 && !stop.contains($0) }
        var seen = Set<String>()
        return w.filter { seen.insert($0).inserted }
    }

    /// One line per task for Wren: what was found, when and where.
    static func summary(_ task: String, now: Date = Date()) -> String? {
        let hits = find(task, now: now)
        guard !hits.isEmpty else { return nil }
        let bySource = Dictionary(grouping: hits, by: \.source)
        let parts = bySource.keys.sorted().map { src -> String in
            let h = bySource[src]!
            let latest = h[0]
            return "\(src) ×\(h.count), latest \(Day.dayLabel(latest.when)) \(Day.hhmm(latest.when)): \"\(ClaudeSessions.clean(latest.text, 90))\""
        }
        return parts.joined(separator: "; ")
    }

    // MARK: Gathering

    static func corpus(days: Int, now: Date = Date()) -> [Hit] {
        lock.lock(); defer { lock.unlock() }
        if let c = cache, c.days >= days, now.timeIntervalSince(c.made) < 600 { return c.items.filter { $0.when >= now.addingTimeInterval(-Double(days) * 86400) } }
        let since = now.addingTimeInterval(-Double(days) * 86400)
        var items: [Hit] = []
        items += claude(since)
        items += git(since)
        items += shell(since)
        items += browsers(since)
        items += files(since)
        cache = (now, days, items)
        return items
    }

    static func claude(_ since: Date) -> [Hit] {
        ClaudeSessions.recent(since: since, limit: 80).map {
            Hit(when: $0.updated, source: "Claude Code", text: "\($0.title) — \($0.project): \($0.lastPrompt) \($0.lastReply.prefix(300))")
        }
    }

    /// Commits in the code folders (repos two levels down).
    static func git(_ since: Date) -> [Hit] {
        let fm = FileManager.default
        let roots = ["Documents/code", "code", "Developer", "Projects"].map { (NSHomeDirectory() as NSString).appendingPathComponent($0) }
        var repos: [String] = []
        for r in roots where fm.fileExists(atPath: r) {
            for a in (try? fm.contentsOfDirectory(atPath: r)) ?? [] {
                let p = (r as NSString).appendingPathComponent(a)
                if fm.fileExists(atPath: p + "/.git") { repos.append(p) }
            }
        }
        var out: [Hit] = []
        for repo in repos.prefix(40) {
            let text = run("/usr/bin/git", ["-C", repo, "log", "--all", "--since=\(Int(since.timeIntervalSince1970))", "--pretty=%ct\t%s", "-n", "60"])
            for line in text.split(separator: "\n") {
                let p = line.split(separator: "\t", maxSplits: 1)
                guard p.count == 2, let t = Double(p[0]) else { continue }
                out.append(Hit(when: Date(timeIntervalSince1970: t), source: "git", text: "\((repo as NSString).lastPathComponent): \(p[1])"))
            }
        }
        return out
    }

    /// zsh's history, when it keeps times (": 1732000000:0;command").
    static func shell(_ since: Date) -> [Hit] {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent(".zsh_history")
        guard let data = FileManager.default.contents(atPath: path) else { return [] }
        let text = String(decoding: data.suffix(400_000), as: UTF8.self)
        var out: [Hit] = []
        for line in text.split(separator: "\n") where line.hasPrefix(": ") {
            let body = line.dropFirst(2)
            guard let colon = body.firstIndex(of: ":"), let t = Double(body[..<colon]), let semi = body.firstIndex(of: ";") else { continue }
            let when = Date(timeIntervalSince1970: t)
            if when >= since { out.append(Hit(when: when, source: "Terminal", text: String(body[body.index(after: semi)...].prefix(200)))) }
        }
        return out
    }

    /// Page titles and addresses from Safari and any Chromium or Firefox-family browser.
    static func browsers(_ since: Date) -> [Hit] {
        var out: [Hit] = []
        let home = NSHomeDirectory() as NSString
        // Safari: seconds since 2001.
        let safari = home.appendingPathComponent("Library/Safari/History.db")
        let s2001 = since.timeIntervalSinceReferenceDate
        for r in query(safari, "SELECT v.visit_time, IFNULL(v.title,''), i.url FROM history_visits v JOIN history_items i ON i.id = v.history_item WHERE v.visit_time > ? ORDER BY v.visit_time DESC LIMIT 3000", ["\(s2001)"]) where r.count == 3 {
            out.append(Hit(when: Date(timeIntervalSinceReferenceDate: Double(r[0]) ?? 0), source: "Safari", text: "\(r[1]) \(r[2])"))
        }
        let fm = FileManager.default
        let support = home.appendingPathComponent("Library/Application Support")
        let e = fm.enumerator(at: URL(fileURLWithPath: support), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var chromium: [(String, String)] = [], firefox: [(String, String)] = []
        while let u = e?.nextObject() as? URL {
            if e!.level > 5 { e?.skipDescendants(); continue }
            let name = u.lastPathComponent
            let app = u.path.dropFirst(support.count + 1).split(separator: "/").first.map(String.init) ?? "Browser"
            if name == "History", fm.fileExists(atPath: u.deletingLastPathComponent().appendingPathComponent("Preferences").path) { chromium.append((u.path, app)) }
            if name == "places.sqlite" { firefox.append((u.path, app)) }
            if ["Caches", "Code Cache", "GPUCache", "IndexedDB", "Service Worker", "Extensions", "WebStorage", "Containers"].contains(name) { e?.skipDescendants() }
        }
        // Chromium: microseconds since 1601.
        let c1601 = Int64((since.timeIntervalSince1970 + 11_644_473_600) * 1_000_000)
        for (path, app) in chromium.prefix(8) {
            for r in query(path, "SELECT v.visit_time, IFNULL(u.title,''), u.url FROM visits v JOIN urls u ON u.id = v.url WHERE v.visit_time > ? ORDER BY v.visit_time DESC LIMIT 3000", ["\(c1601)"]) where r.count == 3 {
                let t = (Double(r[0]) ?? 0) / 1_000_000 - 11_644_473_600
                out.append(Hit(when: Date(timeIntervalSince1970: t), source: label(app), text: "\(r[1]) \(r[2])"))
            }
        }
        // Firefox and Zen: microseconds since 1970.
        let f1970 = Int64(since.timeIntervalSince1970 * 1_000_000)
        for (path, app) in firefox.prefix(4) {
            for r in query(path, "SELECT v.visit_date, IFNULL(p.title,''), p.url FROM moz_historyvisits v JOIN moz_places p ON p.id = v.place_id WHERE v.visit_date > ? ORDER BY v.visit_date DESC LIMIT 3000", ["\(f1970)"]) where r.count == 3 {
                out.append(Hit(when: Date(timeIntervalSince1970: (Double(r[0]) ?? 0) / 1_000_000), source: label(app), text: "\(r[1]) \(r[2])"))
            }
        }
        // The same page loaded many times reads as one visit an hour.
        var seen = Set<String>()
        return out.filter { seen.insert("\($0.source)|\($0.text)|\(Int($0.when.timeIntervalSince1970 / 3600))").inserted }
    }

    private static func label(_ app: String) -> String {
        let a = app.lowercased()
        if a.contains("ardia") { return "Ardia" }
        if a.contains("zen") { return "Zen" }
        if a.contains("chrome") { return "Chrome" }
        if a.contains("brave") { return "Brave" }
        if a.contains("arc") { return "Arc" }
        return app
    }

    /// Files changed in Documents, Desktop and Downloads.
    static func files(_ since: Date) -> [Hit] {
        let fm = FileManager.default
        var out: [Hit] = []
        for dir in ["Documents", "Desktop", "Downloads"] {
            let root = URL(fileURLWithPath: (NSHomeDirectory() as NSString).appendingPathComponent(dir))
            let e = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            var n = 0
            while let u = e?.nextObject() as? URL, n < 20_000 {
                n += 1
                if e!.level > 4 || ["node_modules", ".build", "build", "dist", "DerivedData", ".git", "Pods", "venv", ".venv"].contains(u.lastPathComponent) { e?.skipDescendants(); continue }
                guard let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey]), v.isDirectory != true,
                      let m = v.contentModificationDate, m >= since else { continue }
                out.append(Hit(when: m, source: "Files", text: u.path.replacingOccurrences(of: NSHomeDirectory() + "/", with: "")))
            }
        }
        return out
    }

    // MARK: Helpers

    /// Reads a browser's database from a copy, since the browser keeps it locked.
    private static func query(_ path: String, _ sql: String, _ args: [String]) -> [[String]] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return [] }
        let tmp = fm.temporaryDirectory.appendingPathComponent("plain-hist-\(UUID().uuidString).db")
        defer { for s in ["", "-wal", "-shm"] { try? fm.removeItem(atPath: tmp.path + s) } }
        guard (try? fm.copyItem(atPath: path, toPath: tmp.path)) != nil else { return [] }
        for s in ["-wal", "-shm"] where fm.fileExists(atPath: path + s) { try? fm.copyItem(atPath: path + s, toPath: tmp.path + s) }
        return AppleMail.query(tmp.path, sql, args)
    }

    private static func run(_ bin: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
