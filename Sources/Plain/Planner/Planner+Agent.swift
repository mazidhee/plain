import AppKit
import Foundation

/// The agent beyond the calendar: work email, a morning brief, and tidying folders. Anything that leaves
/// the Mac or moves a file waits for the user's yes.
extension Planner {
    // MARK: Work email

    /// The Mail accounts the agent reads: the ones ticked in Settings, else work (Exchange) and Gmail.
    var mailAccounts: [AppleMail.Account] {
        let all = AppleMail.accounts()
        let picked = Set(settings.mailAccounts.split(separator: ",").map(String.init))
        if !picked.isEmpty { return all.filter { picked.contains($0.id) } }
        return all.filter { $0.kind == "Exchange" || $0.name == "Google" || $0.kind == "Gmail" }
    }

    func setMailAccount(_ id: String, on: Bool) {
        var ids = mailAccounts.map(\.id)
        ids.removeAll { $0 == id }
        if on { ids.append(id) }
        settings.mailAccounts = ids.joined(separator: ",")
        objectWillChange.send()
    }

    /// The account to send from by default: work, else the first one read.
    var mailAccount: AppleMail.Account? { let a = mailAccounts; return a.first { $0.kind == "Exchange" } ?? a.first }

    func mailAccount(_ id: String?) -> AppleMail.Account? {
        guard let id else { return mailAccount }
        return AppleMail.accounts().first { $0.id == id } ?? mailAccount
    }

    var openMail: [MailItem] { mail.filter { $0.state == .open && $0.kind != .skip } }
    var mailToAnswer: [MailItem] { openMail.filter { $0.kind == .reply } }
    /// Open mail Plain may use on its own: mail about a private topic is left out unless the owner asked.
    var agentMail: [MailItem] { openMail.filter(\.shareable) }

    func checkMailIfDue(_ now: Date) {
        guard settings.mailTriage, !mailChecking else { return }
        // Inside the one app the brief and the proactive checks can run at any hour, so mail stays current
        // around the clock; standalone Plain checks during the user's day.
        if !Host.isEngine {
            guard let start = Day.at(now, dayStart), let end = Day.at(now, dayEnd), now >= start.addingTimeInterval(-3600), now <= end else { return }
        }
        if now.timeIntervalSince(lastMailCheck ?? .distantPast) >= 10 * 60 { Task { await checkMail() } }
    }

    /// Reads new email from each account in Mail and sorts it with Claude: reply (with a draft), to-do,
    /// FYI or skip.
    func checkMail() async {
        let accounts: [AppleMail.Account] = await MainActor.run {
            mailChecking = true
            return mailAccounts
        }
        defer { Task { @MainActor in self.mailChecking = false; self.lastMailCheck = Date() } }
        guard !accounts.isEmpty else {
            await MainActor.run { mailProblem = "No mail accounts in Apple Mail. Add yours in Mail → Settings → Accounts." }
            return
        }
        var problems: [String] = []
        for account in accounts {
            guard let inbox = AppleMail.inbox(account: account.id, since: Date().addingTimeInterval(-3 * 86_400)) else {
                await MainActor.run { mailProblem = "Plain can't read Mail yet. Give Plain Full Disk Access in System Settings → Privacy & Security." }
                return
            }
            let (known, replied): (Set<String>, Set<String>) = await MainActor.run {
                // Answered in Mail since: done.
                let answered = Set(inbox.filter(\.replied).map { $0.messageID.isEmpty ? "\($0.rowID)" : $0.messageID })
                for i in mail.indices where mail[i].state == .open && answered.contains(mail[i].id) {
                    mail[i].state = .done
                    mail[i].handled = Date()
                }
                return (Set(mail.map(\.id)), answered)
            }
            if account.kind == "Exchange", let last = AppleMail.lastReceived(account: account.id), Date().timeIntervalSince(last) > 4 * 86_400 {
                problems.append("Mail hasn't received anything for \(account.address) since \(Day.dayLabel(last)). If your work stopped Mail syncing Exchange, tell me and we'll sign in to Outlook directly.")
            }
            let fresh = inbox.filter { m in
                let id = m.messageID.isEmpty ? "\(m.rowID)" : m.messageID
                guard !known.contains(id), !replied.contains(id), !m.replied else { return false }
                return m.flagged || m.category == 0 || m.category == 1 || (m.category == -1 && !m.automated)
            }
            guard !fresh.isEmpty else { continue }
            let items = await triage(Array(fresh.prefix(15)), account: account)
            await MainActor.run { self.took(items) }
        }
        await MainActor.run { if mailProblem?.hasPrefix("I couldn't sort") != true { mailProblem = problems.first } }
    }

