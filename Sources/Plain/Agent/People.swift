import Foundation

/// The people in your life, as Wren knows them: who they are to you ("Mom", "my manager"), how to reach
/// them (WhatsApp, email, Teams), what you last talked about, and notes Wren keeps (from the chat, and each
/// night from the day's messages). "Text Mom" works because Mom is a person here with a WhatsApp number.
/// Seeded from your WhatsApp chats, mail and Teams; kept in people.json.
struct Person: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var aliases: [String] = []          // "Mom", "Leke from work"
    var relation: String?               // "mother", "manager at Rank", "course rep"
    var whatsapp: String?               // digits
    var email: String?
    var teams: String?
    var notes: [String] = []
    var lastTalked: Date?
    var lastTopic: String?
}

enum People {
    static var url: URL { PlainPaths.file("people.json") }
    static func load() -> [Person] { JSONFiles.load([Person].self, from: url) ?? [] }
    static func save(_ p: [Person]) { JSONFiles.save(p, to: url) }

    private static func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }.trimmingCharacters(in: .whitespaces) }

    /// Who a name means: an alias ("mom"), a name, or part of one.
    static func find(_ q: String, in all: [Person]? = nil) -> [Person] {
        let list = all ?? load()
        let n = norm(q)
        guard !n.isEmpty else { return [] }
        let exact = list.filter { p in norm(p.name) == n || p.aliases.contains { norm($0) == n } || norm(p.relation ?? "") == n }
        if !exact.isEmpty { return exact }
        let words = n.split(separator: " ").map(String.init)
        return list.filter { p in
            let hay = norm(([p.name, p.relation ?? ""] + p.aliases).joined(separator: " "))
            return words.allSatisfy { hay.contains($0) }
        }
    }

    /// Adds or updates someone; matched by name, alias or WhatsApp number.
    @discardableResult
    static func upsert(name: String, alias: String? = nil, relation: String? = nil, note: String? = nil, whatsapp: String? = nil,
                       email: String? = nil, topic: String? = nil, talked: Date? = nil) -> Person {
        // People memory never keeps a private topic: such a note, topic or relation isn't saved.
        let relation = relation.flatMap { PrivateTopics.matches($0) ? nil : $0 }
        let note = note.flatMap { PrivateTopics.matches($0) ? nil : $0 }
        let topic = topic.flatMap { PrivateTopics.matches($0) ? nil : $0 }
        var all = load()
        let n = norm(name)
        var i = all.firstIndex { norm($0.name) == n || $0.aliases.contains { norm($0) == n } || (whatsapp != nil && $0.whatsapp == whatsapp) }
        if i == nil { all.append(Person(name: name)); i = all.count - 1 }
        var p = all[i!]
        if let a = alias, !a.isEmpty, !p.aliases.contains(where: { norm($0) == norm(a) }) { p.aliases.append(a) }
        if let r = relation, !r.isEmpty { p.relation = r }
        if let note, !note.isEmpty, !p.notes.contains(note) { p.notes.append(note); p.notes = Array(p.notes.suffix(12)) }
        if let whatsapp, !whatsapp.isEmpty { p.whatsapp = whatsapp }
        if let email, !email.isEmpty { p.email = email }
        if let topic, !topic.isEmpty { p.lastTopic = topic }
        if let talked, talked > (p.lastTalked ?? .distantPast) { p.lastTalked = talked }
        all[i!] = p
        save(all)
        return p
    }

    /// Fills in from your recent WhatsApp chats and mail: names, numbers, addresses, when you last talked.
    /// Never removes anything you or Wren wrote.
    static func refresh(mail: [MailItem]) {
        var all = load()
        func merge(_ name: String, wa: String? = nil, email: String? = nil, at: Date?) {
            let n = norm(name)
            guard n.count >= 2, !n.hasPrefix("whatsapp") else { return }
            if let i = all.firstIndex(where: { norm($0.name) == n || (wa != nil && $0.whatsapp == wa) || (email != nil && $0.email == email) }) {
                if all[i].whatsapp == nil { all[i].whatsapp = wa }
                if all[i].email == nil { all[i].email = email }
                if let at, at > (all[i].lastTalked ?? .distantPast) { all[i].lastTalked = at }
            } else {
                all.append(Person(name: name, whatsapp: wa, email: email, lastTalked: at))
            }
        }
        let rows = AppleMail.query(WhatsAppSend.db, "SELECT IFNULL(ZPARTNERNAME,''), ZCONTACTJID, ZLASTMESSAGEDATE FROM ZWACHATSESSION WHERE ZCONTACTJID LIKE '%@s.whatsapp.net' AND ZLASTMESSAGEDATE > 0 ORDER BY ZLASTMESSAGEDATE DESC LIMIT 60", [])
        for r in rows where r.count == 3 {
            guard let at = r[1].firstIndex(of: "@") else { continue }
            merge(r[0].trimmingCharacters(in: .whitespacesAndNewlines), wa: String(r[1][..<at]).filter(\.isNumber), at: Channels.coreDate(r[2]))
        }
        for m in mail.prefix(80) {
            let addr = m.address
            guard !m.from.isEmpty, !addr.lowercased().contains("noreply"), !addr.lowercased().contains("no-reply") else { continue }
            merge(m.from, email: addr.isEmpty ? nil : addr, at: m.received)
        }
        save(all)
    }

    /// The people for Wren's context: everyone with a relation, an alias or notes, then the most recent.
    static func context(limit: Int = 25) -> String {
        let all = load()
        let known = all.filter { $0.relation != nil || !$0.aliases.isEmpty || !$0.notes.isEmpty }
        let recent = all.filter { p in !known.contains(p) }.sorted { ($0.lastTalked ?? .distantPast) > ($1.lastTalked ?? .distantPast) }
        return (known + recent).map(line).filter { PrivateTopics.keep($0) }.prefix(limit).joined(separator: "\n")
    }

    static func line(_ p: Person) -> String {
        var bits = [p.name]
        if !p.aliases.isEmpty { bits.append("(\(p.aliases.joined(separator: ", ")))") }
        if let r = p.relation { bits.append("— \(r)") }
        var reach: [String] = []
        if p.whatsapp != nil { reach.append("WhatsApp") }
        if p.email != nil { reach.append("email") }
        if !reach.isEmpty { bits.append("· \(reach.joined(separator: ", "))") }
        if let t = p.lastTalked { bits.append("· last \(Day.dayLabel(t))") }
        if let topic = p.lastTopic { bits.append("· about \(topic)") }
        var s = "- " + bits.joined(separator: " ")
        if !p.notes.isEmpty { s += "\n    " + p.notes.suffix(3).joined(separator: "; ") }
        return s
    }
}

