import Foundation

/// Phase 4: Sharp, Calm Proactivity
/// 1. `MacContextWatch` — Context-aware gentle accountability ("what are you working on?")
/// 2. `AttentionGovernor` — Focus-aware interrupt budget (deliver now / hold until break / fold into brief)
/// 3. `HybridCapture` — Thread-aware fast-model extraction for casual messages regex misses + Open Loops
/// 4. `PreSessionPrep` — 15-minute walk-in prep cards before meetings, classes and study blocks
/// 5. `WeeklyBrief` + `OverrideLearner` — Weekly briefing + learning from human overrides
enum MacContextWatch {
    enum Assessment: Equatable {
        case onTrack
        case productivePivot(actualActivity: String, minutes: Int, prompt: String, options: [WrenQuestion.Option])
        case distraction(appOrSite: String, minutes: Int, prompt: String)
    }

    static let studyApps: Set<String> = ["tide", "preview", "obsidian", "notion", "notes", "anki", "books", "pdf expert", "goodnotes", "kindle"]
    static let workApps: Set<String> = ["xcode", "code", "visual studio code", "cursor", "terminal", "iterm2", "warp", "ghostty", "microsoft teams", "slack", "mail", "linear", "figma", "datagrip", "tableplus"]
    static let distractionApps: Set<String> = ["music", "tv", "netflix", "discord", "steam", "reddit"]

    /// Compares the active planned block against the owner's actual Mac activity over the last `windowMinutes`.
    static func assess(activeBlock: PlanBlock, appMinutes: [(name: String, minutes: Int)],
                       tideStudyingNow: String? = nil, activeCodeProject: String? = nil,
                       frontDistractionSite: String? = nil, windowMinutes: Int = 25) -> Assessment {
        guard activeBlock.isFocusable, !activeBlock.isDone, !activeBlock.skipped else { return .onTrack }

        // If Tide is actively logging study during a study block, always on track.
        if activeBlock.kind == .study, tideStudyingNow != nil { return .onTrack }

        // Check clear browser distraction first.
        if let site = frontDistractionSite, !site.isEmpty {
            return .distraction(
                appOrSite: site, minutes: 10,
                prompt: "You're on \(site) during \"\(activeBlock.title)\". Jump back in, or move this block?"
            )
        }

        guard let top = appMinutes.max(by: { $0.minutes < $1.minutes }), top.minutes >= 15 else { return .onTrack }
        let appLow = top.name.lowercased()

        // Distraction native app check.
        if distractionApps.contains(where: { appLow.contains($0) }) {
            return .distraction(
                appOrSite: top.name, minutes: top.minutes,
                prompt: "You've spent \(top.minutes)m in \(top.name) during \"\(activeBlock.title)\"—head back, or take a real break?"
            )
        }

        // Study block vs productive coding/work pivot (e.g. planned ECN 451, actually coding in Xcode/VS Code for 20m+).
        if activeBlock.kind == .study {
            if studyApps.contains(where: { appLow.contains($0) }) { return .onTrack }
            if workApps.contains(where: { appLow.contains($0) }), top.minutes >= 20 {
                let what = activeCodeProject.map { "\(top.name) (\($0))" } ?? top.name
                return .productivePivot(
                    actualActivity: what, minutes: top.minutes,
                    prompt: "You were down for \"\(activeBlock.title)\", but you've been in \(what) for \(top.minutes)m. Switching priorities for now, or want me to shift \"\(activeBlock.title)\" later today?",
                    options: [
                        .init(label: "Keep working & shift \(activeBlock.title)", description: "Move it to the next free slot today", recommended: true),
                        .init(label: "Back to \(activeBlock.title) now", description: "Open Tide and lock in"),
                        .init(label: "Snooze 30m", description: "Ask again later"),
                    ]
                )
            }
        }

        // Work block vs studying in Tide pivot.
        if activeBlock.kind == .work, let tide = tideStudyingNow, top.minutes >= 20 {
            return .productivePivot(
                actualActivity: "Tide (\(tide))", minutes: top.minutes,
                prompt: "You were planned for \"\(activeBlock.title)\", but you're deep in Tide (\(tide)). Keep studying and move \"\(activeBlock.title)\" later?",
                options: [
                    .init(label: "Keep studying & move work block", recommended: true),
                    .init(label: "Wrap up and switch to work"),
                ]
            )
        }

        return .onTrack
    }
}