    struct Triage: Decodable {
        struct Item: Decodable {
            var id: String
            var kind: String
            var urgent: Bool?
            var why: String?
            var todo: String?
            var minutes: Int?
            var draft: String?
            enum K: String, CodingKey { case id, kind, urgent, why, todo, minutes, draft }
            /// The id may come back as a number, minutes as text: take either.
            init(from d: Decoder) throws {
                let c = try d.container(keyedBy: K.self)
                id = (try? c.decode(String.self, forKey: .id)) ?? (try? c.decode(Int64.self, forKey: .id)).map { "\($0)" } ?? ""
                kind = (try? c.decode(String.self, forKey: .kind)) ?? "fyi"
                urgent = (try? c.decode(Bool.self, forKey: .urgent)) ?? ((try? c.decode(String.self, forKey: .urgent)) == "true")
                why = try? c.decode(String.self, forKey: .why)
                todo = try? c.decode(String.self, forKey: .todo)
                minutes = (try? c.decode(Int.self, forKey: .minutes)) ?? (try? c.decode(String.self, forKey: .minutes)).flatMap { Int($0.filter(\.isNumber)) }
                draft = try? c.decode(String.self, forKey: .draft)
            }
        }
        var items: [Item]
        enum K: String, CodingKey { case items }
        init(from d: Decoder) throws {
            items = ((try? d.container(keyedBy: K.self).decode([Planner.Lenient<Item>].self, forKey: .items)) ?? []).compactMap(\.value)
        }
    }

    static let triageSystem = """
    You are Wren, the user's personal agent, sorting their new work email. For each email choose a kind:
    - "reply": a real person is waiting for them to answer. Write "draft": the reply in their voice, short and \
      natural, no "I hope this finds you well", signed with their first name if you know it. Write it complete and \
      ready to send: never leave gaps or [brackets]. Where you don't know a detail, phrase it so it's true without it.
    - "todo": it asks them to do something beyond replying. Give "todo" (a to-do title starting with a verb) and \
      "minutes" (a realistic estimate).
    - "fyi": worth knowing, nothing to do.
    - "skip": automated mail, newsletters, notifications, meeting-notes bots, receipts.
    "urgent": true only when it should interrupt them today: a deadline today or tomorrow, their lead or a client \
    waiting, something blocked on them. "why": one short line they'd read on a lock screen, like \
    "Kenny needs the staging build by Thursday". Answer with JSON only: \
    {"items": [{"id", "kind", "urgent", "why", "todo", "minutes", "draft"}]}.
    """

