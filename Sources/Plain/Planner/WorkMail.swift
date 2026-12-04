import AppKit
import Foundation
import SQLite3

/// Work email through Apple Mail: the account is already on this Mac (Exchange, IMAP, anything Mail
/// syncs), so there's nothing to sign in to. Plain reads Mail's own index and message files (Full Disk
/// Access), and drafts and sends through Mail itself, only when the user says send.
enum AppleMail {
    struct Account: Equatable, Identifiable {
        var id: String; var name: String; var email: String; var kind: String
        /// "Work" for Exchange, "Personal" for Gmail and iCloud, else the account's name.
        var label: String { kind == "Exchange" ? "Work" : (name == "Google" || name == "iCloud" || kind == "Gmail") ? "Personal" : name }
        var address: String { email.isEmpty ? name : email }
    }

    struct Message: Equatable {
        var rowID: Int64
        var messageID: String
        var from: String
        var address: String
        var subject: String
        var received: Date
        var read: Bool
        var flagged: Bool
        /// Mail's own sorting: 0 is from people; 1–3 are transactions, updates and promotions.
        var category: Int
        var automated: Bool
        /// The user has written in the same conversation since.
        var replied: Bool
    }

    static var root: URL? {
        let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Mail")
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        guard let v = versions.filter({ $0.hasPrefix("V") }).sorted(by: { (Int($0.dropFirst()) ?? 0) < (Int($1.dropFirst()) ?? 0) }).last else { return nil }
        return base.appendingPathComponent(v)
    }

    static var index: String? { root?.appendingPathComponent("MailData/Envelope Index").path }

