import AppKit
import Foundation
import ServiceManagement
import SQLite3

/// iMessage from the agent's own Apple ID, so it's a contact on the phone and nothing comes back twice.
/// Messages signs in to one Apple ID per Mac user, so the agent gets a second user on this Mac, signed in
/// to Messages with its own Apple ID and left logged in in the background. Plain runs there too, as a
/// relay: it passes texts from the owner's numbers into a shared folder, and sends what the owner's Plain
/// puts in the folder back to them.
enum RelayLink {
    static let dir = URL(fileURLWithPath: "/Users/Shared/Plain Relay", isDirectory: true)
    /// Texts from the phone, for the owner's Plain.
    static var inbox: URL { dir.appendingPathComponent("in", isDirectory: true) }
    /// Replies from the owner's Plain, for the relay to send.
    static var outbox: URL { dir.appendingPathComponent("out", isDirectory: true) }
    static var configURL: URL { dir.appendingPathComponent("config.json") }
    static var statusURL: URL { dir.appendingPathComponent("status.json") }

    struct Config: Codable, Equatable {
        /// The Mac user the relay works for.
        var owner: String
        /// The owner's iMessage addresses: texts from these are passed on.
        var handles: [String]
        /// Where replies go: the owner's phone number, ideally.
        var sendTo: String
        var name: String
    }

    struct Status: Codable {
        var user: String
        /// The Apple ID the relay's Messages is signed in to.
        var account: String
        var seen: Date
        var problem: String?
    }

    struct Note: Codable { var text: String; var at: Date }

    static func prepare() {
        let fm = FileManager.default
        for d in [dir, inbox, outbox] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
            // Both Mac users read and write here.
            try? fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: d.path)
        }
    }

    static func write<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONFiles.encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: url.path)
    }

    static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONFiles.decoder.decode(T.self, from: d)
    }

    static var config: Config? { read(Config.self, from: configURL) }
    static var status: Status? { read(Status.self, from: statusURL) }

    static func post(_ text: String, to folder: URL) {
        prepare()
        let name = String(format: "%.3f-%@.json", Date().timeIntervalSince1970, UUID().uuidString.prefix(6) as CVarArg)
        write(Note(text: text, at: Date()), to: folder.appendingPathComponent(name))
    }

    /// Takes every note waiting in a folder, oldest first.
    static func drain(_ folder: URL) -> [Note] {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        return files.compactMap { f in
            let url = folder.appendingPathComponent(f)
            defer { try? fm.removeItem(at: url) }
            return read(Note.self, from: url)
        }
    }

    /// Plain is running in the agent's Mac user, not the owner's.
    static var isRelayHere: Bool {
        guard let c = config else { return false }
        return c.owner != NSUserName()
    }
}

/// The relay itself, in the agent's Mac user: a small menu bar item and a loop.
final class RelayHost: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private var timer: Timer?
    private var lastRowID: Int64 = 0
    private var problem: String?
    private var account = ""
    private let dbPath = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Messages/chat.db")

    static func run() {
        let app = NSApplication.shared
        let host = RelayHost()
        app.delegate = host
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "✳︎"
        try? SMAppService.mainApp.register()       // back after a restart, once this user logs in
        account = IMessageBridge.ownHandles(dbPath).first ?? ""
        lastRowID = Int64(AppleMail.query(dbPath, "SELECT IFNULL(MAX(ROWID), 0) FROM message", []).first?.first ?? "0") ?? 0
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    private func tick() {
        guard let c = RelayLink.config else { problem = "Open Plain in your own Mac user and turn on iMessage as \u{201C}the agent\u{201D}."; menu(); return }
        listen(c)
        for note in RelayLink.drain(RelayLink.outbox) { send(note.text, to: c.sendTo) }
        RelayLink.write(RelayLink.Status(user: NSUserName(), account: account, seen: Date(), problem: problem), to: RelayLink.statusURL)
        menu(c)
    }

    /// New texts from the owner, into the shared folder.
    private func listen(_ c: RelayLink.Config) {
        guard !c.handles.isEmpty else { return }
        let marks = c.handles.map { _ in "?" }.joined(separator: ",")
        let sql = """
        SELECT m.ROWID, IFNULL(m.text,''), m.attributedBody FROM message m JOIN handle h ON m.handle_id = h.ROWID
        WHERE h.id IN (\(marks)) AND m.is_from_me = 0 AND m.item_type = 0 AND m.ROWID > ? ORDER BY m.ROWID LIMIT 20
        """
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            problem = "Plain can't read Messages in this Mac user. Give it Full Disk Access."
            return
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { problem = "Messages' database looks different. Update Plain."; return }
        defer { sqlite3_finalize(stmt) }
        for (i, h) in c.handles.enumerated() { sqlite3_bind_text(stmt, Int32(i + 1), (h as NSString).utf8String, -1, nil) }
        sqlite3_bind_int64(stmt, Int32(c.handles.count + 1), lastRowID)
        problem = nil
        while sqlite3_step(stmt) == SQLITE_ROW {
            lastRowID = max(lastRowID, sqlite3_column_int64(stmt, 0))
            var text = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            if text.isEmpty, let blob = sqlite3_column_blob(stmt, 2) {
                text = IMessageBridge.text(fromAttributedBody: Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 2)))) ?? ""
            }
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { RelayLink.post(t, to: RelayLink.inbox) }
        }
    }

    private func send(_ text: String, to handle: String) {
        guard Outbound.allow("iMessage relay", to: handle, text) else { return }
        let script = """
        tell application "Messages"
            set svc to 1st account whose service type = iMessage
            send "\(AppleMail.esc(text))" to participant "\(AppleMail.esc(handle))" of svc
        end tell
        """
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if let err { problem = "Messages didn't send: \(err[NSAppleScript.errorMessage] ?? err)" }
    }

    private func menu(_ c: RelayLink.Config? = nil) {
        let m = NSMenu()
        let head = NSMenuItem(title: c.map { "Texting \($0.owner) as \($0.name)" } ?? "Plain relay", action: nil, keyEquivalent: "")
        head.isEnabled = false
        m.addItem(head)
        if !account.isEmpty { let a = NSMenuItem(title: "From \(account)", action: nil, keyEquivalent: ""); a.isEnabled = false; m.addItem(a) }
        if let p = problem { let x = NSMenuItem(title: p, action: nil, keyEquivalent: ""); x.isEnabled = false; m.addItem(x) }
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: "Quit Relay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = m
    }
}
