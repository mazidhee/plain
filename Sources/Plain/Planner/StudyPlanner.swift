import Foundation

/// Study for exams, planned backwards from each exam: hours needed per course (units, difficulty, weak spots),
/// minus what was really studied, spread over spaced sessions that come closer together as the exam nears
/// (Cepeda et al. 2008: a gap of a fair share of the time left, shrinking near the test), with spare days kept
/// free before the exams. Missed sessions aren't lost: what's left is spread over the sessions still to come.
/// Tide's own accepted revision blocks win over generated ones. Pure: the planner gathers the inputs.
enum StudyPlanner {
    struct Course: Codable, Equatable {
        var code: String
        var title: String
        var units: Int
        /// 1 low … 3 high risk to the grade.
        var risk: Int
        /// analytical, essay, mixed.
        var style: String
        /// The exam day, when it's set; otherwise the exam window's start is used.
        var exam: Date?
        /// Minutes really studied so far (Tide, and study blocks done).
        var studied = 0
        /// Study sessions planned in the last two weeks that didn't happen.
        var missed = 0
        /// Notes that make it a weak spot ("C in 300L Micro").
        var weak: [String] = []
        /// Its topics from Tide, the ones an hour is worth most on first (weight against mastery). Sessions take them in turn.
        var topics: [String] = []
        /// Where its lessons live in Tide ("folder:School/ECN451"), so a link opens in the course.
        var scope: String?
    }

    /// One revision block from Tide's exam plan.
    struct TideBlock: Equatable {
        /// Tide's id for it, so Plain can tick it in Tide once the study is logged.
        var id: String? = nil
        /// study, catchup, review.
        var kind: String? = nil
        var date: Date
        var start: Date?
        var minutes: Int
        var course: String?
        var topic: String?
        var done: Bool
    }

    struct Status: Codable, Equatable {
        var code: String
        var title: String
        var needed: Int
        var done: Int
        var left: Int
        var exam: String
        var examKnown: Bool
        var lastDay: String
        var sessions: Int
        var everyDays: Int
        var perSession: Int
        /// on track, behind, at risk, done.
        var status: String
    }

    struct Output {
        var tasks: [RangePlanner.Task]
        var warnings: [RangePlanner.Warning]
        var status: [Status]
    }

    static func needed(_ c: Course, _ r: RangePlanner.Rules) -> Int {
        let risks: [Int: Double] = [1: 0.8, 2: 1.0, 3: 1.4]
        let risk: Double = risks[max(1, min(3, c.risk))] ?? 1
        let style: Double = c.style == "analytical" ? 1.1 : 1.0
        let weak: Double = c.weak.isEmpty ? 1.0 : 1.1
        let base: Double = Double(c.units) * r.studyHoursPerUnit * 60
        let minutes: Double = base * risk * style * weak
        return Int((minutes / 30).rounded()) * 30
    }

    /// Days between sessions with `d` days to the exam: about 15% of the time left, between 1 and 4.
    static func gap(_ d: Int, max cap: Int = 4) -> Int { Swift.max(1, Swift.min(cap, Int((Double(d) * 0.15).rounded()))) }

