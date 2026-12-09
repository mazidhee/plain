import Foundation

/// The long view, week by week for up to a year: where the owner is, where they're heading and what each week
/// is for. Exams and the run-up to them, breaks and holidays, deadlines, the notable things already on the
/// calendar, and the study each week has to carry so every course is covered before its exam (what's left,
/// spread over the weeks before it, more as it gets close). The day and week plans fill the detail; this says
/// what the weeks are for. Pure: the planner gathers the inputs.
enum Horizon {
    struct Exam: Equatable {
        var code: String
        var title: String
        var day: Date
        /// Minutes of study still needed before it.
        var left: Int
    }

    struct Dated: Equatable {
        var day: Date
        var title: String
        var source: String
    }

    struct Inputs {
        var from: Date
        var weeks: Int
        var exams: [Exam] = []
        var examWindow: (Date, Date)?
        var deadlines: [Dated] = []
        /// Notable calendar events (long, all-day or once-off), not the weekly ones.
        var events: [Dated] = []
        var goals: [String] = []
        var rules = RangePlanner.Rules()
    }

    struct Week: Codable, Equatable {
        /// The Monday (YYYY-MM-DD).
        var from: String
        var to: String
        /// normal, ramp, exams, break, holiday.
        var tone: String
        /// What the week is for, in a few words.
        var label: String
        var exams: [String] = []
        var deadlines: [String] = []
        var events: [String] = []
        /// Study the week should hold for the exams (minutes), and by course.
        var study = 0
        var studyBy: [String: Int] = [:]
        /// Public holidays and family days in it.
        var holidays: [String] = []
    }

    struct Outline: Codable, Equatable {
        var made: Date
        var from: String
        var to: String
        /// Where things stand and where they're heading, a line each.
        var now: [String]
        var milestones: [String]
        var weeks: [Week]
        var goals: [String]
    }

    static func monday(_ d: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        cal.timeZone = Calendar.current.timeZone
        return cal.dateInterval(of: .weekOfYear, for: d)?.start ?? Calendar.current.startOfDay(for: d)
    }

