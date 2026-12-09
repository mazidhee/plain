import Foundation

/// Planning 3.0 adaptive behaviors:
/// 1. `IntraDayRipple`: live mid-day slip detection and minimal reflow for the rest of today
/// 2. `TradeOffEngine`: concrete 2–3 trade-off strategies when a day/range is overloaded
/// 3. `MorningCheckIn`: contextual morning Q&A ("laundry today?", uncertain classes, study shortfall)
///    that parses free-text answers straight into schedulable `DayPlacer.Item`s.
enum IntraDayRipple {
    struct Move: Equatable, Codable {
        var blockID: String
        var title: String
        var kind: BlockKind
        var oldStart: Date
        var oldEnd: Date
        var newStart: Date
        var newEnd: Date
    }

    struct SlipProposal: Equatable {
        var slippedTitles: [String]
        var moves: [Move]
        var pushedToTomorrow: [String]
        var headline: String
    }

    /// Detects unstarted work/study/focus blocks that have slipped at least `graceMinutes` past their start
    /// (not active in a timer, not logged in Tide, and not already done), and computes a minimal reflow
    /// for the rest of today (`now + 5m` … `windDown`).
    static func detect(plan: DayPlan, fixed: [(Date, Date)], now: Date, windDown: Date,
                       activeBlockID: String? = nil, tideStudiedBlockIDs: Set<String> = [],
                       graceMinutes: Int = 20) -> SlipProposal? {
        let grace = Double(graceMinutes) * 60
        let workKinds: Set<BlockKind> = [.study, .work, .focus, .todo]
        let live = plan.blocks.filter { $0.state != .removed }

        // Blocks that slipped: started >= grace ago, ended within last 2h (still relevant today), unstarted & undone.
        let slipped = live.filter { b in
            guard !b.isFixed, workKinds.contains(b.kind), !b.isDone, !b.started, !b.skipped else { return false }
            guard b.id != activeBlockID, !tideStudiedBlockIDs.contains(b.id) else { return false }
            let pastStart = now.timeIntervalSince(b.start) >= grace
            let stillRelevant = now.timeIntervalSince(b.end) < 2 * 3600
            return pastStart && stillRelevant
        }
        guard !slipped.isEmpty else { return nil }

        let slippedIDs = Set(slipped.map(\.id))
        let futureMovable = live.filter { b in
            !b.isFixed && !b.isDone && !b.started && !b.skipped && b.start >= now && !slippedIDs.contains(b.id)
                && b.kind != .class && b.kind != .routine && b.kind != .meal
        }
        let anchored = live.filter { b in
            b.isFixed || b.kind == .class || b.kind == .routine || b.kind == .meal || b.started || b.isDone || b.id == activeBlockID
        }
        let busy = fixed + anchored.map { ($0.start, $0.end) }

        let lo = Date(timeIntervalSince1970: ((now.addingTimeInterval(5 * 60).timeIntervalSince1970) / 300).rounded(.up) * 300)
        guard lo < windDown else {
            let names = slipped.map(\.title)
            return SlipProposal(
                slippedTitles: names, moves: [], pushedToTomorrow: names,
                headline: "\(names.joined(separator: ", ")) slipped and there's no time left before wind-down—carry to tomorrow?"
            )
        }

        // Re-place slipped blocks first (priority 1), then remaining future blocks (priority 2).
        let toPlace: [(block: PlanBlock, item: DayPlacer.Item)] = (slipped + futureMovable).map { b in
            var item = DayPlacer.Item(title: b.title, kind: b.kind, minutes: max(20, b.minutes))
            item.placementID = b.id
            item.priority = slippedIDs.contains(b.id) ? 1 : 2
            // A ripple move represents one existing block, so keep it contiguous.
            item.splittable = false
            item.minChunk = 25
            item.maxChunk = 90
            item.note = b.note
            item.thingsID = b.thingsID
            return (b, item)
        }

        let placed = DayPlacer.place(toPlace.map(\.item), busy: busy, lo: lo, hi: windDown, on: now)
        var moves: [Move] = []
        for p in placed.placed {
            if let orig = toPlace.first(where: { $0.item.placementID == p.item.placementID })?.block {
                if abs(orig.start.timeIntervalSince(p.start)) >= 300 || abs(orig.end.timeIntervalSince(p.end)) >= 300 {
                    moves.append(Move(blockID: orig.id, title: orig.title, kind: orig.kind,
                                      oldStart: orig.start, oldEnd: orig.end, newStart: p.start, newEnd: p.end))
                }
            }
        }
        let overflow = placed.unplaced.map(\.0.title)
        guard !moves.isEmpty || !overflow.isEmpty else { return nil }

        let first = slipped[0]
        let headline: String
        if let m = moves.first(where: { $0.blockID == first.id }) {
            let extra = moves.count > 1 ? " (and reflowed \(moves.count - 1) later block\(moves.count == 2 ? "" : "s"))" : ""
            headline = "\(first.title) didn't start—shift it to \(Day.range(m.newStart, m.newEnd))\(extra)?"
        } else {
            headline = "\(first.title) slipped and doesn't fit today—push to tomorrow?"
        }
        return SlipProposal(slippedTitles: slipped.map(\.title), moves: moves, pushedToTomorrow: overflow, headline: headline)
    }
}