/// Focus-aware interrupt governor: ensures Mail, Teams, PlanWatch, ContextWatch and CheckBacks share one
/// calm attention budget and never interrupt deep focus unless truly urgent.
enum AttentionGovernor {
    enum FocusState: String, Codable, Equatable {
        case inMeeting, studyingInTide, deepFocusTimer, betweenBlocks, idle
    }

    enum Urgency: Int, Codable, Comparable {
        case low = 0, normal = 1, important = 2, urgent = 3
        static func < (lhs: Urgency, rhs: Urgency) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    enum Decision: String, Codable, Equatable {
        case deliverNow, holdUntilBreak, foldIntoBrief
    }

    struct HeldItem: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var body: String
        var urgency: Urgency
        var source: String
        var createdAt: Date
    }

    struct State: Codable, Equatable {
        var day: String = ""
        var deliveredCount: Int = 0
        var lastDeliveredAt: Date? = nil
        var held: [HeldItem] = []

        static var url: URL { PlainPaths.file("attention-state.json") }
        static func load() -> State { JSONFiles.load(State.self, from: url) ?? State() }
        static func save(_ s: State) { JSONFiles.save(s, to: url) }
    }

    /// Decides whether an item should interrupt right now, wait for the next break, or fold into the brief.
    static func decide(urgency: Urgency, focus: FocusState, state: inout State, now: Date = Date(),
                       cooldownSeconds: TimeInterval = 20 * 60, dailyCap: Int = 10) -> Decision {
        let key = Day.key(now)
        if state.day != key { state.day = key; state.deliveredCount = 0 }

        // Urgent items (alarms, imminent <15m class/meeting move, direct boss emergency) always break through.
        if urgency == .urgent {
            state.deliveredCount += 1
            state.lastDeliveredAt = now
            return .deliverNow
        }

        // Low-priority items always fold into the next brief.
        if urgency == .low { return .foldIntoBrief }

        // Respect deep focus states (meetings, Tide study, active Pomodoro).
        if focus == .inMeeting || focus == .studyingInTide || focus == .deepFocusTimer {
            return .holdUntilBreak
        }

        // Respect shared cooldown & daily attention budget for normal/important items.
        if state.deliveredCount >= dailyCap && urgency < .important { return .foldIntoBrief }
        if let last = state.lastDeliveredAt, now.timeIntervalSince(last) < cooldownSeconds && urgency < .important {
            return .holdUntilBreak
        }

        state.deliveredCount += 1
        state.lastDeliveredAt = now
        return .deliverNow
    }

    /// Flushes held items when the owner transitions to `.betweenBlocks` or `.idle`.
    static func flushIfBreak(focus: FocusState, state: inout State, now: Date = Date()) -> [HeldItem] {
        guard focus == .betweenBlocks || focus == .idle, !state.held.isEmpty else { return [] }
        let items = state.held.filter { now.timeIntervalSince($0.createdAt) < 8 * 3600 }
        state.held = []
        if !items.isEmpty { state.lastDeliveredAt = now; state.deliveredCount += 1 }
        return items
    }
}

/// Thread-aware hybrid capture: catches casual/multi-message WhatsApp & Teams commitments that pure regex
/// misses (including shorthand/Pidgin/thread follow-ups), plus detects stale waiting-on-them loops.
enum HybridCapture {
    struct ThreadMessage: Equatable {
        var from: String
        var at: Date
        var text: String
    }

