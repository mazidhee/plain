import Foundation

/// A new email through Apple Mail, from one of Mail's own accounts on this Mac (never a connected
/// account that isn't the owner's), after the owner approved that exact email. Mail reads its copy
/// back before sending, and Plain then looks for it in the account's Sent mailbox.
enum MailSend {
    enum Checked: Equatable { case ok(Plan), no(String) }

    struct Plan: Equatable {
        var accountID: String
        var from: String
        var to: [String]
        var cc: [String]
        var subject: String
        var body: String
    }

    static let address = try! NSRegularExpression(pattern: #"^[^\s@<>(),;:"]+@[^\s@<>(),;:"]+\.[^\s@<>(),;:"]+$"#)

    /// "Name <a@b.co>" or "a@b.co" → the address, or nil when it isn't one.
    static func emailAddress(_ s: String) -> String? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if let open = t.lastIndex(of: "<"), t.hasSuffix(">") { t = String(t[t.index(after: open)..<t.index(before: t.endIndex)]) }
        return address.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil ? t : nil
    }

    /// Checks the email and picks the account, or says what's wrong. Recipients must be addresses so
    /// the owner approves exactly who it goes to.
    static func plan(to: [String], cc: [String], subject: String, body: String, from: String, accounts: [AppleMail.Account]) -> Checked {
        guard !to.isEmpty else { return .no("Say who it goes to (email addresses).") }
        if let bad = (to + cc).first(where: { emailAddress($0) == nil }) {
            return .no("\"\(bad)\" isn't an email address. Find the address with search_mail, then send to the address.")
        }
        let toList = to.compactMap(emailAddress), ccList = cc.compactMap(emailAddress)
        let subject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty else { return .no("Give the email a subject.") }
        guard !body.isEmpty else { return .no("The email is empty.") }
        guard !accounts.isEmpty else { return .no("There's no account in Apple Mail to send from.") }
        let f = from.trimmingCharacters(in: .whitespaces).lowercased()
        let account: AppleMail.Account?
        if f.isEmpty {
            account = accounts.first { $0.kind == "Exchange" } ?? accounts.first
        } else {
            account = accounts.first { [$0.label, $0.address, $0.name, $0.email].map { $0.lowercased() }.contains(f) }
        }
        guard let account else {
            return .no("\(from) isn't one of the Apple Mail accounts Plain uses: " + accounts.map { "\($0.label) (\($0.address))" }.joined(separator: ", ") + ".")
        }
        return .ok(Plan(accountID: account.id, from: account.email, to: toList, cc: ccList, subject: subject, body: body))
    }

    /// Sends through Mail, then waits up to a minute for it in Sent.
    static func send(_ p: Plan) async -> ToolResult {
        let who = (p.to + p.cc).joined(separator: ", ")
        if Outbound.dryRun || Outbound.quietWindow {
            _ = Outbound.allow("Mail", to: who, "\(p.subject): \(p.body)")
            return .done("Test run: email to \(who) not sent")
        }
        let started = Date().addingTimeInterval(-60)
        let error: String? = await withCheckedContinuation { c in
            AppleMail.compose(account: p.accountID, from: p.from, to: p.to, cc: p.cc, subject: p.subject, text: p.body, send: true) { c.resume(returning: $0) }
        }
        if let error { return .fail("Not sent: \(error)") }
        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if let sent = AppleMail.sent(account: p.accountID, since: started),
               sent.contains(where: { TeamsSend.tidy($0.subject).hasSuffix(TeamsSend.tidy(p.subject)) }) {
                return .done("Emailed \(who): \(p.subject)", "Sent from \(p.from) to \(who) and it's in Sent: \(p.subject)")
            }
        }
        return .done("Emailed \(who), not in Sent yet",
                     "Mail took the email from \(p.from) to \(who) and sent it, but it isn't in Sent after a minute (Mail may still be syncing). Tell the owner; don't send it again.")
    }
}
