import Foundation

/// What a block on the day is, which decides its colour and whether Teams shows you busy.
enum BlockKind: String, Codable, CaseIterable {
    case work, `class`, study, todo, focus, rest, personal, meal, workout, routine

    var label: String {
        switch self {
        case .work: return "Work"
        case .class: return "Class"
        case .study: return "Tide"
        case .todo: return "To-do"
        case .focus: return "Focus"
        case .rest: return "Break"
        case .personal: return "Personal"
        case .meal: return "Meal"
        case .workout: return "Workout"
        case .routine: return "Routine"
        }
    }

    /// Busy in Teams unless it's a break, light admin, a meal or a routine.
    var busyByDefault: Bool { ![.rest, .todo, .meal, .routine].contains(self) }

    /// Blocks you do rather than work in: their reminders offer Done instead of a focus session.
    var isLife: Bool { self == .meal || self == .workout || self == .routine }
}

/// Where a block came from, or where it is written.
enum BlockSource: String, Codable {
    case outlook, google, mac, things, tide, wren
}

/// One block on a day's plan.
struct PlanBlock: Codable, Identifiable, Equatable, Hashable {
    enum State: String, Codable { case draft, kept, removed }

    var id = UUID().uuidString
    var kind: BlockKind
    var title: String
    var start: Date
    var end: Date
    var note: String?
    var source: BlockSource = .wren
    /// The calendar event this block is (or was written as).
    var eventID: String?
    var thingsID: String?
    var busy: Bool
    var state: State = .draft
    /// Sits beside a removed block it replaces.
    var replaces: String?
    /// A work or study block holding several to-dos, in the order to do them.
    var items: [BlockItem]?
    /// Reminder state while the block runs: last nudge, and whether the user started or skipped it.
    var nudgedAt: Date?
    var started = false
    var skipped = false
    /// Ticked off: the block's own to-do in Things, or a meal, workout or routine marked done.
    var done: Bool?

    var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
    /// Came from a calendar, rather than being suggested by Wren.
    var isFixed: Bool { source == .outlook || source == .google || source == .mac }
}

/// Something the user wants in their days that isn't a to-do: reading a novel, the gym.
struct Routine: Codable, Equatable, Identifiable, Hashable {
    enum When: String, Codable, CaseIterable { case morning, afternoon, evening, any }
    var id = UUID().uuidString
    var title: String
    var minutes: Int
    var when: When = .evening
    /// Calendar weekdays (1 Sunday … 7 Saturday); empty means every day.
    var days: [Int] = []

    func applies(to date: Date) -> Bool { days.isEmpty || days.contains(Calendar.current.component(.weekday, from: date)) }
}

/// A to-do placed inside a work or study block.
struct BlockItem: Codable, Equatable, Hashable, Identifiable {
    var thingsID: String
    var title: String
    var minutes: Int
    /// Ticked off from the menu bar or the reminder.
    var done: Bool?
    var id: String { thingsID }
}

extension PlanBlock {
    /// The first thing in the block not yet ticked off.
    var nextItem: BlockItem? { items?.first { $0.done != true } }
    /// Work you'd run a timer for, as opposed to a meeting, class or meal.
    var isFocusable: Bool { source == .wren && [.work, .focus, .study, .todo].contains(kind) }
}

/// A to-do as the planner sees it: from Things 4, with what matters for placing it.
struct PlannerTodo: Identifiable, Equatable, Hashable {
    var id: String
    var title: String
    var context: String?      // project or area
    var area: String?
    var deadline: Date?
    var startDate: Date?
    var priority: String?     // "high", "medium" …
    var tags: [String] = []
    var trackedMinutes = 0
    var notes = ""
    /// Optional explicit delegation owner from Things 4 ("me" | "plain" | "agent").
    var assignee: String? = nil

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String, let title = json["title"] as? String,
              (json["type"] as? String ?? "to-do") == "to-do", (json["status"] as? String ?? "open") == "open" else { return nil }
        self.id = id
        self.title = title
        area = (json["area"] as? [String: Any])?["title"] as? String
        context = (json["project"] as? [String: Any])?["title"] as? String ?? area
        deadline = (json["deadline"] as? String).flatMap(Day.date)
        startDate = (json["start-date"] as? String).flatMap(Day.date)
        priority = json["priority"] as? String
        tags = json["tags"] as? [String] ?? []
        trackedMinutes = json["tracked_minutes"] as? Int ?? 0
        notes = String((json["notes"] as? String ?? "").prefix(300))
        assignee = json["assignee"] as? String
    }

    init(id: String, title: String, context: String? = nil, area: String? = nil, deadline: Date? = nil, tags: [String] = [], assignee: String? = nil) {
        self.id = id; self.title = title; self.context = context; self.area = area; self.deadline = deadline; self.tags = tags; self.assignee = assignee
    }

    /// Marked urgent in Things (priority or a tag like "urgent" or "asap").
    var isUrgent: Bool {
        priority == "urgent" || tags.contains { ["urgent", "asap", "critical", "p0"].contains($0.lowercased()) }
            || title.lowercased().hasPrefix("urgent")
    }
    /// Marked important (high priority, or a tag like "important").
    var isImportant: Bool {
        isUrgent || priority == "high" || tags.contains { ["important", "high", "priority", "p1"].contains($0.lowercased()) }
    }
    var isStudy: Bool { tags.contains { ["tide", "study"].contains($0.lowercased()) } || (area ?? "").lowercased().contains("learn") }
    func overdue(on day: Date) -> Bool { deadline.map { $0 < Calendar.current.startOfDay(for: day) } ?? false }

    /// Rough minutes: Wren's memory and the user's estimates refine this in the prompt.
    var guessMinutes: Int {
        let t = title.lowercased()
        if t.hasPrefix("reply") || t.hasPrefix("update") || t.hasPrefix("email") || t.hasPrefix("call") { return 15 }
        if t.hasPrefix("sync") || t.hasPrefix("prepare") || t.hasPrefix("review") { return 30 }
        return 50
    }
}