    func triage(_ batch: [AppleMail.Message], account: AppleMail.Account) async -> [MailItem] {
        var bodies: [Int64: String] = [:]
        for m in batch { bodies[m.rowID] = AppleMail.body(account: account.id, rowID: m.rowID).map { String($0.prefix(1800)) } ?? "" }
        let (who, mem): (String, [String]) = await MainActor.run { (identity.userName, memory.lines) }
        var prompt = "Now: \(Day.key(Date())) \(Day.hhmm(Date())). This is their \(account.label.lowercased()) inbox, \(account.address)."
        if !who.isEmpty { prompt += " Their name: \(who)." }
        if !mem.isEmpty { prompt += "\nWhat you know about them:\n" + mem.map { "- \($0)" }.joined(separator: "\n") }
        prompt += "\n\nEmails:\n" + batch.map { m in
            "---\nid: \(m.rowID)\nfrom: \(m.from) <\(m.address)>\nreceived: \(Day.key(m.received)) \(Day.hhmm(m.received))\(m.flagged ? "\nflagged by them" : "")\nsubject: \(m.subject)\n\n\(bodies[m.rowID] ?? "")"
        }.joined(separator: "\n")
        let answer: Triage
        do {
            answer = try await ClaudeCLI.askJSON(prompt, system: await MainActor.run { identity.system(Self.triageSystem) }, as: Triage.self, model: "sonnet", purpose: "triage")
        } catch {
            await MainActor.run { mailProblem = "I couldn't sort your mail with Claude: \(error)" }
            return []
        }
        return batch.map { m in
            let a = answer.items.first { $0.id == "\(m.rowID)" }
            let kind = MailItem.Kind(rawValue: a?.kind ?? "") ?? (a == nil ? .fyi : .skip)
            return MailItem(id: m.messageID.isEmpty ? "\(m.rowID)" : m.messageID, rowID: m.rowID, messageID: m.messageID, from: m.from, address: m.address,
                            subject: m.subject, received: m.received, snippet: String((bodies[m.rowID] ?? "").prefix(280)), kind: kind,
                            urgent: a?.urgent ?? false, why: a?.why ?? "", todo: a?.todo, minutes: a?.minutes, draft: a?.draft, account: account.id)
        }
    }

    /// New sorted mail: keep it, put to-dos in Things, and speak up about anything urgent.
    private func took(_ items: [MailItem]) {
        guard !items.isEmpty else { return }
        mail = (items + mail).sorted { $0.received > $1.received }
        for item in items where item.kind == .todo { addToThings(item) }
        guard settings.mailAlerts else { return }
        let urgent = items.filter { $0.urgent && ($0.kind == .reply || $0.kind == .todo) }
        for item in urgent.prefix(3) {
            notify(id: "mail-\(item.rowID)", title: item.kind == .reply ? "\(item.from) needs a reply" : "From \(item.from)",
                   body: item.why.isEmpty ? item.subject : item.why, action: "plain://mail")
        }
        // Away from the Mac: the first urgent one comes to the phone, ready to send.
        if let first = urgent.first(where: { $0.kind == .reply && $0.draft != nil }), AppUsage.secondsIdle() > 300 {
            offered = .reply(first.id)
            remoteNotify("\(first.from) needs a reply: \(first.why)\n\nI drafted:\n\(first.draft ?? "")\n\nReply send to send it, or tell me what to change.")
        }
    }

    func addToThings(_ item: MailItem) {
        guard item.thingsID == nil, let title = item.todo else { return }
        var notes = "From \(item.from): \(item.subject)"
        if !item.messageID.isEmpty { notes += "\nmessage://%3C\(item.messageID)%3E" }
        var body: [String: Any] = ["title": title, "notes": notes]
        if item.urgent { body["when"] = "today" }
        Task {
            guard let id = try? await things.create(body) else { return }
            await MainActor.run {
                if let i = self.mail.firstIndex(where: { $0.id == item.id }) { self.mail[i].thingsID = id }
            }
            _ = await refreshTodos()
        }
    }

    func refreshTodos() async -> Bool {
        guard let list = await loadTodos() else { return false }
        await MainActor.run { self.setTodos(list) }
        return true
    }

    func setMail(_ id: String, _ change: (inout MailItem) -> Void) {
        guard let i = mail.firstIndex(where: { $0.id == id }) else { return }
        change(&mail[i])
    }