    struct Extracted: Decodable, Equatable {
        struct CaptureOut: Decodable, Equatable {
            var kind: String       // test, deadline, classChange, request, meetingMove
            var title: String
            var course: String?
            var day: String?       // YYYY-MM-DD
            var time: String?      // HH:MM
            var place: String?
            var cancelled: Bool?
            var confidence: Double?
        }
        struct LoopOut: Decodable, Equatable {
            var kind: String       // owed_by_me, waiting_on_them
            var title: String
            var person: String?
            var due: String?
        }
        var captures: [CaptureOut]?
        var loops: [LoopOut]?
    }

    /// Cheap zero-token pre-filter: returns true when a message or thread contains scheduling, deadline,
    /// class-change or commitment cues worth handing to a low-effort model if regex didn't catch it.
    static func mightCarryCommitment(_ text: String) -> Bool {
        let t = text.lowercased()
        guard t.count >= 10 else { return false }
        let cues = [
            "tomorrow", "tmrw", "today", "tonight", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
            "next week", "eod", "b4 ", "before ", "by ", "deadline", "submit", "submission", "assignment", "test", "quiz", "exam",
            "class", "lecture", "prof", "lecturer", "venue", "hall", "lt", "room", "online", "zoom", "meet",
            "moved", "shift", "cancel", "no class", "won't hold", "holding", "reschedule",
            "abeg", "pls", "please", "kindly", "can you", "could you", "send me", "share ", "review ", "check ", "sync", "call "
        ]
        if cues.contains(where: t.contains) { return true }
        // Course code like ECN 451 / ecn451 or clock time like 4pm / 14:30.
        if t.range(of: #"\b[a-z]{3}\s?\d{3}\b"#, options: .regularExpression) != nil { return true }
        if t.range(of: #"\b\d{1,2}(:\d{2})?\s*(am|pm)\b"#, options: .regularExpression) != nil { return true }
        return false
    }

    static let extractionSchema: String = {
        let s: [String: Any] = [
            "type": "object",
            "properties": [
                "captures": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "kind": ["type": "string", "enum": ["test", "deadline", "classChange", "request", "meetingMove"]],
                            "title": ["type": "string"],
                            "course": ["type": "string"],
                            "day": ["type": "string"],
                            "time": ["type": "string"],
                            "place": ["type": "string"],
                            "cancelled": ["type": "boolean"],
                            "confidence": ["type": "number"],
                        ],
                        "required": ["kind", "title"],
                    ],
                ],
                "loops": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "kind": ["type": "string", "enum": ["owed_by_me", "waiting_on_them"]],
                            "title": ["type": "string"],
                            "person": ["type": "string"],
                            "due": ["type": "string"],
                        ],
                        "required": ["kind", "title"],
                    ],
                ],
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: s, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }()

    /// Runs a fast low-effort structured extraction over a 3–6 message thread window when regex didn't catch it.
    static func extractFromThread(_ messages: [ThreadMessage], app: String, chat: String?, agent: String,
                                  ownerName: String, now: Date = Date()) async -> (captures: [PlanCapture.Item], loops: [PlainDB.OpenLoop]) {
        guard !messages.isEmpty, messages.contains(where: { mightCarryCommitment($0.text) }) else { return ([], []) }
        let clean = messages.filter { PrivateTopics.keep($0.from, $0.text) }
        guard !clean.isEmpty else { return ([], []) }

        let threadText = clean.suffix(6).map { "[\(Day.key($0.at)) \(Day.hhmm($0.at))] \($0.from): \($0.text)" }.joined(separator: "\n")
        let prompt = """
        Today: \(Day.key(now)) (\(Day.dayLabel(now))). Owner: \(ownerName.isEmpty ? "the user" : ownerName).
        Source: \(app)\(chat.map { " · \($0)" } ?? "")

        Thread:
        \(threadText)
        """
        let system = """
        Extract ONLY genuine actionable scheduling events (class moved/cancelled, test/exam date, assignment deadline, \
        meeting move, direct request to the owner) and open loops (something the owner promised = owed_by_me, or something \
        the owner asked for and is waiting on = waiting_on_them). Ignore banter, thanks and resolved chatter. \
        Resolve relative dates ("tomorrow", "Friday") into YYYY-MM-DD relative to Today. Set confidence 0..1. JSON only.
        """
        guard let res = try? await ClaudeCLI.askJSON(prompt, system: system, as: Extracted.self, model: "haiku", purpose: "capture", schema: extractionSchema) else {
            return ([], [])
        }

        let last = clean.last!
        let captures: [PlanCapture.Item] = (res.captures ?? []).compactMap { c in
            guard (c.confidence ?? 0.8) >= 0.65, let kind = PlanCapture.Item.Kind(rawValue: c.kind), !c.title.isEmpty else { return nil }
            let id = PlanCapture.stableID([app, chat ?? "", c.title, c.day ?? "", kind.rawValue])
            return PlanCapture.Item(
                id: id, kind: kind, title: c.title, course: c.course, day: c.day, time: c.time, end: nil,
                place: c.place, cancelled: c.cancelled, status: c.cancelled == true ? "cancelled" : nil, how: nil,
                app: app, chat: chat, from: last.from, at: last.at, quote: String(last.text.prefix(240)),
                link: app.hasPrefix("Teams") ? "msteams://" : "whatsapp://", agent: agent, state: "pending", found: now
            )
        }
        let loops: [PlainDB.OpenLoop] = (res.loops ?? []).compactMap { l in
            guard let kind = PlainDB.OpenLoop.Kind(rawValue: l.kind), !l.title.isEmpty else { return nil }
            let id = "loop-" + PlanCapture.stableID([app, l.title, l.person ?? ""]).dropFirst(2)
            return PlainDB.OpenLoop(
                id: id, kind: kind, title: l.title, person: l.person, source: app, sourceRef: chat,
                dueAt: l.due.flatMap(Day.date), lastTouched: last.at, status: .open, notes: String(last.text.prefix(200)), createdAt: now
            )
        }
        return (captures, loops)
    }

    /// Finds `waiting_on_them` loops that haven't moved in `staleHours` (default 48h) so Plain can offer a follow-up.
    static func staleWaitingLoops(in db: PlainDB = .shared, staleHours: Double = 48, now: Date = Date()) -> [PlainDB.OpenLoop] {
        db.listLoops(status: .open, kind: .waitingOnThem).filter { now.timeIntervalSince($0.lastTouched) >= staleHours * 3600 }
    }
}

