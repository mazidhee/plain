import Foundation

extension SelfTest {
    /// Phase 3 (Planning 3.0) + Phase 4 (Proactivity 4.0) self-tests:
    /// empirical calibration, dynamic Tide study shortfall redistribution, intra-day slip ripple,
    /// overload trade-off scenarios, interactive morning Q&A & personal task parsing, Mac-context
    /// accountability, focus-aware interrupt governor, hybrid thread pre-filter, walk-in prep cards,
    /// Weekly Brief and override learning.
    static func planning3Checks() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("plain-p3-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let db = PlainDB(url: tmp.appendingPathComponent("plain.sqlite"))

        let day = Day.date("2026-12-08")! // Tuesday
        func at(_ h: Int, _ m: Int = 0) -> Date { Day.at(day, h, m) }

        // 1. Empirical Self-Calibration (duration multipliers, peak focus window, weekday capacity).
        var samples: [PlainDB.CalibrationSample] = []
        for i in 0..<8 {
            samples.append(.init(id: "s-\(i)", day: "2026-11-\(10 + i)", kind: "study",
                                 plannedMinutes: 60, actualMinutes: 90, weekday: 3, hour: 18 + (i % 3),
                                 completed: true, source: "tide", recordedAt: at(21)))
        }
        var tideHours = Array(repeating: 0, count: 24)
        tideHours[18] = 120; tideHours[19] = 180; tideHours[20] = 150; tideHours[21] = 90
        let profile = PlanningCalibration.compute(samples: samples, tideHours: tideHours)
        check((profile.multipliers["study"] ?? 0) > 1.30, "p3: empirical study multiplier learns actual > planned", "\(profile.multipliers)")
        check(profile.focusStartHour[3] == 18, "p3: empirical peak focus window shifts to 18:00 from Tide + samples", "\(profile.focusStartHour)")
        check((profile.capacityMinutes[3] ?? 0) >= 100, "p3: weekday realistic capacity learned", "\(profile.capacityMinutes)")
        let calRules = PlanningCalibration.calibratedRules(RangePlanner.Rules(), profile: profile, weekday: 3)
        check(calRules.focusFrom == "18:00" && calRules.focusTo == "22:00" && calRules.pad > 0.25,
              "p3: calibrated rules adapt focus window and pad from history", "\(calRules.focusFrom)–\(calRules.focusTo) pad=\(calRules.pad)")

        // 2. Dynamic Tide Study Shortfall Redistribution (aim 6h=360m, logged 2.5h=150m → 210m spread across week).
        let slots: [StudyPacer.DaySlot] = [
            .init(day: "2026-12-09", baseMinutes: 180, freeRoomMinutes: 240, capMinutes: 360), // room 60m
            .init(day: "2026-12-10", baseMinutes: 120, freeRoomMinutes: 300, capMinutes: 360), // room 180m
            .init(day: "2026-12-11", baseMinutes: 180, freeRoomMinutes: 180, capMinutes: 360), // room 0m (packed!)
            .init(day: "2026-12-12", baseMinutes: 120, freeRoomMinutes: 360, capMinutes: 360), // room 240m
        ]
        let rebal = StudyPacer.rebalance(todayTarget: 360, todayActual: 150, remainingDays: slots)
        check(rebal.deltaMinutes == 210 && rebal.unabsorbedMinutes == 0, "p3: 210m shortfall fully absorbed across week", rebal.summary)
        check(rebal.allocations[2].addedMinutes == 0, "p3: packed day gets zero extra study dumped on it", "\(rebal.allocations)")
        check(rebal.allocations[3].addedMinutes >= rebal.allocations[0].addedMinutes, "p3: lighter day absorbs proportionally more shortfall", "\(rebal.allocations)")
        let totalAdded = rebal.allocations.reduce(0) { $0 + $1.addedMinutes }
        check(totalAdded == 210, "p3: exact 210m redistributed", "\(totalAdded)")
        // Surplus case (studied 420m vs 360m target → eases heaviest upcoming day).
        let surplus = StudyPacer.rebalance(todayTarget: 360, todayActual: 420, remainingDays: slots)
        check(surplus.deltaMinutes == -60 && surplus.allocations.contains { $0.addedMinutes < 0 }, "p3: study surplus eases heaviest day")

        // 3. Live Intra-Day Ripple (slipped morning block reflows into afternoon free time without touching meetings).
        var dayPlan = DayPlan(day: "2026-12-08")
        let slippedStudy = PlanBlock(kind: .study, title: "ECN 451 Welfare Economics", start: at(9, 0), end: at(10, 30), source: .wren, busy: true, state: .kept)
        let lunch = PlanBlock(kind: .meal, title: "Lunch", start: at(13, 0), end: at(13, 30), source: .wren, busy: false, state: .kept)
        let laterWork = PlanBlock(kind: .work, title: "Rank monitoring PR", start: at(14, 0), end: at(15, 30), source: .wren, busy: true, state: .kept)
        dayPlan.blocks = [slippedStudy, lunch, laterWork]
        let meeting = (at(11, 0), at(12, 30))
        // At 09:30, ECN 451 is 30m past start and unstarted → should shift into free slot around meeting & lunch.
        let slip = IntraDayRipple.detect(plan: dayPlan, fixed: [meeting], now: at(9, 30), windDown: at(21, 30))
        check(slip != nil && slip?.slippedTitles == ["ECN 451 Welfare Economics"] && !(slip?.moves.isEmpty ?? true),
              "p3: intra-day ripple detects unstarted block 30m past start", "\(String(describing: slip))")
        if let moved = slip?.moves.first(where: { $0.title == "ECN 451 Welfare Economics" }) {
            let clashesMeeting = moved.newStart < meeting.1 && meeting.0 < moved.newEnd
            check(!clashesMeeting && moved.newStart >= at(9, 35), "p3: reflowed block avoids fixed meeting and starts in future", "\(moved)")
        }
        let duplicateA = PlanBlock(kind: .study, title: "Review notes", start: at(8), end: at(9), source: .wren, busy: true, state: .kept)
        let duplicateFit = PlanBlock(kind: .work, title: "Review notes", start: at(8, 30), end: at(9), source: .wren, busy: true, state: .kept)
        var duplicatePlan = DayPlan(day: "2026-12-08")
        duplicatePlan.blocks = [duplicateA, duplicateFit]
        let duplicateSlip = IntraDayRipple.detect(plan: duplicatePlan, fixed: [(at(10, 5), at(10, 15))], now: at(10), windDown: at(10, 45))
        check(duplicateSlip?.moves.map(\.blockID) == [duplicateFit.id],
              "p3: duplicate block titles reflow the block that actually fit", "\(String(describing: duplicateSlip))")
        let longBlock = PlanBlock(kind: .study, title: "Long review", start: at(8), end: at(10), source: .wren, busy: true, state: .kept)
        var longPlan = DayPlan(day: "2026-12-08")
        longPlan.blocks = [longBlock]
        let longSlip = IntraDayRipple.detect(plan: longPlan, fixed: [(at(10, 5), at(10, 35))], now: at(10), windDown: at(11, 35))
        check(longSlip?.moves.isEmpty == true && longSlip?.pushedToTomorrow == ["Long review"],
              "p3: a slipped block isn't partially moved when the remaining plan only fits a fragment", "\(String(describing: longSlip))")
        // If Tide already logged study inside ECN 451, it is NOT flagged as slipped!
        let notSlipped = IntraDayRipple.detect(plan: dayPlan, fixed: [meeting], now: at(9, 30), windDown: at(21, 30), tideStudiedBlockIDs: [slippedStudy.id])
        check(notSlipped == nil, "p3: block with active Tide minutes is not flagged as slipped")

        // 4. Trade-Off Engine for overloaded proposals.
        let fakeProp = RangeProposal(
            id: "p-test", made: at(8), from: "2026-12-08", to: "2026-12-10", keptExisting: false,
            blocks: [.init(id: "b1", taskID: "t1", day: "2026-12-08", kind: .study, title: "ECN 451", start: at(9), end: at(10, 30), reason: "exam")],
            fixed: [], warnings: [.init(id: "w1", level: .nofit, title: "ECN 452 didn't fit", detail: "no room")],
            days: [.init(day: "2026-12-08", free: 200, fixed: 300, planned: 200, study: 120, work: 80, personal: 0, status: "full"),
                   .init(day: "2026-12-09", free: 400, fixed: 100, planned: 120, study: 60, work: 60, personal: 0, status: "light")],
            later: [], study: [], sources: [], problems: [], fingerprint: "fp", summary: "test"
        )
        let tradeOffs = TradeOffEngine.options(for: fakeProp, rules: RangePlanner.Rules())
        // The label depends on the real date ("Wed 9 Dec", or "today"/"yesterday" around it), so compare with it.
        let lighterLabel = Day.dayLabel(Day.date("2026-12-09")!)
        check(tradeOffs.count == 3 && tradeOffs[0].impact.contains("to \(lighterLabel) "), "p3: trade-off engine produces 3 concrete options pointing to lighter day", "\(tradeOffs)")

        // 5. Interactive Morning Q&A & Personal Task Parsing ("I want to do the laundry today").
        let qs = MorningCheckIn.questions(day: day, fixedCount: 3, uncertainClasses: ["ECN 455"], studyShortfallMinutes: 120, overloaded: false, alreadyAnswered: "")
        check(qs.count >= 3 && qs[0].header == "Personal today" && qs[1].header == "Classes" && qs[2].header == "Study pace" && qs.dropFirst(3).allSatisfy { $0.header == "Food today" },
              "p3: morning Q&A generates contextual personal, class and study-pace questions", "\(qs.map(\.header))")
        let personal = MorningCheckIn.parsePersonalItems(from: "I want to do the laundry today and gym 1h evening, haircut at 4pm", on: day)
        check(personal.count == 3 && personal.contains { $0.title == "Do laundry" && $0.minutes == 45 }
              && personal.contains { $0.title == "Gym session" && $0.window == .evening }
              && personal.contains { $0.title == "Haircut" && $0.at == at(16, 0) },
              "p3: natural morning input parses laundry, gym and timed haircut into DayPlacer items", "\(personal)")

        // 6. MacContextWatch: on-track vs productive pivot vs distraction.
        let studyBlock = PlanBlock(kind: .study, title: "ECN 451 Past Questions", start: at(10), end: at(11, 30), source: .wren, busy: true, state: .kept)
        check(MacContextWatch.assess(activeBlock: studyBlock, appMinutes: [("Xcode", 25)], tideStudyingNow: "Welfare economics") == .onTrack,
              "p4: active Tide study counts as on track")
        let pivot = MacContextWatch.assess(activeBlock: studyBlock, appMinutes: [("Xcode", 25)], activeCodeProject: "plain")
        if case .productivePivot(let act, let mins, let prompt, let opts) = pivot {
            check(act.contains("plain") && mins == 25 && prompt.contains("ECN 451") && opts.count == 3,
                  "p4: coding during study block detected as productive pivot with 1-tap shift option", prompt)
        } else { check(false, "p4: productive pivot detected", "\(pivot)") }
        let drift = MacContextWatch.assess(activeBlock: studyBlock, appMinutes: [("Safari", 15)], frontDistractionSite: "youtube.com")
        if case .distraction(let site, _, _) = drift { check(site == "youtube.com", "p4: browser distraction flagged") }
        else { check(false, "p4: distraction flagged") }

        // 7. AttentionGovernor: focus-aware interrupt budget & break flushing.
        var att = AttentionGovernor.State()
        check(AttentionGovernor.decide(urgency: .normal, focus: .studyingInTide, state: &att, now: at(10)) == .holdUntilBreak,
              "p4: normal nudge held while studying in Tide")
        check(AttentionGovernor.decide(urgency: .urgent, focus: .studyingInTide, state: &att, now: at(10)) == .deliverNow,
              "p4: urgent alarm breaks through Tide study")
        check(AttentionGovernor.decide(urgency: .low, focus: .betweenBlocks, state: &att, now: at(11)) == .foldIntoBrief,
              "p4: low-priority insight folds into brief")
        att.held.append(.init(id: "h1", title: "Class note", body: "ECN 455 moved", urgency: .normal, source: "whatsapp", createdAt: at(10, 15)))
        check(AttentionGovernor.flushIfBreak(focus: .studyingInTide, state: &att, now: at(10, 30)).isEmpty, "p4: held items stay queued during focus")
        check(AttentionGovernor.flushIfBreak(focus: .betweenBlocks, state: &att, now: at(11, 30)).count == 1 && att.held.isEmpty, "p4: held items flush at block break")

        // 8. HybridCapture pre-filter + stale waiting-on-them loops.
        check(HybridCapture.mightCarryCommitment("boss abeg help me check that reconciliation sheet b4 EOD"), "p4: hybrid pre-filter catches Pidgin/shorthand work ask")
        check(HybridCapture.mightCarryCommitment("Prof said no 451 tomorrow, moved to Fri 2pm"), "p4: hybrid pre-filter catches casual class move")
        check(!HybridCapture.mightCarryCommitment("haha nice one bro"), "p4: hybrid pre-filter ignores casual banter")
        _ = db.upsertLoop(.init(id: "wait-1", kind: .waitingOnThem, title: "HR reply on onboarding", person: "HR",
                                source: "mail", sourceRef: nil, dueAt: nil, lastTouched: at(10).addingTimeInterval(-72 * 3600),
                                status: .open, notes: "", createdAt: at(10).addingTimeInterval(-72 * 3600)))
        check(HybridCapture.staleWaitingLoops(in: db, staleHours: 48, now: at(10)).map(\.id) == ["wait-1"], "p4: detects 72h stale waiting-on-them loop")

        // 9. PreSessionPrep walk-in card + WeeklyBrief + OverrideLearner.
        _ = db.upsertLoop(.init(id: "owed-leke", kind: .owedByMe, title: "Share Rank metrics deck", person: "Leke",
                                source: "teams", sourceRef: nil, dueAt: at(17), lastTouched: at(9), status: .open, notes: "", createdAt: at(9)))
        let prep = PreSessionPrep.build(for: PlanBlock(kind: .work, title: "Sync with Leke", start: at(15), end: at(15, 30), source: .wren, busy: true), db: db)
        check(prep.bullets.contains { $0.contains("Share Rank metrics deck") }, "p4: walk-in prep card surfaces open loop with attendee", "\(prep.bullets)")

        let wb = WeeklyBrief.build(
            reports: [DailyReport(day: "2026-12-07", screenMinutes: 300, focusMinutes: 210, studyMinutes: 120, thingsDone: ["Finish lab"])],
            calibration: profile,
            study: [.init(code: "ECN 451", title: "Micro", needed: 360, done: 120, left: 240, exam: "2027-01-28", examKnown: true, lastDay: "2027-01-25", sessions: 4, everyDays: 3, perSession: 60, status: "on track")],
            deadlines: [.init(day: at(12).addingTimeInterval(3 * 86400), title: "Submit ECN 451 paper", kind: "deadline", source: "WhatsApp")],
            loops: db.listLoops(status: .open),
            people: [Person(name: "Mom", relation: "mother", lastTalked: at(10).addingTimeInterval(-10 * 86400))],
            now: at(10)
        )
        check(wb.text.contains("3h 30m") && wb.text.contains("ECN 451") && wb.text.contains("Mom") && wb.text.contains("HR reply"),
              "p4: weekly brief combines throughput, calibration, study, deadlines, stale loops and neglected contacts", wb.text)

        let suggestions = OverrideLearner.audit(
            moves: [
                .init(kind: .study, plannedHour: 9, movedToHour: 19),
                .init(kind: .study, plannedHour: 10, movedToHour: 20),
                .init(kind: .study, plannedHour: 9, movedToHour: 18),
            ],
            skippedCountsByTitle: ["Morning stretch": 4]
        )
        check(suggestions.count == 2 && suggestions[0].title.contains("study") && suggestions[1].title.contains("Morning stretch"),
              "p4: override learner spots repeated study shifts and skipped routines", "\(suggestions)")
    }
}
