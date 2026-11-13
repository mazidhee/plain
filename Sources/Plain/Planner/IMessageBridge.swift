import AppKit
import Foundation
import SQLite3

/// Talk to Wren from your phone: text yourself on iMessage and Plain answers in the same thread.
/// Plain reads new messages from Messages' own database (which needs Full Disk Access) and sends
/// replies through the Messages app. Replies start with "Wren:" so they're never read back as yours.
final class IMessageBridge: ObservableObject {
    static let prefix = "Wren: "

    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "imessageEnabled"); restart() } }
    @Published var handle: String { didSet { UserDefaults.standard.set(handle, forKey: "imessageHandle") } }
    @Published private(set) var problem: String?
    @Published private(set) var lastHeard: Date?

    private let planner: Planner
    private var timer: Timer?
    private var lastRowID: Int64 = 0
    /// Texts seen lately, so the sent and received copies of one self-message count once.
    private var recent: [(String, Date)] = []
    let dbPath = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Messages/chat.db")

    init(planner: Planner) {
        self.planner = planner
        enabled = UserDefaults.standard.bool(forKey: "imessageEnabled")
        handle = UserDefaults.standard.string(forKey: "imessageHandle") ?? ""
        if handle.isEmpty { handle = Self.ownHandles(dbPath).first ?? "" }
    }

    func start() { restart() }

    private func restart() {
        timer?.invalidate()
        timer = nil
        guard enabled else { problem = nil; return }
        guard let top = query("SELECT IFNULL(MAX(ROWID), 0) FROM message", []).first?.first.flatMap({ Int64($0) }) else {
            problem = "Plain can't read Messages yet. Give it Full Disk Access in System Settings, then turn this on again."
            return
        }
        problem = nil
        lastRowID = top     // only messages from now on
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.poll() }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    // MARK: Reading

    /// The Mac's own iMessage addresses (account logins like "E:you@icloud.com").
    static func ownHandles(_ path: String) -> [String] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return [] }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT DISTINCT account_login FROM chat WHERE account_login IS NOT NULL", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0) {
                let s = String(cString: c).replacingOccurrences(of: "E:", with: "").replacingOccurrences(of: "P:", with: "")
                if !s.isEmpty { out.append(s) }
            }
        }
        return out
    }

    private func poll() {
        guard !handle.isEmpty else { return }
        let rows = queryMessages()
        guard rows.ok else {
            problem = "Plain lost access to Messages. Check Full Disk Access in System Settings."
            return
        }
        for m in rows.messages {
            lastRowID = max(lastRowID, m.id)
            let text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !text.hasPrefix(Self.prefix.trimmingCharacters(in: .whitespaces)) else { continue }
            recent.removeAll { Date().timeIntervalSince($0.1) > 60 }
            if recent.contains(where: { $0.0 == text && abs($0.1.timeIntervalSince(m.date)) < 20 }) { continue }
            recent.append((text, m.date))
            lastHeard = Date()
            handleText(text)
        }
    }

    struct Message { var id: Int64; var text: String; var date: Date }

    /// New messages in the conversation with the user's own address.
    private func queryMessages() -> (ok: Bool, messages: [Message]) {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return (false, []) }
        defer { sqlite3_close(db) }
        let sql = """
        SELECT m.ROWID, m.text, m.attributedBody, m.date FROM message m
        JOIN chat_message_join j ON j.message_id = m.ROWID JOIN chat c ON c.ROWID = j.chat_id
        WHERE c.chat_identifier = ? AND m.ROWID > ? AND m.item_type = 0 ORDER BY m.ROWID LIMIT 20
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return (false, []) }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, (handle as NSString).utf8String, -1, nil)
        sqlite3_bind_int64(stmt, 2, lastRowID)
        var out: [Message] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_int64(stmt, 0)
            var text = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            if text.isEmpty, let blob = sqlite3_column_blob(stmt, 2) {
                text = Self.text(fromAttributedBody: Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 2)))) ?? ""
            }
            // Messages dates are nanoseconds since 2001.
            let raw = sqlite3_column_int64(stmt, 3)
            let date = Date(timeIntervalSinceReferenceDate: raw > 1_000_000_000_000 ? Double(raw) / 1e9 : Double(raw))
            out.append(Message(id: id, text: text, date: date))
        }
        return (true, out)
    }

    /// Newer macOS keeps a message's text only in `attributedBody`, an archived NSAttributedString.
    /// The string follows "NSString", then a "+" marker and a length.
    static func text(fromAttributedBody d: Data) -> String? {
        let bytes = [UInt8](d)
        guard let r = d.range(of: Data("NSString".utf8)) else { return nil }
        var i = r.upperBound
        while i < bytes.count, bytes[i] != 0x2B { i += 1 }    // "+"
        i += 1
        guard i < bytes.count else { return nil }
        var length = Int(bytes[i]); i += 1
        if length == 0x81, i + 1 < bytes.count { length = Int(bytes[i]) | Int(bytes[i + 1]) << 8; i += 2 }
        else if length == 0x82, i + 3 < bytes.count { length = Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16; i += 3 }
        guard length > 0, i + length <= bytes.count else { return nil }
        return String(data: Data(bytes[i..<(i + length)]), encoding: .utf8)
    }

    private func query(_ sql: String, _ args: [String]) -> [[String]] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return [] }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        for (n, a) in args.enumerated() { sqlite3_bind_text(stmt, Int32(n + 1), (a as NSString).utf8String, -1, nil) }
        var rows: [[String]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(stmt)).map { sqlite3_column_text(stmt, $0).map { String(cString: $0) } ?? "" })
        }
        return rows
    }

    // MARK: Answering

    private func handleText(_ text: String) {
        let lower = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        switch lower {
        case "today", "what's today", "whats today", "plan", "my day":
            reply(planner.summaryForText(of: Date()))
        case "tomorrow":
            reply(planner.summaryForText(of: Day.tomorrow()))
        case "next", "what's next", "whats next", "now":
            reply(planner.nextForText())
        case "yes", "yep", "do it", "apply", "ok", "okay", "go ahead":
            if planner.pending != nil {
                planner.applyPending()
                reply("Done. It's on your calendar.")
            } else { forward(text) }
        case "no", "discard", "cancel":
            if planner.pending != nil { planner.discardPending(); reply("Dropped that change.") } else { forward(text) }
        case "help", "?":
            reply("Text me anything about your day: \"a friend's over at 6\", \"block 2 to 4 for work\", \"move study to the morning\". Or: today, tomorrow, next. Reply yes to apply a change.")
        default:
            forward(text)
        }
    }

    private func forward(_ text: String) {
        planner.onRemoteReply = { [weak self] message in
            guard let self else { return }
            var t = message.text
            if self.planner.pending != nil { t += "\n\n" + self.planner.pendingSummaryForText() + "\nReply yes to put it on your calendar." }
            self.reply(t)
        }
        planner.send(text, via: "iMessage")
    }

    func reply(_ text: String) {
        let body = Self.prefix + text
        let escaped = body.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let target = handle.replacingOccurrences(of: "\"", with: "")
        let script = """
        tell application "Messages"
            set svc to 1st account whose service type = iMessage
            send "\(escaped)" to participant "\(target)" of svc
        end tell
        """
        DispatchQueue.global().async {
            var err: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&err)
            if let err {
                DispatchQueue.main.async { self.problem = "Messages didn't send the reply: \(err[NSAppleScript.errorMessage] ?? err)" }
            }
        }
    }

    /// Sends a test message so the user can see it working.
    func test() { reply("I'm here. Text me about your day, or try: today, tomorrow, next.") }
}