/// 15-minute walk-in preparation card before a meeting, class, or study block.
enum PreSessionPrep {
    struct Card: Codable, Equatable {
        var blockID: String
        var title: String
        var startsAt: Date
        var bullets: [String]
        var deepLink: String?
    }

    static func build(for block: PlanBlock, db: PlainDB = .shared, courses: [StudyPlanner.Course] = []) -> Card {
        var bullets: [String] = []
        var deepLink = TideSync.link(block)

        // 1. For study/class blocks, surface course risk + weakest Tide topic.
        if block.kind == .study || block.kind == .class,
           let course = courses.first(where: { School.names(block.title, $0.code) }) {
            if let topic = course.topics.first {
                bullets.append("Weakest topic in Tide: \(topic)")
                if deepLink == nil {
                    deepLink = StudyPlanner.link("session", mode: "quiz", topic: topic, scope: course.scope)
                }
            }
            if let exam = course.exam {
                let d = StudyPlanner.daysBetween(Date(), exam)
                bullets.append("\(course.code) exam in \(d) day\(d == 1 ? "" : "s") (\(Day.dayLabel(exam)))")
            }
        }

        // 2. Pull matching open loops (e.g., meeting with Leke → things you owe Leke).
        let words = PlainDB.tokens(block.title)
        let loops = db.listLoops(status: .open).filter { l in
            let hay = (l.title + " " + (l.person ?? "")).lowercased()
            return words.contains { $0.count >= 3 && hay.contains($0) }
        }
        for l in loops.prefix(2) {
            bullets.append("Open loop (\(l.kind.rawValue)): \(l.title)" + (l.person.map { " (\($0))" } ?? ""))
        }

        // 3. Pull unified FTS5 hits (recent daily notes, docs, people).
        let hits = db.search(block.title, limit: 3)
        for h in hits where bullets.count < 4 {
            bullets.append("From \(h.kind): \(h.title) — \(String(h.snippet.prefix(110)))")
        }

        if bullets.isEmpty {
            bullets.append("Starts at \(Day.hhmm(block.start)) (\(Day.duration(block.minutes))).")
        }
        return Card(blockID: block.id, title: block.title, startsAt: block.start, bullets: Array(bullets.prefix(4)), deepLink: deepLink)
    }
}

