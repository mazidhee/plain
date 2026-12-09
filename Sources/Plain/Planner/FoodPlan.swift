import Foundation

/// What to eat, planned like a student who cooks for themselves would: from what's actually in, with real
/// cooking times, a pot that lasts a few days instead of a new dish every meal, something quick on a packed
/// day, and buying food when there's no time or nothing in. The owner can say what they have and what they
/// feel like ("I have egg fried rice in", "I'm thinking spaghetti"), and that wins for the day. Meals near
/// home come from the owner's own dishes first, then simple staples for where they live (from the Mac's time
/// zone: in Lagos, spaghetti and egg, indomie, yam and egg sauce, a pot of jollof or stew). Pure, apart from
/// the food state it keeps in food.json.
enum FoodPlan {
    struct Dish: Codable, Equatable {
        var name: String
        /// Minutes to cook (0 for something bought or ready).
        var cook: Int
        /// Its main ingredient, any of these names (matched loosely against the pantry).
        var needs: [String] = []
        /// Lunch, dinner or either.
        var when: String = "any"
        /// A pot: cooked once, eaten for this many meals.
        var serves: Int = 1
        /// Bought, not cooked.
        var bought = false
    }

    /// What the owner said about food, and the pot on the go.
    struct State: Codable, Equatable {
        /// Ready to eat (leftovers, a pot): title and the day it was cooked.
        var ready: [Leftover] = []
        /// What they said they feel like, by day (YYYY-MM-DD).
        var wants: [String: String] = [:]
        /// What they said they have in, if they said, by day.
        var have: [String: [String]] = [:]

        struct Leftover: Codable, Equatable {
            var name: String
            var cooked: String
            /// Meals left in it.
            var left: Int
        }
    }

    static var url: URL { PlainPaths.file("food.json") }
    static func load() -> State { JSONFiles.load(State.self, from: url) ?? State() }
    static func save(_ s: State) { JSONFiles.save(s, to: url) }

    // MARK: Staples

    /// Simple food for a student who cooks a little, where they live. Nigeria by default for Lagos.
    static func staples(timeZone: String = TimeZone.current.identifier) -> [Dish] {
        if timeZone == "Africa/Lagos" {
            return [
                .init(name: "Spaghetti and egg", cook: 20, needs: ["pasta", "spaghetti"], when: "lunch"),
                .init(name: "Indomie and egg", cook: 10, needs: ["indomie", "noodle"]),
                .init(name: "Fried plantain and eggs", cook: 20, needs: ["plantain"], when: "dinner"),
                .init(name: "Yam and egg sauce", cook: 30, needs: ["yam"]),
                .init(name: "Bread and egg, with tea", cook: 10, needs: ["bread"], when: "dinner"),
                .init(name: "Oats with banana", cook: 5, needs: ["oat"], when: "breakfast"),
                .init(name: "Pot of jollof rice", cook: 50, needs: ["rice"], when: "lunch", serves: 3),
                .init(name: "Pot of rice and stew", cook: 60, needs: ["rice"], when: "lunch", serves: 4),
                .init(name: "Buy rice and beans or a plate from the buka", cook: 0, bought: true),
            ]
        }
        return [
            .init(name: "Pasta with eggs", cook: 20, needs: ["pasta", "spaghetti"], when: "lunch"),
            .init(name: "Eggs on toast", cook: 10, needs: ["bread"], when: "dinner"),
            .init(name: "Oats with banana", cook: 5, needs: ["oat"], when: "breakfast"),
            .init(name: "Rice bowl", cook: 30, needs: ["rice"], serves: 2),
            .init(name: "Buy something simple nearby", cook: 0, bought: true),
        ]
    }

    /// The owner's own dishes first (they said they can cook them), then the staples their kitchen allows.
    static func options(profile: WrenProfile, have: [String]? = nil, timeZone: String = TimeZone.current.identifier) -> [Dish] {
        let pantry = (have ?? profile.pantry).map { $0.lowercased() }
        func stocked(_ d: Dish) -> Bool {
            d.bought || pantry.isEmpty || d.needs.isEmpty || d.needs.contains { n in pantry.contains { $0.contains(n) || n.contains($0) } }
        }
        let own = profile.dishes.map { d -> Dish in
            let n = d.name.lowercased()
            let pot = ["jollof", "stew", "soup", "pot of", "fried rice"].contains { n.contains($0) } && d.minutes >= 40
            return Dish(name: d.name, cook: d.minutes, needs: [], when: "any", serves: pot ? 3 : 1)
        }
        var out = own
        for s in staples(timeZone: timeZone) where stocked(s) && !out.contains(where: { $0.name.lowercased() == s.name.lowercased() }) { out.append(s) }
        return out
    }

    // MARK: Choosing

    struct Choice: Equatable {
        var title: String
        /// Minutes for the block: cooking (if any) plus eating.
        var minutes: Int
        var note: String
    }

