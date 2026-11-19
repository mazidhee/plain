import Foundation

extension SelfTest {
    /// This morning's mistakes, kept from coming back: two breakfasts, and 90 minutes of demo prep that ended up
    /// after the demo.
    static func planChecks() {
        let day = Day.date("2031-11-20")!
        func at(_ s: String) -> Date { Day.at(day, s)! }
        func b(_ title: String, _ s: String, _ e: String, kind: BlockKind = .focus, fixed: Bool = false, started: Bool = false) -> PlanBlock {
            var x = PlanBlock(kind: kind, title: title, start: at(s), end: at(e), source: fixed ? .mac : .wren, busy: true, state: .kept)
            if started { x.started = true }
            return x
        }

        // Requirements in the user's words.
        let r = PlanRequirement.parse("90m Daniel demo prep before 12:00", on: day)
        check(r?.minutes == 90 && r?.before == at("12:00") && r?.title == "Daniel demo prep", "rule: length and deadline", "\(String(describing: r))")
        check(PlanRequirement.parse("1.5h BofA prep after 7:10am", on: day).map { $0.minutes == 90 && $0.after == at("07:10") } == true, "rule: hours and a start")
        check(PlanRequirement.parse("30 min run at 9pm", on: day).map { $0.minutes == 30 && $0.at == at("21:00") } == true, "rule: a fixed time")
        check(r?.keywords == ["daniel", "demo"], "rule: tells itself apart from other prep", "\(r?.keywords ?? [])")

        // The morning as it was: breakfast under way, a second breakfast added, prep put after the demo.
        var p = DayPlan(day: Day.key(day))
        p.blocks = [
            b("Breakfast: oats with bananas", "06:55", "07:10", kind: .meal, started: true),
            b("Breakfast: oats with bananas", "07:10", "07:25", kind: .meal),
            b("Tide deep-dive", "08:10", "09:10", kind: .study),
            b("BofA assessment prep", "09:25", "11:25"),
            b("Bank reconciliation - demo", "12:00", "13:00", fixed: true),
            b("Lunch", "13:00", "13:30", kind: .meal),
            b("Work: prep for the Daniel demo", "18:30", "20:05"),
        ]
        let dropped = PlanCheck.dedupe(&p)
        check(dropped == ["Breakfast: oats with bananas"] && p.blocks.filter { $0.title.hasPrefix("Breakfast") }.count == 1 && p.blocks.first { $0.title.hasPrefix("Breakfast") }?.started == true,
              "check: one breakfast, the one under way", "\(dropped)")
        let notes = PlanCheck.enforce(&p, [r!], from: at("07:00"), to: at("22:00"))
        let prep = p.blocks.filter { $0.title.lowercased().contains("daniel") }
        check(prep.count == 1 && prep[0].end <= at("12:00") && prep[0].minutes == 90, "check: prep moved before the demo", "\(prep.map { Day.range($0.start, $0.end) }) \(notes)")
        // Free time comes first: the empty stretch after breakfast, not the BofA session.
        check(prep.first.map { $0.start == at("07:10") } == true && p.blocks.contains { $0.title == "BofA assessment prep" && $0.minutes == 120 },
              "check: fills free time before taking from other work", "\(prep.map { Day.range($0.start, $0.end) })")
        check(!p.blocks.contains { a in p.blocks.contains { $0.id != a.id && $0.start < a.end && a.start < $0.end } }, "check: nothing overlaps after placing")
        check(notes.first?.hasPrefix("✓") == true, "check: says it's met", "\(notes)")

        // Met already: left alone.
        var q = p
        let again = PlanCheck.enforce(&q, [r!], from: at("07:00"), to: at("22:00"))
        check(q.blocks.count == p.blocks.count && again.first?.contains("✓") == true && !(again.first?.contains("placed") ?? true), "check: a rule already met isn't redone")

        // Gaps are found.
        let g = PlanCheck.gaps(p, from: at("07:00"), to: at("19:00"))
        check(g.contains { $0.0 == at("11:25") } && !g.contains { $0.0 == at("07:10") }, "check: gaps left are reported, filled ones aren't", "\(g.map { Day.range($0.0, $0.1) })")

        // Bedtime: reading at 10 to 11 pm, after a 9:15 wind-down, moves into free time earlier.
        var n = DayPlan(day: Day.key(day))
        n.blocks = [
            b("Work", "18:00", "20:00"),
            b("Wind-down", "21:15", "22:00", kind: .routine),
            b("Reading: risk and markets", "22:00", "23:00", kind: .personal),
        ]
        let bedNotes = PlanCheck.keepBeforeBed(&n, latestEnd: at("21:15"), from: at("17:00"))
        let reading = n.blocks.first { $0.title.hasPrefix("Reading") }
        check(reading.map { $0.end <= at("21:15") && $0.minutes == 60 } == true && n.blocks.contains { $0.title == "Wind-down" },
              "bedtime: a late block moves before the wind-down", "\(bedNotes) \(reading.map { Day.range($0.start, $0.end) } ?? "gone")")
        var full = DayPlan(day: Day.key(day))
        full.blocks = [b("Work", "17:00", "21:15"), b("Wind-down", "21:15", "22:00", kind: .routine), b("Reading", "22:00", "23:00", kind: .personal)]
        let none = PlanCheck.keepBeforeBed(&full, latestEnd: at("21:15"), from: at("17:00"))
        check(!full.blocks.contains { $0.title == "Reading" } && none.first?.hasPrefix("✗") == true, "bedtime: no room earlier means it's left out and said", "\(none)")
    }
}