/// Weekly Briefing (Sunday evening / Monday morning): throughput calibration, Tide pacing, upcoming 14-day
/// deadlines, stale open loops & neglected contacts, and proposed week shape.
enum WeeklyBrief {
    struct Report: Codable, Equatable {
        var weekOf: String         // YYYY-MM-DD (Monday)
        var madeAt: Date
        var headline: String
        var throughputSummary: String
        var calibrationNotes: [String]
        var studyStatus: [String]
        var upcomingDeadlines: [String]
        var staleLoops: [String]
        var neglectedPeople: [String]
        var text: String
    }

    static var folder: URL {
        let d = PlainPaths.directory.appendingPathComponent("weekly-briefs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func save(_ r: Report) { JSONFiles.save(r, to: folder.appendingPathComponent("\(r.weekOf).json")) }
    static func latest() -> Report? {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted(by: >)
        return names.first.flatMap { JSONFiles.load(Report.self, from: folder.appendingPathComponent($0)) }
    }

    static func build(reports: [DailyReport], calibration: PlanningCalibration.Profile, study: [StudyPlanner.Status],
                      deadlines: [MonthPlanner.Deadline], loops: [PlainDB.OpenLoop], people: [Person],
                      now: Date = Date()) -> Report {
        let cal = Calendar(identifier: .iso8601)
        let monday = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) ?? now
        let weekKey = Day.key(monday)

        let totalFocus = reports.reduce(0) { $0 + $1.focusMinutes }
        let totalStudy = reports.reduce(0) { $0 + $1.studyMinutes }
        let activeDays = max(1, reports.filter { $0.focusMinutes > 0 || $0.screenMinutes > 0 }.count)
        let avgFocus = totalFocus / activeDays
        let doneTodos = reports.reduce(0) { $0 + $1.thingsDone.count }
        let throughput = "\(Day.duration(totalFocus)) focused (\(Day.duration(totalStudy)) Tide study) across \(activeDays) day\(activeDays == 1 ? "" : "s") — avg \(Day.duration(avgFocus))/day, \(doneTodos) to-dos finished."

        let studyLines = study.map { s in
            "\(s.code): \(Day.duration(s.done))/\(Day.duration(s.needed)) (\(s.status), exam \(s.exam))"
        }
        let twoWeeks = Calendar.current.date(byAdding: .day, value: 14, to: now)!
        let dueLines = deadlines.filter { $0.day >= Calendar.current.startOfDay(for: now) && $0.day <= twoWeeks }
            .sorted { $0.day < $1.day }
            .prefix(10)
            .map { "\(Day.dayLabel($0.day)): \($0.title) (\($0.source))" }

        let stale = loops.filter { $0.status == .open && now.timeIntervalSince($0.lastTouched) >= 48 * 3600 }
            .prefix(8)
            .map { "[\($0.kind.rawValue)] \($0.title)" + ($0.person.map { " (\($0))" } ?? "") }

        let neglected = people.filter { p in
            p.relation != nil && PrivateTopics.keep(p.name, p.relation)
                && (p.lastTalked.map { now.timeIntervalSince($0) >= 7 * 86_400 } ?? false)
        }.prefix(5).map { p in
            let days = Int(now.timeIntervalSince(p.lastTalked ?? now) / 86_400)
            return "\(p.name) (\(p.relation ?? "")) — last talked \(days)d ago"
        }

        let headline = "Week of \(Day.dayLabel(monday)): \(Day.duration(totalFocus)) last week, \(dueLines.count) deadline\(dueLines.count == 1 ? "" : "s") ahead, \(stale.count) stale loop\(stale.count == 1 ? "" : "s")."
        var sections = [headline, "\nThroughput:\n• \(throughput)"]
        if !calibration.insights.isEmpty { sections.append("\nCalibration:\n" + calibration.insights.map { "• \($0)" }.joined(separator: "\n")) }
        if !studyLines.isEmpty { sections.append("\nStudy pacing:\n" + studyLines.map { "• \($0)" }.joined(separator: "\n")) }
        if !dueLines.isEmpty { sections.append("\nNext 14 days:\n" + dueLines.map { "• \($0)" }.joined(separator: "\n")) }
        if !stale.isEmpty { sections.append("\nOpen loops waiting:\n" + stale.map { "• \($0)" }.joined(separator: "\n")) }
        if !neglected.isEmpty { sections.append("\nHaven't checked in with:\n" + neglected.map { "• \($0)" }.joined(separator: "\n")) }

        let report = Report(
            weekOf: weekKey, madeAt: now, headline: headline, throughputSummary: throughput,
            calibrationNotes: calibration.insights, studyStatus: studyLines, upcomingDeadlines: dueLines,
            staleLoops: stale, neglectedPeople: neglected, text: sections.joined(separator: "\n")
        )
        save(report)
        return report
    }
}

/// Mines human overrides (hand-moved blocks, repeated skips) into concrete preference proposals for `Dream`
/// and the Evening/Weekly review so Plain gets noticeably sharper every week.
enum OverrideLearner {
    struct MoveEvent: Equatable {
        var kind: BlockKind
        var plannedHour: Int
        var movedToHour: Int
    }

