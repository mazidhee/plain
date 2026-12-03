import Foundation

/// Teams and Mail sends, against a fake Teams: nothing here touches the real Teams or Mail.
extension SelfTest {
    /// A Teams that keeps its message box in memory. `tags` false types @Name as plain text, like a
    /// mention list that never came up; `types` false drops typing, like the blind-Enter bug.
    final class FakeTeams: TeamsRoute {
        let name: String
        var tags = true, types = true, opens = true
        var box: [(String, Bool)] = []
        var sent: [String] = []
        var thread: [String] = ["older message"]
        init(_ name: String) { self.name = name }
        var unavailable: String? { nil }
        func open(_ to: String) async -> String? { opens ? nil : "Teams' search didn't offer \(to)" }
        func clear() async -> String? { box = []; return nil }
        func type(_ text: String) async -> String? { if types { box.append((text, false)) }; return nil }
        func mention(_ name: String) async -> String? { box.append(tags ? (name, true) : ("@" + name, false)); return nil }
        func read() async -> ComposerReading? {
            ComposerReading(text: box.map(\.0).joined(), mentions: box.filter(\.1).map(\.0))
        }
        func send() async -> String? {
            let text = box.map(\.0).joined()
            sent.append(text); thread.append(text); box = []
            return nil
        }
        func thread() async -> [String] { thread }
    }

    static func wait<T>(_ work: @escaping () async -> T) -> T {
        let done = DispatchSemaphore(value: 0)
        var out: T?
        Task.detached { out = await work(); done.signal() }
        done.wait()
        return out!
    }

