import Foundation

/// What the class chat and the course groups said about the owner's own classes, for the app to tell them at
/// once: a class cancelled, confirmed (holding), moved or given a new venue, and tests and deadlines announced.
/// Built from the captures (`PlanCapture`), kept to the courses on the owner's timetable, each with when the
/// class it touches starts (how soon decides whether it may wake them) and what a cancellation frees. `news`
/// and `day` are pure.
enum ClassNews {
    struct News: Codable, Equatable {
        var id: String
        var course: String
        /// cancelled, held, moved, venue, test or deadline.
        var status: String
        var title: String
        /// The class it touches (YYYY-MM-DD, HH:MM), when that's known from the message or the timetable.
        var day: String?
        var start: String?
        var end: String?
        var venue: String?
        /// When that class starts, so the app can tell how soon it is.
        var classStart: Date?
        /// What a cancellation frees: "Thu 3 Dec 16:30–18:00".
        var freed: String?
        var chat: String?
        var from: String
        var at: Date
        var quote: String
    }

    struct DayClass: Codable, Equatable {
        var course: String
        var title: String
        var start: String
        var end: String
        var venue: String?
        /// on (someone confirmed it, or it moved here), cancelled, or unconfirmed (only the timetable says so).
        var status: String
        /// Who said so and when: "Economics set 2k27, 21:05".
        var source: String?
        /// Anything due or tested in that course that day.
        var bring: [String]
    }

    static func norm(_ code: String) -> String { code.uppercased().replacingOccurrences(of: " ", with: "") }

    /// Whether a course is one the owner takes. With no timetable saved, every course counts (nothing to check
    /// against), so nothing is lost before the term is set up.
    static func registered(_ code: String?, term: SchoolTerm?) -> Bool {
        guard let code else { return false }
        guard let term, !term.courses.isEmpty else { return true }
        return term.courses.contains { norm($0.code) == norm(code) }
    }

    static func course(_ code: String, in term: SchoolTerm?) -> SchoolTerm.Course? {
        term?.courses.first { norm($0.code) == norm(code) }
    }