    /// The meal for `slot` ("lunch" or "dinner") on `day`: what they asked for, else a pot that's ready, else
    /// something that fits how full the day is. `busy` is 0…1, the share of the day's free time already planned.
    static func choose(slot: String, day: String, busy: Double, state: State, options: [Dish], eatMinutes: Int, rotation: Int) -> Choice {
        let label = slot.prefix(1).uppercased() + slot.dropFirst()
        if let want = state.wants[day], !want.isEmpty {
            let known = options.first { $0.name.lowercased().contains(want.lowercased()) || want.lowercased().contains($0.name.lowercased()) }
            let cook = known?.cook ?? 25
            return Choice(title: "\(label) · \(want.prefix(1).uppercased() + want.dropFirst())", minutes: eatMinutes + cook,
                          note: cook > 0 ? "What you said you feel like · \(cook) min to make" : "What you said you feel like")
        }
        // A pot keeps three days.
        let oldest = Day.date(day).flatMap { Calendar.current.date(byAdding: .day, value: -3, to: $0) }.map(Day.key) ?? day
        let fresh = state.ready.filter { $0.left > 0 && $0.cooked >= oldest }
        if let pot = fresh.first(where: { $0.cooked < day }) ?? fresh.first(where: { $0.cooked == day && slot == "dinner" }) {
            return Choice(title: "\(label) · \(pot.name) (leftover)", minutes: eatMinutes + 10, note: (pot.cooked == day ? "From today's pot" : "From the pot cooked \(Day.date(pot.cooked).map { DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: $0) - 1] } ?? pot.cooked)") + " · 10 min to warm")
        }
        let fits = options.filter { $0.when == "any" || $0.when == slot }
        let pool = fits.isEmpty ? options : fits
        guard !pool.isEmpty else { return Choice(title: label, minutes: eatMinutes, note: "") }
        // Packed day: the quickest thing, or buy. Easy day at lunch: cook a pot that covers the next meals.
        let pick: Dish
        if busy >= 0.8 {
            pick = pool.filter { !$0.bought }.min { $0.cook < $1.cook }.flatMap { $0.cook <= 20 ? $0 : nil } ?? pool.first { $0.bought } ?? pool.min { $0.cook < $1.cook }!
        } else if busy < 0.5, slot == "lunch", let pot = pool.filter({ $0.serves > 1 && !$0.bought }).sorted(by: { a, b in
            // A different pot from the last one, then the quickest.
            let ra = state.ready.contains { same(a.name, $0.name) }, rb = state.ready.contains { same(b.name, $0.name) }
            return ra != rb ? !ra : a.cook < b.cook
        }).first {
            pick = pot
        } else {
            let everyday = pool.filter { !$0.bought && $0.cook <= 30 }
            let list = everyday.isEmpty ? pool : everyday
            pick = list[abs(rotation) % list.count]
        }
        if pick.bought { return Choice(title: "\(label) · \(pick.name)", minutes: eatMinutes + 15, note: "A full day: buy it instead of cooking") }
        let pot = pick.serves > 1 ? " · makes \(pick.serves) meals, so the next ones are ready" : ""
        return Choice(title: "\(label) · \(pick.name)", minutes: eatMinutes + pick.cook, note: "\(pick.cook) min to cook\(pot)")
    }

    /// Two names for the same food: "Pot of jollof rice" and "Jollof rice and chicken".
    static func same(_ a: String, _ b: String) -> Bool {
        func key(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "pot of ", with: "").split(separator: " ").first.map(String.init) ?? "" }
        return !key(a).isEmpty && key(a) == key(b)
    }

    /// After the plan: a pot chosen for a meal counts as cooked that day, so the following meals use it.
    static func cooked(_ choice: Choice, day: String, options: [Dish], into state: inout State) {
        guard let d = options.first(where: { choice.title.hasSuffix($0.name) }), d.serves > 1 else {
            if choice.title.hasSuffix("(leftover)"), let i = state.ready.firstIndex(where: { choice.title.contains($0.name) && $0.left > 0 }) { state.ready[i].left -= 1 }
            return
        }
        state.ready.removeAll { $0.name == d.name }
        let name = d.name.replacingOccurrences(of: "Pot of ", with: "")
        state.ready.append(.init(name: name.prefix(1).uppercased() + name.dropFirst(), cooked: day, left: d.serves - 1))
    }

    /// Pots on plans of the last three days that went ahead (started, ticked or simply past) count as cooked.
    static func fromPlans(_ plans: [DayPlan], now: Date, into s: inout State) {
        for p in plans {
            for b in p.blocks where b.kind == .meal && b.state != .removed && b.end < now {
                guard let r = b.title.range(of: "Pot of ") else { continue }
                let name = String(b.title[r.upperBound...])
                guard !s.ready.contains(where: { $0.name.lowercased() == name.lowercased() }) else { continue }
                let serves = name.lowercased().contains("stew") ? 4 : 3
                s.ready.append(.init(name: name, cooked: Day.key(b.start), left: serves - 1))
            }
        }
    }

    /// What the owner said, kept for the day: food they have (replaces the guess for today), what they feel
    /// like, or a pot they cooked.
    static func record(have: [String]?, want: String?, cooked: String?, serves: Int?, day: String, into s: inout State) {
        if let have, !have.isEmpty { s.have[day] = have }
        if let want, !want.isEmpty { s.wants[day] = want }
        if let cooked, !cooked.isEmpty {
            s.ready.removeAll { $0.name.lowercased() == cooked.lowercased() }
            s.ready.append(.init(name: cooked, cooked: day, left: max(1, (serves ?? 3) - 1)))
        }
        // Keep a week.
        let cutoff = Day.key(Calendar.current.date(byAdding: .day, value: -7, to: Day.date(day) ?? Date()) ?? Date())
        s.wants = s.wants.filter { $0.key >= cutoff }
        s.have = s.have.filter { $0.key >= cutoff }
        s.ready = s.ready.filter { $0.cooked >= cutoff && $0.left > 0 }
    }
}