    /// The reply as a new email to the sender, "Re: subject", with the original quoted. Finding the original
    /// inside Mail by script is very slow on Gmail (it searches All Mail), so it isn't looked up; mail apps
    /// still group it in the same conversation by subject.
    private func replyMail(_ item: MailItem, _ text: String, send: Bool, _ done: @escaping (String?) -> Void) {
        let account = mailAccount(item.account)
        let subject = item.subject.lowercased().hasPrefix("re:") ? item.subject : "Re: \(item.subject)"
        let when = DateFormatter.localizedString(from: item.received, dateStyle: .medium, timeStyle: .short)
        // The whole original, read from Mail's files on disk (quick), else the snippet kept at triage.
        let original = String((AppleMail.body(account: item.account ?? "", rowID: item.rowID) ?? item.snippet).prefix(4000))
        let quoted = original.isEmpty ? "" : "\n\nOn \(when), \(item.from) wrote:\n" + original.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n")
        AppleMail.compose(account: account?.id ?? "", from: account?.email ?? "", to: [item.address], subject: subject, text: text + quoted, send: send, done: done)
    }

    /// Sends the reply through Mail.
    func sendReply(_ id: String, text: String, reply: ((String) -> Void)? = nil) {
        guard let item = mail.first(where: { $0.id == id }) else { return }
        setMail(id) { $0.draft = text; if $0.why.hasPrefix("Didn't send") { $0.why = "" } }
        replyMail(item, text, send: true) { [weak self] err in
            guard let self else { return }
            if let err {
                self.setMail(id) { $0.why = "Didn't send: \(err)" }
                reply?("That didn't send: \(err)")
            } else {
                self.setMail(id) { $0.state = .sent; $0.handled = Date() }
                reply?("Sent to \(item.from).")
            }
        }
    }

    /// Rewrites a drafted reply the way the user says ("shorter", "say I'll send it Friday", "fill the gaps").
    func rewriteReply(_ id: String, draft: String, instruction: String) async -> String? {
        guard let item = mail.first(where: { $0.id == id }) else { return nil }
        let prompt = """
        The email they got, from \(item.from), subject "\(item.subject)":
        \(item.snippet)

        Their reply so far:
        \(draft)

        What they want: \(instruction)
        """
        let system = identity.system("""
        You are Wren, rewriting the user's email reply as they ask. Keep their voice: plain, warm, short. Fill any [gaps] \
        with sensible wording that stays true without facts you don't have. Return only the reply text, ready to send, \
        with no subject line, no notes and no quotation marks around it.
        """)
        guard let text = try? await ClaudeCLI.ask(prompt, system: system, model: "sonnet", timeout: 90, purpose: "mail-draft") else { return nil }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        await MainActor.run { self.setMail(id) { $0.draft = clean } }
        return clean
    }

    /// Opens the reply in Mail with the draft in it, for the user to finish and send.
    func openReply(_ id: String, text: String) {
        guard let item = mail.first(where: { $0.id == id }) else { return }
        setMail(id) { $0.draft = text }
        replyMail(item, text, send: false) { [weak self] err in
            if err != nil { AppleMail.open(messageID: item.messageID) }
            else { self?.setMail(id) { $0.state = .done; $0.handled = Date() } }
        }
    }

    /// "Kenny" → his address, from who the user has emailed.
    func draftEmail(to: [String], subject: String, body: String, from: String? = nil) -> EmailDraft {
        var d = EmailDraft(to: [], subject: subject, body: body)
        let accounts = mailAccounts
        let account = from.flatMap { f in accounts.first { $0.label.lowercased() == f.lowercased() || $0.address.lowercased() == f.lowercased() } } ?? mailAccount
        d.account = account?.id
        for name in to {
            if name.contains("@") { d.to.append(name); d.toNames.append(name); continue }
            let search = [account].compactMap { $0 } + accounts.filter { $0.id != account?.id }
            if let p = search.lazy.compactMap({ AppleMail.people(account: $0.id, matching: name).first }).first {
                d.to.append(p.address)
                d.toNames.append(p.name.isEmpty ? p.address : "\(p.name) <\(p.address)>")
            } else {
                d.toNames.append(name)
                d.problem = "I couldn't find \(name)'s address in your mail. Type it in."
            }
        }
        return d
    }

