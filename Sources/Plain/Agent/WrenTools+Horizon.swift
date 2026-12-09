import Foundation

extension WrenTools {
    /// The long view and food: the weeks ahead, and what the owner has in, wants and has cooked.
    static let horizonTools: [WrenTool] = [
        WrenTool(name: "plan_horizon", summary: "The long view, week by week for up to a year: where the owner is and where they're heading (first exam and how far, revision still to do and how much a week, nearest deadline, next break), then each week's purpose (normal, exam run-up, exams, break, holiday) with its exams, deadlines, notable calendar events and the revision it should carry per course. Writes nothing. Use it for \"this semester\", \"till my exams\", \"the next few months\", \"this year\"; plan_range and plan_month then plan the days in detail.",
                 args: [("weeks?", "how many weeks, 1 to 52 (default 16)"), ("from?", "first day (default today)")]) { p, a in
            let from = day(a.s("from")) ?? Date()
            let o = await p.planHorizon(from: from, weeks: a.int("weeks") ?? 16)
            return .read(Horizon.describe(o), step: "Looked \(o.weeks.count) weeks ahead")
        },
        WrenTool(name: "food", summary: "What the owner said about food, so the plan's meals are real: what they have in (replaces the pantry for that day), what they feel like eating, or a pot they cooked (its leftovers become the next meals). Then re-plan the day for the meal blocks to follow it.",
                 args: [("have?", "foods they have in, comma separated (\"eggs, spaghetti, plantain\")"), ("want?", "what they feel like (\"spaghetti\", \"egg fried rice\")"),
                        ("cooked?", "a pot they cooked (\"jollof rice\")"), ("serves?", "meals the pot makes, default 3"), ("day?", "default today")], effect: .write) { _, a in
            guard let d = day(a.s("day")) else { return .fail("I couldn't read the day.") }
            let have = a.s("have").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !have.isEmpty || !a.s("want").isEmpty || !a.s("cooked").isEmpty else { return .fail("Say what they have, want or cooked.") }
            var s = FoodPlan.load()
            FoodPlan.record(have: have.isEmpty ? nil : have, want: a.s("want"), cooked: a.s("cooked"), serves: a.int("serves"), day: Day.key(d), into: &s)
            FoodPlan.save(s)
            var said: [String] = []
            if !have.isEmpty { said.append("has \(have.joined(separator: ", "))") }
            if !a.s("want").isEmpty { said.append("wants \(a.s("want"))") }
            if !a.s("cooked").isEmpty { said.append("cooked \(a.s("cooked"))") }
            return .done("Noted for \(Day.dayLabel(d)): \(said.joined(separator: "; ")). Plans made from now use it (plan_range with fresh for today).")
        },
    ]
}
