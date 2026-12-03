import Foundation

/// A bot: a named agent with its own job, memory, chat and routines. Each one runs as a Claude Code
/// session on the user's own plan, with real tools (the web, files, the shell, AppleScript) behind
/// Plain's approval gate, and Plain's own tools (the day, mail, Things, texting the user) over MCP.
struct Bot: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    /// A short label under the name: "Research", "Inbox", "Ops".
    var label = ""
    /// What it's for, in the user's words. Grows as the user tells it more.
    var job = ""
    var color: UInt32 = 0xF2C46D
    var symbol = "sparkle"
    var tools = Tools()
    /// An independent check on each action before it runs: safe ones go ahead, risky ones ask.
    var autoReview = true
    var rules: [Rule] = []
    var notify = true
    var sessionID: String?
    /// A faster model for bots that answer out loud; nil uses the planner's.
    var model: String?
    var created = Date()

    struct Tools: Codable, Equatable {
        var web = true
        var files = true
        var shell = true
        /// Plain's day, mail and to-dos.
        var plain = true
        /// Looking at the screen and using apps by clicking and typing, after the user's OK each task.
        var screen = true
        /// Areas allowed to look but not change things: "plain", "files", "shell", "screen".
        var readOnly: [String] = []

        enum Level: String, CaseIterable { case off, read, act
            var title: String { self == .off ? "Off" : self == .read ? "Read" : "Read and act" }
        }

        func level(_ area: String) -> Level {
            let on: Bool
            switch area {
            case "web": on = web
            case "files": on = files
            case "shell": on = shell
            case "plain": on = plain
            case "screen": on = screen
            default: on = false
            }
            return !on ? .off : readOnly.contains(area) ? .read : .act
        }

        mutating func set(_ area: String, _ l: Level) {
            let on = l != .off
            switch area {
            case "web": web = on
            case "files": files = on
            case "shell": shell = on
            case "plain": plain = on
            case "screen": screen = on
            default: break
            }
            readOnly.removeAll { $0 == area }
            if l == .read { readOnly.append(area) }
        }

        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            web = (try? c.decode(Bool.self, forKey: .web)) ?? true
            files = (try? c.decode(Bool.self, forKey: .files)) ?? true
            shell = (try? c.decode(Bool.self, forKey: .shell)) ?? true
            plain = (try? c.decode(Bool.self, forKey: .plain)) ?? true
            screen = (try? c.decode(Bool.self, forKey: .screen)) ?? true
            readOnly = (try? c.decode([String].self, forKey: .readOnly)) ?? []
        }
    }

    /// "Always allow" saves one of these; the user can also write them in Settings.
    struct Rule: Codable, Equatable, Identifiable {
        enum Effect: String, Codable { case allow, ask }
        var id = UUID().uuidString
        var text: String
        var effect: Effect
        /// For rules saved from a card: the tool and the start of the command it covers.
        var tool: String?
        var prefix: String?
    }

    static let colors: [UInt32] = [0xF2C46D, 0xE07A64, 0x8FBF7A, 0x6FA8DC, 0xB48EDB, 0xE3A6C8, 0x7FC8C2, 0xA8957F]
    static let symbols = ["sparkle", "magnifyingglass", "tray.full", "doc.text", "chart.bar", "bolt", "leaf", "graduationcap", "briefcase", "paintbrush"]
}

/// One thing in a bot's chat: words, a step it took, a question for the user, or how a run ended.
struct BotEvent: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case user, text, tool, approval, result, routine, handoff, error }
    var id = UUID().uuidString
    var kind: Kind
    var text: String
    var at = Date()
    /// For tools and approvals: the tool name and its input, shortened.
    var tool: String?
    var detail: String?
    /// For approvals: the request waiting on the user, and what happened.
    var request: String?
    var decision: String?
    var runID: String?
    /// For approvals: why it's asking.
    var reason: String?
    /// For screen steps: what the screen looked like after, for the live view and replay.
    var image: String?
    /// In a group chat: which bot this came from.
    var bot: String?
    /// An email the bot drafted, waiting for Send.
    var email: EmailDraft?
}

