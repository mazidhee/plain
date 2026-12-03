import Foundation

/// A month at a glance, with foresight: the next `detailDays` days in full detail (the proposal's blocks, every
/// minute accounted for), and the rest coarse: each day's fixed commitments (classes, meetings, holidays, the
/// owner's own events), the deadlines that land on it, and budgets for study, Tide Learn, work and personal
/// time shaped by the season: a light Christmas Eve, Christmas Day for family, no lectures over the break, a
/// ramp into the exams, and the exams themselves. Re-detailed every night as days come into the detailed
/// window. Pure: the planner gathers the inputs; nothing is written to the calendar.
enum MonthPlanner {
    struct Key: Codable, Equatable {
        var title: String
        /// HH:MM, when it has a time.
        var time: String?
        /// class, event, travel, holiday, deadline, exam, study, learn, work, run, family.
        var kind: String
        var source: String?
    }

    struct Budgets: Codable, Equatable {
        var study = 0
        var learn = 0
        var work = 0
        var personal = 0
        var total: Int { study + learn + work + personal }
    }

    struct DayOutline: Codable, Equatable {
        var day: String
        /// detailed (blocks in the proposal) or coarse (budgets and key blocks).
        var mode: String
        /// normal, light, holiday, family, break, ramp, exams.
        var tone: String
        /// "Christmas Day · family", "Exam ramp · 18 days to go".
        var label: String?
        var fixed: [Key] = []
        var deadlines: [Key] = []
        var keyBlocks: [Key] = []
        var budgets = Budgets()
        /// Waking minutes left once fixed things are out.
        var free: Int
        /// Detailed days: how many blocks the proposal has, and how many breaks, transitions and free stretches
        /// the flow labels between them.
        var blocks: Int?
        var gaps: Int?
    }

    struct Outline: Codable, Equatable {
        var id: String
        var made: Date
        var from: String
        var to: String
        /// The last detailed day.
        var detailedTo: String
        var proposal: String?
        var days: [DayOutline]
        /// The goals it was shaped by ("CGPA ≥ 4.00", "a light final semester").
        var goals: [String]
        /// What Plain assumed and the owner should confirm.
        var assumptions: [String]
        var summary: String
    }

    struct Deadline: Equatable {
        var day: Date
        var title: String
        var kind: String
        var source: String
    }

    struct Inputs {
        var frames: [RangePlanner.Frame] = []
        var fixed: [RangePlanner.Fixed] = []
        var deadlines: [Deadline] = []
        var study: [StudyPlanner.Status] = []
        var examWindow: (Date, Date)?
        /// Tide Learn's budget per day, when Tide sent its weeks.
        var learnBudgets: [String: Int] = [:]
        /// Routines that recur (title, weekdays 1…7).
        var routines: [(title: String, days: [Int])] = []
        var goals: [String] = []
    }

    static func tone(_ day: Date, _ i: Inputs, _ r: RangePlanner.Rules) -> (String, String?) {
        let h = Holidays.on(day, rules: r)
        if let x = h.holiday {
            switch x.kind {
            case "family": return ("family", "\(x.title) · family")
            case "light": return ("light", "\(x.title) · lighter day")
            default: return ("holiday", "\(x.title) · public holiday")
            }
        }
        if let (a, b) = i.examWindow {
            let d = Calendar.current.startOfDay(for: day)
            if d >= Calendar.current.startOfDay(for: a) && d <= Calendar.current.startOfDay(for: b) { return ("exams", "Exams") }
            if let n = Calendar.current.dateComponents([.day], from: d, to: Calendar.current.startOfDay(for: a)).day, n > 0, n <= 21 {
                return ("ramp", "Exam ramp · \(n) day\(n == 1 ? "" : "s") to go")
            }
        }
        if let br = h.inBreak { return ("break", br.title) }
        return ("normal", nil)
    }