    /// The course's next class on or after `after`, within `days`: its start, end and room.
    static func nextSlot(_ code: String, term: SchoolTerm?, after: Date, days: Int = 7) -> (Date, Date, String?)? {
        guard let c = course(code, in: term) else { return nil }
        let cal = Calendar.current
        for offset in 0...days {
            guard let d = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: after)) else { continue }
            let wd = cal.component(.weekday, from: d)
            for s in c.slots.filter({ $0.weekday == wd }).sorted(by: { $0.start < $1.start }) {
                guard let a = Day.at(d, s.start), let b = Day.at(d, s.end), b > after else { continue }
                return (a, b, s.room)
            }
        }
        return nil
    }

    /// The class an item touches: the day and time it names, else that day's timetabled class, else (a
    /// cancellation without a day: "cancelled until next week") the next class after the message.
    static func touched(_ i: PlanCapture.Item, term: SchoolTerm?) -> (Date, Date?, String?)? {
        guard let code = i.course else { return nil }
        if let d = i.day.flatMap(Day.date) {
            if let t = i.time, let s = Day.at(d, t) {
                let e = i.end.flatMap { Day.at(d, $0) } ?? nextSlot(code, term: term, after: Calendar.current.startOfDay(for: d), days: 0).map { $0.1 }
                return (s, e, nil)
            }
            if let slot = nextSlot(code, term: term, after: Calendar.current.startOfDay(for: d), days: 0) { return (slot.0, slot.1, slot.2) }
            return nil
        }
        if i.kind == .classChange, let slot = nextSlot(code, term: term, after: i.at) { return (slot.0, slot.1, slot.2) }
        return nil
    }

    static func label(_ s: Date, _ e: Date?) -> String {
        PlanCapture.label(s) + " " + Day.hhmm(s) + (e.map { "–" + Day.hhmm($0) } ?? "")
    }

    /// The news worth telling now: the owner's own courses, from WhatsApp, said in the last `days` days.
    static func news(_ items: [PlanCapture.Item], term: SchoolTerm?, now: Date, days: Double = 3) -> [News] {
        items.compactMap { i in
            guard i.agent == "school", i.app == "WhatsApp", now.timeIntervalSince(i.at) < days * 86400,
                  [.classChange, .test, .deadline].contains(i.kind), registered(i.course, term: term), let code = i.course else { return nil }
            let status = i.kind == .test ? "test" : i.kind == .deadline ? "deadline" : (i.status ?? (i.cancelled == true ? "cancelled" : "moved"))
            let hit = touched(i, term: term)
            return News(id: i.id, course: code, status: status, title: i.title, day: hit.map { Day.key($0.0) } ?? i.day,
                        start: hit.map { Day.hhmm($0.0) } ?? i.time, end: hit?.1.map(Day.hhmm) ?? i.end, venue: i.place ?? hit?.2,
                        classStart: hit?.0, freed: status == "cancelled" ? hit.map { label($0.0, $0.1) } : nil,
                        chat: i.chat, from: i.from, at: i.at, quote: i.quote)
        }.sorted { $0.at < $1.at }
    }

    /// A day's classes: the timetable, with what the chats said about each (the latest word wins).
    static func day(_ d: Date, term: SchoolTerm?, items: [PlanCapture.Item]) -> [DayClass] {
        guard let term else { return [] }
        let key = Day.key(d)
        let said = items.filter { $0.agent == "school" && $0.kind == .classChange && registered($0.course, term: term) }
            .filter { i in touched(i, term: term).map { Day.key($0.0) } == key }
            .sorted { $0.at < $1.at }
        let due = items.filter { [.test, .deadline].contains($0.kind) && $0.day == key && registered($0.course, term: term) }
        func source(_ i: PlanCapture.Item) -> String { (i.chat ?? i.app) + ", " + Day.hhmm(i.at) }
        var out: [DayClass] = School.slots(term, on: d).filter { !School.skipping(term, $0.course.code, on: d) }.map { c, s in
            var x = DayClass(course: c.code, title: c.title, start: s.start, end: s.end, venue: s.room, status: "unconfirmed", source: nil, bring: [])
            if let last = said.last(where: { norm($0.course ?? "") == norm(c.code) }) {
                x.status = last.status == "cancelled" || last.cancelled == true ? "cancelled" : "on"
                if last.status == "moved", let t = last.time { x.start = t; if let e = last.end { x.end = e } }
                if let p = last.place { x.venue = p }
                x.source = source(last)
            }
            return x
        }
        // A class the chat put on a day the timetable doesn't have it.
        for i in said where i.status != "cancelled" && i.cancelled != true {
            guard let code = i.course, !out.contains(where: { norm($0.course) == norm(code) }), let t = i.time else { continue }
            out.append(DayClass(course: code, title: course(code, in: term)?.title ?? code, start: t, end: i.end ?? t, venue: i.place, status: "on", source: source(i), bring: []))
        }
        for k in out.indices {
            out[k].bring = due.filter { norm($0.course ?? "") == norm(out[k].course) }.map { $0.kind == .test ? "\($0.title) today" : $0.title }
        }
        return out.sorted { $0.start < $1.start }
    }

    static func json(_ news: [News], day: Date?, classes: [DayClass], revision: RangeProposal?) -> String {
        let iso = ISO8601DateFormatter()
        func dict(_ n: News) -> [String: Any] {
            var d: [String: Any] = ["id": n.id, "course": n.course, "status": n.status, "title": n.title, "from": n.from,
                                    "at": iso.string(from: n.at), "quote": n.quote]
            for (k, v) in [("day", n.day), ("start", n.start), ("end", n.end), ("venue", n.venue), ("freed", n.freed), ("chat", n.chat)] { if let v { d[k] = v } }
            if let s = n.classStart { d["classStart"] = iso.string(from: s) }
            return d
        }
        var out: [String: Any] = ["news": news.map(dict)]
        if let day {
            out["day"] = Day.key(day)
            out["classes"] = classes.map { c -> [String: Any] in
                var d: [String: Any] = ["course": c.course, "title": c.title, "start": c.start, "end": c.end, "status": c.status, "bring": c.bring]
                if let v = c.venue { d["venue"] = v }
                if let s = c.source { d["source"] = s }
                return d
            }
        }
        if let r = revision { out["revision"] = ["id": r.id, "headline": r.headline ?? "", "state": r.revisionState ?? "pending"] }
        let data = (try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

enum ClassNewsWatch {
    static var lastScan: Date?
}

extension WrenTools {
    static let classNews: [WrenTool] = [
        WrenTool(name: "class_news", summary: "What the class chat and course groups said about the owner's own classes in the last 3 days (cancelled, holding, moved, new venue, tests, deadlines), each with the class it touches and what a cancellation frees; with day, that day's classes (on, cancelled or unconfirmed, venue, anything to bring). JSON. fresh reads the chats now (at most once a minute) and re-checks the plan when a class changed.",
                 args: [("day?", "today, tomorrow or YYYY-MM-DD for that day's classes"), ("fresh?", "true to read the chats now")]) { p, a in
            let now = Date()
            var revision: RangeProposal? = Planner.watchedPlan(now: now)?.pending
            if a.bool("fresh", default: false), ClassNewsWatch.lastScan.map({ now.timeIntervalSince($0) >= 60 }) ?? true {
                ClassNewsWatch.lastScan = now
                let before = Set(PlanCapture.load().map(\.id))
                await p.captureScan(now: now, force: true)
                let added = PlanCapture.load().filter { !before.contains($0.id) && $0.kind == .classChange }
                // A class that changed changes the plan: the revision cites the message.
                if !added.isEmpty { revision = await p.revisePlan(now: now, force: true) ?? revision }
            }
            let term = School.load()
            let items = PlanCapture.load()
            let d: Date? = a.s("day").isEmpty ? nil : a.s("day") == "today" ? now
                : a.s("day") == "tomorrow" ? Calendar.current.date(byAdding: .day, value: 1, to: now) : Day.date(a.s("day"))
            return .read(ClassNews.json(ClassNews.news(items, term: term, now: now), day: d,
                                        classes: d.map { ClassNews.day($0, term: term, items: items) } ?? [], revision: revision))
        },
    ]
}