    static func sendChecks() {
        let text = "good morning @Leke Ojo, could you share the Mixpanel login?"
        check(TeamsSend.pieces(text, mentions: ["Leke Ojo"]) == [.text("good morning "), .mention("Leke Ojo"), .text(", could you share the Mixpanel login?")],
              "teams: text split into typing and mention picks", "\(TeamsSend.pieces(text, mentions: ["Leke Ojo"]))")
        check(TeamsSend.problem(ComposerReading(text: "", mentions: []), text: text, mentions: ["Leke Ojo"])?.contains("empty") == true,
              "teams: an empty box is never sendable (the blind-Enter bug)")
        check(TeamsSend.problem(ComposerReading(text: text, mentions: []), text: text, mentions: ["Leke Ojo"])?.contains("not a mention tag") == true,
              "teams: a typed @Name isn't a tag")
        check(TeamsSend.problem(ComposerReading(text: "good morning Leke Ojo, could you share the Mixpanel login?", mentions: ["Leke Ojo"]), text: text, mentions: ["Leke Ojo"]) == nil,
              "teams: text and tag read back")

        let saved = (TeamsSend.routes, TeamsSend.pause, Outbound.dryRun)
        defer { TeamsSend.routes = saved.0; TeamsSend.pause = saved.1; Outbound.dryRun = saved.2 }
        TeamsSend.pause = { _ in }
        Outbound.dryRun = false

        // The app drops the typing; the web works: the draft comes from the web, and says so.
        let app = FakeTeams("app"), web = FakeTeams("web")
        app.types = false
        TeamsSend.routes = { [app, web] }
        let drafted = wait { await TeamsSend.draft(to: "Product & Design Space", text: text, mentions: ["Leke Ojo"]) }
        let id = drafted.text.components(separatedBy: "Draft id: ").last?.components(separatedBy: "\n").first ?? ""
        check(drafted.ok && drafted.text.contains("Typed in web") && app.sent.isEmpty && web.sent.isEmpty && !id.isEmpty,
              "teams: falls back to the web when the app's box stays empty, and sends nothing while drafting", drafted.text)

        // Neither can tag the mention: no draft, nothing to approve, and it says what failed.
        let noTagApp = FakeTeams("app"), noTagWeb = FakeTeams("web")
        noTagApp.tags = false; noTagWeb.tags = false
        TeamsSend.routes = { [noTagApp, noTagWeb] }
        let untagged = wait { await TeamsSend.draft(to: "Product & Design Space", text: text, mentions: ["Leke Ojo"]) }
        check(!untagged.ok && untagged.text.contains("not a mention tag") && untagged.text.contains("nothing was sent"),
              "teams: an untaggable mention is reported, not offered", untagged.text)

        TeamsSend.routes = { [app, web] }
        let changed = wait { await TeamsSend.send(draft: id, to: "Product & Design Space", text: "something else") }
        check(!changed.ok && web.sent.isEmpty, "teams: a different text than the checked draft isn't sent", changed.text)
        let unknown = wait { await TeamsSend.send(draft: "nope", to: "Product & Design Space", text: text) }
        check(!unknown.ok, "teams: no send without a draft")

        let box = web.box
        web.box = []
        let emptied = wait { await TeamsSend.send(draft: id, to: "Product & Design Space", text: text) }
        check(!emptied.ok && web.sent.isEmpty && emptied.text.contains("changed"), "teams: a box emptied since the check isn't sent", emptied.text)
        web.box = box

        Outbound.dryRun = true
        let dry = wait { await TeamsSend.send(draft: id, to: "Product & Design Space", text: text) }
        check(dry.ok && dry.text.contains("Test run") && web.sent.isEmpty, "teams: the no-send switch stops it", dry.text)
        Outbound.dryRun = false

        let sent = wait { await TeamsSend.send(draft: id, to: "Product & Design Space", text: text) }
        check(sent.ok && web.sent == ["good morning Leke Ojo, could you share the Mixpanel login?"] && sent.text.contains("shows in the thread"),
              "teams: sends the checked text once and sees it in the thread", "\(sent.text) \(web.sent)")
        let again = wait { await TeamsSend.send(draft: id, to: "Product & Design Space", text: text) }
        check(!again.ok && web.sent.count == 1, "teams: a draft sends only once")

        let work = AppleMail.Account(id: "W", name: "Work", email: "me@work.co", kind: "Exchange")
        let personal = AppleMail.Account(id: "P", name: "Google", email: "me@gmail.com", kind: "Gmail")
        if case .ok(let plan) = MailSend.plan(to: ["Leke <leke@work.co>"], cc: ["a@b.co"], subject: " Mixpanel ", body: "Hi", from: "", accounts: [personal, work]) {
            check(plan.accountID == "W" && plan.to == ["leke@work.co"] && plan.cc == ["a@b.co"] && plan.subject == "Mixpanel", "mail: work account by default, addresses only", "\(plan)")
        } else { check(false, "mail: a good email plans") }
        if case .ok(let plan) = MailSend.plan(to: ["x@y.co"], cc: [], subject: "S", body: "B", from: "Personal", accounts: [personal, work]) {
            check(plan.accountID == "P", "mail: from picks the Mail account")
        } else { check(false, "mail: from Personal plans") }
        check(MailSend.plan(to: ["Leke"], cc: [], subject: "S", body: "B", from: "", accounts: [work]) != .ok(MailSend.Plan(accountID: "", from: "", to: [], cc: [], subject: "", body: "")),
              "mail: names aren't addresses")
        if case .no(let why) = MailSend.plan(to: ["Leke"], cc: [], subject: "S", body: "B", from: "", accounts: [work]) {
            check(why.contains("isn't an email address"), "mail: says a name isn't an address", why)
        } else { check(false, "mail: a name is refused") }
        if case .no(let why) = MailSend.plan(to: ["x@y.co"], cc: [], subject: "S", body: "B", from: "someone@m365.co", accounts: [work]) {
            check(why.contains("isn't one of the Apple Mail accounts"), "mail: only Apple Mail's own accounts", why)
        } else { check(false, "mail: an unknown account is refused") }
        if case .no = MailSend.plan(to: ["x@y.co"], cc: [], subject: "S", body: "  ", from: "", accounts: [work]) {} else { check(false, "mail: an empty email is refused") }
        Outbound.dryRun = true
        let mail = wait { await MailSend.send(MailSend.Plan(accountID: "W", from: "me@work.co", to: ["x@example.invalid"], cc: [], subject: "S", body: "B")) }
        check(mail.ok && mail.text.contains("Test run"), "mail: the no-send switch stops it", mail.text)
        Outbound.dryRun = false

        check(WrenTools.named("teams_send")?.effect == .write && WrenTools.named("mail_send")?.effect == .write && WrenTools.named("teams_draft")?.effect == .write,
              "teams and mail sends are writes, so they ask")
    }
}