    /// The month: detailed days from the proposal, the rest from the inputs.
    static func outline(from: Date, days count: Int, proposal: RangeProposal?, inputs i: Inputs, rules r: RangePlanner.Rules, now: Date) -> Outline {
        let cal = Calendar.current
        let start = cal.startOfDay(for: from)
        let detailEnd = cal.date(byAdding: .day, value: r.detailDays - 1, to: start)!
        var out: [DayOutline] = []
        // Courses by how much they still need, for the coarse days' study focus: the most behind first, in turn.
        let courses = i.study.filter { $0.left > 0 }.sorted { a, b in
            a.status == b.status ? a.left > b.left : ["at risk", "behind", "on track"].firstIndex(of: a.status) ?? 3 < ["at risk", "behind", "on track"].firstIndex(of: b.status) ?? 3
        }
        var turn = 0
        for n in 0..<count {
            let d = cal.date(byAdding: .day, value: n, to: start)!
            let key = Day.key(d)
            let frame = i.frames.first { Day.key($0.day) == key }
            let (tone, label) = tone(d, i, r)
            let dayFixed = i.fixed.filter { Day.key($0.start) == key && $0.kind != .planned }.sorted { $0.start < $1.start }
            let busy = dayFixed.map { ($0.start, $0.end) }
            let free = frame.map { f in DayPlacer.free(busy, lo: f.lo, hi: f.hi).reduce(0) { $0 + RangePlanner.mins($1.0, $1.1) } } ?? 0
            var o = DayOutline(day: key, mode: d <= detailEnd && proposal != nil ? "detailed" : "coarse", tone: tone, label: label, free: free)
            o.fixed = dayFixed.filter { $0.kind != .meal }.map { f in
                Key(title: f.title, time: Day.hhmm(f.start), kind: f.kind == .routine ? (f.title.hasPrefix("Family") ? "family" : "routine") : f.kind.rawValue, source: f.why)
            }
            if let h = Holidays.on(d, rules: r).holiday { o.fixed.insert(Key(title: h.title, kind: "holiday", source: "Nigeria"), at: 0) }
            o.deadlines = i.deadlines.filter { cal.isDate($0.day, inSameDayAs: d) }.map { Key(title: $0.title, kind: $0.kind, source: $0.source) }
            for s in i.study where s.examKnown && s.exam == key && !o.deadlines.contains(where: { $0.title.contains(s.code) }) {
                o.deadlines.append(Key(title: "\(s.code) exam", kind: "exam", source: "Tide"))
            }
            if o.mode == "detailed", let p = proposal {
                let mine = p.blocks.filter { $0.day == key && $0.state != .dropped && !$0.anchor }
                for b in mine {
                    switch RangePlanner.bucket(b.kind) {
                    case .study: if b.taskID.hasPrefix("learn-") { o.budgets.learn += b.minutes } else { o.budgets.study += b.minutes }
                    case .work: o.budgets.work += b.minutes
                    case .personal: o.budgets.personal += b.minutes
                    }
                }
                o.blocks = mine.count
                o.keyBlocks = mine.sorted { $0.start < $1.start }.prefix(4).map { Key(title: $0.title, time: Day.hhmm($0.start), kind: $0.kind.rawValue) }
                o.gaps = p.flow.map { fl in fl.filter { $0.day == key }.count }
            } else if let f = frame {
                // Coarse: budgets from the rules, shaped by the season and what's free.
                let light = f.light
                var study = RangePlanner.cap(.study, on: d, r, examFrom: i.examWindow?.0, light: light)
                if tone == "ramp", let (a, _) = i.examWindow, let left = cal.dateComponents([.day], from: d, to: a).day {
                    // Up from the usual to the exam-season limit over the three weeks before.
                    let t = max(0, min(1, Double(21 - left) / 21))
                    study = Int(Double(r.studyMaxPerDay) + Double(r.studyMaxNearExams - r.studyMaxPerDay) * t)
                    study = Int(Double(study) * light)
                }
                var learn = i.learnBudgets[key] ?? (tone == "exams" ? r.learnMaxInExams : 60)
                if tone == "exams" || tone == "ramp" { learn = min(learn, r.learnMaxInExams) }
                learn = Int(Double(learn) * light)
                let workDay = r.workDays.contains(cal.component(.weekday, from: d)) && !f.noWork
                var work = workDay ? Int(Double(r.deepWorkPerDay) * light) : 0
                if tone == "exams" { work = min(work, 60) }
                // Never more than the day holds, with room to breathe (a third of the free time stays free).
                let room = Int(Double(free) * 0.67)
                let want = study + learn + work
                if want > room, want > 0 {
                    let k = Double(room) / Double(want)
                    study = Int(Double(study) * k / 5) * 5; learn = Int(Double(learn) * k / 5) * 5; work = Int(Double(work) * k / 5) * 5
                }
                o.budgets = Budgets(study: max(0, study), learn: max(0, learn), work: max(0, work),
                                    personal: tone == "family" ? RangePlanner.mins(Day.at(d, r.familyFrom) ?? d, Day.at(d, r.familyTo) ?? d) : 60)
                if study >= 30, !courses.isEmpty {
                    let c = courses[turn % courses.count]; turn += 1
                    o.keyBlocks.append(Key(title: "Study \(c.code) · \(Day.duration(min(study, max(c.perSession, 45))))", kind: "study"))
                }
                if learn >= 15 { o.keyBlocks.append(Key(title: "Tide Learn · \(Day.duration(learn))", kind: "learn")) }
                if work >= 30 { o.keyBlocks.append(Key(title: "Deep work · \(Day.duration(work))", kind: "work")) }
                for rt in i.routines where rt.days.contains(cal.component(.weekday, from: d)) {
                    o.keyBlocks.append(Key(title: rt.title, kind: "run"))
                }
            }
            out.append(o)
        }
        var assumptions: [String] = []
        if let br = Holidays.assumption(from: start, to: cal.date(byAdding: .day, value: count - 1, to: start)!, rules: r) {
            assumptions.append("I assumed \(br.title.lowercased()) runs \(br.from) to \(br.to). Tell me UNILAG's real dates and I'll use them.")
        }
        if i.examWindow == nil { assumptions.append("I don't know when the exams start, so there's no ramp yet.") }
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
        let deadlines = out.reduce(0) { $0 + $1.deadlines.count }
        let holidays = out.filter { ["family", "holiday"].contains($0.tone) }.count
        var summary = "\(count) days: \(min(r.detailDays, count)) in detail, \(max(0, count - r.detailDays)) as budgets"
        if deadlines > 0 { summary += ", \(deadlines) deadline\(deadlines == 1 ? "" : "s")" }
        if holidays > 0 { summary += ", \(holidays) holiday\(holidays == 1 ? "" : "s")" }
        if out.contains(where: { $0.tone == "ramp" }) { summary += ", exam ramp from \(Day.dayLabel(Day.date(out.first { $0.tone == "ramp" }!.day)!))" }
        return Outline(id: "m-\(f.string(from: now))", made: now, from: Day.key(start), to: out.last?.day ?? Day.key(start), detailedTo: Day.key(min(detailEnd, cal.date(byAdding: .day, value: count - 1, to: start)!)),
                       proposal: proposal?.id, days: out, goals: i.goals, assumptions: assumptions, summary: summary)
    }