    /// The mail accounts on this Mac, work ones (Exchange) first.
    static func accounts() -> [Account] {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Accounts/Accounts4.sqlite")
        let rows = query(path, """
        SELECT a.ZIDENTIFIER, IFNULL(NULLIF(a.ZACCOUNTDESCRIPTION,''), IFNULL(p.ZACCOUNTDESCRIPTION,'')),
               IFNULL(NULLIF(a.ZUSERNAME,''), IFNULL(p.ZUSERNAME,'')), t.ZACCOUNTTYPEDESCRIPTION
        FROM ZACCOUNT a JOIN ZACCOUNTTYPE t ON a.ZACCOUNTTYPE = t.Z_PK LEFT JOIN ZACCOUNT p ON a.ZPARENTACCOUNT = p.Z_PK
        WHERE t.ZACCOUNTTYPEDESCRIPTION IN ('Exchange','IMAP','Gmail','iCloud','Yahoo!','AOL')
        """, [])
        guard let root else { return [] }
        let folders = Set((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
        var out: [Account] = []
        // Mail keeps a folder per account it syncs; iCloud and Gmail sync through child IMAP accounts.
        for r in rows where r.count == 4 && folders.contains(r[0]) {
            out.append(Account(id: r[0], name: r[1].isEmpty ? (r[2].isEmpty ? r[3] : r[2]) : r[1], email: r[2], kind: r[3]))
        }
        return out.sorted { ($0.kind == "Exchange" ? 0 : 1, $0.name) < ($1.kind == "Exchange" ? 0 : 1, $1.name) }
    }

    /// Messages in a mailbox, or carrying it as a label (Gmail keeps everything in All Mail and labels
    /// the inbox).
    private static func inMailbox(_ alias: String, _ param: String) -> String {
        "(\(alias).mailbox IN (SELECT ROWID FROM mailboxes WHERE url LIKE \(param)) OR \(alias).ROWID IN (SELECT l.message_id FROM labels l JOIN mailboxes lb ON l.mailbox_id = lb.ROWID WHERE lb.url LIKE \(param)))"
    }

    /// Inbox messages for one account since a date, newest first.
    static func inbox(account: String, since: Date, limit: Int = 60) -> [Message]? {
        guard let index else { return nil }
        let sql = """
        SELECT m.ROWID, IFNULL(g.message_id_header,''), IFNULL(a.comment,''), IFNULL(a.address,''),
               IFNULL(m.subject_prefix,'') || IFNULL(s.subject,''), m.date_received, m.read, m.flagged,
               IFNULL(g.model_category,-1), IFNULL(m.automated_conversation,0),
               EXISTS(SELECT 1 FROM messages r WHERE r.conversation_id = m.conversation_id AND r.conversation_id != 0
                      AND r.date_received > m.date_received AND \(inMailbox("r", "?1")))
        FROM messages m
        LEFT JOIN addresses a ON a.ROWID = m.sender LEFT JOIN subjects s ON s.ROWID = m.subject
        LEFT JOIN message_global_data g ON g.ROWID = m.global_message_id
        WHERE \(inMailbox("m", "?2")) AND m.deleted = 0 AND m.date_received > ?3
        ORDER BY m.date_received DESC LIMIT \(limit)
        """
        let found = Self.rows(index, sql, ["%\(account)/%Sent%", "%\(account)/Inbox", String(Int(since.timeIntervalSince1970))])
        guard let found else { return nil }
        return found.compactMap { r in
            guard r.count == 11, let id = Int64(r[0]) else { return nil }
            return Message(rowID: id, messageID: r[1].trimmingCharacters(in: CharacterSet(charactersIn: "<>")), from: r[2].isEmpty ? r[3] : r[2], address: r[3],
                           subject: r[4], received: Date(timeIntervalSince1970: Double(r[5]) ?? 0), read: r[6] == "1", flagged: r[7] == "1",
                           category: Int(r[8]) ?? -1, automated: r[9] != "0", replied: r[10] == "1")
        }.filter { PrivateTopics.keep($0.from, $0.address, $0.subject) }
    }

    /// The user's own sent mail for one account since a date, newest first: (rowID, to, subject, date).
    static func sent(account: String, since: Date, limit: Int = 20) -> [(rowID: Int64, to: String, subject: String, date: Date)]? {
        guard let index else { return nil }
        let sql = """
        SELECT m.ROWID, IFNULL((SELECT IFNULL(a.comment, a.address) FROM recipients r JOIN addresses a ON a.ROWID = r.address WHERE r.message = m.ROWID LIMIT 1),''),
               IFNULL(m.subject_prefix,'') || IFNULL(s.subject,''), m.date_received
        FROM messages m LEFT JOIN subjects s ON s.ROWID = m.subject
        WHERE \(inMailbox("m", "?1")) AND m.deleted = 0 AND m.date_received > ?2
        ORDER BY m.date_received DESC LIMIT \(limit)
        """
        guard let found = Self.rows(index, sql, ["%\(account)/%Sent%", String(Int(since.timeIntervalSince1970))]) else { return nil }
        return found.compactMap { r in
            guard r.count == 4, let id = Int64(r[0]) else { return nil }
            return (id, r[1], r[2], Date(timeIntervalSince1970: Double(r[3]) ?? 0))
        }.filter { PrivateTopics.keep($0.to, $0.subject) }
    }

    /// People the user writes to, by how often, for turning "Kenny" into an address.
    static func people(account: String, matching name: String) -> [(name: String, address: String)] {
        guard let index, !name.isEmpty else { return [] }
        let like = "%\(name)%"
        let rows = query(index, """
        SELECT IFNULL(a.comment,''), a.address, COUNT(*) AS n FROM recipients r
        JOIN addresses a ON a.ROWID = r.address JOIN messages m ON m.ROWID = r.message
        JOIN mailboxes mb ON m.mailbox = mb.ROWID
        WHERE mb.url LIKE ? AND (a.comment LIKE ? OR a.address LIKE ?)
        GROUP BY a.address ORDER BY n DESC LIMIT 5
        """, ["%\(account)/%", like, like])
        var out = rows.filter { $0.count == 3 }.map { (name: $0[0], address: $0[1]) }
        if out.isEmpty {
            let from = query(index, """
            SELECT IFNULL(a.comment,''), a.address, COUNT(*) AS n FROM messages m JOIN addresses a ON a.ROWID = m.sender
            JOIN mailboxes mb ON m.mailbox = mb.ROWID
            WHERE mb.url LIKE ? AND (a.comment LIKE ? OR a.address LIKE ?) GROUP BY a.address ORDER BY n DESC LIMIT 5
            """, ["%\(account)/%", like, like])
            out = from.filter { $0.count == 3 }.map { (name: $0[0], address: $0[1]) }
        }
        return out
    }

    /// Whether Mail has heard from the account lately: a quiet week usually means it stopped syncing.
    static func lastReceived(account: String) -> Date? {
        guard let index, let r = query(index, "SELECT MAX(m.date_received) FROM messages m JOIN mailboxes mb ON m.mailbox = mb.ROWID WHERE mb.url LIKE ?",
                                        ["%\(account)/Inbox"]).first?.first, let t = Double(r) else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    // MARK: Message text

    /// The readable text of a message, from Mail's .emlx file.
    static func body(account: String, rowID: Int64) -> String? {
        guard let root else { return nil }
        // Mail shards by the thousands digits, reversed: 15951 lives in Data/5/1/Messages.
        let thousands = rowID / 1000
        let shard = thousands == 0 ? "" : String(String(thousands).reversed()).map(String.init).joined(separator: "/") + "/"
        let fm = FileManager.default
        for box in mailboxFolders(root.appendingPathComponent(account)) {
            for store in (try? fm.contentsOfDirectory(atPath: box.path)) ?? [] where !store.hasSuffix(".mbox") {
                for name in ["\(rowID).emlx", "\(rowID).partial.emlx"] {
                    let url = box.appendingPathComponent("\(store)/Data/\(shard)Messages/\(name)")
                    if let d = try? Data(contentsOf: url) {
                        // A message about a private topic reads as nothing unless the owner asked about it.
                        guard let t = MIME.text(emlx: d) else { return nil }
                        return PrivateTopics.keep(t) ? t : nil
                    }
                }
            }
        }
        return nil
    }

    /// Every .mbox folder in an account, inboxes and All Mail first, two levels deep ([Gmail]/All Mail).
    static func mailboxFolders(_ account: URL) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        for a in (try? fm.contentsOfDirectory(atPath: account.path)) ?? [] where a.hasSuffix(".mbox") {
            let u = account.appendingPathComponent(a)
            out.append(u)
            for b in (try? fm.contentsOfDirectory(atPath: u.path)) ?? [] where b.hasSuffix(".mbox") { out.append(u.appendingPathComponent(b)) }
        }
        func rank(_ u: URL) -> Int { let n = u.lastPathComponent.lowercased(); return n.hasPrefix("inbox") ? 0 : n.hasPrefix("all mail") ? 1 : 2 }
        return out.sorted { rank($0) < rank($1) }
    }

    // MARK: Writing, through Mail

    /// Replies in the thread. `send` false leaves the reply open in Mail for the user to finish.
    static func reply(account: String, messageID: String, text: String, send: Bool, done: @escaping (String?) -> Void) {
        if send, !Outbound.allow("Mail reply", to: messageID, text) { done(nil); return }
        let script = """
        tell application "Mail"
            set ms to (messages of inbox whose message id is "\(esc(messageID))")
            if (count of ms) is 0 then error "That email isn't in your inbox any more."
            set r to reply (item 1 of ms) opening window \(send ? "false" : "true") reply to all false
            set content of r to "\(esc(text))" & return & return & (content of r)
            \(send ? "send r" : "activate")
        end tell
        """
        run(script, done)
    }

    /// A new email. `send` false opens it in Mail instead.
    static func compose(account: String, from: String, to: [String], cc: [String] = [], subject: String, text: String, send: Bool, done: @escaping (String?) -> Void) {
        if send, !Outbound.allow("Mail", to: (to + cc).joined(separator: ", "), "\(subject): \(text)") { done(nil); return }
        let recipients = (to.map { "make new to recipient at end of to recipients with properties {address:\"\(esc($0))\"}" }
            + cc.map { "make new cc recipient at end of cc recipients with properties {address:\"\(esc($0))\"}" }).joined(separator: "\n            ")
        // Before sending, Mail's own copy is read back: the recipients and subject must be as written.
        let check = "if (count of to recipients of m) is not \(to.count) or (count of cc recipients of m) is not \(cc.count) or subject of m is not \"\(esc(subject))\" then error \"Mail didn't take the email as written, so it wasn't sent.\""
        let script = """
        tell application "Mail"
            set m to make new outgoing message with properties {subject:"\(esc(subject))", content:"\(esc(text))", visible:\(send ? "false" : "true")}
            tell m
                \(from.isEmpty ? "" : "set sender to \"\(esc(from))\"")
                \(recipients)
            end tell
            \(send ? check + "\n            send m" : "activate")
        end tell
        """
        run(script, done)
    }

    /// Opens the original in Mail.
    static func open(messageID: String) {
        let enc = messageID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? messageID
        if let u = URL(string: "message://%3C\(enc)%3E") { NSWorkspace.shared.open(u) }
    }

    /// Runs the script in its own osascript process, so macOS can ask "Plain wants to control Mail" and a
    /// stuck Mail can't hang Plain: after 45 seconds it gives up and says why.
    private static func run(_ script: String, _ done: @escaping (String?) -> Void) {
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            let err = Pipe()
            p.standardError = err
            p.standardOutput = Pipe()
            var message: String?
            do {
                try p.run()
                let deadline = Date().addingTimeInterval(45)
                while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
                if p.isRunning {
                    p.terminate()
                    message = "Mail didn't answer. If macOS asked whether Plain may control Mail, allow it (System Settings → Privacy & Security → Automation), then try again."
                } else if p.terminationStatus != 0 {
                    let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    if text.contains("-1743") || text.localizedCaseInsensitiveContains("not authori") {
                        message = "Plain isn't allowed to control Mail. Turn it on in System Settings → Privacy & Security → Automation → Plain → Mail."
                    } else {
                        message = text.components(separatedBy: ": ").last?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #"\s*\(-?\d+\)$"#, with: "", options: .regularExpression) ?? "Mail couldn't do it."
                    }
                }
            } catch { message = "Couldn't start osascript: \(error.localizedDescription)" }
            DispatchQueue.main.async { done(message) }
        }
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    // MARK: SQLite

    static func rows(_ path: String, _ sql: String, _ args: [String]) -> [[String]]? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        for (n, a) in args.enumerated() { sqlite3_bind_text(stmt, Int32(n + 1), (a as NSString).utf8String, -1, nil) }
        var rows: [[String]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(stmt)).map { sqlite3_column_text(stmt, $0).map { String(cString: $0) } ?? "" })
        }
        return rows
    }

    static func query(_ path: String, _ sql: String, _ args: [String]) -> [[String]] { rows(path, sql, args) ?? [] }
}