/// What you've been working on, read from where you work: Claude Code sessions, commits, terminal
/// commands and the pages you spent time on. For the brief, for planning, and for the nightly memory.
enum WorkContext {
    /// Sites that say nothing about your work.
    static let noise = ["google.com/search", "accounts.google", "localhost", "about:", "chrome://", "newtab", "youtube.com/shorts", "safelinks", "login", "auth", "oauth"]

    static func summary(hours: Int = 24, now: Date = Date()) -> String {
        let since = now.addingTimeInterval(-Double(hours) * 3600)
        var out: [String] = []
        let claude = ClaudeSessions.recent(since: since, limit: 20)
        if !claude.isEmpty {
            let byProject = Dictionary(grouping: claude, by: \.project)
            out.append("Claude Code: " + byProject.keys.sorted().map { p in "\(p) (" + byProject[p]!.prefix(3).map { ClaudeSessions.clean($0.title, 50) }.joined(separator: "; ") + ")" }.joined(separator: " · "))
        }
        let commits = WorkEvidence.git(since)
        if !commits.isEmpty {
            let byRepo = Dictionary(grouping: commits, by: { $0.text.components(separatedBy: ":").first ?? "" })
            out.append("Commits: " + byRepo.keys.sorted().map { "\($0) ×\(byRepo[$0]!.count)" }.joined(separator: ", "))
        }
        let shell = WorkEvidence.shell(since)
        if !shell.isEmpty {
            let tools = Dictionary(grouping: shell, by: { $0.text.split(separator: " ").first.map(String.init) ?? "" }).mapValues(\.count)
            out.append("Terminal: \(shell.count) commands, mostly " + tools.sorted { $0.value > $1.value }.prefix(5).map { $0.key }.joined(separator: ", "))
        }
        let pages = WorkEvidence.browsers(since).filter { h in !noise.contains { h.text.lowercased().contains($0) } }
        if !pages.isEmpty {
            func site(_ t: String) -> String {
                guard let r = t.range(of: #"https?://[^/\s]+"#, options: .regularExpression) else { return "" }
                return String(t[r]).replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "www.", with: "")
            }
            let bySite = Dictionary(grouping: pages, by: { site($0.text) }).filter { !$0.key.isEmpty }
            let top = bySite.sorted { $0.value.count > $1.value.count }.prefix(8)
            out.append("Browsing (\(pages.count) pages): " + top.map { s, hits in
                let titles = Set(hits.map { ClaudeSessions.clean($0.text.components(separatedBy: " http").first ?? "", 45) }.filter { !$0.isEmpty }).prefix(2)
                return "\(s) ×\(hits.count)" + (titles.isEmpty ? "" : " [" + titles.joined(separator: "; ") + "]")
            }.joined(separator: " · "))
        }
        return out.joined(separator: "\n")
    }
}
