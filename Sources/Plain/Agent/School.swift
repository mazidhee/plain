import Foundation

/// The user's semester: the courses they're taking, when each meets, how risky each is for their grade
/// goal, and when exams start. Wren plans study from it every day: more as exams near, riskier and
/// longer-neglected courses first, a short review on a class day. Kept in school.json, editable by
/// Wren (set_course) and seeded from the school folder the user works in with Claude.
struct SchoolTerm: Codable, Equatable {
    struct Slot: Codable, Equatable {
        var weekday: Int          // 1 Sunday … 7 Saturday
        var start: String         // "14:00"
        var end: String
        var room: String?
        var online: Bool?
    }
    struct Course: Codable, Equatable, Identifiable {
        var code: String
        var title: String
        var units: Int
        var compulsory: Bool
        /// "analytical" (maths, derivations), "essay" or "mixed": decides how to study it.
        var style: String
        /// 1 low, 2 medium, 3 high: how likely it is to pull the grade down.
        var risk: Int
        var lecturers: String?
        var slots: [Slot]
        var notes: [String]
        /// The exam, when the exam timetable is out ("YYYY-MM-DD HH:MM" or "YYYY-MM-DD").
        var exam: String?
        /// Whether they go: nil or "always", "sometimes" (decide each time), "never" (skip it, use the time).
        var attend: String?
        /// Its colour on the School page and in the week grid.
        var color: UInt32?
        var id: String { code }
    }
    var name: String
    var courses: [Course]
    /// When exams start ("YYYY-MM-DD"), and whether that's only roughly known.
    var examsFrom: String
    var examsApprox: Bool
    var registrationBy: String?
    var goal: String?
    /// The folder where the user keeps their school notes (Markdown), read by school_file.
    var folder: String?
    /// Single classes they're not going to: "ECN 455|2026-12-03".
    var skips: [String]?
}

enum School {
    static var url: URL { PlainPaths.file("school.json") }
    static func load() -> SchoolTerm? { JSONFiles.load(SchoolTerm.self, from: url) }
    static func save(_ t: SchoolTerm) { JSONFiles.save(t, to: url) }

    static func examDate(_ c: SchoolTerm.Course) -> Date? { c.exam.flatMap { Day.date(String($0.prefix(10))) } }