/// Just enough MIME to get the words out of an email: the plain-text part when there is one, else the
/// HTML with tags stripped, decoded, with the quoted earlier thread cut off.
enum MIME {
    static func text(emlx: Data) -> String? {
        // An .emlx starts with the message's byte count on its own line.
        guard let nl = emlx.firstIndex(of: 0x0A), let n = Int(String(decoding: emlx[..<nl], as: UTF8.self).trimmingCharacters(in: .whitespaces)) else { return nil }
        let start = emlx.index(after: nl)
        let raw = emlx[start..<min(emlx.endIndex, start + n)]
        return text(message: String(decoding: raw, as: UTF8.self))
    }

    static func text(message: String) -> String? {
        let (headers, body) = split(message)
        guard let part = best(headers: headers, body: body) else { return nil }
        return trimThread(part)
    }

    private static func split(_ s: String) -> ([String: String], String) {
        let norm = s.replacingOccurrences(of: "\r\n", with: "\n")
        guard let r = norm.range(of: "\n\n") else { return ([:], norm) }
        var headers: [String: String] = [:]
        var last = ""
        for line in norm[..<r.lowerBound].split(separator: "\n", omittingEmptySubsequences: false) {
            if line.first == " " || line.first == "\t" { headers[last, default: ""] += " " + line.trimmingCharacters(in: .whitespaces); continue }
            guard let c = line.firstIndex(of: ":") else { continue }
            last = line[..<c].lowercased()
            headers[last] = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        return (headers, String(norm[r.upperBound...]))
    }

    private static func param(_ header: String, _ name: String) -> String? {
        for piece in header.split(separator: ";") {
            let kv = piece.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if kv.count == 2, kv[0].lowercased() == name { return kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        }
        return nil
    }

    private static func best(headers: [String: String], body: String) -> String? {
        let type = (headers["content-type"] ?? "text/plain").lowercased()
        if type.hasPrefix("multipart/"), let boundary = param(headers["content-type"] ?? "", "boundary") {
            let parts = body.components(separatedBy: "--" + boundary).dropFirst().filter { !$0.hasPrefix("--") }
            var html: String?
            for p in parts {
                let (h, b) = split(String(p.drop { $0 == "\n" }))
                let t = (h["content-type"] ?? "text/plain").lowercased()
                if t.hasPrefix("multipart/"), let inner = best(headers: h, body: b) { return inner }
                if t.hasPrefix("text/plain"), (h["content-disposition"] ?? "").lowercased().hasPrefix("attachment") == false { return decode(b, h) }
                if t.hasPrefix("text/html"), html == nil { html = stripHTML(decode(b, h)) }
            }
            return html
        }
        if type.hasPrefix("text/html") { return stripHTML(decode(body, headers)) }
        if type.hasPrefix("text/") { return decode(body, headers) }
        return nil
    }

    private static func decode(_ body: String, _ h: [String: String]) -> String {
        let enc = (h["content-transfer-encoding"] ?? "").lowercased()
        if enc == "base64", let d = Data(base64Encoded: body.filter { !$0.isWhitespace }) { return String(decoding: d, as: UTF8.self) }
        if enc == "quoted-printable" { return quotedPrintable(body) }
        return body
    }

    static func quotedPrintable(_ s: String) -> String {
        var bytes: [UInt8] = []
        let u = Array(s.replacingOccurrences(of: "=\n", with: "").utf8)
        var i = 0
        while i < u.count {
            if u[i] == 0x3D, i + 2 < u.count, let v = UInt8(String(decoding: u[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                bytes.append(v); i += 3
            } else { bytes.append(u[i]); i += 1 }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func stripHTML(_ html: String) -> String {
        var s = html
        for tag in ["style", "script", "head"] {
            s = s.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: "", options: [.regularExpression, .caseInsensitive])
        }
        s = s.replacingOccurrences(of: "<(br|/p|/div|/tr|/li|/h[1-6])[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (k, v) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”", "&ndash;": "–", "&mdash;": "—", "&hellip;": "…"] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        return s
    }

    /// Drops the quoted earlier messages and squeezes blank lines.
    static func trimThread(_ s: String) -> String {
        var out: [String] = []
        for line in s.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix(">") { continue }
            if t.hasPrefix("From:") && !out.isEmpty { break }
            if t.hasPrefix("On ") && t.hasSuffix("wrote:") { break }
            if t.hasPrefix("-----Original Message") || t.hasPrefix("________________________________") { break }
            if t.isEmpty && (out.last?.isEmpty ?? true) { continue }
            out.append(t)
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension MailItem {
    /// False for mail about a private topic, unless the owner asked about it directly.
    var shareable: Bool { PrivateTopics.keep(from, address, subject, snippet) }
}

/// One email the agent looked at, and what it thinks should happen.
struct MailItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case reply, todo, fyi, skip }
    enum State: String, Codable { case open, sent, done, dismissed }

    var id: String               // the Message-ID, or the row when there's none
    var rowID: Int64
    var messageID: String
    var from: String
    var address: String
    var subject: String
    var received: Date
    var snippet: String
    var kind: Kind
    var urgent = false
    var why = ""
    var todo: String?
    var minutes: Int?
    var draft: String?
    /// Apple Mail's id for the account it came to.
    var account: String?
    var state: State = .open
    var thingsID: String?
    var handled: Date?
}

/// A new email the agent wrote in the chat, waiting for send.
struct EmailDraft: Codable, Equatable {
    var to: [String]
    var toNames: [String] = []
    var subject: String
    var body: String
    var sentAt: Date?
    var problem: String?
    /// The Mail account it goes from; nil is the work account.
    var account: String?
}