enum TradeOffEngine {
    struct Option: Codable, Equatable, Identifiable {
        var id: String
        var label: String
        var impact: String
        /// What to ask Plain to apply this strategy.
        var ask: String
    }

    /// Generates 2–3 concrete trade-off strategies whenever a proposal has `nofit` or `risk` warnings.
    static func options(for proposal: RangeProposal, rules: RangePlanner.Rules) -> [Option] {
        let problems = proposal.warnings.filter { $0.level == .nofit || $0.level == .risk }
        guard !problems.isEmpty else { return [] }
        let titles = problems.prefix(2).map(\.title).joined(separator: ", ")
        var out: [Option] = []

        // Option A: Protect exams & hard deadlines by deferring flexible/Learn/lower-priority work to lighter days.
        let lightDay = proposal.days.first { $0.status == "light" || $0.status == "balanced" }?.day
        let targetDay = lightDay.flatMap(Day.date).map(Day.dayLabel) ?? "the next lighter day"
        out.append(Option(
            id: "protect-deadlines",
            label: "Protect deadlines & exams",
            impact: "Moves lower-priority personal/Tide Learn blocks to \(targetDay) so \(titles) stays on track.",
            ask: "Replan to protect deadlines and exams first, moving lower-priority and Tide Learn blocks to \(targetDay)."
        ))

        // Option B: Trim splittable blocks by 25% so every priority still makes progress today.
        let splittableCount = proposal.blocks.filter { !$0.anchor && $0.minutes >= 60 }.count
        if splittableCount > 0 {
            out.append(Option(
                id: "trim-to-fit",
                label: "Trim sessions by 25% to fit all",
                impact: "Shortens \(splittableCount) long block\(splittableCount == 1 ? "" : "s") (keeping ≥30m each) so nothing gets dropped.",
                ask: "Replan today by trimming long study and work blocks by 25% so everything fits without dropping anything."
            ))
        }

        // Option C: Extend work/study hours slightly for this crunch.
        let nextStudyMax = min(420, rules.studyMaxPerDay + 60)
        out.append(Option(
            id: "extend-window",
            label: "Extend evening window (+1h)",
            impact: "Temporarily raises the study/work cutoff by 60m (up to \(Day.duration(nextStudyMax))/day) before wind-down.",
            ask: "Extend my work and study hours by 1 hour this evening (still stopping before wind-down) and replan."
        ))

        return out
    }
}

enum MorningCheckIn {
    /// Generates 1–3 sharp, non-repetitive contextual morning questions before locking today's plan.
    static func questions(day: Date, fixedCount: Int, uncertainClasses: [String], studyShortfallMinutes: Int,
                          overloaded: Bool, alreadyAnswered: String) -> [WrenQuestion] {
        let answered = alreadyAnswered.lowercased()
        var qs: [WrenQuestion] = []

        // 1. Personal life check (laundry, errands, gym, social) — skipped only if already answered today.
        if !answered.contains("personal") && !answered.contains("laundry") && !answered.contains("nothing extra") {
            qs.append(WrenQuestion(
                header: "Personal today",
                question: "Anything personal you want me to slot into today?",
                options: [
                    .init(label: "Nothing extra", description: "Focus on classes, study and work", recommended: true),
                    .init(label: "Laundry (45m)", description: "Afternoon or evening break"),
                    .init(label: "Errands / shopping (1h)", description: "Slot around classes"),
                    .init(label: "Gym / Run (1h)", description: "Late afternoon or evening"),
                ],
                multi: true
            ))
        }

        // 2. Class attendance confirmation ONLY when there are uncertain/sometimes classes today.
        if !uncertainClasses.isEmpty && !answered.contains("classes") {
            let opts = uncertainClasses.prefix(4).map { WrenQuestion.Option(label: "Going to \($0)", recommended: true) }
                + [WrenQuestion.Option(label: "Skipping all of these", description: "Free those slots for work/study")]
            qs.append(WrenQuestion(
                header: "Classes",
                question: "Which of these classes are you attending today?",
                options: opts,
                multi: true
            ))
        }

        // 3. Study shortfall or overload pacing decision.
        if studyShortfallMinutes >= 60 && !answered.contains("study pace") {
            qs.append(WrenQuestion(
                header: "Study pace",
                question: "You're \(Day.duration(studyShortfallMinutes)) behind your study target—how should I spread it?",
                options: [
                    .init(label: "Spread across the week", description: "Add small chunks to lighter days", recommended: true),
                    .init(label: "Catch up today", description: "Front-load extra Tide blocks today"),
                    .init(label: "Keep today light", description: "Don't add extra study today"),
                ],
                multi: false
            ))
        } else if overloaded && !answered.contains("overload") {
            qs.append(WrenQuestion(
                header: "Heavy day",
                question: "Today has \(fixedCount) fixed commitments and more tasks than fit. What wins?",
                options: [
                    .init(label: "Deadlines & exams first", description: "Push flexible tasks to tomorrow", recommended: true),
                    .init(label: "Trim blocks to touch everything", description: "Shorter 30–45m sittings"),
                ],
                multi: false
            ))
        }

        // Food, when nothing's been said today: what's in and what they feel like, so meals are real.
        if !answered.contains("food") && !answered.contains("lunch") && FoodPlan.load().wants[Day.key(day)] == nil {
            let quick = FoodPlan.options(profile: JSONFiles.load(WrenProfile.self, from: PlainPaths.file("profile.json")) ?? WrenProfile()).filter { !$0.bought && $0.cook <= 30 }.prefix(2)
            qs.append(WrenQuestion(
                header: "Food today",
                question: "What are you eating today? Tell me what's in if it's changed.",
                options: quick.map { .init(label: "\($0.name) (\($0.cook)m)", description: "Cook it") }
                    + [.init(label: "Leftovers", description: "Something's already cooked"), .init(label: "Buy food", description: "No cooking today")],
                multi: false
            ))
        }

        return Array(qs.prefix(4))
    }