    static func daysToExams(_ t: SchoolTerm, from day: Date) -> Int? {
        guard let start = Day.date(t.examsFrom) else { return nil }
        return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: day), to: start).day
    }

    /// The timetable for a day: each course meeting then, by its weekly slot.
    static func slots(_ t: SchoolTerm, on day: Date) -> [(course: SchoolTerm.Course, slot: SchoolTerm.Slot)] {
        let wd = Calendar.current.component(.weekday, from: day)
        return t.courses.flatMap { c in c.slots.filter { $0.weekday == wd }.map { (c, $0) } }.sorted { $0.slot.start < $1.slot.start }
    }

    /// They're not going to this course's class that day (skipped once, or never go).
    static func skipping(_ t: SchoolTerm, _ code: String, on day: Date) -> Bool {
        guard let c = t.courses.first(where: { $0.code == code }) else { return false }
        return c.attend == "never" || (t.skips ?? []).contains("\(code)|\(Day.key(day))")
    }

    /// Notes that say missing the class costs something (attendance taken, doors locked).
    static func attendanceWarning(_ c: SchoolTerm.Course) -> String? {
        c.notes.first { n in let l = n.lowercased(); return l.contains("attendance") || l.contains("let in") || l.contains("latecomer") }
    }

    /// Marks a class as not going (or going again). `day` nil changes the standing rule.
    static func setSkip(_ code: String, day: Date?, skip: Bool, always: String? = nil) -> SchoolTerm.Course? {
        guard var t = load(), let i = t.courses.firstIndex(where: { names($0.code, code) && names(code, $0.code) }) else { return nil }
        if let always { t.courses[i].attend = always }
        if let day {
            let key = "\(t.courses[i].code)|\(Day.key(day))"
            var s = (t.skips ?? []).filter { $0 != key }
            if skip { s.append(key) }
            // Old ones go after a fortnight.
            let cutoff = Day.key(Calendar.current.date(byAdding: .day, value: -14, to: Date())!)
            t.skips = s.filter { ($0.components(separatedBy: "|").last ?? "") >= cutoff }
        }
        save(t)
        return t.courses[i]
    }

    static func slotLine(_ c: SchoolTerm.Course, _ s: SchoolTerm.Slot) -> String {
        "\(s.start)–\(s.end) \(c.code) \(c.title)" + [s.room, s.online == true ? "online" : nil].compactMap { $0 }.map { ", \($0)" }.joined()
    }

    /// Does this block's title name the course ("ECN 451", "ECN451", "ecn-451")?
    static func names(_ title: String, _ code: String) -> Bool {
        let squash: (String) -> String = { $0.uppercased().filter { $0.isLetter || $0.isNumber } }
        return squash(title).contains(squash(code))
    }

    /// Minutes studied per course over the last two weeks (study blocks naming the course, done or past
    /// and kept), and the last day each was studied.
    static func history(_ t: SchoolTerm, before day: Date, store: PlanStore, now: Date = Date()) -> [String: (minutes: Int, last: Date?)] {
        var out: [String: (Int, Date?)] = [:]
        let cal = Calendar.current
        for back in 0...14 {
            guard let d = cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: day)), let plan = store.load(Day.key(d)) else { continue }
            for b in plan.blocks where b.state != .removed && (b.isDone || b.end < now) {
                for c in t.courses where names(b.title, c.code) || (b.items ?? []).contains(where: { names($0.title, c.code) }) {
                    let cur = out[c.code] ?? (0, nil)
                    out[c.code] = (cur.0 + b.minutes, max(cur.1 ?? .distantPast, b.start))
                }
            }
        }
        return out
    }

    struct Pick: Equatable { var code: String; var title: String; var minutes: Int; var how: String; var why: String }

    /// How much to study on a day, and which courses, in plain numbers. More as exams near; riskier,
    /// bigger and longer-untouched courses first; a short review on a class day and before an exam.
    static func focus(_ t: SchoolTerm, on day: Date, history h: [String: (minutes: Int, last: Date?)]) -> (minutes: Int, picks: [Pick]) {
        let left = daysToExams(t, from: day) ?? 60
        let total: Int
        switch left {
        case ..<0: return (0, [])
        case 0...7: total = 270
        case 8...14: total = 210
        case 15...28: total = 150
        case 29...56: total = 105
        default: total = 75
        }
        let cal = Calendar.current
        let today = Set(slots(t, on: day).map(\.course.code).filter { !skipping(t, $0, on: day) })
        let tomorrow = Set(slots(t, on: cal.date(byAdding: .day, value: 1, to: day)!).map(\.course.code))
        var scored: [(SchoolTerm.Course, Double, [String])] = []
        for c in t.courses {
            var why: [String] = []
            var s = Double(c.units * max(1, c.risk))
            if c.risk >= 3 { why.append("high risk for your grade") }
            let last = h[c.code]?.last
            let idle = last.map { cal.dateComponents([.day], from: cal.startOfDay(for: $0), to: cal.startOfDay(for: day)).day ?? 0 } ?? 14
            s *= 1 + Double(min(idle, 14)) / 7
            why.append(last == nil ? "not studied in two weeks" : idle == 0 ? "studied today" : "last studied \(idle) day\(idle == 1 ? "" : "s") ago")
            if today.contains(c.code) { s += 6; why.append("class today: review it while it's fresh") }
            if tomorrow.contains(c.code) { s += 3; why.append("class tomorrow") }
            if let e = examDate(c), let d = cal.dateComponents([.day], from: cal.startOfDay(for: day), to: e).day, d >= 0, d <= 10 {
                s *= 4; why.append("exam in \(d) day\(d == 1 ? "" : "s")")
            }
            scored.append((c, s, why))
        }
        scored.sort { $0.1 > $1.1 }
        let n = total >= 200 ? 3 : 2
        let top = Array(scored.prefix(n))
        let sum = top.reduce(0) { $0 + $1.1 }
        let picks = top.map { c, s, why -> Pick in
            let m = max(25, Int((Double(total) * s / max(sum, 1) / 5).rounded()) * 5)
            let how: String
            if today.contains(c.code) { how = "review today's lecture notes, then " + (c.style == "analytical" ? "work two problems from it" : "write the key points from memory") }
            else if (h[c.code]?.minutes ?? 0) < 120 { how = "learn the next topic from your notes and slides first, then try one past question on just that topic" }
            else if c.style == "analytical" { how = "timed past questions, marked against the scheme" }
            else if c.style == "essay" { how = "outline two likely exam answers from the course outline, from memory" }
            else { how = "past questions, half worked, half outlined" }
            return Pick(code: c.code, title: c.title, minutes: m, how: how, why: why.joined(separator: "; "))
        }
        return (total, picks)
    }

    /// Everything Wren should know about school for a day, for planning and the brief.
    static func text(on day: Date, store: PlanStore) -> String? {
        guard let t = load(), !t.courses.isEmpty else { return nil }
        var l: [String] = []
        if let left = daysToExams(t, from: day) {
            l.append(left >= 0 ? "Exams start \(t.examsApprox ? "around " : "")\(t.examsFrom): \(left) days away (\(left / 7) weeks)." : "Exams have started (from \(t.examsFrom)).")
        }
        if let g = t.goal { l.append("Goal: \(g)") }
        if let r = t.registrationBy, let d = Day.date(r), d >= Calendar.current.startOfDay(for: day) { l.append("Course registration closes about \(r).") }
        let classes = slots(t, on: day)
        l.append(classes.isEmpty ? "No classes on the timetable this day." : "Timetable this day (the class chat can cancel or move these):\n" + classes.map {
            "- " + slotLine($0.course, $0.slot) + (skipping(t, $0.course.code, on: day) ? " — NOT GOING (their choice): the time is free; plan over it, don't nag" : $0.course.attend == "sometimes" ? " — they decide each time; ask if it changes the plan" : "")
        }.joined(separator: "\n"))
        for (c, _) in classes where !skipping(t, c.code, on: day) { for n in c.notes where n.lowercased().contains("attend") || n.lowercased().contains("late") { l.append("  \(c.code): \(n)") } }
        let f = focus(t, on: day, history: history(t, before: day, store: store))
        if !f.picks.isEmpty {
            l.append("Study this day: about \(Day.duration(f.minutes)), in these courses (name the blocks with the code):")
            l += f.picks.map { "- \($0.code) \($0.title), \($0.minutes) min: \($0.how). Why: \($0.why)." }
        }
        let exams = t.courses.compactMap { c in c.exam.map { "\(c.code) \($0)" } }
        if !exams.isEmpty { l.append("Exam dates: " + exams.joined(separator: "; ")) }
        return l.joined(separator: "\n")
    }

    /// The whole term, for the school tool: every course with its slots, style, risk and notes.
    static func full() -> String {
        guard let t = load() else { return "No courses saved yet. Ask the user for their courses, or read their school folder." }
        var l = ["\(t.name). Exams from \(t.examsFrom)\(t.examsApprox ? " (approximate)" : "")." + (t.goal.map { " Goal: \($0)" } ?? "")]
        let days = ["", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        for c in t.courses {
            l.append("\n\(c.code) \(c.title): \(c.units) units, \(c.compulsory ? "compulsory" : "elective"), \(c.style), risk \(c.risk)/3" + (c.lecturers.map { ", \($0)" } ?? "") + (c.exam.map { ", exam \($0)" } ?? "") + (c.attend.map { ", goes to class: \($0)" } ?? ""))
            if !c.slots.isEmpty { l.append("  Meets: " + c.slots.map { "\(days[$0.weekday]) \($0.start)–\($0.end)\($0.room.map { " \($0)" } ?? "")\($0.online == true ? " online" : "")" }.joined(separator: "; ")) }
            l += c.notes.map { "  - \($0)" }
        }
        if let f = t.folder { l.append("\nSchool folder: \(f) (school_file reads its notes: " + files(t).prefix(12).joined(separator: ", ") + ")") }
        return l.joined(separator: "\n")
    }

    static func folderURL(_ t: SchoolTerm) -> URL? {
        t.folder.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
    }

    /// The Markdown notes in the school folder (top level and courses/*), newest first.
    static func files(_ t: SchoolTerm) -> [String] {
        guard let root = folderURL(t) else { return [] }
        let fm = FileManager.default
        var out: [(String, Date)] = []
        let e = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
        while let u = e?.nextObject() as? URL {
            let rel = String(u.path.dropFirst(root.path.count + 1))
            if rel.hasPrefix("sources") { e?.skipDescendants(); continue }
            guard u.pathExtension == "md", rel.components(separatedBy: "/").count <= 3 else { continue }
            out.append((rel, (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast))
        }
        return out.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// One note from the school folder, never outside it.
    static func read(_ name: String) -> String? {
        guard let t = load(), let root = folderURL(t) else { return nil }
        let match = files(t).first { $0 == name } ?? files(t).first { $0.lowercased().contains(name.lowercased()) }
        guard let rel = match else { return nil }
        let u = root.appendingPathComponent(rel).standardizedFileURL
        guard u.path.hasPrefix(root.standardizedFileURL.path) else { return nil }
        return (try? String(contentsOf: u, encoding: .utf8)).map { "\(rel):\n\n" + String($0.prefix(12000)) }
    }
}
