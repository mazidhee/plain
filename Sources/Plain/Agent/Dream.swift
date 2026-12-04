import Foundation

// The two habits that make an always-on assistant feel alive (from how OpenClaw and the other
// always-on bots work): a nightly "dream" that turns the day's raw record into a daily note and lasting
// memory, and a heartbeat that has Wren look at the day on its own every couple of hours.

enum DailyNotes {
    static var folder: URL {
        let d = PlainPaths.file("notes")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func url(_ day: String) -> URL { folder.appendingPathComponent("\(day).md") }
    static func read(_ day: String) -> String? { try? String(contentsOf: url(day), encoding: .utf8) }
    /// Notes never keep a private topic, even from a day the owner asked about one.
    static func write(_ day: String, _ text: String) { try? PrivateTopics.redactLines(text).write(to: url(day), atomically: true, encoding: .utf8) }

    /// Days whose note mentions every word of the query, newest first, with the matching lines.
    static func search(_ query: String, limit: Int = 8) -> [(day: String, lines: [String])] {
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 2 }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".md") }.sorted(by: >)
        var out: [(String, [String])] = []
        for n in names {
            guard let read = try? String(contentsOf: folder.appendingPathComponent(n), encoding: .utf8) else { continue }
            let text = PrivateTopics.redact(read)
            let low = text.lowercased()
            guard words.isEmpty || words.allSatisfy(low.contains) else { continue }
            let hits = text.split(separator: "\n").map(String.init).filter { l in words.contains { l.lowercased().contains($0) } }
            out.append((String(n.dropLast(3)), Array((hits.isEmpty ? text.split(separator: "\n").map(String.init) : hits).prefix(6))))
            if out.count >= limit { break }
        }
        return out
    }
}

enum Dream {
    struct Answer: Decodable {
        var note: String
        var add: [String]?
        var drop: [String]?
        var people: [PersonNote]?
        struct PersonNote: Decodable { var name: String; var relation: String?; var note: String?; var topic: String? }
    }

    static let system = """
    You are Wren's memory. Once a night you look back at the user's day and write two things.
    1. "note": the daily note, Markdown, under 200 words: what was planned, what really happened (done, \
       slipped, moved), what they ate, studied and worked on, how they felt or what they said mattered, and \
       anything to follow up. Facts only, from what's given.
    2. Lasting lessons for planning, only when the day showed something new or corrected something old: "add" \
       (short lines like "Overestimates morning focus: deep work slips before 10" or "Cooks jollof on Sundays, \
       takes ~50 min"), and "drop" (lines of the current memory, copied exactly, that are now wrong or \
       replaced). Also drop lines tied to a date or event that has now passed ("until the assessment on 25 Nov" \
       once it's after 25 Nov), and if part of such a line still holds, add it back without the date. Most nights \
       add 0-2. Never add one-off events or anything already there.
    3. "people": people who came up that day (messages, meetings, the chat), each {name, relation (if clear, e.g. \
       "manager at Rank"), note (one line worth remembering about them), topic (what you last talked about)}. Only \
       real people, never yourself.
    Memory should also know the shape of their life and work: current projects, what they're applying to, who they \
    work with. Add such a line when the day shows it and it isn't there yet.
    Answer with JSON only: {"note","add","drop","people"}.
    """

