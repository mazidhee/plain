import Foundation

/// Goals and the habits that get there ("bulk up": eat 4 times a day, push-ups each morning, run three
/// evenings a week). Habits are routines, so every plan makes room for them; streaks count the days a
/// habit's block was ticked off.
struct Goal: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var title: String
    var target: String = ""
    var created = Date()
    /// Routine titles that belong to this goal.
    var habits: [String] = []
}

struct MealPlan: Codable, Equatable {
    struct Meal: Codable, Equatable { var when: String; var name: String; var minutes: Int?; var notes: String? }
    struct DayMeals: Codable, Equatable { var day: String; var meals: [Meal] }
    var made: Date
    var goal: String
    var days: [DayMeals]
    var shopping: [String] = []

    var text: String {
        days.map { d in "\(d.day): " + d.meals.map { "\($0.when) \($0.name)" }.joined(separator: "; ") }.joined(separator: "\n")
            + (shopping.isEmpty ? "" : "\nTo buy: " + shopping.joined(separator: ", "))
    }

    /// Today's meals, if the plan covers today.
    func meals(on date: Date) -> [Meal] {
        let key = Day.key(date)
        let name = DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: date) - 1].lowercased()
        return days.first { $0.day == key || $0.day.lowercased().hasPrefix(name.prefix(3)) }?.meals ?? []
    }
}

enum Goals {
    static var url: URL { PlainPaths.file("goals.json") }
    static func load() -> [Goal] { JSONFiles.load([Goal].self, from: url) ?? [] }
    static func save(_ g: [Goal]) { JSONFiles.save(g, to: url) }

    static var mealURL: URL { PlainPaths.file("meal-plan.json") }
    static func meals() -> MealPlan? { JSONFiles.load(MealPlan.self, from: mealURL) }

    /// Habits as "title|minutes|when|days" separated by ";" (days as weekday numbers joined by ",").
    static func parseHabits(_ s: String) -> [Routine] {
        s.split(separator: ";").compactMap { part in
            let f = part.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let title = f.first, !title.isEmpty else { return nil }
            let minutes = f.count > 1 ? Int(f[1].filter(\.isNumber)) ?? 20 : 20
            let when = f.count > 2 ? Routine.When(rawValue: f[2].lowercased()) ?? .any : .any
            let days = f.count > 3 ? f[3].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { (1...7).contains($0) } : []
            return Routine(title: title, minutes: max(5, minutes), when: when, days: days)
        }
    }

    /// Saves a goal and adds its habits as routines (replacing ones with the same title).
    static func set(_ title: String, target: String, habits: String, planner: Planner) async -> Goal {
        let routines = parseHabits(habits)
        var all = load()
        var g = all.first { $0.title.caseInsensitiveCompare(title) == .orderedSame } ?? Goal(title: title)
        g.target = target.isEmpty ? g.target : target
        g.habits = TickSync.unique(g.habits + routines.map(\.title))
        all.removeAll { $0.id == g.id }
        all.append(g)
        save(all)
        await MainActor.run {
            for r in routines {
                planner.routines.removeAll { $0.title.lowercased() == r.title.lowercased() }
                planner.routines.append(r)
            }
        }
        return g
    }

    /// Days in a row (up to yesterday, plus today if done) a habit's block was ticked off.
    static func streak(_ habit: String, planner: Planner, today: Date = Date()) -> Int {
        let cal = Calendar.current
        func did(_ d: Date) -> Bool {
            (planner.store.load(Day.key(d))?.blocks ?? []).contains { $0.isDone && $0.title.lowercased().contains(habit.lowercased()) }
        }
        var n = did(today) ? 1 : 0
        var d = cal.date(byAdding: .day, value: -1, to: today)!
        while did(d) { n += 1; d = cal.date(byAdding: .day, value: -1, to: d)! }
        return n
    }

    /// For the morning brief: today's habits with their streaks, and today's meals.
    static func habitLines(on day: Date, planner: Planner) -> [Briefs.Line] {
        var out = planner.routines.filter { $0.applies(to: day) }.map { r -> Briefs.Line in
            let s = streak(r.title, planner: planner, today: day)
            return Briefs.Line(text: r.title, detail: "\(Day.duration(r.minutes)), \(r.when.rawValue)" + (s > 1 ? " · \(s)-day streak" : ""), source: "Routine")
        }
        if let t = planner.profile.training, t.days.isEmpty || t.days.contains(Calendar.current.component(.weekday, from: day)) {
            out.append(Briefs.Line(text: t.kind, detail: "\(Day.duration(t.minutes)), \(t.when.rawValue)", source: "Training"))
        }
        if let m = meals()?.meals(on: day), !m.isEmpty {
            out.append(Briefs.Line(text: "Meals: " + m.map(\.name).joined(separator: ", "), source: "Meal plan"))
        }
        return out
    }

    struct MealAnswer: Decodable {
        var days: [Planner.Lenient<MealPlan.DayMeals>]?
        var shopping: [String]?
    }

    static let mealSystem = """
    You plan meals for one person for the next days. Use their eating goal (for a bulk: a calorie surplus, \
    protein at every meal, never long gaps), what they have at home, what they can cook and how long it takes, \
    and their cooking skill. Vary the days; simple one-pot cooking on busy days. Times are "breakfast", \
    "lunch", "snack", "dinner" or "HH:MM". Answer with JSON only: {"days":[{"day":"YYYY-MM-DD","meals":[{"when", \
    "name","minutes","notes"}]}],"shopping":["things to buy"]}.
    """

    static func mealPlan(days: Int, note: String, planner: Planner) async throws -> MealPlan {
        let p = await MainActor.run { planner.profile }
        let goal = load().map(\.title).joined(separator: "; ")
        var prompt = "Days: " + (0..<max(1, min(14, days))).map { Day.key(Calendar.current.date(byAdding: .day, value: $0, to: Date())!) }.joined(separator: ", ")
        prompt += "\nEating goal: \(p.eatingGoal.isEmpty ? (goal.isEmpty ? "eat well" : goal) : p.eatingGoal)"
        if !goal.isEmpty { prompt += "\nGoals: \(goal)" }
        prompt += "\nMeals a day: \(p.mealsPerDay), snacks: \(p.snacks), longest gap awake: \(p.maxGapHours) hours. Wakes \(p.wake), bed \(p.bed)."
        if !p.pantry.isEmpty { prompt += "\nAt home: " + p.pantry.joined(separator: ", ") }
        if !p.dishes.isEmpty { prompt += "\nCan cook: " + p.dishes.map { "\($0.name) (\($0.minutes) min)" }.joined(separator: "; ") }
        if !p.cookingSkill.isEmpty { prompt += "\nCooking skill: \(p.cookingSkill)" }
        if !note.isEmpty { prompt += "\nNote: \(note)" }
        let a = try await ClaudeCLI.askJSON(prompt, system: mealSystem, as: MealAnswer.self, model: planner.settings.model, purpose: "meals")
        let plan = MealPlan(made: Date(), goal: p.eatingGoal.isEmpty ? goal : p.eatingGoal, days: (a.days ?? []).compactMap(\.value), shopping: a.shopping ?? [])
        guard !plan.days.isEmpty else { throw ClaudeCLI.Failure.badAnswer("no days in the meal plan") }
        JSONFiles.save(plan, to: mealURL)
        return plan
    }
}
