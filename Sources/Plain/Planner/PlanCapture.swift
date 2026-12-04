import Foundation

/// What the user's chats add to the plan: test dates, assignment deadlines and class moves posted in the class
/// channel and the course groups on WhatsApp, and requests made to the user on Teams. Each becomes a proposed
/// to-do, deadline or event with where it came from, offered for a yes: nothing goes into Things or the
/// calendar until the user accepts it. Parsing is plain code on the message text (no model, nothing leaves the
/// Mac); `parse` is pure.
enum PlanCapture {
    struct Item: Codable, Equatable, Identifiable {
        enum Kind: String, Codable { case test, deadline, classChange, request, meetingMove }
        var id: String
        var kind: Kind
        /// What it would be called in Things or on the calendar.
        var title: String
        var course: String?
        /// The day (YYYY-MM-DD) and time (HH:MM) it names, when it names them.
        var day: String?
        var time: String?
        /// When a range is given ("08:00–10:00"), where it ends.
        var end: String?
        var place: String?
        var cancelled: Bool?
        /// For a class: cancelled, held (confirmed it's on), moved or venue (where it is changed).
        var status: String?
        /// How it's handed in ("by email", "on the portal").
        var how: String?
        /// Where it came from.
        var app: String
        var chat: String?
        var from: String
        var at: Date
        var quote: String
        /// Opens the app it came from.
        var link: String?
        /// school or work: the agent whose job it is.
        var agent: String
        /// pending, accepted, dismissed.
        var state: String?
        var found: Date?

        var isPending: Bool { (state ?? "pending") == "pending" }
    }

    // MARK: Parsing