    /// Sends a drafted email from the chat.
    func sendEmail(_ messageID: UUID, _ draft: EmailDraft, reply: ((String) -> Void)? = nil) {
        guard let account = mailAccount(draft.account) else { reply?("There's no mail account in Apple Mail to send from."); return }
        let to = draft.to.filter { $0.contains("@") }
        guard !to.isEmpty else { updateMessage(messageID) { $0.email?.problem = "Add an address to send it." }; reply?("I need an address for that one."); return }
        AppleMail.compose(account: account.id, from: account.email, to: to, subject: draft.subject, text: draft.body, send: true) { [weak self] err in
            self?.updateMessage(messageID) { m in
                m.email = draft
                if let err { m.email?.problem = "Didn't send: \(err)" } else { m.email?.sentAt = Date(); m.email?.problem = nil }
            }
            reply?(err.map { "That didn't send: \($0)" } ?? "Sent to \(draft.toNames.joined(separator: ", ")).")
        }
    }

    func openEmail(_ draft: EmailDraft) {
        guard let account = mailAccount(draft.account) else { return }
        AppleMail.compose(account: account.id, from: account.email, to: draft.to, subject: draft.subject, text: draft.body, send: false) { _ in }
    }

    /// "send" over text: the email last offered.
    func sendOffered(reply: @escaping (String) -> Void) {
        switch offered {
        case .reply(let id):
            guard let item = mail.first(where: { $0.id == id }), item.state == .open, let text = item.draft else { reply("There's no drafted email waiting."); return }
            offered = nil
            sendReply(id, text: text, reply: reply)
        case .compose(let mid):
            guard let m = messages.first(where: { $0.id == mid }), let d = m.email, d.sentAt == nil else { reply("There's no drafted email waiting."); return }
            offered = nil
            sendEmail(mid, d, reply: reply)
        case .whatsapp(let mid):
            sendWhatsApp(mid, reply: reply)
        case .teams(let mid):
            sendTeams(mid, reply: reply)
        case nil:
            reply("There's no drafted email waiting. Ask me to write one.")
        }
    }

    /// Mail waiting on the user, for the chat prompt.
    func mailContext() -> String {
        let list = agentMail.filter { $0.kind != .fyi }.prefix(12)
        guard !list.isEmpty else { return "" }
        return "\n\nMail waiting:\n" + list.map { m in
            "- id \(m.id.prefix(24)) · \(label(m)) · \(m.kind.rawValue)\(m.urgent ? ", urgent" : "") · \(m.from): \(m.subject). \(m.why)\n  \(m.snippet.replacingOccurrences(of: "\n", with: " ").prefix(220))"
        }.joined(separator: "\n")
    }

    /// "Work" or "Personal", for the account an email came to.
    func label(_ m: MailItem) -> String { mailAccount(m.account)?.label ?? "Work" }

    func mailForText() -> String {
        let r = agentMail.filter { $0.kind == .reply }, t = agentMail.filter { $0.kind == .todo }
        guard !r.isEmpty || !t.isEmpty else { return lastMailCheck == nil ? "I haven't read your mail yet today." : "Nothing in your work mail needs you." }
        var lines: [String] = []
        if !r.isEmpty { lines.append("Needs a reply:\n" + r.prefix(5).map { "• \($0.from): \($0.why.isEmpty ? $0.subject : $0.why)" }.joined(separator: "\n")) }
        if !t.isEmpty { lines.append("To do:\n" + t.prefix(5).map { "• \($0.todo ?? $0.subject)" }.joined(separator: "\n")) }
        if let first = r.first, first.draft != nil {
            offered = .reply(first.id)
            lines.append("I drafted a reply to \(first.from):\n\(first.draft ?? "")\n\nReply send to send it.")
        }
        return lines.joined(separator: "\n\n")
    }

    // MARK: Morning brief