    /// Parses natural-language personal additions ("I want to do the laundry today", "gym 1h evening,
    /// buy groceries 30m afternoon", "haircut at 4pm") into structured `DayPlacer.Item`s.
    static func parsePersonalItems(from text: String, on day: Date) -> [DayPlacer.Item] {
        let lower = text.lowercased()
        if lower.contains("nothing extra") || lower.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }

        let segments = text.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
            .flatMap { $0.components(separatedBy: " and ") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 3 }

        let defaults: [(keywords: [String], title: String, kind: BlockKind, minutes: Int, window: DayPlacer.Window)] = [
            (["laundry", "wash clothes"], "Do laundry", .personal, 45, .afternoon),
            (["grocer", "market", "shopping", "errand"], "Errands / shopping", .personal, 60, .afternoon),
            (["gym", "workout", "lift"], "Gym session", .workout, 60, .evening),
            (["run", "jog"], "Run", .workout, 35, .evening),
            (["haircut", "barber"], "Haircut", .personal, 45, .afternoon),
            (["clean", "tidy room", "chores"], "Tidy / chores", .personal, 30, .evening),
            (["cook", "meal prep"], "Cook / meal prep", .meal, 45, .evening),
            (["call mom", "call family", "phone call"], "Personal call", .personal, 30, .evening),
        ]

        var items: [DayPlacer.Item] = []
        var seen = Set<String>()
        for seg in segments {
            let s = seg.lowercased()
            if s.contains("nothing") || s.contains("going to ") || s.contains("spread across") || s.contains("catch up") { continue }

            // Extract explicit duration if stated ("45m", "1h", "1.5h", "30 min").
            var customMinutes: Int?
            if let r = s.range(of: #"\b(\d+(?:\.\d+)?)\s*h(?:ours?|rs?)?\b"#, options: .regularExpression) {
                let num = Double(s[r].filter { $0.isNumber || $0 == "." }) ?? 1
                customMinutes = max(15, Int((num * 60).rounded()))
            } else if let r = s.range(of: #"\b(\d+)\s*m(?:in(?:ute)?s?)?\b"#, options: .regularExpression) {
                customMinutes = max(15, Int(s[r].filter(\.isNumber)) ?? 30)
            }

            // Extract explicit clock time ("at 4pm", "at 16:30").
            var fixedAt: Date?
            if let r = s.range(of: #"\bat\s+(\d{1,2}(?::\d{2})?\s*(?:am|pm)?)\b"#, options: .regularExpression) {
                let tStr = String(s[r]).replacingOccurrences(of: "at ", with: "")
                fixedAt = WrenTools.time(tStr, on: day)
            }

            // Extract loose window ("morning", "afternoon", "evening").
            let explicitWindow: DayPlacer.Window? =
                s.contains("morning") ? .morning :
                s.contains("midday") || s.contains("noon") ? .midday :
                s.contains("afternoon") ? .afternoon :
                s.contains("evening") || s.contains("tonight") ? .evening : nil

            if let match = defaults.first(where: { d in d.keywords.contains(where: s.contains) }) {
                guard seen.insert(match.title.lowercased()).inserted else { continue }
                var item = DayPlacer.Item(title: match.title, kind: match.kind, minutes: customMinutes ?? match.minutes)
                item.window = explicitWindow ?? match.window
                item.at = fixedAt
                item.priority = 2
                items.append(item)
            } else if customMinutes != nil || fixedAt != nil || explicitWindow != nil {
                // Free-text personal task with a time/duration hint.
                let cleaned = seg
                    .replacingOccurrences(of: #"(?i)\b(i want to|i need to|want to|need to|plan to|today|personal today:)\b"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: ":-•.")))
                guard cleaned.count >= 3, seen.insert(cleaned.lowercased()).inserted else { continue }
                var item = DayPlacer.Item(title: cleaned.prefix(1).uppercased() + cleaned.dropFirst(), kind: .personal, minutes: customMinutes ?? 45)
                item.window = explicitWindow ?? .any
                item.at = fixedAt
                item.priority = 2
                items.append(item)
            }
        }
        return items
    }
}