/// A calendar event read from Outlook or Google.
struct CalendarEvent: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var location: String?
    var busy: Bool
    var source: BlockSource
    var isAllDay = false
    var recurring = false
    /// Events Plain wrote, so a replan can move them instead of adding twins.
    var madeByPlain = false
    /// Outlook categories ("Class", "Plain").
    var tags: [String] = []
}

/// The answers from the evening check-in.
struct CheckInAnswers: Codable, Equatable {
    enum Energy: String, Codable { case plenty, normal, low }
    /// Protected windows for one kind of work: "work 08:00–12:00".
    struct Window: Codable, Equatable, Hashable { var kind: BlockKind; var start: String; var end: String }
    var windows: [Window] = []
    /// The user didn't set times: Wren decides how much work and study the day needs, and when.
    var wrenDecides = false
    /// Class events (by id) the user is skipping.
    var skippedClasses: [String] = []
    var energy: Energy = .normal
    /// Things to-do ids, in the order picked.
    var priorities: [String] = []
    /// Free-text from the last question.
    var note: String = ""
}

/// A day: what Wren proposed, what was approved, and what happened.
struct DayPlan: Codable, Equatable {
    var day: String            // "2026-11-16"
    var blocks: [PlanBlock] = []
    var answers = CheckInAnswers()
    var reasoning: String = ""
    var approvedAt: Date?
    /// Lines Wren learned when this day was reviewed.
    var learned: [String] = []
    /// Where the daily summary note was written.
    var summaryPath: String?
    /// Blocks a replan replaced before they happened: kept aside, never shown or counted.
    var superseded: [PlanBlock]?
    /// Blocks asked for that had no room on the day.
    var didntFit: [String]?

    var isApproved: Bool { approvedAt != nil }
}

/// One line of the conversation with Wren.
struct WrenMessage: Codable, Identifiable, Equatable {
    enum Role: String, Codable { case me, wren }
    var id = UUID()
    var role: Role
    var text: String
    var at = Date()
    /// Done-steps shown above Wren's reply ("Read 4 events from Outlook").
    var steps: [String] = []
    /// Classes parsed from a pasted timetable, waiting for a yes.
    var timetable: [TimetableClass]?
    var timetableAdded = false
    /// "iMessage" when it came from (or went to) the phone.
    var via: String?
    /// A new email drafted in the chat, waiting for Send.
    var email: EmailDraft?
    /// A reply drafted to a work email (a `MailItem` id).
    var mailID: String?
    /// Moves proposed for a folder, waiting for a yes.
    var tidy: TidyPlan?
    /// A task the user showed by doing it, to check as a skill.
    var teach: TeachRecord?
    /// Questions Wren asked, answered with a tap.
    var questions: [WrenQuestion]?
    var answered: Bool?
    /// How Wren decided, shown under "Why".
    var why: String?
    /// A WhatsApp message drafted for someone, waiting for Send.
    var whatsapp: WhatsAppDraft?
    /// A reply drafted for someone on Teams, waiting for one click.
    var teams: TeamsDraft?
}

/// What Teach a task recorded: the goal, each step, and the folder with a screenshot per click.
struct TeachRecord: Codable, Equatable {
    var goal: String
    var steps: [String]
    var dir: String
}

