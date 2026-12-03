import EventKit
import Foundation

/// Change events the app (Nod) watches for, so it looks at a source within a minute of something
/// arriving instead of on its half-hourly poll. Each event is a small file in `harness/events`:
/// which source, what kind of change, a key for deduping, when, and a short summary. Ids and counts
/// only: no names, subjects or message text, and nothing leaves the Mac.
struct EngineEvent: Codable, Equatable {
    var source: String
    var kind: String
    var key: String
    var at: String
    var summary: String
    /// How many changes were folded into this one while it settled.
    var count: Int
}

/// Debounces and dedupes change events, then writes each one atomically.
/// Changes to one source and kind within `debounce` seconds of the first become one event; a key
/// already reported in the last `remember` seconds is never reported again.
final class EventWriter {
    let folder: URL
    let debounce: TimeInterval
    let remember: TimeInterval
    private let now: () -> Date
    private var pending: [String: (first: Date, event: EngineEvent)] = [:]
    private var order: [String] = []
    private var seen: [String: Date] = [:]
    private var written = 0
    private let lock = NSLock()

    init(folder: URL, debounce: TimeInterval = 3, remember: TimeInterval = 600, now: @escaping () -> Date = Date.init) {
        self.folder = folder
        self.debounce = debounce
        self.remember = remember
        self.now = now
    }

    /// Notes a change. False when this key was already reported (or is waiting to be).
    @discardableResult
    func note(source: String, kind: String, key: String, summary: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let t = now()
        seen = seen.filter { t.timeIntervalSince($0.value) < remember }
        guard seen[key] == nil else { return false }
        seen[key] = t
        let id = "\(source)/\(kind)"
        if var p = pending[id] {
            p.event.key = key
            p.event.summary = String(summary.prefix(120))
            p.event.count += 1
            pending[id] = p
        } else {
            pending[id] = (t, EngineEvent(source: source, kind: kind, key: key, at: "", summary: String(summary.prefix(120)), count: 1))
            order.append(id)
        }
        return true
    }

    /// Writes the events that have settled (all of them with `force`). Returns the files written.
    @discardableResult
    func flush(force: Bool = false) -> [URL] {
        lock.lock(); defer { lock.unlock() }
        let t = now()
        var out: [URL] = []
        for id in order {
            guard let p = pending[id], force || t.timeIntervalSince(p.first) >= debounce else { continue }
            var e = p.event
            e.at = ISO8601DateFormatter().string(from: t)
            written += 1
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = "\(Int(t.timeIntervalSince1970 * 1000))-\(e.source)-\(getpid())-\(written).json"
            let url = folder.appendingPathComponent(name)
            if let d = try? JSONEncoder().encode(e), (try? d.write(to: url, options: .atomic)) != nil { out.append(url) }
            pending[id] = nil
        }
        order.removeAll { pending[$0] == nil }
        if !out.isEmpty { prune(at: t) }
        return out
    }

    /// Events nobody picked up (Nod not running) go after an hour, and never more than 200 wait.
    private func prune(at t: Date) {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        for (i, f) in files.enumerated() {
            let ms = Double(f.split(separator: "-").first ?? "") ?? 0
            if i < files.count - 200 || t.timeIntervalSince1970 * 1000 - ms > 3600 * 1000 {
                try? fm.removeItem(at: folder.appendingPathComponent(f))
            }
        }
    }
}

/// Looks for changes in the databases and files Plain already reads. A cheap stat of each file
/// (and its SQLite write-ahead log) every few seconds; only when that moves is the source's token
/// read (the newest message id, say), and only a new token is a change. The first look is a baseline.
final class ChangeWatcher {
    struct Probe {
        var source: String
        var kind: String
        var files: () -> [String]
        /// What identifies the newest state (e.g. the highest message id); nil when unreadable.
        var token: () -> String?
        var summary: (_ old: String, _ new: String) -> String
    }

    let writer: EventWriter
    let probes: [Probe]
    private var signatures: [String: String] = [:]
    private var tokens: [String: String] = [:]

    init(writer: EventWriter, probes: [Probe]) {
        self.writer = writer
        self.probes = probes
    }

    func tick() {
        for p in probes {
            let id = "\(p.source)/\(p.kind)"
            let sig = Self.signature(p.files())
            guard sig != signatures[id] else { continue }
            signatures[id] = sig
            guard let t = p.token() else { continue }
            let old = tokens[id]
            tokens[id] = t
            guard let old, old != t else { continue }
            writer.note(source: p.source, kind: p.kind, key: "\(p.source):\(p.kind):\(t)", summary: p.summary(old, t))
        }
        writer.flush()
    }

    /// Size and modification time of each file and its -wal; empty when none exist.
    static func signature(_ paths: [String]) -> String {
        let fm = FileManager.default
        return paths.flatMap { [$0, $0 + "-wal"] }.compactMap { path -> String? in
            guard let a = try? fm.attributesOfItem(atPath: path) else { return nil }
            let size = (a[.size] as? NSNumber)?.int64Value ?? 0
            let at = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(size)@\(at)"
        }.joined(separator: "|")
    }