    static func outline(_ i: Inputs, now: Date) -> Outline {
        let cal = Calendar.current
        let start = monday(i.from)
        let weeks = max(1, min(52, i.weeks))
        var out: [Week] = []
        // Study for each exam, spread over the weeks before it: each week a little more than the one before
        // (the last fortnight twice as much), from now or the week after.
        var perWeek: [String: [String: Int]] = [:]
        for e in i.exams where e.left > 0 && e.day > now {
            var ws: [Date] = []
            var w = monday(now)
            while w < e.day { ws.append(w); w = cal.date(byAdding: .day, value: 7, to: w)! }
            guard !ws.isEmpty else { continue }
            let weights = ws.map { w -> Double in
                let left = cal.dateComponents([.day], from: w, to: e.day).day ?? 0
                return left <= 14 ? 2 : 1
            }
            let total = weights.reduce(0, +)
            for (n, w) in ws.enumerated() {
                let m = Int((Double(e.left) * weights[n] / total / 15).rounded()) * 15
                perWeek[Day.key(w), default: [:]][e.code, default: 0] += m
            }
        }
        for n in 0..<weeks {
            let a = cal.date(byAdding: .day, value: 7 * n, to: start)!
            let b = cal.date(byAdding: .day, value: 6, to: a)!
            let days = (0..<7).map { cal.date(byAdding: .day, value: $0, to: a)! }
            var w = Week(from: Day.key(a), to: Day.key(b), tone: "normal", label: "")
            let inWeek = { (d: Date) in d >= a && d < cal.date(byAdding: .day, value: 1, to: b)! }
            w.exams = i.exams.filter { inWeek($0.day) }.sorted { $0.day < $1.day }.map { "\($0.code) \(Day.dayLabel($0.day))" }
            w.deadlines = i.deadlines.filter { inWeek($0.day) }.sorted { $0.day < $1.day }.map { "\($0.title) (\(Day.dayLabel($0.day)))" }
            w.events = i.events.filter { inWeek($0.day) }.sorted { $0.day < $1.day }.prefix(4).map { "\($0.title) (\(Day.dayLabel($0.day)))" }
            let info = days.map { Holidays.on($0, rules: i.rules) }
            w.holidays = info.compactMap { $0.holiday.map { "\($0.title) (\(Day.dayLabel(Day.date($0.day) ?? a)))" } }
            w.studyBy = perWeek[Day.key(a)] ?? [:]
            w.study = w.studyBy.values.reduce(0, +)
            let inExams = i.examWindow.map { win in days.contains { $0 >= cal.startOfDay(for: win.0) && $0 <= win.1 } } ?? false
            let toExams = i.examWindow.flatMap { cal.dateComponents([.day], from: a, to: $0.0).day }
            if inExams || !w.exams.isEmpty {
                w.tone = "exams"; w.label = w.exams.isEmpty ? "Exams" : "Exams: " + w.exams.joined(separator: ", ")
            } else if let t = toExams, t > 0, t <= 21 {
                w.tone = "ramp"; w.label = "Exam run-up · \(t / 7 + (t % 7 > 0 ? 1 : 0)) week\(t > 7 ? "s" : "") to go"
            } else if let br = info.compactMap(\.inBreak).first {
                w.tone = "break"; w.label = br.title
            } else if info.contains(where: { $0.noWork }) {
                w.tone = "holiday"; w.label = w.holidays.joined(separator: ", ")
            } else {
                w.label = w.deadlines.isEmpty ? "A normal week" : "Deadlines: \(w.deadlines.count)"
            }
            if w.study > 0 { w.label += " · \(Day.duration(w.study)) of revision" }
            out.append(w)
        }
        // Where we are, where we're heading.
        var nowLines: [String] = []
        let upcoming = i.exams.filter { $0.day > now }.sorted { $0.day < $1.day }
        if let first = upcoming.first {
            let d = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: first.day).day ?? 0
            let left = upcoming.reduce(0) { $0 + $1.left }
            nowLines.append("First exam: \(first.code) on \(Day.dayLabel(first.day)), \(d) days (\(d / 7) weeks) away; \(upcoming.count) exam\(upcoming.count == 1 ? "" : "s") in all.")
            if left > 0 {
                let weeksLeft = max(1, d / 7)
                nowLines.append("About \(Day.duration(left)) of revision still to do: around \(Day.duration(left / weeksLeft)) a week from now, more in the last fortnight.")
            }
        } else if let win = i.examWindow, win.0 > now {
            nowLines.append("Exams from \(Day.dayLabel(win.0)); the timetable isn't out yet.")
        } else {
            nowLines.append("No exams ahead that Plain knows of.")
        }
        if let d = i.deadlines.filter({ $0.day > now }).min(by: { $0.day < $1.day }) {
            nowLines.append("Nearest deadline: \(d.title), \(Day.dayLabel(d.day)) (\(d.source)).")
        }
        if let br = out.first(where: { $0.tone == "break" }) { nowLines.append("Next break: \(br.label) from \(Day.date(br.from).map(Day.dayLabel) ?? br.from).") }
        var milestones = upcoming.map { "\(Day.dayLabel($0.day)): \($0.code) exam" }
        milestones += i.deadlines.filter { $0.day > now }.sorted { $0.day < $1.day }.prefix(8).map { "\(Day.dayLabel($0.day)): \($0.title)" }
        milestones.sort()
        return Outline(made: now, from: Day.key(start), to: out.last?.to ?? Day.key(start), now: nowLines, milestones: milestones, weeks: out, goals: i.goals)
    }

    static func describe(_ o: Outline) -> String {
        var l = ["The next \(o.weeks.count) week\(o.weeks.count == 1 ? "" : "s") (\(o.from) to \(o.to)). Nothing is on the calendar; this is what the weeks are for."]
        l += o.now.map { "- " + $0 }
        if !o.goals.isEmpty { l.append("Goals: " + o.goals.joined(separator: "; ")) }
        for w in o.weeks {
            var line = "Week of \(Day.date(w.from).map(Day.dayLabel) ?? w.from) [\(w.tone)]: \(w.label)"
            if !w.studyBy.isEmpty { line += " (" + w.studyBy.sorted { $0.value > $1.value }.map { "\($0.key) \(Day.duration($0.value))" }.joined(separator: ", ") + ")" }
            if !w.deadlines.isEmpty { line += " · due: " + w.deadlines.joined(separator: "; ") }
            if !w.events.isEmpty { line += " · on: " + w.events.joined(separator: "; ") }
            if !w.holidays.isEmpty && w.tone != "holiday" { line += " · holidays: " + w.holidays.joined(separator: ", ") }
            l.append(line)
        }
        return l.joined(separator: "\n")
    }
}
