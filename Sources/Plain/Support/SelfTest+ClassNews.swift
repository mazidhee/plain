import Foundation

extension SelfTest {
    /// Class announcements for the owner's own courses reach them: cancelled, holding, venue, a test; chatter and
    /// a course they don't take stay quiet; a cancellation frees the timetabled class it touches.
    static func classNewsChecks() {
        func course(_ code: String, _ wd: Int, _ start: String, _ end: String, room: String? = nil) -> SchoolTerm.Course {
            SchoolTerm.Course(code: code, title: code, units: 3, compulsory: true, style: "mixed", risk: 2, lecturers: nil,
                              slots: [SchoolTerm.Slot(weekday: wd, start: start, end: end, room: room, online: nil)], notes: [], exam: nil)
        }
        // Thu 3 Dec 2026, 21:05. ECN 458 is on Thursdays (5) at 16:30 — next week's, since today's is over; ECN 453 on Fridays (6) at 08:00.
        let term = SchoolTerm(name: "test", courses: [course("ECN 458", 5, "16:30", "18:00"), course("ECN 453", 6, "08:00", "10:00", room: "LT 2"),
                                                       course("ECN 451", 2, "14:00", "16:00")],
                              examsFrom: "2027-01-25", examsApprox: true, registrationBy: nil, goal: nil, folder: nil)
        let sent = Day.at(Day.date("2026-12-03")!, 21, 5)
        let chat = "Economics set 2k27"
        func parse(_ text: String, chat: String = chat) -> PlanCapture.Item? {
            PlanCapture.parse(text, sent: sent, app: "WhatsApp", chat: chat, from: "Class rep", agent: "school")
        }
        let cancel = parse("ECN 458 cancelled until next week")
        check(cancel?.kind == .classChange && cancel?.status == "cancelled" && cancel?.course == "ECN 458", "class news: a course code and 'cancelled' is a cancellation", "\(String(describing: cancel))")
        let hold = parse("ECN 453 is holding tomorrow, Fri 4 Dec, 08:00–10:00 (venue TBA)")
        check(hold?.status == "held" && hold?.day == "2026-12-04" && hold?.time == "08:00" && hold?.end == "10:00", "class news: 'is holding tomorrow 08:00–10:00' is a confirmation", "\(String(describing: hold))")
        let venue = parse("ECN 451 new venue is LT 4 on Monday")
        check(venue?.status == "venue" && venue?.place == "LT 4", "class news: a new venue", "\(String(describing: venue))")
        let test = parse("ECN 451 test on Monday 7 Dec, 10am")
        check(test?.kind == .test && test?.course == "ECN 451", "class news: a test announced", "\(String(describing: test))")
        check(parse("Good evening guys, who has the past questions? Abeg send") == nil, "class news: chatter is nothing")
        let other = parse("ECN 499 cancelled tomorrow")
        check(other != nil, "class news: another course's cancellation still parses")

        let items = [cancel, hold, venue, test, other].compactMap { $0 }
        let news = ClassNews.news(items, term: term, now: sent.addingTimeInterval(60))
        check(!news.contains { $0.course == "ECN 499" }, "class news: a course the owner doesn't take is left out")
        check(news.count == 4, "class news: the four about the owner's courses", "\(news.map(\.title))")
        if let c = news.first(where: { $0.course == "ECN 458" }) {
            check(c.status == "cancelled" && c.day == "2026-12-10" && c.freed?.hasSuffix("16:30–18:00") == true, "class news: the cancellation frees the next timetabled class", "\(c)")
        } else { check(false, "class news: ECN 458 is in the news") }
        if let h = news.first(where: { $0.course == "ECN 453" }), let s = h.classStart {
            check(s.timeIntervalSince(sent) < 12 * 3600, "class news: tomorrow 08:00 is within 12 hours of 21:05")
        } else { check(false, "class news: ECN 453 has a class start") }

        let fri = Day.date("2026-12-04")!
        let tomorrow = ClassNews.day(fri, term: term, items: items)
        check(tomorrow.count == 1 && tomorrow[0].status == "on" && tomorrow[0].source?.hasPrefix(chat) == true, "tomorrow's classes: ECN 453 confirmed by the chat", "\(tomorrow)")
        let thu = ClassNews.day(Day.date("2026-12-10")!, term: term, items: items)
        check(thu.first?.status == "cancelled", "tomorrow's classes: a cancelled class says so", "\(thu)")
        let mon = ClassNews.day(Day.date("2026-12-07")!, term: term, items: items)
        check(mon.first?.status == "on" && mon.first?.venue == "LT 4" && mon.first?.bring.isEmpty == false, "tomorrow's classes: venue and the test to bring", "\(mon)")
        let none = ClassNews.day(Day.date("2026-12-11")!, term: term, items: [])
        check(none.first?.status == "unconfirmed", "tomorrow's classes: only the timetable is unconfirmed")
    }
}