    /// Once a day, when the day starts: what's planned and what mail needs them.
    func morningBrief(_ now: Date) {
        guard settings.morningBrief, let wake = Day.at(now, dayStart), now >= wake, Calendar.current.component(.hour, from: now) < 12 else { return }
        let key = "brief-\(Day.key(now))"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let away = AppUsage.secondsIdle() > 120
        // Wait for them to sit down, or 45 minutes after the day starts.
        guard !away || now.timeIntervalSince(wake) > 45 * 60 else { return }
        UserDefaults.standard.set(true, forKey: key)
        var parts: [String] = ["Morning\(identity.userName.isEmpty ? "" : ", \(identity.userName.split(separator: " ").first.map(String.init) ?? identity.userName)")."]
        let mine = blocks.filter { !$0.isFixed && $0.end > now && $0.kind != .rest }
        let fixed = blocks.filter { $0.isFixed && $0.end > now }
        if mine.isEmpty && fixed.isEmpty { parts.append("Nothing's planned yet today.") }
        else {
            parts.append("Today: \(mine.count) block\(mine.count == 1 ? "" : "s") and \(fixed.count) event\(fixed.count == 1 ? "" : "s").")
            if let first = (mine + fixed).sorted(by: { $0.start < $1.start }).first { parts.append("First, \(first.title) at \(Day.time.string(from: first.start)).") }
        }
        let r = mailToAnswer
        if !r.isEmpty {
            parts.append("\(r.count) email\(r.count == 1 ? "" : "s") need\(r.count == 1 ? "s" : "") a reply (\(r.prefix(3).map(\.from).joined(separator: ", "))). The drafts are in Mail on the left.")
        }
        let text = parts.joined(separator: " ")
        say(text)
        if away { remoteNotify(text) }
    }

    // MARK: Tidying folders

    /// Looks through a folder and proposes where things go. Nothing moves until the user says so.
    func proposeTidy(_ name: String) {
        guard let folder = Tidy.resolve(name) else {
            say("I can tidy a folder in your home folder, like Downloads, Desktop or Documents. Which one?")
            return
        }
        let entries = Tidy.listing(folder)
        guard !entries.isEmpty else { say("\(folder.lastPathComponent) is empty, or I can't see into it. If macOS asked about access, allow it and ask me again."); return }
        working = "Looking through \(folder.lastPathComponent)"
        Task {
            struct Answer: Decodable { var summary: String; var moves: [TidyPlan.Move] }
            let prompt = "Folder: \(folder.path)\nToday: \(Day.key(Date()))\n\n" + Tidy.describe(entries)
            do {
                let a = try await ClaudeCLI.askJSON(prompt, system: await MainActor.run { identity.system(Tidy.system) }, as: Answer.self, model: "sonnet", purpose: "tidy")
                let moves = Tidy.checked(a.moves, in: folder)
                await MainActor.run {
                    self.working = nil
                    if moves.isEmpty { self.say("\(folder.lastPathComponent) already looks tidy to me. I'd leave it.") ; return }
                    var m = WrenMessage(role: .wren, text: a.summary)
                    m.tidy = TidyPlan(folder: folder.path, summary: a.summary, moves: moves)
                    self.post(m)
                }
            } catch {
                await MainActor.run { self.working = nil; self.say("I couldn't look through it with Claude: \(error)") }
            }
        }
    }

    func applyTidy(_ messageID: UUID) {
        guard let plan = messages.first(where: { $0.id == messageID })?.tidy, plan.doneAt == nil else { return }
        let done = Tidy.apply(plan)
        updateMessage(messageID) { $0.tidy?.done = done; $0.tidy?.doneAt = Date() }
    }

    func undoTidy(_ messageID: UUID) {
        guard let plan = messages.first(where: { $0.id == messageID })?.tidy, let done = plan.done, plan.undone != true else { return }
        _ = Tidy.undo(done)
        updateMessage(messageID) { $0.tidy?.undone = true }
    }
}
