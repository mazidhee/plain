import Foundation
import Network

/// Plain and Tide as one study system: study blocks open the exact course and topic in Tide (weakest first), a
/// block's end is checked against what Tide logged, and Tide hears what's on the calendar and which of its own
/// revision blocks were studied. Against a fake Tide on a port of its own: never the owner's Tide or calendar.
extension SelfTest {
    /// A small HTTP server standing in for Tide's study API: answers from `routes`, records every request.
    final class FakeTide: @unchecked Sendable {
        struct Request { var method: String; var path: String; var headers: [String: String]; var body: String }
        private let listener: NWListener
        private let queue = DispatchQueue(label: "plain.selftest.fake-tide")
        private let lock = NSLock()
        private var _requests: [Request] = []
        /// "GET /v1/today" → (status, JSON).
        var routes: [String: (Int, String)] = [:]
        var requests: [Request] { lock.lock(); defer { lock.unlock() }; return _requests }
        private(set) var port: UInt16 = 0

        init() throws {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: params)
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { s in if case .ready = s { ready.signal() } }
            listener.newConnectionHandler = { [weak self] c in self?.serve(c) }
            listener.start(queue: queue)
            _ = ready.wait(timeout: .now() + 5)
            port = listener.port?.rawValue ?? 0
        }

        var base: String { "http://127.0.0.1:\(port)/v1" }
        func stop() { listener.cancel() }

        private func serve(_ c: NWConnection) {
            c.start(queue: queue)
            read(c, Data())
        }

