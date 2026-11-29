import Foundation
import SQLite3

/// What came in on Teams and WhatsApp, read from places already on this Mac (with Full Disk Access):
/// Teams' own notification emails in Mail, the notifications macOS has shown, and WhatsApp's chat
/// database for the school class channel. Read-only; nothing is sent from here.
enum Channels {
    struct Note: Equatable {
        var app: String
        var from: String
        var text: String
        var at: Date
    }

    // MARK: Notifications macOS has shown

    static var notificationDB: String {
        (NSHomeDirectory() as NSString).appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
    }

    /// Notifications from apps whose bundle id starts with `prefix`, newest first.
    static func notifications(app prefix: String, since: Date, limit: Int = 60) -> [Note]? {
        guard let rows = blobRows(notificationDB, """
            SELECT a.identifier, r.delivered_date, r.data FROM record r JOIN app a ON a.app_id = r.app_id
            WHERE a.identifier LIKE ? AND r.delivered_date > ? ORDER BY r.delivered_date DESC LIMIT \(limit)
            """, [prefix + "%", String(since.timeIntervalSinceReferenceDate)]) else { return nil }
        return rows.compactMap { r in
            guard r.count == 3, let data = r[2] as? Data,
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let req = plist["req"] as? [String: Any] else { return nil }
            let title = req["titl"] as? String ?? "", sub = req["subt"] as? String ?? "", body = req["body"] as? String ?? ""
            let at = Date(timeIntervalSinceReferenceDate: Double(r[1] as? String ?? "") ?? 0)
            let from = [title, sub].filter { !$0.isEmpty }.joined(separator: " · ")
            return body.isEmpty ? nil : Note(app: r[0] as? String ?? prefix, from: from, text: body, at: at)
        }
    }

    // MARK: Teams

    /// Teams messages since `since`: from notifications Teams showed, and Teams' notification emails.
    static func teams(since: Date, accounts: [AppleMail.Account]) -> (notes: [Note], problem: String?) {
        var out: [Note] = []
        var problem: String?
        if let n = notifications(app: "com.microsoft.teams", since: since) { out += n.map { var x = $0; x.app = "Teams"; return x } }
        else { problem = "macOS's notification history can't be read (Full Disk Access)." }
        if let index = AppleMail.index {
            let rows = AppleMail.query(index, """
                SELECT m.ROWID, IFNULL(a.comment,''), IFNULL(s.subject,''), m.date_received, mb.url FROM messages m
                JOIN addresses a ON a.ROWID = m.sender LEFT JOIN subjects s ON s.ROWID = m.subject JOIN mailboxes mb ON mb.ROWID = m.mailbox
                WHERE m.date_received > ? AND m.deleted = 0 AND (a.comment LIKE '% in Teams' OR a.address LIKE '%@email.teams.microsoft.com' OR a.address LIKE 'noreply@email.teams.microsoft.com')
                ORDER BY m.date_received DESC LIMIT 40
                """, [String(Int(since.timeIntervalSince1970))])
            for r in rows where r.count == 5 {
                let account = accounts.first { r[4].contains($0.id) }?.id ?? accounts.first?.id ?? ""
                let body = Int64(r[0]).flatMap { AppleMail.body(account: account, rowID: $0) }.map(teamsText) ?? r[2]
                let who = r[1].replacingOccurrences(of: " in Teams", with: "")
                out.append(Note(app: "Teams (email)", from: who, text: body.isEmpty ? r[2] : body, at: Date(timeIntervalSince1970: Double(r[3]) ?? 0)))
            }
        }
        // The same message can arrive as a notification and an email.
        var seen = Set<String>()
        out = out.sorted { $0.at > $1.at }.filter { seen.insert("\($0.from.prefix(20))|\($0.text.prefix(40))").inserted }
        return (out, problem)
    }

    /// The message itself from a Teams notification email, without the boilerplate around it.
    static func teamsText(_ body: String) -> String {
        let lines = body.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let junk = ["reply in teams", "open teams", "you have", "unsubscribe", "privacy", "microsoft corporation", "download", "manage email", "this email", "go to teams", "view message"]
        let kept = lines.filter { l in !junk.contains { l.lowercased().contains($0) } && !l.hasPrefix("http") && !l.hasPrefix("[") }
        return ClaudeSessions.clean(kept.prefix(8).joined(separator: " "), 400)
    }

    // MARK: WhatsApp

    static var whatsappDB: String {
        (NSHomeDirectory() as NSString).appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite")
    }

    /// Core Data dates count from 2001.
    static func coreDate(_ s: String) -> Date { Date(timeIntervalSinceReferenceDate: Double(s) ?? 0) }

    /// WhatsApp chats by name with when they last had a message, for picking the class channel.
    static func whatsappChats(limit: Int = 60) -> [(name: String, last: Date)]? {
        guard let rows = AppleMail.rows(whatsappDB, """
            SELECT IFNULL(ZPARTNERNAME,''), IFNULL(ZLASTMESSAGEDATE,0) FROM ZWACHATSESSION
            WHERE ZPARTNERNAME IS NOT NULL AND ZPARTNERNAME != '' ORDER BY ZLASTMESSAGEDATE DESC LIMIT \(limit)
            """, []) else { return nil }
        return rows.filter { $0.count == 2 }.map { ($0[0], coreDate($0[1])) }
    }