    /// Once a night, on the first tick after 3am, for the day before.
    static func runIfDue(_ p: Planner, now: Date = Date()) {
        let cal = Calendar.current
        guard cal.component(.hour, from: now) >= 3, UserDefaults.standard.object(forKey: "dreamOn") as? Bool ?? true else { return }
        let yesterday = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))!
        let key = Day.key(yesterday)
        guard UserDefaults.standard.string(forKey: "dreamedFor") != key else { return }
        UserDefaults.standard.set(key, forKey: "dreamedFor")
        Task { await dream(about: yesterday, planner: p) }
    }

    @discardableResult
    static func dream(about day: Date, planner p: Planner) async -> Answer? {
        let key = Day.key(day)
        let cal = Calendar.current
        let (memory, plan, said) = await MainActor.run { () -> ([String], DayPlan?, [String]) in
            let msgs = p.chats.flatMap(\.messages) + p.messages
            var seen = Set<UUID>()
            let today = msgs.filter { cal.isDate($0.at, inSameDayAs: day) && seen.insert($0.id).inserted }.sorted { $0.at < $1.at }
            return (p.memory.lines, p.store.load(key), today.suffix(40).map { "\($0.role == .me ? "User" : "Wren") \(Day.hhmm($0.at)): \($0.text.prefix(400))" })
        }
        var prompt = "Day: \(key). Today is \(Day.key(Date())).\n\nCurrent memory:\n" + (memory.isEmpty ? "(empty)" : memory.map { "- \($0)" }.joined(separator: "\n"))
        if let plan {
            prompt += "\n\nThe plan:\n" + plan.blocks.filter { $0.state != .removed }.map { "- \(Day.hhmm($0.start))–\(Day.hhmm($0.end)) [\($0.kind.rawValue)] \($0.title)\($0.isDone ? " ✓ done" : "")" }.joined(separator: "\n")
        }
        prompt += "\n\nWhat they worked on (code sessions, commits, terminal, pages):\n" + WorkContext.summary(hours: 24, now: cal.date(byAdding: .day, value: 1, to: day)!)
        prompt += "\n\nPeople they know already:\n" + People.context(limit: 15)
        prompt += "\n\nWhat happened on the Mac:\n" + MacJournal.context(days: 1, before: cal.date(byAdding: .day, value: 1, to: day)!)
        if let s = try? await TideAPI.sessions(from: day) {
            let mine = s.filter { cal.isDate($0.start, inSameDayAs: day) }
            prompt += "\n\nStudy in Tide: " + (mine.isEmpty ? "none" : mine.map { "\($0.minutes) min \($0.label ?? $0.activity)" }.joined(separator: "; "))
        }
        prompt += "\n\nConversation with Wren that day:\n" + (said.isEmpty ? "(none)" : said.joined(separator: "\n"))
        do {
            let raw = try await ClaudeCLI.ask(prompt, system: system, model: "sonnet", purpose: "dream")
            guard let data = ClaudeCLI.extractJSON(raw), let a = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
            DailyNotes.write(key, "# \(key)\n\n" + a.note.trimmingCharacters(in: .whitespacesAndNewlines) + "\n")
            await MainActor.run {
                let drop = Set((a.drop ?? []).map { $0.trimmingCharacters(in: .whitespaces) })
                if !drop.isEmpty { p.memory.lines = p.memory.lines.filter { !drop.contains($0) } }
                let add = (a.add ?? []).filter { !$0.isEmpty }
                if !add.isEmpty { p.memory.learn(add, from: "the night after \(Day.dayLabel(day))") }
                People.refresh(mail: p.mail)
                for x in a.people ?? [] { People.upsert(name: x.name, relation: x.relation, note: x.note, topic: x.topic, talked: day) }
            }
            DreamRecord.save(DreamRecord(day: key, added: (a.add ?? []).filter { !$0.isEmpty }, dropped: a.drop ?? [], made: Date()))
            ClaudeCLI.log("dreamed about \(key): +\(a.add?.count ?? 0) -\(a.drop?.count ?? 0)")
            return a
        } catch {
            ClaudeCLI.log("dream failed: \(error)")
            return nil
        }
    }
}

enum Heartbeat {
    static let every: TimeInterval = 2 * 3600

    /// Every two hours while they're up (from waking to the wind-down), Wren takes a look at the day
    /// by itself: a check-back that stays quiet when all is on track.
    static func tick(_ p: Planner, now: Date = Date()) {
        guard UserDefaults.standard.object(forKey: "heartbeatOn") as? Bool ?? true else { return }
        let day = Calendar.current.startOfDay(for: now)
        let prof = p.profile
        guard let wake = Day.at(day, prof.wake), let bed = Day.at(day, prof.bed) else { return }
        let windDown = bed.addingTimeInterval(-Double(prof.windDownMinutes) * 60)
        guard now > wake.addingTimeInterval(3600), now < windDown else { return }
        let last = UserDefaults.standard.object(forKey: "lastHeartbeat") as? Date ?? .distantPast
        guard now.timeIntervalSince(last) >= every else { return }
        // A check-back Wren set itself in the next hour does the job.
        if CheckBacks.pending.contains(where: { $0.at.timeIntervalSince(now) < 3600 }) { return }
        UserDefaults.standard.set(now, forKey: "lastHeartbeat")
        CheckBacks.add(at: now, note: "Regular look at the day: is the current block happening, has a meal been missed, did anything new come in (class chat, mail, Teams) that changes the plan?")
    }
}


/// What the last dream changed in memory, so the morning brief can show it with Undo.
struct DreamRecord: Codable, Equatable {
    var day: String
    var added: [String]
    var dropped: [String]
    var made: Date
    var undone: [String] = []

    static var url: URL { PlainPaths.file("dream-last.json") }
    static func load() -> DreamRecord? { JSONFiles.load(DreamRecord.self, from: url) }
    static func save(_ r: DreamRecord) { JSONFiles.save(r, to: url) }

    /// Puts a change back: an added line is forgotten, a dropped line remembered again.
    static func undo(_ line: String, memory: WrenMemory) {
        guard var r = load() else { return }
        if r.added.contains(line) { memory.lines = memory.lines.filter { $0 != line } }
        else if r.dropped.contains(line) { memory.learn([line], from: "you, undoing the night's change") }
        r.undone.append(line)
        save(r)
    }
}