/// A weekly class from a pasted timetable.
struct TimetableClass: Codable, Equatable, Hashable {
    var weekday: Int        // 1 Sunday ... 7 Saturday (Calendar's numbering)
    var start: String       // "09:00"
    var end: String         // "11:00"
    var title: String
    var room: String?

    static let dayNames = ["", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    var dayName: String { (1...7).contains(weekday) ? Self.dayNames[weekday] : "?" }
}

/// What actually happened against a block: Plain sessions, Tide sessions, Things completions.
struct BlockOutcome: Equatable {
    var blockID: String
    var plannedMinutes: Int
    var actualMinutes: Int
    var completed: Bool
}

enum Day {
    static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static func key(_ date: Date) -> String { keyFormatter.string(from: date) }
    static func date(_ key: String) -> Date? { keyFormatter.date(from: key) }

    /// `date` at h:m on the same day.
    static func at(_ date: Date, _ h: Int, _ m: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: date) ?? date
    }

    /// "09:30" on `date`.
    static func at(_ date: Date, _ hhmm: String) -> Date? {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 1, (0...24).contains(parts[0]) else { return nil }
        return at(date, parts[0], parts.count > 1 ? parts[1] : 0)
    }

    static func hhmm(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// Hours since midnight as a Double (9:30 → 9.5).
    static func hours(_ date: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
    }

    /// The owner's wake-up ("HH:mm"): the profile's once it's set, else 05:00. The Planner keeps it current.
    static var ownerWake = "05:00"

    /// The day the owner is living, as a start of day. Before their wake-up it's still the day before
    /// (up past midnight on Thursday is Thursday night, not Friday). Briefs, evening reviews and
    /// "yesterday" use this; planning keeps calendar days.
    static func ownerDay(_ now: Date = Date(), wake: String? = nil) -> Date {
        let today = Calendar.current.startOfDay(for: now)
        guard beforeWake(now, wake: wake) else { return today }
        return Calendar.current.date(byAdding: .day, value: -1, to: today) ?? today
    }

    /// Past midnight but not yet the owner's wake-up.
    static func beforeWake(_ now: Date = Date(), wake: String? = nil) -> Bool {
        guard let w = at(now, wake ?? ownerWake) else { return false }
        return now < w
    }

    static func ownerKey(_ now: Date = Date()) -> String { key(ownerDay(now)) }

    static func tomorrow(after date: Date = Date()) -> Date {
        Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: date))!
    }

    /// "9:00", "2:30" in the user's 12/24-hour preference.
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("j:mm")
        f.amSymbol = "am"
        f.pmSymbol = "pm"
        return f
    }()

    /// "9:00 – 11:00 am", or "11:30 am – 1:00 pm" when the half of the day changes.
    static func range(_ a: Date, _ b: Date) -> String {
        var first = time.string(from: a)
        let second = time.string(from: b)
        for sym in [" am", " pm", "\u{202F}am", "\u{202F}pm"] where first.hasSuffix(sym) && second.hasSuffix(sym) {
            first = String(first.dropLast(sym.count))
        }
        return "\(first) – \(second)"
    }

    /// "today", "yesterday", "Mon 9 Nov".
    static func dayLabel(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "today" }
        if Calendar.current.isDateInYesterday(d) { return "yesterday" }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return f.string(from: d)
    }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

/// Plans on disk, one file per day under Application Support/Plain/plans.
final class PlanStore {
    let directory: URL

    init(directory: URL = PlainPaths.file("plans")) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func url(_ day: String) -> URL { directory.appendingPathComponent("\(day).json") }
    func load(_ day: String) -> DayPlan? { JSONFiles.load(DayPlan.self, from: url(day)) }
    func save(_ plan: DayPlan) { JSONFiles.save(plan, to: url(plan.day)) }

    /// The last `n` approved days before `day`, newest first.
    func recent(before day: String, count n: Int) -> [DayPlan] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
            .filter { $0 < day }.sorted(by: >).prefix(n * 2)
            .compactMap(load).filter(\.isApproved).prefix(n).map { $0 }
    }
}

/// Wren's memory: short plain-text lines the user can read and edit, in memory.md.
final class WrenMemory {
    let url: URL
    static let limit = 40

    init(url: URL = PlainPaths.file("wren-memory.md")) { self.url = url }