    static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
        }
    }
    static func first(_ pattern: String, _ text: String) -> [String]? { matches(pattern, text).first }
    static func has(_ pattern: String, _ text: String) -> Bool { first(pattern, text) != nil }

    /// The day a message names, read against when it was sent: "7 Dec", "Dec 7th", "7/12", "next Mon",
    /// "Thursday", "tomorrow". A written date wins over a weekday.
    static func day(in text: String, sent: Date) -> Date? {
        let cal = Calendar.current
        let sentDay = cal.startOfDay(for: sent)
        let year = cal.component(.year, from: sent)
        func make(_ d: Int, _ m: Int, _ y: Int?) -> Date? {
            guard (1...31).contains(d), (1...12).contains(m) else { return nil }
            var c = DateComponents(); c.year = y ?? year; c.month = m; c.day = d
            guard let date = cal.date(from: c), cal.component(.day, from: date) == d else { return nil }
            // A date without a year that's well behind the message means next year's.
            if y == nil, date < cal.date(byAdding: .day, value: -60, to: sentDay)! { return cal.date(byAdding: .year, value: 1, to: date) }
            return date
        }
        let mon = "(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\\.?"
        if let m = first("\\b(\\d{1,2})(?:st|nd|rd|th)?\\s+(?:of\\s+)?\(mon)(?:,?\\s+(\\d{4}))?", text),
           let d = Int(m[1]), let mi = months.firstIndex(of: String(m[2].lowercased().prefix(3))) {
            if let x = make(d, mi + 1, Int(m[3])) { return x }
        }
        if let m = first("\\b\(mon)\\s+(\\d{1,2})(?:st|nd|rd|th)?\\b(?:,?\\s+(\\d{4}))?", text),
           let d = Int(m[2]), let mi = months.firstIndex(of: String(m[1].lowercased().prefix(3))) {
            if let x = make(d, mi + 1, Int(m[3])) { return x }
        }
        // 7/12 or 07/12/2026: day first, as written in Nigeria and the UK. Not times (16:30) or fractions in words.
        if let m = first("(?<![\\d:])(\\d{1,2})/(\\d{1,2})(?:/(\\d{2,4}))?(?![\\d:])", text), let d = Int(m[1]), let mo = Int(m[2]) {
            let y = Int(m[3]).map { $0 < 100 ? 2000 + $0 : $0 }
            if let x = make(d, mo, y) { return x }
        }
        let lower = text.lowercased()
        if has("\\btoday\\b|\\btonight\\b|\\bthis (morning|afternoon|evening)\\b", lower) { return sentDay }
        if has("\\btomorrow\\b|\\btmrw?\\b|\\btmr\\b", lower) { return cal.date(byAdding: .day, value: 1, to: sentDay) }
        if let m = first("\\b(next\\s+|this\\s+|on\\s+|by\\s+)?(sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)(day|nesday|rsday|urday|sday)?\\b", lower),
           let wi = weekdays.firstIndex(of: String(m[2].prefix(3))) {
            let target = wi + 1
            let today = cal.component(.weekday, from: sentDay)
            var ahead = (target - today + 7) % 7
            if m[1].trimmingCharacters(in: .whitespaces) == "next", ahead == 0 { ahead = 7 }
            return cal.date(byAdding: .day, value: ahead, to: sentDay)
        }
        return nil
    }

    /// "16:30", "4:30pm", "4pm", "23:49" (not "7 Dec" or a room number). The first time and, for a range, the end.
    static func times(in text: String) -> (String, String?)? {
        func norm(_ h: Int, _ m: Int, _ ap: String) -> String? {
            var h = h
            let ap = ap.lowercased()
            if ap.hasPrefix("p"), h < 12 { h += 12 }
            if ap.hasPrefix("a"), h == 12 { h = 0 }
            guard (0...23).contains(h), (0...59).contains(m) else { return nil }
            return String(format: "%02d:%02d", h, m)
        }
        let t = "(\\d{1,2})(?:[:.](\\d{2}))?\\s*(am|pm|a\\.m\\.|p\\.m\\.)?"
        for m in matches("(?<![\\d/])\(t)\\s*(?:-|–|to|till|until)\\s*\(t)(?![\\d/])", text) {
            guard let h1 = Int(m[1]), let h2 = Int(m[4]) else { continue }
            let ap2 = m[6], ap1 = m[3].isEmpty ? ap2 : m[3]
            guard !m[2].isEmpty || !ap1.isEmpty, !m[5].isEmpty || !ap2.isEmpty else { continue }
            if let a = norm(h1, Int(m[2]) ?? 0, ap1), let b = norm(h2, Int(m[5]) ?? 0, ap2) { return (a, b) }
        }
        for m in matches("(?<![\\d/])(\\d{1,2})[:.](\\d{2})\\s*(am|pm)?(?![\\d/])", text) {
            if let h = Int(m[1]), let mi = Int(m[2]), let a = norm(h, mi, m[3]) { return (a, nil) }
        }
        for m in matches("(?<![\\d/])(\\d{1,2})\\s*(am|pm)\\b", text) {
            if let h = Int(m[1]), let a = norm(h, 0, m[2]) { return (a, nil) }
        }
        return nil
    }

    /// A course code in the text ("ECN 451", "ecn451"), else in the group's name.
    static func course(in text: String, chat: String?) -> String? {
        for source in [text, chat ?? ""] {
            if let m = first("\\b([A-Za-z]{3})\\s?(\\d{3})\\b", source) { return "\(m[1].uppercased()) \(m[2])" }
        }
        return nil
    }

    static func place(in text: String) -> String? {
        let lower = text.lowercased()
        if lower.contains("zoom") { return "Zoom" }
        if lower.contains("google meet") || lower.contains("meet.google") { return "Google Meet" }
        if has("\\bms teams\\b|\\bon teams\\b|\\bvia teams\\b", lower) { return "Teams" }
        if has("\\bonline\\b|\\bvirtual(ly)?\\b", lower) { return "online" }
        if let m = first("\\bvenue\\s*(?:is|:|-)?\\s*([A-Za-z0-9][A-Za-z0-9 ]{1,24}?)(?:[,.;!\\n]|$| on | at | by )", text) { return m[1].trimmingCharacters(in: .whitespaces) }
        if let m = first("\\b(R\\d{3}|LT\\s?\\d+|Room\\s+\\w+|Hall\\s+\\w+|Lecture Theatre\\s+\\w+)\\b", text) { return m[1] }
        return nil
    }

    static func how(in text: String) -> String? {
        let lower = text.lowercased()
        if has("\\b(by|via|through|to my|on) e-?mail\\b|\\bsend (it )?to .*@", lower) { return "by email" }
        if has("\\bportal\\b|\\blms\\b|\\bmoodle\\b|\\bgoogle classroom\\b", lower) { return "on the portal" }
        if has("\\bhard ?copy\\b|\\bsubmit (it )?in class\\b", lower) { return "hard copy" }
        return nil
    }

    /// "Thu 3 Dec": titles are kept, so they never say "today".
    static func label(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEE d MMM"
        return f.string(from: d)
    }

    static func stableID(_ parts: [String]) -> String {
        var h: UInt64 = 14695981039346656037
        for b in parts.joined(separator: "|").utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return "c-" + String(h, radix: 36)
    }

    /// What one message adds to the plan, if anything: at most one item, the clearest.
    /// `requests`: read requests to the user (Teams); class channels only give tests, deadlines and class moves.
    /// `me`: the user's names, so a request in a group or channel counts only when it names them.
    static func parse(_ text: String, sent: Date, app: String, chat: String?, from: String, agent: String, requests: Bool = false, me: [String] = []) -> Item? {
        let clean = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 8, clean.count <= 1500 else { return nil }
        let lower = clean.lowercased()
        let when = day(in: clean, sent: sent)
        let time = times(in: clean)
        let code = course(in: clean, chat: chat)
        let quote = String(clean.prefix(280))
        // WhatsApp sometimes gives an id instead of a name.
        let from = has("^[A-Za-z0-9+/=_-]{16,}$", from) ? "someone in the group" : from
        func item(_ kind: Item.Kind, _ title: String, place: String? = nil, cancelled: Bool? = nil, how: String? = nil) -> Item {
            Item(id: stableID([app, chat ?? "", from, String(Int(sent.timeIntervalSince1970)), kind.rawValue]), kind: kind, title: title, course: code,
                 day: when.map(Day.key), time: time?.0, end: nil, place: place, cancelled: cancelled, status: nil, how: how, app: app, chat: chat, from: from, at: sent,
                 quote: quote, link: app.hasPrefix("Teams") ? "msteams://" : "whatsapp://", agent: agent, state: "pending", found: nil)
        }
        let isClass = has("\\b(class|classes|lecture|lectures|tutorial|lecture|seminar)\\b", lower)
        let moved = has("\\b(moved|moving|shifted|rescheduled|postponed|brought forward|now holds?|will (now )?hold|will now be|now be held|changed to|instead)\\b", lower)
        let cancelled = has("\\b(cancel+ed|cancel+ing|won'?t hold|will not hold|not holding|no class|no lecture)\\b", lower)
        let test = first("\\b(test|quiz|mid-?sem(?:ester)?(?: exam)?|c\\.?a\\.?\\s?test|exam)\\b", lower)
        let work = has("\\b(assignments?|term paper|essay|project|report|homework|coursework|submission|form)\\b", lower)
        let due = work && has("\\b(due|deadline|submit|submitted|submission|sent|send|hand in|latest|on or before|before|by|closes?|fill)\\b", lower)

        // A class moved, cancelled, confirmed or given a new venue: needs a class word or a course code (a code
        // alone only when the message isn't about a test or a piece of work), and a when or a where.
        let reschedule = has("\\b(moved|moving|shifted|rescheduled|postponed|brought forward|changed to|instead|now holds?|now be held|will now)\\b", lower)
        let holding = has("\\b(holding|will hold|holds|is on|is still on|will (still )?(take place|be held)|takes place|confirmed)\\b", lower)
        let venue = has("\\b(new venue|venue|now in|now at)\\b", lower) && place(in: clean) != nil
        let classy = isClass || (code != nil && test == nil && !work)
        if classy, cancelled || reschedule || holding || venue, cancelled || when != nil || time != nil || place(in: clean) != nil {
            let what = code ?? "Class"
            let p = place(in: clean)
            let at = [when.map(label), time.map { t in t.1.map { "\(t.0)–\($0)" } ?? t.0 }].compactMap { $0 }.joined(separator: " ")
            var i: Item
            if cancelled && !reschedule {
                i = item(.classChange, "\(what) cancelled" + (when.map { " \(label($0))" } ?? ""), cancelled: true)
                i.status = "cancelled"
            } else if reschedule {
                let title = "\(what) moved" + (p.map { " to \($0)" } ?? "") + (at.isEmpty ? "" : (p == nil ? " to " : ", ") + at)
                i = item(.classChange, title, place: p)
                i.status = "moved"
            } else if holding {
                i = item(.classChange, "\(what) is holding" + (at.isEmpty ? "" : " \(at)") + (p.map { ", \($0)" } ?? ""), place: p)
                i.status = "held"
            } else {
                i = item(.classChange, "\(what) venue: \(p ?? "changed")" + (at.isEmpty ? "" : ", \(at)"), place: p)
                i.status = "venue"
            }
            if let end = time?.1 { i.end = end }
            return i
        }
        // A meeting moved or cancelled (Teams, mail): "moved the sync to 15:00", "standup is now 3pm".
        let meeting = first("\\b(sync|stand-?up|meeting|call|1:1|one-on-one|demo|review|check-?in|catch-?up|retro|huddle)\\b", lower)
        if !isClass, let mw = meeting, moved || cancelled || has("\\b(push|pushed|move|is now|now at)\\b", lower), cancelled || time != nil {
            let word = mw[1].lowercased()
            let who = from.components(separatedBy: " · ").first ?? from
            let title = cancelled && !moved ? "\(word.prefix(1).uppercased() + word.dropFirst()) cancelled" + (when.map { " \(label($0))" } ?? "")
                : "\(word.prefix(1).uppercased() + word.dropFirst()) moved to " + [when.map(label), time?.0].compactMap { $0 }.joined(separator: " ")
            var i = item(.meetingMove, title, place: place(in: clean), cancelled: cancelled && !moved ? true : nil)
            i.from = who
            i.course = word
            return i
        }
        // A test date.
        if let t = test, when != nil, !has("\\b(results?|scores?|graded|marks)\\b", lower) {
            let word = t[1].lowercased().hasPrefix("quiz") ? "quiz" : t[1].lowercased().hasPrefix("exam") ? "exam" : "test"
            return item(.test, [code, word].compactMap { $0 }.joined(separator: " "), place: place(in: clean))
        }
        // An assignment or submission deadline.
        // A polite ask to the owner ("could you send the report by Friday") is a request, not a class deadline.
        let asked = requests && has("\\b(can you|could you|would you|can u|could u|pls|please|plz|kindly|need you to)\\b", lower)
        if due, when != nil, !asked {
            let h = how(in: clean)
            if !has("\\b(assignments?|term paper|essay|project|report|homework|coursework)\\b", lower), let f = first("\\bthe ([\\w' ]{3,40}?) form\\b", clean) {
                return item(.deadline, "Fill out the \(f[1]) form", how: h)
            }
            let thing = has("\\bterm paper\\b", lower) ? "term paper" : has("\\bessay\\b", lower) ? "essay" : has("\\bproject\\b", lower) ? "project"
                : has("\\breport\\b", lower) ? "report" : "assignment"
            return item(.deadline, "Submit " + [code, thing].compactMap { $0 }.joined(separator: " ") + (h.map { " (\($0))" } ?? ""), how: h)
        }
        // A request to the user (Teams): a sentence that asks them to do something. In a group or channel
        // ("Name: …") only when it names them.
        if requests {
            var body = clean
            if let m = first("^([\\p{Lu}][\\p{L} .'-]{1,40}):\\s+", body) {
                let names = me.map { $0.lowercased() }.filter { $0.count >= 3 }
                guard names.contains(where: { has("\\b\(NSRegularExpression.escapedPattern(for: $0))\\b", lower) }) else { return nil }
                body = String(body.dropFirst(m[0].count))
            }
            let ask = "\\b(can you|could you|would you|can u|could u|pls|please|plz|kindly|need you to|i need you|you need to|make sure you)\\b"
            let verbs = "\\b(send|share|review|check|update|fix|raise|look|prepare|submit|join|add|create|make|call|reply|respond|approve|sign|fill|test|confirm|merge|deploy|schedule|book|draft|write|finish|complete|upload|push|resolve|handle|help|attend|present)\\b"
            let sentences = matches("[^.!?\\n]+[.!?]?", body).map { $0[0].trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard var title = sentences.first(where: { has(ask, $0) && has(verbs, $0) && !has("\\b(let me know|keep me posted|thank)", $0.lowercased()) }) else { return nil }
            title = title.replacingOccurrences(of: "^(hi|hey|hello|morning|good morning)[^,]*,\\s*", with: "", options: [.regularExpression, .caseInsensitive])
            title = title.replacingOccurrences(of: "^(@?[\\p{Lu}][\\p{L}]+\\s*,\\s*)", with: "", options: .regularExpression)
            for n in me where n.count >= 3 {
                title = title.replacingOccurrences(of: "^@?\(NSRegularExpression.escapedPattern(for: n))[,:]?\\s+", with: "", options: [.regularExpression, .caseInsensitive])
            }
            title = title.replacingOccurrences(of: "^(please|pls|plz|kindly)[,]?\\s+(can|could|would) you\\s+|^(can|could|would) you( please| kindly)?\\s+|^(please|pls|plz|kindly)[,]?\\s+",
                                               with: "", options: [.regularExpression, .caseInsensitive])
            title = title.trimmingCharacters(in: CharacterSet(charactersIn: " ?.!"))
            if title.count > 90 { title = String(title.prefix(87)) + "…" }
            guard title.count >= 6 else { return nil }
            let who = from.components(separatedBy: " · ").first ?? from
            return item(.request, title.prefix(1).uppercased() + title.dropFirst() + " (\(who))")
        }
        return nil
    }

    // MARK: Keeping

    static var url: URL { PlainPaths.file("captures.json") }
    static func load() -> [Item] { JSONFiles.load([Item].self, from: url) ?? [] }
    static func save(_ items: [Item]) { JSONFiles.save(Array(items.sorted { $0.at > $1.at }.prefix(200)), to: url) }

    /// New items in: the same message never twice, and one item per thing (several reminders of the same test
    /// are one test). Past ones that were never answered fall away.
    static func merge(_ old: [Item], _ new: [Item], now: Date) -> [Item] {
        var out = old.filter { i in
            guard i.isPending, let d = i.day.flatMap(Day.date) else { return true }
            return d >= Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: now))!
        }
        for var i in new.sorted(by: { $0.at < $1.at }) {
            if out.contains(where: { $0.id == i.id }) { continue }
            if i.kind != .request, out.contains(where: { $0.kind == i.kind && $0.course == i.course && $0.day == i.day && $0.day != nil && $0.title == i.title }) { continue }
            if i.kind == .request, out.contains(where: { $0.kind == .request && $0.title == i.title }) { continue }
            if let d = i.day.flatMap(Day.date), d < Calendar.current.startOfDay(for: now) { continue }
            i.found = i.found ?? now
            out.append(i)
        }
        return out
    }

    /// Reads the class channel and course groups on WhatsApp and Teams since the last look. Read-only.
    static func scan(planner p: Planner, since: Date, now: Date = Date()) async -> [Item] {
        var found: [Item] = []
        let chosen = await MainActor.run { p.classChannel }
        let chats = ([Channels.classChannel(chosen: chosen)].compactMap { $0 } + Channels.courseGroups())
        for chat in Array(NSOrderedSet(array: chats)) as? [String] ?? chats {
            for n in Channels.whatsapp(chat: chat, since: since, limit: 80) ?? [] where n.from != "You" {
                if let i = parse(n.text, sent: n.at, app: "WhatsApp", chat: chat, from: n.from, agent: "school") { found.append(i) }
            }
        }
        let (accounts, name) = await MainActor.run { (p.mailAccounts, p.identity.userName) }
        let me = name.split(separator: " ").map(String.init)
        for n in Channels.teams(since: since, accounts: accounts).notes {
            let who = n.from.components(separatedBy: " · ").first ?? n.from
            if let i = parse(n.text, sent: n.at, app: "Teams", chat: nil, from: who, agent: "work", requests: true, me: me) { found.append(i) }
        }
        // Mail waiting on the owner: what the subject and the start of the message say.
        for m in await MainActor.run(body: { p.agentMail }) where m.received >= since {
            if let i = parse("\(m.subject). \(m.snippet)", sent: m.received, app: "Mail", chat: nil, from: m.from, agent: "work", requests: true, me: me) { found.append(i) }
        }
        return found
    }

    static func describe(_ i: Item) -> String {
        let when = [i.day.flatMap(Day.date).map(Day.dayLabel), i.time].compactMap { $0 }.joined(separator: " ")
        let from = i.app + (i.chat.map { " · \($0)" } ?? "") + " · \(i.from), \(Day.dayLabel(i.at)) \(Day.hhmm(i.at))"
        let offer: String
        switch i.kind {
        case .test: offer = "a to-do to prepare, due \(when)"
        case .deadline: offer = "a to-do with the deadline \(when)"
        case .classChange: offer = i.cancelled == true ? "the class taken off the plan" : "an event at the new time"
        case .request: offer = "a to-do" + (when.isEmpty ? "" : " due \(when)")
        case .meetingMove: offer = i.cancelled == true ? "the time freed on the plan" : "the plan moved around the new time"
        }
        return "[\(i.agent)] \(i.title)\(when.isEmpty ? "" : ", \(when)") → \(offer). From \(from): \"\(i.quote.prefix(160))\" id=\(i.id)"
    }
}
