import Foundation

/// Wren's memory of the Mac, one record a day: when you were on it, what was in front, what you focused
/// on, what got ticked off and what slipped, the Claude Code sessions, and where you left off. Kept as
/// plain JSON in Plain's folder (journal/), read back so Wren carries context from day to day.
struct DayRecord: Codable, Equatable {
    struct AppTime: Codable, Equatable { var name: String; var minutes: Int }
    struct SessionNote: Codable, Equatable { var title: String; var project: String; var lastPrompt: String; var lastReply: String; var updated: Date }

    var day: String
    var firstActive: Date?
    var lastActive: Date?
    var activeMinutes = 0
    var apps: [AppTime] = []
    /// What was in front in the last half hour before you stopped.
    var leftOff: [String] = []
    var focusMinutes = 0
    var focus: [String] = []
    var done: [String] = []
    var slipped: [String] = []
    var claude: [SessionNote] = []
    /// The evening note, once written.
    var note: String?
    /// To-dos carried to the next day.
    var carried: [String] = []

    /// One line for Wren's context.
    var line: String {
        var bits: [String] = []
        if let a = firstActive, let b = lastActive { bits.append("on the Mac \(Day.hhmm(a))–\(Day.hhmm(b)) (\(Day.duration(activeMinutes)))") }
        if !apps.isEmpty { bits.append("mostly " + apps.prefix(3).map { "\($0.name) \(Day.duration($0.minutes))" }.joined(separator: ", ")) }
        if focusMinutes > 0 { bits.append("focused \(Day.duration(focusMinutes))") }
        if !done.isEmpty { bits.append("done: " + done.prefix(5).joined(separator: "; ")) }
        if !slipped.isEmpty { bits.append("slipped: " + slipped.prefix(4).joined(separator: "; ")) }
        if !claude.isEmpty { bits.append("Claude Code: " + claude.prefix(3).map { "\($0.title) (\($0.project))" }.joined(separator: "; ")) }
        if !carried.isEmpty { bits.append("carried over: " + carried.joined(separator: "; ")) }
        return "\(day): " + (bits.isEmpty ? "no record" : bits.joined(separator: " · "))
    }
}

enum MacJournal {
    static var folder: URL {
        let d = PlainPaths.directory.appendingPathComponent("journal", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func url(_ day: String) -> URL { folder.appendingPathComponent("\(day).json") }
    static func load(_ day: String) -> DayRecord? { JSONFiles.load(DayRecord.self, from: url(day)) }
    static func save(_ r: DayRecord) { JSONFiles.save(r, to: url(r.day)) }

    /// Builds the record for a day from what Plain already keeps (app time, focus sessions, the plan) and
    /// Claude Code's transcripts. Keeps the evening note and carry-over already written.
    static func build(day date: Date, segments: [AppUsage.Segment], sessions: [CompletedSession], plan: DayPlan?,
                      claude: [ClaudeSessions.Session], now: Date = Date()) -> DayRecord {
        let cal = Calendar.current
        // A Mac day runs 4am to 4am, so a late night belongs to the day it started on.
        let start = cal.startOfDay(for: date).addingTimeInterval(4 * 3600), end = min(now, start.addingTimeInterval(24 * 3600))
        var r = load(Day.key(date)) ?? DayRecord(day: Day.key(date))
        let segs = segments.compactMap { s -> AppUsage.Segment? in
            let a = max(s.start, start), b = min(s.end, end)
            guard b > a else { return nil }
            var x = s; x.start = a; x.end = b; return x
        }.sorted { $0.start < $1.start }
        r.firstActive = segs.first?.start
        r.lastActive = segs.last?.end
        r.activeMinutes = Int(segs.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 60)
        var byApp: [String: TimeInterval] = [:]
        for s in segs where s.name != "loginwindow" { byApp[s.name, default: 0] += s.end.timeIntervalSince(s.start) }
        r.apps = byApp.sorted { $0.value > $1.value }.prefix(8).map { DayRecord.AppTime(name: $0.key, minutes: Int($0.value / 60)) }.filter { $0.minutes >= 3 }
        if let last = r.lastActive {
            var seen: [String] = []
            for s in segs.reversed() where s.end > last.addingTimeInterval(-30 * 60) && s.name != "loginwindow" && !seen.contains(s.name) { seen.append(s.name) }
            r.leftOff = Array(seen.prefix(4))
        }
        let mine = sessions.filter { $0.start >= start && $0.start < end && !$0.canceled }
        r.focusMinutes = mine.reduce(0) { $0 + $1.minutes }
        r.focus = mine.map { "\($0.label) \(Day.duration($0.minutes))" }
        if let plan {
            let blocks = plan.blocks.filter { !$0.isFixed && $0.kind != .rest }
            r.done = TickSync.unique(blocks.flatMap { b -> [String] in
                let items = (b.items ?? []).filter { $0.done == true }.map(\.title)
                return items.isEmpty ? (b.isDone ? [b.title] : []) : items
            })
            r.slipped = TickSync.unique(blocks.filter { $0.end <= now && !$0.isDone && !$0.started && !$0.skipped && !$0.kind.isLife }.map(\.title))
        }
        r.claude = claude.filter { $0.updated >= start && $0.updated < end.addingTimeInterval(3600) }.prefix(8).map {
            DayRecord.SessionNote(title: $0.title, project: $0.project, lastPrompt: $0.lastPrompt, lastReply: $0.lastReply, updated: $0.updated)
        }
        return r
    }

    /// The last `days` records before `before`, newest first.
    static func recent(_ days: Int, before: Date = Date()) -> [DayRecord] {
        (1...max(1, days)).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: before).flatMap { load(Day.key($0)) } }
    }

    /// What Wren reads about the last week, one line a day.
    static func context(days: Int = 7, before: Date = Date()) -> String {
        let r = recent(days, before: before)
        return r.isEmpty ? "" : "The last \(r.count) day\(r.count == 1 ? "" : "s") on the Mac:\n" + r.map { "- \($0.line)" }.joined(separator: "\n")
    }
}
