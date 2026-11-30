import Foundation

extension SelfTest {
    /// Study follows the semester: more as exams near, risky and neglected courses first, a review on a class day.
    static func schoolChecks() {
        func c(_ code: String, units: Int, risk: Int, style: String, wd: Int?) -> SchoolTerm.Course {
            SchoolTerm.Course(code: code, title: code, units: units, compulsory: true, style: style, risk: risk, lecturers: nil,
                              slots: wd.map { [SchoolTerm.Slot(weekday: $0, start: "14:00", end: "16:00")] } ?? [], notes: [], exam: nil)
        }
        let t = SchoolTerm(name: "test", courses: [c("ECN 451", units: 3, risk: 3, style: "analytical", wd: 3), c("ECN 452", units: 3, risk: 1, style: "essay", wd: 2), c("ECN 455", units: 2, risk: 2, style: "essay", wd: nil)],
                           examsFrom: "2031-01-25", examsApprox: true, registrationBy: nil, goal: nil, folder: nil)
        let monday = Day.date("2030-12-02")!   // a Monday, 54 days out
        let f = School.focus(t, on: monday, history: [:])
        check(f.minutes == 105 && f.picks.count == 2, "study: 105 min across 2 courses, 4-8 weeks out")
        check(f.picks.contains { $0.code == "ECN 452" && $0.how.hasPrefix("review today's lecture") }, "study: a class day gets a review of that course")
        check(f.picks.contains { $0.code == "ECN 451" && $0.how.hasPrefix("learn the next topic") }, "study: a course barely studied gets learning first, not past questions")
        let studied = School.focus(t, on: monday, history: ["ECN 451": (300, Calendar.current.date(byAdding: .day, value: -5, to: monday)!)])
        check(studied.picks.contains { $0.code == "ECN 451" && $0.how.contains("timed past questions") }, "study: once studied, the analytical course gets timed past questions")
        // Each class once, on time: copies a planner drew, or a repair pushed later, are taken off.
        School.save(t)
        var dp = DayPlan(day: Day.key(monday))
        dp.blocks = [PlanBlock(kind: .class, title: "ECN 452 ECN 452", start: Day.at(monday, 14, 30), end: Day.at(monday, 16, 30), source: .wren, busy: true, state: .kept),
                     PlanBlock(kind: .class, title: "ECN 452 ECN 452", start: Day.at(monday, 19, 0), end: Day.at(monday, 21, 0), source: .wren, busy: true, state: .kept),
                     PlanBlock(kind: .study, title: "ECN 452: review", start: Day.at(monday, 17, 0), end: Day.at(monday, 17, 30), source: .wren, busy: true, state: .kept)]
        _ = PlanCheck.lockClasses(&dp, on: monday, travel: 0)
        let cls = dp.blocks.filter { $0.kind == .class }
        check(cls.count == 1 && cls[0].start == Day.at(monday, 14, 0) && dp.blocks.contains { $0.title == "ECN 452: review" }, "classes: one copy at the timetabled time, study blocks kept")
        try? FileManager.default.removeItem(at: School.url)
        check(f.picks.reduce(0) { $0 + $1.minutes } >= 100, "study: the split adds up to the day's time")
        let fresh = School.focus(t, on: monday, history: ["ECN 451": (60, monday)])
        check(!fresh.picks.contains { $0.code == "ECN 451" } || fresh.picks.first?.code != "ECN 451", "study: a course done today drops back")
        check(School.focus(t, on: Day.date("2031-01-20")!, history: [:]).minutes == 270 && School.focus(t, on: Day.date("2031-01-20")!, history: [:]).picks.count == 3, "study: exam week is 4.5h across 3 courses")
        check(School.focus(t, on: Day.date("2031-02-01")!, history: [:]).picks.isEmpty, "study: nothing planned once exams are past")
        check(School.slots(t, on: monday).map(\.course.code) == ["ECN 452"], "timetable: Monday's class")
        // Not going: the class stays on the timetable but frees its time, and a class day no longer means a review.
        School.save(t)
        _ = School.setSkip("ECN 452", day: monday, skip: true)
        if let t2 = School.load() {
            check(School.skipping(t2, "ECN 452", on: monday) && !School.skipping(t2, "ECN 451", on: monday), "skip: one class, one day")
            check(!School.focus(t2, on: monday, history: [:]).picks.contains { $0.how.hasPrefix("review today's lecture") }, "skip: no 'review today's lecture' for a class you're not at")
            check(School.text(on: monday, store: PlanStore())?.contains("NOT GOING") == true, "skip: Wren is told the time is free")
        }
        _ = School.setSkip("ECN 452", day: monday, skip: false)
        check(School.load().map { !School.skipping($0, "ECN 452", on: monday) } == true, "skip: going again undoes it")
        _ = School.setSkip("ECN 455", day: nil, skip: true, always: "never")
        check(School.load().map { School.skipping($0, "ECN 455", on: monday) } == true, "skip: a standing 'never' skips every week")
        // A requirement that shares words with a class ("ECN 452 review after 17:00") never removes the class.
        School.save(t)
        let rule = PlanRequirement.parse("45m ECN 452 review after 17:00", on: monday)!
        _ = PlanCheck.enforce(&dp, [rule], from: Day.at(monday, 7, 0), to: Day.at(monday, 22, 0))
        check(dp.blocks.contains { $0.kind == .class && $0.start == Day.at(monday, 14, 0) }, "classes: a requirement sharing the course code leaves the class alone")
        try? FileManager.default.removeItem(at: School.url)
        check(School.names("ECN451: past questions", "ECN 451") && School.names("ecn 451 review", "ECN 451") && !School.names("ECN 452", "ECN 451"), "blocks are matched to courses by code")
    }
}
