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
    }
}