    var lines: [String] {
        get {
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            return text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)) }
        }
        set {
            // Memory never keeps a private topic, even when the owner asked about one.
            let kept = Array(PrivateTopics.clean(newValue.filter { !$0.isEmpty }).suffix(Self.limit))
            let text = "# What Wren has learned\n\nEdit or delete any line. Wren reads this before planning.\n\n" + kept.map { "- \($0)" }.joined(separator: "\n") + "\n"
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// Adds lines, replacing any that start the same way (same subject, newer lesson).
    func learn(_ new: [String], from source: String = "the chat") {
        var all = lines
        var src = sources
        let stamp = Day.dayLabel(Date()) == "today" ? { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("d MMM"); return f.string(from: Date()) }() : Day.dayLabel(Date())
        for line in new.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !line.isEmpty && !PrivateTopics.matches(line) {
            let head = line.lowercased().prefix(24)
            all.removeAll { $0.lowercased().hasPrefix(head) }
            all.append(line)
            src[line] = "From \(source) · \(stamp)"
        }
        lines = all
        sources = src
    }

    /// Where each line came from ("From the chat · 16 Nov"), kept beside the file.
    var sources: [String: String] {
        get { JSONFiles.load([String: String].self, from: url.deletingLastPathComponent().appendingPathComponent("wren-memory-sources.json")) ?? [:] }
        set { JSONFiles.save(newValue, to: url.deletingLastPathComponent().appendingPathComponent("wren-memory-sources.json")) }
    }
}

/// Who the user is outside work: sleep, routines, food and training. Wren builds it from a
/// conversation, the user can edit it in Connections, and every plan is shaped by it.
struct WrenProfile: Codable, Equatable {
    struct Step: Codable, Equatable, Hashable { var title: String; var minutes: Int }
    struct Dish: Codable, Equatable, Hashable { var name: String; var minutes: Int; var notes: String? }
    struct Training: Codable, Equatable {
        var kind = "Workout"
        var minutes = 45
        /// Calendar weekdays (1 Sunday … 7 Saturday).
        var days: [Int] = []
        var when: Routine.When = .evening
    }

    var wake = "07:00"
    var bed = "23:30"
    var morning: [Step] = []
    var windDown: [Step] = []
    /// How long before bed the wind-down (and the screen dimming) starts.
    var windDownMinutes = 45
    var pantry: [String] = []
    var dishes: [Dish] = []
    var cookingSkill = ""
    var mealsPerDay = 3
    var snacks = 1
    /// The longest stretch awake without food.
    var maxGapHours = 4.0
    var eatingGoal = ""
    var training: Training?
    var enforceBedtime = true
    var grayAtBedtime = true

    var isEmpty: Bool { morning.isEmpty && windDown.isEmpty && pantry.isEmpty && dishes.isEmpty && training == nil && eatingGoal.isEmpty }

    /// What Wren still needs to ask about, in order.
    var missing: [String] {
        var m: [String] = []
        if morning.isEmpty { m.append("wake time, bedtime and morning routine") }
        if windDown.isEmpty { m.append("wind-down routine before bed") }
        if pantry.isEmpty { m.append("food they usually have at home") }
        if dishes.isEmpty { m.append("what they can cook, how long each takes, and their cooking skill") }
        if eatingGoal.isEmpty { m.append("eating goal, meals a day and the longest they should go without eating") }
        if training == nil { m.append("workouts: what, which days, how long, what time of day") }
        return m
    }

    /// Merges a partial update from Wren: scalars replace, lists add (no duplicates).
    mutating func merge(_ u: Update) {
        if let v = u.wake { wake = v }
        if let v = u.bed { bed = v }
        if let v = u.morning { morning = v }
        if let v = u.windDown { windDown = v }
        if let v = u.windDownMinutes { windDownMinutes = max(10, min(120, v)) }
        if let v = u.pantry { for f in v where !pantry.contains(where: { $0.lowercased() == f.lowercased() }) { pantry.append(f) } }
        if let v = u.dishes { for d in v { dishes.removeAll { $0.name.lowercased() == d.name.lowercased() }; dishes.append(d) } }
        if let v = u.cookingSkill { cookingSkill = v }
        if let v = u.mealsPerDay { mealsPerDay = max(1, min(6, v)) }
        if let v = u.snacks { snacks = max(0, min(4, v)) }
        if let v = u.maxGapHours { maxGapHours = max(2, min(8, v)) }
        if let v = u.eatingGoal { eatingGoal = v }
        if let v = u.training { training = v }
        if let v = u.pantryRemove { pantry.removeAll { f in v.contains { f.lowercased().contains($0.lowercased()) || $0.lowercased().contains(f.lowercased()) } } }
        if u.noTraining == true { training = nil }
    }

    struct Update: Codable, Equatable {
        var wake: String?
        var bed: String?
        var morning: [Step]?
        var windDown: [Step]?
        var windDownMinutes: Int?
        var pantry: [String]?
        var dishes: [Dish]?
        var cookingSkill: String?
        var mealsPerDay: Int?
        var snacks: Int?
        var maxGapHours: Double?
        var eatingGoal: String?
        var training: Training?
        var pantryRemove: [String]?
        var noTraining: Bool?
    }
}
