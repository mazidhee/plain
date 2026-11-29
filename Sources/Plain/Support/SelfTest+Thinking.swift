import Foundation

extension SelfTest {
    /// Wren asks before it guesses, comes back to check on the day, and keeps daily notes.
    static func thinkingChecks() {
        // Questions: options as strings or objects; the recommended one first.
        let json = #"{"reply":"","why":["Chem first: lowest recall","Lunch from the pantry"],"ask":[{"header":"Lunch","question":"Cook or buy?","options":["Buy something",{"label":"Cook jollof","description":"40 min, you have rice","recommended":true}]},"Is the 3pm lab on?"]}"#
        let a = try? JSONDecoder().decode(Planner.ChatAnswer.self, from: Data(json.utf8))
        check(a?.ask?.count == 2, "ask: two questions read, one given as a bare string")
        check(a?.ask?.first?.options.first?.label == "Cook jollof" && a?.ask?.first?.options.first?.recommended == true, "ask: the recommended option comes first")
        check(a?.why?.contains("lowest recall") == true && a?.why?.contains("\n") == true, "why: lines kept")
        check(a?.reply.isEmpty == false && a?.silent == true, "ask: an empty reply gets a lead-in, and counts as no reply")
        let one = try? JSONDecoder().decode(Planner.ChatAnswer.self, from: Data(#"{"reply":"Hi","questions":{"question":"Gym today?","options":["Yes","No"]}}"#.utf8))
        check(one?.ask?.first?.question == "Gym today?" && one?.silent == false, "ask: \"questions\" as one object works too")
        let qs = a?.ask ?? []
        check(WrenQuestion.answer(qs, [0: ["Cook jollof"], 1: ["Yes"]]) == "Lunch: Cook jollof\nIs the 3pm lab on?: Yes", "answers become one message")
        check(qs.first?.asText.contains("1) Cook jollof (my pick)") == true, "questions read as text for the phone")
        let old = try? JSONDecoder().decode(WrenMessage.self, from: Data(#"{"id":"8F1C3C3E-4A39-4C55-9C80-1F7B2C7E0A11","role":"wren","text":"Hi","at":0,"steps":[],"timetableAdded":false}"#.utf8))
        check(old != nil && old?.questions == nil, "older saved messages still load")

        // Check-backs.
        let now = Day.at(Day.date("2031-11-20")!, 10, 0)
        check(CheckBacks.when("in 90m", now: now) == now.addingTimeInterval(5400) && CheckBacks.when("in 2h", now: now) == now.addingTimeInterval(7200), "check-back: in 90m, in 2h")
        check(CheckBacks.when("14:30", now: now) == Day.at(now, 14, 30) && CheckBacks.when("2:30pm", now: now) == Day.at(now, 14, 30), "check-back: a clock time")
        check(CheckBacks.when("9:00", now: now).map { Calendar.current.isDate($0, inSameDayAs: now.addingTimeInterval(86400)) } == true, "check-back: a time already past means tomorrow")
        CheckBacks.save([])
        CheckBacks.add(at: now.addingTimeInterval(3600), note: "lunch cooked?", now: now)
        CheckBacks.add(at: now.addingTimeInterval(3900), note: "study started?", now: now)
        check(CheckBacks.pending.count == 1 && CheckBacks.pending[0].note.contains("study started?"), "check-back: two close together merge into one")
        CheckBacks.add(at: now.addingTimeInterval(-3 * 3600), note: "stale", now: now)
        check(CheckBacks.takeDue(now).isEmpty && CheckBacks.pending.count == 1, "check-back: one missed by hours is dropped quietly")
        check(CheckBacks.takeDue(now.addingTimeInterval(3700)).count == 1 && CheckBacks.pending.isEmpty, "check-back: due ones fire once")
        CheckBacks.save([])

        // Daily notes.
        DailyNotes.write("2031-11-18", "# 2031-11-18\n\nCooked jollof at 13:00.\nStudied organic chem 50 min.")
        DailyNotes.write("2031-11-19", "# 2031-11-19\n\nSkipped lunch; gym at 18:00.")
        let hits = DailyNotes.search("jollof")
        check(hits.count == 1 && hits[0].day == "2031-11-18" && hits[0].lines == ["Cooked jollof at 13:00."], "notes: search finds the day and the line")
        check(DailyNotes.search("").first?.day == "2031-11-19", "notes: newest first")
        try? FileManager.default.removeItem(at: DailyNotes.url("2031-11-18")); try? FileManager.default.removeItem(at: DailyNotes.url("2031-11-19"))

        check(WrenTools.named("look_at_day") != nil && WrenTools.named("check_back")?.effect == .write && WrenTools.named("recall") != nil, "the new tools are listed")
    }
}