    /// "3 new emails" from two numeric tokens; the fallback otherwise.
    static func counted(_ old: String, _ new: String, one: String, many: String, fallback: String) -> String {
        guard let a = Double(old), let b = Double(new), b > a else { return fallback }
        let n = Int(b - a)
        return n == 1 ? one : "\(n) \(many)"
    }
}

/// The engine's heartbeat and change events, for the app that drives it.
enum EngineEvents {
    static var folder: URL { PlainPaths.directory.appendingPathComponent("harness/events", isDirectory: true) }
    static var heartbeatURL: URL { PlainPaths.directory.appendingPathComponent("harness/heartbeat.json") }

    private static let started = Date()
    private static var lastBeat = Date.distantPast
    private static let beatLock = NSLock()

    /// Says the engine is up and answering requests. Called from the loops that take requests, so a
    /// stuck engine stops beating. At most every 2 seconds.
    static func beat(now: Date = Date(), url: URL? = nil) {
        beatLock.lock(); defer { beatLock.unlock() }
        guard url != nil || now.timeIntervalSince(lastBeat) >= 2 else { return }
        lastBeat = now
        let body: [String: Any] = ["pid": Int(getpid()), "started": Int(started.timeIntervalSince1970 * 1000),
                                   "at": Int(now.timeIntervalSince1970 * 1000), "events": true, "idempotency": true]
        let target = url ?? heartbeatURL
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) { try? d.write(to: target, options: .atomic) }
    }

    private static var watcher: ChangeWatcher?
    private static var timer: DispatchSourceTimer?
    private static var calendarObserver: NSObjectProtocol?
    private static let queue = DispatchQueue(label: "plain.engine-events", qos: .utility)

    /// Starts watching Mail, WhatsApp, Teams notifications, Calendar, Things and Tide (engine only).
    static func start() {
        guard watcher == nil else { return }
        let writer = EventWriter(folder: folder)
        let w = ChangeWatcher(writer: writer, probes: probes())
        watcher = w
        calendarObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: nil) { _ in
            let bucket = Int(Date().timeIntervalSince1970 / 30)
            writer.note(source: "calendar", kind: "changed", key: "calendar:changed:\(bucket)", summary: "Calendar changed")
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 5, leeway: .seconds(1))
        t.setEventHandler { w.tick() }
        t.resume()
        timer = t
    }

    static func probes() -> [ChangeWatcher.Probe] {
        func value(_ path: String?, _ sql: String) -> String? {
            guard let path, FileManager.default.fileExists(atPath: path) else { return nil }
            return AppleMail.rows(path, sql, [])?.first?.first
        }
        return [
            .init(source: "mail", kind: "new", files: { [AppleMail.index].compactMap { $0 } },
                  token: { value(AppleMail.index, "SELECT MAX(ROWID) FROM messages") },
                  summary: { ChangeWatcher.counted($0, $1, one: "1 new email", many: "new emails", fallback: "New email") }),
            .init(source: "whatsapp", kind: "new", files: { [Channels.whatsappDB] },
                  token: { value(Channels.whatsappDB, "SELECT MAX(Z_PK) FROM ZWAMESSAGE WHERE ZISFROMME = 0") },
                  summary: { ChangeWatcher.counted($0, $1, one: "1 new WhatsApp message", many: "new WhatsApp messages", fallback: "New WhatsApp messages") }),
            .init(source: "teams", kind: "new", files: { [Channels.notificationDB] },
                  token: { value(Channels.notificationDB, "SELECT MAX(r.delivered_date) FROM record r JOIN app a ON a.app_id = r.app_id WHERE a.identifier LIKE 'com.microsoft.teams%'") },
                  summary: { _, _ in "New Teams notification" }),
            .init(source: "things", kind: "changed", files: { thingsDB().map { [$0] } ?? [] },
                  token: { thingsDB().map { ChangeWatcher.signature([$0]) } },
                  summary: { _, _ in "Things changed" }),
            .init(source: "tide", kind: "session", files: { [TideLog.logURL?.path].compactMap { $0 } },
                  token: { TideLog.logURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? NSNumber }.map { "\($0)" } },
                  summary: { _, _ in "Tide session logged" }),
        ]
    }

    /// Things 3's database, when it's on this Mac.
    static func thingsDB() -> String? {
        let base = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Group Containers")
        let fm = FileManager.default
        guard let group = ((try? fm.contentsOfDirectory(atPath: base)) ?? []).first(where: { $0.hasSuffix("com.culturedcode.ThingsMac") }) else { return nil }
        let root = (base as NSString).appendingPathComponent(group)
        guard let data = ((try? fm.contentsOfDirectory(atPath: root)) ?? []).first(where: { $0.hasPrefix("ThingsData") }) else { return nil }
        let path = (root as NSString).appendingPathComponent("\(data)/Things Database.thingsdatabase/main.sqlite")
        return fm.fileExists(atPath: path) ? path : nil
    }
}