    // MARK: Keeping

    static var url: URL { PlainPaths.file("month-plan.json") }
    static func load() -> Outline? { JSONFiles.load(Outline.self, from: url) }
    static func save(_ o: Outline) { JSONFiles.save(o, to: url) }

    static func json(_ o: Outline) -> String {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(o)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func describe(_ o: Outline) -> String {
        var lines = ["Month plan \(o.from) to \(o.to): \(o.summary). Detailed days are in proposal \(o.proposal ?? "none") (accept on the Calendar page)."]
        if !o.goals.isEmpty { lines.append("Shaped by: " + o.goals.joined(separator: "; ")) }
        for d in o.days {
            let label = Day.date(d.day).map(Day.dayLabel) ?? d.day
            var s = "\(label) [\(d.mode), \(d.tone)]"
            if let l = d.label { s += " \(l)" }
            s += ": study \(Day.duration(d.budgets.study)), Learn \(Day.duration(d.budgets.learn)), work \(Day.duration(d.budgets.work))"
            if !d.fixed.isEmpty { s += " · fixed: " + d.fixed.prefix(5).map { [$0.time, $0.title].compactMap { $0 }.joined(separator: " ") }.joined(separator: "; ") }
            if !d.deadlines.isEmpty { s += " · DUE: " + d.deadlines.map(\.title).joined(separator: "; ") }
            if !d.keyBlocks.isEmpty, d.mode == "coarse" { s += " · " + d.keyBlocks.map(\.title).joined(separator: ", ") }
            lines.append(s)
        }
        if !o.assumptions.isEmpty { lines.append("ASSUMED (ask the owner): " + o.assumptions.joined(separator: " ")) }
        return lines.joined(separator: "\n")
    }
}