    struct Suggestion: Codable, Equatable {
        var title: String
        var reason: String
        var proposedRule: String
    }

    static func audit(moves: [MoveEvent], skippedCountsByTitle: [String: Int]) -> [Suggestion] {
        var out: [Suggestion] = []

        // Detect systematic time-of-day shifts per block kind (e.g., moving morning study → evening >= 3 times).
        let byKind = Dictionary(grouping: moves, by: \.kind)
        for (kind, list) in byKind where list.count >= 3 {
            let shiftedLater = list.filter { $0.movedToHour - $0.plannedHour >= 3 }
            let shiftedEarlier = list.filter { $0.plannedHour - $0.movedToHour >= 3 }
            if shiftedLater.count >= 3 {
                let avgTarget = shiftedLater.map(\.movedToHour).reduce(0, +) / shiftedLater.count
                out.append(Suggestion(
                    title: "Shift \(kind.rawValue) blocks later",
                    reason: "You moved \(shiftedLater.count) \(kind.rawValue) blocks later by 3+ hours (around \(String(format: "%02d:00", avgTarget))).",
                    proposedRule: "Prefer \(kind.rawValue) around \(String(format: "%02d:00–%02d:00", max(6, avgTarget - 1), min(22, avgTarget + 2)))."
                ))
            } else if shiftedEarlier.count >= 3 {
                let avgTarget = shiftedEarlier.map(\.movedToHour).reduce(0, +) / shiftedEarlier.count
                out.append(Suggestion(
                    title: "Shift \(kind.rawValue) blocks earlier",
                    reason: "You moved \(shiftedEarlier.count) \(kind.rawValue) blocks earlier (around \(String(format: "%02d:00", avgTarget))).",
                    proposedRule: "Prefer \(kind.rawValue) around \(String(format: "%02d:00–%02d:00", max(6, avgTarget), min(22, avgTarget + 3)))."
                ))
            }
        }

        // Detect repeatedly skipped blocks/routines.
        for (title, count) in skippedCountsByTitle.sorted(by: { $0.value > $1.value }) where count >= 3 {
            out.append(Suggestion(
                title: "Reconsider \"\(title)\"",
                reason: "Skipped \(count) times recently—either drop it, shorten it, or move its default slot.",
                proposedRule: "Review routine \"\(title)\" frequency or time."
            ))
        }

        return out
    }
}
