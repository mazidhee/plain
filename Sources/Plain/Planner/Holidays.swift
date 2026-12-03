import Foundation

/// The days that aren't ordinary: Nigerian public holidays, Christmas and New Year, the university's breaks and
/// exam season. The month plan reads them to make a day lighter (Christmas Eve), a holiday (Christmas Day, no
/// classes, no work, family first), or a ramp toward the exams. Movable feasts (Easter, the Eids, Mawlid) are
/// the usual published estimates and can be corrected in planning.json (`holidays`); the university's
/// Christmas break is an assumption until the owner gives the real dates (`breaks`), and the plan says so.
enum Holidays {
    struct Entry: Codable, Equatable {
        /// YYYY-MM-DD.
        var day: String
        var title: String
        /// holiday (no classes or work), light (half a day), family (a holiday kept for family), travel.
        var kind: String = "holiday"
    }

    struct Break: Codable, Equatable {
        var from: String
        var to: String
        var title: String
        /// Set when it's Plain's guess rather than the school's published calendar.
        var assumed: Bool?
    }

    /// Nigeria's public holidays for the months the planner looks at (the Eids and Mawlid move with the moon,
    /// and the government confirms them a few days before).
    static let nigeria: [Entry] = [
        .init(day: "2026-10-01", title: "Independence Day"),
        .init(day: "2026-12-25", title: "Christmas Day", kind: "family"),
        .init(day: "2026-12-26", title: "Boxing Day", kind: "family"),
        .init(day: "2027-01-01", title: "New Year's Day", kind: "family"),
        .init(day: "2027-03-10", title: "Eid al-Fitr (expected)"),
        .init(day: "2027-03-11", title: "Eid al-Fitr holiday (expected)"),
        .init(day: "2027-03-26", title: "Good Friday"),
        .init(day: "2027-03-29", title: "Easter Monday"),
        .init(day: "2027-05-01", title: "Workers' Day"),
        .init(day: "2027-05-17", title: "Eid al-Adha (expected)"),
        .init(day: "2027-05-18", title: "Eid al-Adha holiday (expected)"),
        .init(day: "2027-06-12", title: "Democracy Day"),
        .init(day: "2027-08-15", title: "Mawlid (expected)"),
        .init(day: "2027-10-01", title: "Independence Day"),
        .init(day: "2027-12-25", title: "Christmas Day", kind: "family"),
        .init(day: "2027-12-26", title: "Boxing Day", kind: "family"),
    ]

    /// Days that are lighter by custom rather than law.
    static let light: [Entry] = [
        .init(day: "2026-12-24", title: "Christmas Eve", kind: "light"),
        .init(day: "2026-12-31", title: "New Year's Eve", kind: "light"),
        .init(day: "2027-12-24", title: "Christmas Eve", kind: "light"),
        .init(day: "2027-12-31", title: "New Year's Eve", kind: "light"),
    ]

    /// UNILAG has no lectures over Christmas and New Year; until the owner gives the real dates, this is the guess.
    static let assumedBreaks: [Break] = [
        .init(from: "2026-12-19", to: "2027-01-04", title: "Christmas break (no lectures)", assumed: true),
        .init(from: "2027-12-18", to: "2028-01-03", title: "Christmas break (no lectures)", assumed: true),
    ]

    /// What a day is, all sources together; the owner's own entries win over the built-in ones.
    struct Info: Equatable {
        var holiday: Entry?
        var inBreak: Break?
        var noClasses: Bool { inBreak != nil || holiday.map { $0.kind == "holiday" || $0.kind == "family" } == true }
        var noWork: Bool { holiday.map { $0.kind == "holiday" || $0.kind == "family" } == true }
    }

    static func on(_ day: Date, rules: RangePlanner.Rules) -> Info {
        let key = Day.key(day)
        let own = rules.holidays ?? []
        let holiday = own.first { $0.day == key } ?? nigeria.first { $0.day == key } ?? light.first { $0.day == key }
        let breaks = (rules.breaks?.isEmpty == false) ? rules.breaks! : assumedBreaks
        let br = breaks.first { $0.from <= key && key <= $0.to }
        return Info(holiday: holiday, inBreak: br)
    }

    /// A day's usable frame shaped by what the day is: a family day takes a quarter of the usual study and no
    /// work, a public holiday half and no work, an eve the rules' light share, a break day three quarters.
    static func shape(_ f: inout RangePlanner.Frame, _ info: Info, _ r: RangePlanner.Rules) {
        switch info.holiday?.kind {
        case "family": f.light = 0.25; f.noWork = true
        case "holiday": f.light = 0.5; f.noWork = true
        case "light": f.light = r.lightDay
        default: if info.inBreak != nil { f.light = max(r.lightDay, 0.75) }
        }
    }

    /// The break the owner hasn't confirmed, when one falls in these days.
    static func assumption(from: Date, to: Date, rules: RangePlanner.Rules) -> Break? {
        guard rules.breaks?.isEmpty ?? true else { return nil }
        let a = Day.key(from), b = Day.key(to)
        return assumedBreaks.first { $0.from <= b && a <= $0.to }
    }
}
