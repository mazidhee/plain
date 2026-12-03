import AppKit
import Foundation
import SQLite3

/// Talk to the agent from your phone over iMessage, one of two ways:
/// - As the agent: it has its own Apple ID in a second Mac user, and texts come and go through the relay
///   (see `RelayLink`). It's a contact on the phone, and each reply arrives once.
/// - To yourself: Plain reads Messages' own database (Full Disk Access) and answers in your own thread.
///   Replies start with "Wren:" so they're never read back as yours; Messages shows each one twice.
final class IMessageBridge: ObservableObject {
    static var prefix: String { Host.isEngine ? "Plain: " : "Wren: " }

    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "imessageEnabled"); restart() } }
    @Published var handle: String { didSet { UserDefaults.standard.set(handle, forKey: "imessageHandle"); if asAgent { writeRelayConfig() } } }
    /// Through the agent's own Apple ID and the relay, rather than texting yourself.
    @Published var asAgent: Bool { didSet { UserDefaults.standard.set(asAgent, forKey: "imessageAsAgent"); restart() } }
    @Published private(set) var problem: String?
    @Published private(set) var lastHeard: Date?
    /// The relay's last word: which Apple ID it sends from, and when it was last running.
    @Published private(set) var relay: RelayLink.Status?

    private let planner: Planner
    private var timer: Timer?
    private var lastRowID: Int64 = 0
    /// Texts seen lately, so the sent and received copies of one self-message count once.
    private var recent: [(String, Date)] = []
    let dbPath = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Messages/chat.db")
    /// One send at a time, so a reply split into a few texts arrives in order.
    private let sending = DispatchQueue(label: "plain.imessage.send")

    init(planner: Planner) {
        self.planner = planner
        enabled = UserDefaults.standard.bool(forKey: "imessageEnabled")
        handle = UserDefaults.standard.string(forKey: "imessageHandle") ?? ""
        asAgent = UserDefaults.standard.bool(forKey: "imessageAsAgent")
        if handle.isEmpty { handle = Self.ownHandles(dbPath).sorted { $0.hasPrefix("+") && !$1.hasPrefix("+") }.first ?? "" }
    }

    /// Whether the relay in the agent's Mac user is running now.
    var relayRunning: Bool { relay.map { Date().timeIntervalSince($0.seen) < 20 } ?? false }

    /// Tells the relay whose texts to pass on and where replies go.
    func writeRelayConfig() {
        RelayLink.prepare()
        var handles = [handle] + Self.ownHandles(dbPath)
        handles = handles.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        handles = handles.enumerated().filter { i, h in !handles[..<i].contains(h) }.map(\.1)
        let to = handles.first { $0.hasPrefix("+") } ?? handle
        let c = RelayLink.Config(owner: NSUserName(), handles: handles, sendTo: to, name: planner.identity.displayName)
        if RelayLink.config != c { RelayLink.write(c, to: RelayLink.configURL) }
    }

    func start() { restart() }

    private func restart() {
        timer?.invalidate()
        timer = nil
        guard enabled else { problem = nil; return }
        if asAgent {
            problem = nil
            writeRelayConfig()
            _ = RelayLink.drain(RelayLink.inbox)     // anything from before now
            timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.pollRelay() }
            pollRelay()
            return
        }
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

    private func pollRelay() {
        relay = RelayLink.status
        for note in RelayLink.drain(RelayLink.inbox) {
            lastHeard = Date()
            handleText(note.text)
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
        // Inside Plain, texts go to Plain's assistant; its replies come back through `outbox`.
        if Host.isEngine { Self.post(text, to: Self.inbox); return }
        planner.handleRemote(text, via: "iMessage") { [weak self] in self?.reply($0) }
    }

    /// Texts from the phone for Plain, and Plain's replies to send: harness/imessage/{in,out}/*.json.
    static var inbox: URL { folder("in") }
    static var outbox: URL { folder("out") }
    private static func folder(_ name: String) -> URL {
        let d = PlainPaths.directory.appendingPathComponent("harness/imessage/\(name)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func post(_ text: String, to dir: URL) {
        let body: [String: Any] = ["id": UUID().uuidString, "text": text, "at": ISO8601DateFormatter().string(from: Date())]
        guard let d = try? JSONSerialization.data(withJSONObject: body) else { return }
        let tmp = dir.appendingPathComponent(".\(UUID().uuidString).tmp")
        try? d.write(to: tmp)
        try? FileManager.default.moveItem(at: tmp, to: dir.appendingPathComponent("\(UUID().uuidString).json"))
    }

    /// Sends the oldest text Plain left in the outbox (names start with the time they were written).
    /// One per tick, so a reply split into a few texts arrives a beat apart, like someone typing.
    func sendOutbox() {
        let files = ((try? FileManager.default.contentsOfDirectory(at: Self.outbox, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for f in files.prefix(1) {
            defer { try? FileManager.default.removeItem(at: f) }
            guard let d = try? Data(contentsOf: f), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let text = o["text"] as? String, !text.isEmpty else { continue }
            reply(text)
        }
    }

    func reply(_ text: String) {
        guard Outbound.allow("iMessage", to: handle, text) else { return }
        if asAgent { RelayLink.post(text, to: RelayLink.outbox); return }
        let body = Self.prefix + text
        let escaped = body.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let target = handle.replacingOccurrences(of: "\"", with: "")
        let script = """
        tell application "Messages"
            set svc to 1st account whose service type = iMessage
            send "\(escaped)" to participant "\(target)" of svc
        end tell
        """
        sending.async {
            var err: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&err)
            if let err {
                DispatchQueue.main.async { self.problem = "Messages didn't send the reply: \(err[NSAppleScript.errorMessage] ?? err)" }
            }
        }
    }

    /// Sends a test message so the user can see it working.
    func test() { reply("I'm here. Text me about your day, or try: today, tomorrow, next, mail.") }
}