        private func read(_ c: NWConnection, _ got: Data) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, _ in
                guard let self else { return }
                var all = got
                if let data { all.append(data) }
                let text = String(decoding: all, as: UTF8.self)
                guard let split = text.range(of: "\r\n\r\n") else { if !done { self.read(c, all) }; return }
                let head = text[..<split.lowerBound].split(separator: "\r\n").map(String.init)
                var headers: [String: String] = [:]
                for h in head.dropFirst() { if let i = h.firstIndex(of: ":") { headers[h[..<i].lowercased()] = h[h.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
                let body = String(text[split.upperBound...])
                if let n = headers["content-length"].flatMap(Int.init), body.utf8.count < n, !done { self.read(c, all); return }
                let parts = (head.first ?? "").split(separator: " ")
                let method = parts.first.map(String.init) ?? ""
                let target = parts.dropFirst().first.map(String.init) ?? "/"
                let path = String(target.split(separator: "?").first ?? "")
                self.lock.lock(); self._requests.append(.init(method: method, path: target, headers: headers, body: body)); self.lock.unlock()
                let (status, json) = self.routes["\(method) \(path)"] ?? (404, "{\"error\":\"No such endpoint.\"}")
                let resp = "HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(json.utf8.count)\r\nConnection: close\r\n\r\n\(json)"
                c.send(content: Data(resp.utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
    }

    static func tideSyncChecks() {
        let cal = Calendar.current
        let now = Date()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plain-tidesync-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        TideSync.stateURL = dir.appendingPathComponent("tide-sync.json")
        defer { TideSync.stateURL = nil; try? FileManager.default.removeItem(at: dir) }

        // 1. Links open the exact course and topic in Tide, weakest topics first, and round again.
        var micro = StudyPlanner.Course(code: "ECN 451", title: "Advanced Microeconomics", units: 3, risk: 3, style: "analytical")
        micro.topics = ["Welfare economics", "General equilibrium"]
        micro.scope = "folder:School/ECN451"
        let s0 = StudyPlanner.session(micro, progress: 0.5, daysToExam: 30, n: 0)
        let s1 = StudyPlanner.session(micro, progress: 0.5, daysToExam: 30, n: 1)
        let s2 = StudyPlanner.session(micro, progress: 0.5, daysToExam: 30, n: 2)
        check(s0.link == "tide://session?mode=quiz&topic=Welfare%20economics&scope=folder%3ASchool%2FECN451", "tide sync: a session opens the topic inside the course", s0.link)
        check(s0.topic == "Welfare economics" && s1.topic == "General equilibrium" && s2.topic == "Welfare economics", "tide sync: sessions take the weakest topics in turn")
        check(s0.what == "practice questions · Welfare economics", "tide sync: the block says which topic", s0.what)
        check(StudyPlanner.parts(s0.link).topic == "Welfare economics" && StudyPlanner.parts(s0.link).scope == "folder:School/ECN451", "tide sync: a link's topic and scope read back")
        // Plain's link checker in the app (tide:// plus [\w/?=&%.-]) takes every link made here.
        let safe = try! NSRegularExpression(pattern: "^tide://[\\w/?=&%.-]+$")
        check(safe.firstMatch(in: s0.link, range: NSRange(s0.link.startIndex..., in: s0.link)) != nil, "tide sync: links pass the app's open-in-Tide check")
        let exam = StudyPlanner.session(micro, progress: 0.9, daysToExam: 5, n: 0)
        check(exam.link.hasPrefix("tide://exam?topic=Welfare%20economics&scope=") && exam.link.hasSuffix("questions=5&minutes=45"), "tide sync: exam week is timed questions on the weak topic", exam.link)
        var bare = micro; bare.topics = []; bare.scope = nil
        check(StudyPlanner.session(bare, progress: 0.1, daysToExam: 30).link == "tide://session?mode=teach&topic=ECN%20451%20Advanced%20Microeconomics", "tide sync: without Tide's topics, the course names the session")

        // Tide's own revision blocks keep their id in the link, review days are timed exams, catch-ups take the weakest topic.
        let day = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now))!
        let rules = RangePlanner.Rules()
        let blocks = [StudyPlanner.TideBlock(id: "b-1", kind: "study", date: day, start: Day.at(day, "09:00"), minutes: 60, course: "ECN 451", topic: "Welfare economics", done: false),
                      StudyPlanner.TideBlock(id: "b-2", kind: "review", date: day, start: Day.at(day, "11:00"), minutes: 120, course: "ECN 451", topic: "Final review", done: false),
                      StudyPlanner.TideBlock(id: "b-3", kind: "catchup", date: day, start: Day.at(day, "14:00"), minutes: 60, course: nil, topic: "Catch up on missed blocks", done: false)]
        let out = StudyPlanner.plan([micro], windowStart: cal.date(byAdding: .day, value: 50, to: now), today: now, from: day, to: day, rules: rules, tide: blocks)
        let t1 = out.tasks.first { $0.id == "tide-b-1" }, t2 = out.tasks.first { $0.id == "tide-b-2" }, t3 = out.tasks.first { $0.id == "tide-b-3" }
        check(StudyPlanner.parts(t1?.link).block == "b-1" && t1?.link?.hasPrefix("tide://session?mode=recall&topic=Welfare%20economics&scope=") == true, "tide sync: a Tide block opens its topic and names itself", t1?.link ?? "nil")
        check(t2?.link?.hasPrefix("tide://exam?") == true && StudyPlanner.parts(t2?.link).block == "b-2", "tide sync: a final review is a timed exam", t2?.link ?? "nil")
        check(t3?.title == "Catch-up: ECN 451 · Welfare economics" && t3?.course == "ECN 451", "tide sync: a catch-up goes to the weakest topic", t3?.title ?? "nil")

        // 2. How a block went is what Tide logged inside it.
        let start = now.addingTimeInterval(-70 * 60), end = now.addingTimeInterval(-10 * 60)
        func session(_ from: Date, _ minutes: Int, label: String = "quiz: Welfare economics") -> TideAPI.Session {
            .init(start: from, end: from.addingTimeInterval(Double(minutes) * 60), minutes: minutes, activity: "lesson", label: label, notebook: nil, path: nil)
        }
        check(TideSync.studied(start: start, end: end, sessions: [session(start.addingTimeInterval(300), 50)]) == 50, "tide sync: study inside the block counts")
        check(TideSync.studied(start: start, end: end, sessions: [session(start.addingTimeInterval(-7200), 30)]) == 0, "tide sync: study at another time doesn't")
        check(TideSync.studied(start: start, end: end, sessions: [session(start.addingTimeInterval(20 * 60), 90)]) == 60, "tide sync: never more than the block")
        check(TideSync.studied(start: start, end: end, sessions: [session(start.addingTimeInterval(15 * 60), 50)]) == 50, "tide sync: starting late still counts")
        let linkNote = "Every 2 days · 6h left\n" + s0.link
        var blk = PlanBlock(id: "study-1", kind: .study, title: "ECN 451: practice questions · Welfare economics", start: start, end: end, note: linkNote, busy: true, state: .kept)
        check(TideSync.link(blk) == s0.link, "tide sync: the block's Tide link is read from its note")
        check(TideSync.state(blk, studied: 35, now: now) == "done" && TideSync.state(blk, studied: 10, now: now) == "missed", "tide sync: half the block in Tide is done, less is missed")
        var later = blk; later.start = now.addingTimeInterval(3600); later.end = now.addingTimeInterval(7200)
        check(TideSync.state(later, studied: 0, now: now) == "planned", "tide sync: a block to come is planned")
        blk.started = true
        check(TideSync.state(blk, studied: 0, now: now) == "missed", "tide sync: opening Tide isn't studying")
        blk.started = false

        // 3. Tide and the registration plan disagree: said once, again only when the difference changes.
        check(TideSync.raiseCourseMismatch(tideOnly: ["ECN 454"], planOnly: ["ECN 451"], now: now), "tide sync: a course difference is raised")
        check(TideSync.raiseCourseMismatch(tideOnly: ["ECN 454"], planOnly: ["ECN 451"], now: now), "tide sync: …and still that day")
        check(!TideSync.raiseCourseMismatch(tideOnly: ["ECN 454"], planOnly: ["ECN 451"], now: now.addingTimeInterval(2 * 86400)), "tide sync: …but not raised again after")
        check(TideSync.raiseCourseMismatch(tideOnly: ["ECN 454", "ECN 456"], planOnly: ["ECN 451"], now: now.addingTimeInterval(2 * 86400)), "tide sync: a new difference is raised")

        // 4. Against a fake Tide: topics, the live view, the check-in, the schedule and ticking Tide's block.
        guard let tide = try? FakeTide(), tide.port > 0 else { check(false, "tide sync: fake Tide starts"); return }
        setenv("PLAIN_TIDE_API", tide.base, 1)
        defer { unsetenv("PLAIN_TIDE_API"); tide.stop() }
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let studiedAt = start.addingTimeInterval(5 * 60)
        tide.routes["GET /v1/school/topics"] = (200, """
            {"model":true,"courses":[{"course":"ECN 451","title":"Advanced Microeconomics","exam":"2027-01-25","examConfirmed":false,"scope":"folder:School/ECN451","mastery":0.2,
              "topics":[{"title":"Welfare economics","weight":5,"pastQuestions":null,"mastery":null,"priority":5,"why":"not studied yet, weight 5"},
                        {"title":"Consumer theory","weight":4,"pastQuestions":3,"mastery":0.9,"priority":0.4,"why":"90% mastered, weight 4"}]}]}
            """)
        tide.routes["GET /v1/today"] = (200, """
            {"date":"\(Day.key(now))","minutes":50,"thisWeek":200,"streak":3,"sessions":1,"cards":0,"now":{"label":"quiz: Welfare economics","since":"\(iso.string(from: now.addingTimeInterval(-600)))","minutes":10}}
            """)
        tide.routes["GET /v1/sessions"] = (200, """
            {"count":1,"minutes":50,"sessions":[{"start":"\(iso.string(from: studiedAt))","end":"\(iso.string(from: studiedAt.addingTimeInterval(50 * 60)))","minutes":50,"activity":"lesson","label":"quiz: Welfare economics"}]}
            """)
        tide.routes["PUT /v1/plain/schedule"] = (200, "{\"ok\":true,\"count\":1}")
        tide.routes["POST /v1/school/blocks/b-1"] = (200, "{\"ok\":true,\"id\":\"b-1\",\"done\":true}")

        let topics = wait { try? await TideAPI.topics(token: "test-token") }
        check(topics?.courses.first?.topics.first?.title == "Welfare economics" && topics?.courses.first?.scope == "folder:School/ECN451", "tide sync: Tide's topics read, weakest first")

        let plans = PlanStore(directory: dir.appendingPathComponent("plans"))
        let planner = Planner(store: plans, memory: WrenMemory(url: dir.appendingPathComponent("memory.md")))
        var today = DayPlan(day: Day.key(now))
        let tideLink = StudyPlanner.link("session", mode: "recall", topic: "Welfare economics", scope: "folder:School/ECN451", block: "b-1")
        today.blocks = [PlanBlock(id: "study-1", kind: .study, title: "ECN 451: Welfare economics", start: start, end: end, note: "From Tide's revision plan\n" + tideLink, busy: true, state: .kept),
                        PlanBlock(id: "study-2", kind: .study, title: "ECN 451: practice questions · Consumer theory", start: now.addingTimeInterval(3 * 3600), end: now.addingTimeInterval(4 * 3600), note: s1.link, busy: true, state: .kept)]
        today.approvedAt = now
        plans.save(today)

        let live = wait { await planner.studyNow(now: now, token: "test-token") }
        check(live.tide?.label == "quiz: Welfare economics" && live.line.hasPrefix("Studying quiz: Welfare economics in Tide, 10m in"), "tide sync: studying now comes from Tide live", live.line)
        check(live.over.first?.state == "done" && live.over.first?.studied == 50 && live.next?.id == "study-2" && live.next?.link == s1.link, "tide sync: today's blocks, how they went and the next one's link")

        let checked = wait { await planner.studyCheckIns(now: now, token: "test-token", notifyUser: false) }
        check(checked.map(\.id) == ["study-1"] && checked.first?.state == "done", "tide sync: a study block's end is checked against Tide's minutes")
        check(plans.load(Day.key(now))?.blocks.first { $0.id == "study-1" }?.done == true, "tide sync: a block studied in Tide is ticked in Plain")
        let again = wait { await planner.studyCheckIns(now: now, token: "test-token", notifyUser: false) }
        check(again.isEmpty, "tide sync: each block is checked in on once")

        let said = wait { await planner.syncTide(now: now, token: "test-token") }
        let put = tide.requests.first { $0.method == "PUT" }
        let body = put.flatMap { try? JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? [String: Any] }
        let sent = (body?["blocks"] as? [[String: Any]]) ?? []
        check(put?.path == "/v1/plain/schedule" && put?.headers["authorization"] == "Bearer test-token" && put?.headers["content-type"] == "application/json",
              "tide sync: the schedule goes to Tide with the token, as JSON", put.map { "\($0.method) \($0.path) \($0.headers)" } ?? "no PUT")
        let first = sent.first { $0["id"] as? String == "study-1" }
        check(first?["state"] as? String == "done" && first?["tideBlock"] as? String == "b-1" && first?["topic"] as? String == "Welfare economics"
              && first?["studied"] as? Int == 50 && first?["start"] as? String == Day.hhmm(start), "tide sync: each block says its time, topic, Tide block and how it went", "\(first ?? [:])")
        check(sent.first { $0["id"] as? String == "study-2" }?["state"] as? String == "planned", "tide sync: blocks to come are planned")
        let from = body?["from"] as? String ?? "", to = body?["to"] as? String ?? ""
        check(from == Day.key(cal.date(byAdding: .day, value: -7, to: cal.startOfDay(for: now))!) && to > Day.key(now), "tide sync: a week back to three weeks ahead", "\(from)…\(to)")
        let ticks = tide.requests.filter { $0.method == "POST" }
        check(ticks.map(\.path) == ["/v1/school/blocks/b-1"] && ticks.first?.body.contains("\"done\":true") == true, "tide sync: Tide's own block is ticked once studied", said)
        _ = wait { await planner.syncTide(now: now, token: "test-token") }
        check(tide.requests.filter { $0.method == "POST" }.count == 1, "tide sync: …and only once")
        check(TideSync.load().problem == nil && TideSync.load().pushedAt != nil, "tide sync: a good sync is noted")

        // An older Tide without the write endpoints: noted, nothing breaks.
        tide.routes["PUT /v1/plain/schedule"] = (405, "{\"error\":\"Read-only: only GET is allowed.\"}")
        let old = wait { await planner.syncTide(now: now, token: "test-token") }
        check(old.contains("Read-only") && TideSync.load().problem?.contains("Read-only") == true, "tide sync: an older Tide's refusal is noted, not raised", old)
        // No token, no writes.
        let none = wait { await planner.syncTide(now: now, token: "") }
        check(none.contains("token"), "tide sync: without a token nothing is sent", none)
    }
}