/// A routine: an instruction the bot runs on a schedule, each run a fresh session.
struct BotRoutine: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var title: String
    var instruction: String
    var schedule: Schedule
    var paused = false
    var runs: [Run] = []
    var created = Date()
    /// The Plain server schedule that runs this ritual now (see EngineJobs); the engine leaves it alone.
    var movedTo: String?

    struct Run: Codable, Equatable, Identifiable {
        enum Status: String, Codable { case running, succeeded, failed }
        var id = UUID().uuidString
        var start = Date()
        var end: Date?
        var status: Status = .running
        var summary = ""
    }

    /// Daily at a time on some weekdays, or every N minutes.
    struct Schedule: Codable, Equatable {
        var time: String?           // "08:00"
        var weekdays: [Int] = []    // 1 Sunday … 7 Saturday; empty is every day
        var everyMinutes: Int?

        var text: String {
            if let m = everyMinutes { return m % 60 == 0 ? "Every \(m / 60 == 1 ? "hour" : "\(m / 60) hours")" : "Every \(m) minutes" }
            let days: String
            switch Set(weekdays) {
            case [], Set(1...7): days = "Every day"
            case Set(2...6): days = "Weekdays"
            case [1, 7]: days = "Weekends"
            default: days = weekdays.sorted().map { TimetableClass.dayNames[$0] }.joined(separator: ", ")
            }
            return "\(days) at \(time.flatMap { Day.at(Date(), $0) }.map { Day.time.string(from: $0) } ?? time ?? "?")"
        }

        /// "weekdays 08:00", "daily 21:00", "mon,wed 18:30", "every 2h", "every 30m".
        static func parse(_ s: String) -> Schedule? {
            let t = s.lowercased().trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("every") {
                let rest = t.dropFirst(5).trimmingCharacters(in: .whitespaces)
                let n = Int(rest.filter(\.isNumber)) ?? 1
                if rest.hasSuffix("h") || rest.contains("hour") { return Schedule(everyMinutes: max(1, n) * 60) }
                if rest.hasSuffix("m") || rest.contains("min") { return Schedule(everyMinutes: max(5, n)) }
            }
            guard let r = t.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) else { return nil }
            var time = String(t[r])
            if time.count == 4 { time = "0" + time }
            let names = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
            var days: [Int] = []
            if t.contains("weekday") { days = Array(2...6) }
            else if t.contains("weekend") { days = [1, 7] }
            else { for (k, v) in names where t.contains(k) { days.append(v) } }
            return Schedule(time: time, weekdays: days.sorted())
        }

        /// When it next runs, after the last run.
        func next(after now: Date = Date(), last: Date?) -> Date? {
            if let m = everyMinutes { return max(now, (last ?? now).addingTimeInterval(Double(max(5, m)) * 60)) }
            guard let time else { return nil }
            let cal = Calendar.current
            for d in 0..<8 {
                guard let day = cal.date(byAdding: .day, value: d, to: cal.startOfDay(for: now)), let at = Day.at(day, time) else { continue }
                let wd = cal.component(.weekday, from: day)
                guard weekdays.isEmpty || weekdays.contains(wd), at > now else { continue }
                if let last, cal.isDate(last, inSameDayAs: at), last >= at { continue }
                return at
            }
            return nil
        }

        /// "tomorrow 8:00 am", "Fri 5:30 pm", "in 40 min".
        static func when(_ d: Date, now: Date = Date()) -> String {
            let cal = Calendar.current
            if d.timeIntervalSince(now) < 3600 { return "in \(max(1, Int(d.timeIntervalSince(now) / 60))) min" }
            if cal.isDateInToday(d) { return "today \(Day.time.string(from: d))" }
            if cal.isDateInTomorrow(d) { return "tomorrow \(Day.time.string(from: d))" }
            let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE")
            return "\(f.string(from: d)) \(Day.time.string(from: d))"
        }

        /// Whether a run is due now, given the last one.
        func due(_ now: Date, last: Date?) -> Bool {
            if let m = everyMinutes { return now.timeIntervalSince(last ?? .distantPast) >= Double(max(5, m)) * 60 }
            guard let time, let at = Day.at(now, time) else { return false }
            let wd = Calendar.current.component(.weekday, from: now)
            guard weekdays.isEmpty || weekdays.contains(wd) else { return false }
            // Within 30 minutes after the time (so a sleeping Mac still runs it when it wakes), once a day.
            return now >= at && now.timeIntervalSince(at) < 30 * 60 && !(last.map { Calendar.current.isDate($0, inSameDayAs: now) && $0 >= at } ?? false)
        }
    }
}

/// Where bots live on disk: bots.json, and a folder per bot with its chat, memory and routines.
enum BotFiles {
    static var root: URL { PlainPaths.file("bots") }
    static func dir(_ id: String) -> URL {
        let d = root.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func memory(_ id: String) -> URL { dir(id).appendingPathComponent("memory.md") }
    static func thread(_ id: String) -> URL { dir(id).appendingPathComponent("thread.json") }
    static func routines(_ id: String) -> URL { dir(id).appendingPathComponent("routines.json") }

    /// The folder bots work in, which the user can open: their files and deliverables land here.
    static var workspace: URL {
        let d = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Plain Bots", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Skills every bot can use, one folder each with a SKILL.md, shared through the workspace.
    static var skills: URL {
        let d = workspace.appendingPathComponent(".claude/skills", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
}