    /// The chat that looks like the school class channel: the one picked in Settings, else the most
    /// recent whose name says class, course, school, level or department.
    static func classChannel(chosen: String) -> String? {
        if !chosen.isEmpty { return chosen }
        let words = ["class", "course", "school", "level", "department", "dept", "lecture", "students", "uni", "faculty", "set "]
        return whatsappChats()?.first { c in words.contains { c.name.lowercased().contains($0) } }?.name
    }

    /// Messages in a WhatsApp chat since `since`, oldest first.
    static func whatsapp(chat: String, since: Date, limit: Int = 120) -> [Note]? {
        guard let rows = AppleMail.rows(whatsappDB, """
            SELECT IFNULL(m.ZTEXT,''), m.ZMESSAGEDATE, IFNULL(m.ZPUSHNAME, IFNULL(m.ZFROMJID,'')), m.ZISFROMME
            FROM ZWAMESSAGE m JOIN ZWACHATSESSION c ON c.Z_PK = m.ZCHATSESSION
            WHERE c.ZPARTNERNAME = ? AND m.ZMESSAGEDATE > ? AND m.ZTEXT IS NOT NULL AND m.ZTEXT != ''
            ORDER BY m.ZMESSAGEDATE DESC LIMIT \(limit)
            """, [chat, String(since.timeIntervalSinceReferenceDate)]) else {
            // Older WhatsApp builds have no push name column.
            guard let rows = AppleMail.rows(whatsappDB, """
                SELECT IFNULL(m.ZTEXT,''), m.ZMESSAGEDATE, IFNULL(m.ZFROMJID,''), m.ZISFROMME
                FROM ZWAMESSAGE m JOIN ZWACHATSESSION c ON c.Z_PK = m.ZCHATSESSION
                WHERE c.ZPARTNERNAME = ? AND m.ZMESSAGEDATE > ? AND m.ZTEXT IS NOT NULL AND m.ZTEXT != ''
                ORDER BY m.ZMESSAGEDATE DESC LIMIT \(limit)
                """, [chat, String(since.timeIntervalSinceReferenceDate)]) else { return nil }
            return notes(rows, chat)
        }
        return notes(rows, chat)
    }

    private static func notes(_ rows: [[String]], _ chat: String) -> [Note] {
        rows.filter { $0.count == 4 }.map { r in
            Note(app: "WhatsApp", from: r[3] == "1" ? "You" : r[2].components(separatedBy: "@").first ?? r[2], text: r[0], at: coreDate(r[1]))
        }.reversed()
    }

    struct ClassItem: Codable, Equatable { var title: String; var start: String?; var end: String?; var room: String?; var note: String? }
    struct ClassAnswer: Decodable { var classes: [Planner.Lenient<ClassItem>]?; var summary: String? }

    static let classSystem = """
    You read a university class channel's recent WhatsApp messages and say which classes the student has on \
    the target day: course or class title, start and end ("HH:MM", 24-hour) when given, room or link, and any \
    note (cancelled, moved, test, bring something). A class announced as cancelled is still listed with note \
    "cancelled". Only classes on the target day. Answer with JSON only: \
    {"classes":[{"title","start","end","room","note"}],"summary":"one short sentence"}.
    """

    /// Today's (or any day's) classes as the channel announced them, read by Claude.
    static func classes(on day: Date, chat: String, model: String) async throws -> (items: [ClassItem], summary: String, messages: Int) {
        guard let msgs = whatsapp(chat: chat, since: Calendar.current.date(byAdding: .day, value: -6, to: day)!) else {
            throw ClaudeCLI.Failure.failed("WhatsApp's chats can't be read. Give Plain Full Disk Access in System Settings → Privacy & Security.")
        }
        guard !msgs.isEmpty else { return ([], "Nothing in \(chat) this week.", 0) }
        let df = DateFormatter(); df.dateFormat = "EEEE d MMMM yyyy"
        let lines = msgs.suffix(80).map { "[\(Day.key($0.at)) \(Day.hhmm($0.at))] \($0.from): \(ClaudeSessions.clean($0.text, 500))" }
        var prompt = "Target day: \(df.string(from: day)).\nChannel: \(chat)\n"
        if let t = School.load() {
            let slots = School.slots(t, on: day)
            prompt += "\nThe student's courses: " + t.courses.map { "\($0.code) \($0.title)" }.joined(separator: "; ")
            prompt += "\nTheir timetable for that weekday: " + (slots.isEmpty ? "none" : slots.map { School.slotLine($0.course, $0.slot) }.joined(separator: "; "))
            prompt += "\nList only their courses: the timetabled ones as they stand after any change in the messages (note \"cancelled\", \"moved\", \"online\"), plus any extra class announced for that day.\n"
        }
        prompt += "\nMessages (oldest first):\n" + lines.joined(separator: "\n")
        let a = try await ClaudeCLI.askJSON(prompt, system: classSystem, as: ClassAnswer.self, model: model)
        return ((a.classes ?? []).compactMap(\.value), a.summary ?? "", msgs.count)
    }

    // MARK: SQLite with blobs

    static func blobRows(_ path: String, _ sql: String, _ args: [String]) -> [[Any]]? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        for (n, a) in args.enumerated() { sqlite3_bind_text(stmt, Int32(n + 1), (a as NSString).utf8String, -1, nil) }
        var out: [[Any]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(stmt)).map { i -> Any in
                if sqlite3_column_type(stmt, i) == SQLITE_BLOB, let p = sqlite3_column_blob(stmt, i) {
                    return Data(bytes: p, count: Int(sqlite3_column_bytes(stmt, i)))
                }
                return sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? ""
            })
        }
        return out
    }
}
