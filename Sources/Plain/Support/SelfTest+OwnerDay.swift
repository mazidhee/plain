import Foundation

extension SelfTest {
    /// Up past midnight is still the night before for briefs and reviews; planning keeps calendar days.
    static func ownerDayChecks() {
        let fri = Day.date("2026-12-04")!
        let late = Day.at(fri, 1, 27)
        check(Day.key(Day.ownerDay(late, wake: "06:00")) == "2026-12-03", "owner day: 01:27 Friday before a 06:00 wake is Thursday")
        check(Day.key(Day.ownerDay(late, wake: "05:00")) == "2026-12-03", "owner day: 01:27 before the 05:00 default is Thursday")
        check(Day.key(Day.ownerDay(Day.at(fri, 6, 30), wake: "06:00")) == "2026-12-04", "owner day: after wake-up it's Friday")
        check(Day.key(Day.ownerDay(Day.at(fri, 23, 50), wake: "06:00")) == "2026-12-04", "owner day: late evening is the same day")
        check(Day.beforeWake(late, wake: "06:00") && !Day.beforeWake(Day.at(fri, 7, 0), wake: "06:00"), "owner day: before wake-up only until the wake time")
        check(Day.key(late) == "2026-12-04", "owner day: Day.key stays the calendar day for planning")
        let saved = Day.ownerWake
        Day.ownerWake = "07:00"
        check(Day.key(Day.ownerDay(Day.at(fri, 6, 0))) == "2026-12-03", "owner day: follows the profile's wake-up")
        Day.ownerWake = saved
        check(Planner.wake(of: WrenProfile()) == "05:00", "owner day: no profile means a 05:00 wake-up")
        // The evening review reads the day back: done, slipped and why, time spent.
        var r = DailyReport(day: "2026-12-03")
        r.thingsDone = ["Submit the baseline assessment"]
        r.blocks = [.init(title: "ECN 453 reading", kind: "study", start: Day.at(fri, 10), planned: 60, done: 10, status: .missed),
                    .init(title: "PRD review", kind: "work", start: Day.at(fri, 14), planned: 90, done: 90, status: .kept)]
        r.screenMinutes = 300; r.apps = [.init(name: "Ardia", minutes: 120)]
        let text = DailyReport.reviewText(r)
        check(text.contains("Blocks slipped: ECN 453 reading at 10:00, missed, 10/60 min") && text.contains("PRD review (90/90 min)")
              && text.contains("Submit the baseline assessment") && text.contains("Ardia 120 min"), "day review: done, slipped and time spent", text)
    }
}
