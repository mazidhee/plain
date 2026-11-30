import Foundation

extension SelfTest {
    /// The placer on a day like 30 Nov: two classes, sprint planning, an assignment due before the second class.
    static func placerChecks() {
        let day = Day.date("2031-12-01")!
        func at(_ s: String) -> Date { Day.at(day, s)! }
        let busy = [(at("08:30"), at("09:00")), (at("12:00"), at("14:00")), (at("14:00"), at("14:30")), (at("15:30"), at("18:00"))]
        var assignment = DayPlacer.Item(title: "ECN 459 assignment", kind: .study, minutes: 150, deadline: at("15:30"), priority: 1)
        assignment.splittable = true
        let items: [DayPlacer.Item] = [
            .init(title: "Reading", kind: .focus, minutes: 45, window: .evening),
            .init(title: "Register courses", kind: .todo, minutes: 30, deadline: at("12:00")),
            assignment,
            .init(title: "Lunch", kind: .meal, minutes: 30, window: .midday),
            .init(title: "Dinner", kind: .meal, minutes: 40, at: at("18:30")),
            .init(title: "Job site: sign-up flow", kind: .work, minutes: 600, window: .any, priority: 3, mustToday: false),
        ]
        let r = DayPlacer.place(items, busy: busy, lo: at("06:45"), hi: at("21:15"), on: day)
        let p = r.placed
        func overlaps(_ a: (Date, Date), _ b: (Date, Date)) -> Bool { a.0 < b.1 && b.0 < a.1 }
        check(!p.contains { x in busy.contains { overlaps((x.start, x.end), $0) } }, "placer: nothing on a class or meeting")
        check(!p.contains { x in p.contains { y in x != y && overlaps((x.start, x.end), (y.start, y.end)) } }, "placer: nothing overlaps")
        let a = p.filter { $0.item.title == "ECN 459 assignment" }
        check(a.reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start) / 60) } == 150 && a.allSatisfy { $0.end <= at("15:30") }, "placer: the assignment is all done before its deadline",
              a.map { "\(Day.hhmm($0.start))-\(Day.hhmm($0.end))" }.joined(separator: ", "))
        check(a.allSatisfy { $0.end.timeIntervalSince($0.start) <= 90 * 60 }, "placer: chunks no longer than 90 minutes")
        check(p.contains { $0.item.title == "Dinner" && $0.start == at("18:30") }, "placer: a fixed time is kept")
        check(p.first { $0.item.title == "Lunch" }.map { $0.start >= at("11:30") && $0.end <= at("14:30") } == true, "placer: lunch in its window")
        check(p.first { $0.item.title == "Register courses" }.map { $0.end <= at("12:00") } == true, "placer: deadlines met")
        check(p.first { $0.item.title == "Reading" }.map { $0.start >= at("17:00") } == true, "placer: evening items in the evening")
        check(r.unplaced.contains { $0.0.title.hasPrefix("Job site") }, "placer: what doesn't fit is named, not squeezed", r.unplaced.map { "\($0.0.title): \($0.1)" }.joined(separator: "; "))
        check(!p.contains { $0.start < at("06:45") || $0.end > at("21:15") }, "placer: inside the day")
        // Fixed-time clash is reported, not overlapped.
        let c = DayPlacer.place([.init(title: "Call", minutes: 30, at: at("12:30"))], busy: busy, lo: at("06:45"), hi: at("21:15"), on: day)
        check(c.placed.isEmpty && c.unplaced.count == 1, "placer: a fixed time on a class is refused")
    }
}