    static func daysBetween(_ a: Date, _ b: Date) -> Int {
        Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: a), to: Calendar.current.startOfDay(for: b)).day ?? 0
    }

    /// Session days from `start` to `last`, laid backwards from the exam so they tighten as it nears.
    static func sessionDays(start: Date, last: Date, exam: Date, maxGap: Int) -> [Date] {
        let cal = Calendar.current
        var out: [Date] = []
        var d = cal.startOfDay(for: last)
        let s = cal.startOfDay(for: start)
        while d >= s {
            out.append(d)
            d = cal.date(byAdding: .day, value: -gap(daysBetween(d, exam), max: maxGap), to: d)!
        }
        return out.reversed()
    }

    static func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }

    /// A Tide link: a session (teach, quiz, recall) or a timed exam, in the course's own folder when Tide said
    /// where that is, so the tutor has the course, its exam date, syllabus map and material. `block` names the
    /// revision block of Tide's plan it is (Tide ignores what it doesn't know; Plain reads it back to tick it).
    static func link(_ to: String, mode: String? = nil, topic: String, scope: String?, block: String? = nil, exam: Bool = false) -> String {
        var q: [String] = []
        if let mode { q.append("mode=\(mode)") }
        q.append("topic=\(encode(topic))")
        if let scope, !scope.isEmpty { q.append("scope=\(encode(scope))") }
        if exam { q += ["questions=5", "minutes=45"] }
        if let block, !block.isEmpty { q.append("block=\(encode(block))") }
        return "tide://\(to)?" + q.joined(separator: "&")
    }

    /// What a session is for, and the Tide link that opens it. With Tide's topics, session `n` of the course takes
    /// the n-th weakest topic (wrapping), so the weak, heavily examined topics come first and come round again.
    static func session(_ c: Course, progress: Double, daysToExam: Int, n: Int = 0) -> (what: String, link: String, topic: String?) {
        let topic = c.topics.isEmpty ? nil : c.topics[n % c.topics.count]
        // In the course's folder the topic alone is enough; without it, the course names it.
        let subject = topic.map { c.scope == nil ? "\(c.code) \(c.title): \($0)" : $0 } ?? "\(c.code) \(c.title)"
        let about = topic.map { " · \($0)" } ?? ""
        if daysToExam <= 10 { return ("timed past questions" + about, link("exam", topic: subject, scope: c.scope, exam: true), topic) }
        if progress < 0.4 { return (topic == nil ? "learn the next topic" : "learn" + about, link("session", mode: "teach", topic: subject, scope: c.scope), topic) }
        if c.style == "essay" { return ("recall and outline answers" + about, link("session", mode: "recall", topic: subject, scope: c.scope), topic) }
        return ("practice questions" + about, link("session", mode: "quiz", topic: subject, scope: c.scope), topic)
    }

    /// The topic and the Tide revision block a tide:// link names.
    static func parts(_ link: String?) -> (topic: String?, block: String?, scope: String?) {
        guard let link, let u = URLComponents(string: link) else { return (nil, nil, nil) }
        let q = u.queryItems ?? []
        func v(_ k: String) -> String? { q.first { $0.name == k }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        return (v("topic"), v("block"), v("scope"))
    }

    static func plan(_ courses: [Course], windowStart: Date?, today: Date, from: Date, to: Date, rules r: RangePlanner.Rules,
                     tide: [TideBlock] = [], skip: Set<String> = []) -> Output {
        let cal = Calendar.current
        let today = cal.startOfDay(for: today), from = cal.startOfDay(for: from), to = cal.startOfDay(for: to)
        var tasks: [RangePlanner.Task] = []
        var warnings: [RangePlanner.Warning] = []
        var status: [Status] = []
        let tideCourses = Set(tide.filter { $0.date >= from && $0.date <= to }.compactMap { b in courses.first { School.names(b.course ?? b.topic ?? "", $0.code) }?.code })

        // Tide's accepted revision plan first: it's the user's own.
        for (i, b) in tide.enumerated() where !b.done && b.date >= from && b.date <= to {
            let course = courses.first { School.names(b.course ?? b.topic ?? "", $0.code) }
            let label = [b.course, b.topic].compactMap { $0 }.joined(separator: ": ")
            // A catch-up block goes to the weakest topic of the course with the most left.
            let weakest = b.kind == "catchup" ? courses.filter { !$0.topics.isEmpty }.max { $0.risk < $1.risk }.map { ($0, $0.topics[0]) } : nil
            let scope = course?.scope ?? weakest?.0.scope
            let subject = weakest.map { scope == nil ? "\($0.0.code) \($0.0.title): \($0.1)" : $0.1 }
                ?? b.topic.map { course == nil || scope != nil ? $0 : "\(course!.code) \(course!.title): \($0)" } ?? course.map { "\($0.code) \($0.title)" } ?? label
            let link = b.kind == "review" ? Self.link("exam", topic: course.map { "\($0.code) \($0.title)" } ?? subject, scope: scope, block: b.id, exam: true)
                : Self.link("session", mode: "recall", topic: subject, scope: scope, block: b.id)
            tasks.append(RangePlanner.Task(id: b.id.map { "tide-\($0)" } ?? "tide-\(Day.key(b.date))-\(i)", title: weakest.map { "Catch-up: \($0.0.code) · \($0.1)" } ?? (label.isEmpty ? "Revision (Tide)" : label), kind: .study, minutes: b.minutes,
                                           notBefore: b.date, deadline: cal.date(byAdding: .day, value: 1, to: b.date), priority: 1, splittable: b.minutes > r.maxChunk,
                                           at: b.start, link: link, course: course?.code ?? weakest?.0.code,
                                           reason: "From Tide's revision plan", source: "tide", due: true))
        }

        var behind: [(Course, String)] = []
        for (index, c) in courses.enumerated() {
            let need = needed(c, r)
            let done = min(need, c.studied)
            let left = need - done
            guard let examDay = c.exam ?? windowStart, examDay >= today else { continue }
            let last = cal.date(byAdding: .day, value: -(r.spareDays + 1), to: examDay)!
            let start = max(today, from)
            var days: [Date] = []
            var maxGap = 4
            func lay() {
                // Courses take turns, so they don't all land on the same day.
                let turn = index % max(1, gap(daysBetween(start, examDay), max: maxGap))
                let lastForCourse = cal.date(byAdding: .day, value: -turn, to: last)!
                days = sessionDays(start: start, last: lastForCourse, exam: examDay, maxGap: maxGap)
                if days.isEmpty, start < examDay { days = [start] }
            }
            if left > 0 {
                lay()
                // Sessions worth sitting down for: at least 45 minutes (spread out further), at most 2 hours (closer).
                while !days.isEmpty, left / days.count < 45, maxGap < 7 { maxGap += 1; lay() }
                while !days.isEmpty, left / days.count > 120, maxGap > 1 { maxGap -= 1; lay() }
            }
            let horizon = Double(max(1, daysBetween(start, examDay)))
            let weights = days.map { 1 + (1 - Double(daysBetween($0, examDay)) / horizon) }
            let total = weights.reduce(0, +)
            var minutes = weights.map { total > 0 ? max(45, min(120, Int((Double(left) * $0 / total / 15).rounded()) * 15)) : 0 }
            if !minutes.isEmpty, left > 0, minutes.reduce(0, +) < left, minutes.allSatisfy({ $0 == 120 }) {
                warnings.append(.init(id: "pace-\(c.code)", level: .risk, title: "\(c.code) needs more time than the days allow",
                                      detail: "\(Day.duration(left)) left before \(Day.dayLabel(last)), but even a 2-hour session every day only gives \(Day.duration(minutes.reduce(0, +))).",
                                      fixes: [.init(label: "Raise the daily study limit", ask: "Raise my daily study limit to 4 hours"),
                                              .init(label: "Trim lower-risk courses", ask: "Spend fewer study hours on my lowest-risk courses")]))
            }
            let gapNow = gap(daysBetween(start, examDay), max: maxGap)
            let shown = days.isEmpty ? 0 : minutes.reduce(0, +) / days.count
            var state = left == 0 ? "done" : c.missed > 0 ? "behind" : "on track"
            if warnings.contains(where: { $0.id == "pace-\(c.code)" }) { state = "at risk" }
            status.append(Status(code: c.code, title: c.title, needed: need, done: done, left: left, exam: Day.key(examDay), examKnown: c.exam != nil,
                                 lastDay: Day.key(last), sessions: days.count, everyDays: gapNow, perSession: shown, status: state))
            if c.missed > 0 && left > 0 {
                behind.append((c, "\(c.code): \(c.missed) missed, now about \(Day.duration(shown)) a session for the \(Day.duration(left)) left"))
            }
            guard !tideCourses.contains(c.code) else { continue }
            for (i, d) in days.enumerated() where d >= from && d <= to && !skip.contains("\(c.code)|\(Day.key(d))") {
                let toExam = daysBetween(d, examDay)
                let (what, link, topic) = session(c, progress: Double(done) / Double(max(1, need)), daysToExam: toExam, n: i)
                let slip = min(1, gap(toExam, max: maxGap) - 1)
                var why = ["Every \(gap(toExam, max: maxGap)) day\(gap(toExam, max: maxGap) == 1 ? "" : "s") until \(Day.dayLabel(last))", "\(Day.duration(left)) of \(Day.duration(need)) left"]
                if let topic { why.append("\(topic): among the weakest in Tide") }
                if let w = c.weak.first { why.append("weak spot: \(w)") }
                if c.exam == nil { why.append("exam date not set, so planned to the window") }
                tasks.append(RangePlanner.Task(id: "study-\(c.code.replacingOccurrences(of: " ", with: ""))-\(Day.key(d))", title: "\(c.code): \(what)", kind: .study,
                                               minutes: minutes[i], notBefore: d, deadline: cal.date(byAdding: .day, value: 1 + slip, to: d),
                                               priority: c.risk >= 3 ? 1 : c.risk == 2 ? 2 : 3, splittable: minutes[i] > r.maxChunk, link: link, course: c.code,
                                               reason: why.joined(separator: " · "), source: "study", due: true))
            }
        }

        // Missed sessions, said once: what was missed, and how what's left is spread over the sessions to come.
        if !behind.isEmpty {
            let codes = behind.map(\.0.code)
            let names = codes.count == 1 ? codes[0] : codes.dropLast().joined(separator: ", ") + " and " + codes.last!
            let first = behind.max { $0.0.risk < $1.0.risk }!.0
            warnings.append(.init(id: "behind-study", level: .behind, title: "You're behind on \(names)",
                                  detail: "Study sessions didn't happen, so I've spread what's left over the sessions still to come. " + behind.map(\.1).joined(separator: "; ") + ".",
                                  fixes: [.init(label: "Start \(first.code) now", ask: "Start a \(first.code) session in Tide now"),
                                          .init(label: "Add a catch-up", ask: "Add a catch-up study session this weekend for \(names)")]))
        }

        // Is there room for all of it before the exams, at the daily limit?
        if let w = windowStart {
            let last = cal.date(byAdding: .day, value: -(r.spareDays + 1), to: w)!
            let days = max(0, daysBetween(max(today, from), last) + 1)
            let nearDays = min(days, r.nearExamDays)
            let room = Int(Double((days - nearDays) * r.studyMaxPerDay + nearDays * r.studyMaxNearExams) * 0.8)
            let left = status.reduce(0) { $0 + $1.left }
            if left > room {
                warnings.append(.init(id: "pace-total", level: .risk, title: "More study than days before the exams",
                                      detail: "About \(Day.duration(left)) of study is left and, at your daily limit, there's room for about \(Day.duration(room)) before \(Day.dayLabel(last)).",
                                      fixes: [.init(label: "Raise the daily study limit", ask: "Raise my daily study limit"),
                                              .init(label: "Trim lower-risk courses", ask: "Spend fewer study hours on my lowest-risk courses")]))
            }
        }
        return Output(tasks: tasks, warnings: warnings, status: status)
    }
}
