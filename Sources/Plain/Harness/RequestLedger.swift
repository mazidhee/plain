import Foundation

/// Idempotency for the app's calls into the engine. A call that carries a key (every change Nod
/// asks for does) runs once: a retry with the same key while it runs waits for the same answer,
/// and one after it finished gets that answer back, for 24 hours. The ledger is on disk, so a
/// retry after the engine restarted still finds it; a call the engine started but never finished
/// (it quit midway) is not run again, because it may already have happened. A call that failed is
/// forgotten, so it can be tried again once the problem is fixed.
final class RequestLedger {
    enum Admission: Equatable {
        case run
        case wait
        case replay(text: String, error: Bool)
    }

    struct Entry: Codable, Equatable {
        var tool: String
        var done: Bool
        var text: String
        var error: Bool
        var at: Date
    }

    static let interrupted = "This may already have run: Plain's engine stopped while it was running, so it wasn't run again. Check whether it happened before trying again."

    private let url: URL?
    private let ttl: TimeInterval
    private let now: () -> Date
    private var entries: [String: Entry]
    /// Request id → key, for calls running in this process.
    private var running: [String: String] = [:]
    /// Key → request ids waiting on the call that's running.
    private var waiters: [String: [String]] = [:]
    private let lock = NSLock()

    init(url: URL?, ttl: TimeInterval = 24 * 3600, now: @escaping () -> Date = Date.init) {
        self.url = url
        self.ttl = ttl
        self.now = now
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        entries = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? decoder.decode([String: Entry].self, from: $0) } ?? [:]
    }

    func admit(id: String, key: String?, tool: String) -> Admission {
        guard let key, !key.isEmpty else { return .run }
        lock.lock(); defer { lock.unlock() }
        let t = now()
        entries = entries.filter { t.timeIntervalSince($0.value.at) < ttl }
        if let e = entries[key] {
            if e.done { return .replay(text: e.text, error: e.error) }
            if running.values.contains(key) {
                waiters[key, default: []].append(id)
                return .wait
            }
            return .replay(text: Self.interrupted, error: true)
        }
        entries[key] = Entry(tool: tool, done: false, text: "", error: false, at: t)
        running[id] = key
        save()
        return .run
    }

    /// Records the answer to a call; returns the ids of retries that were waiting on it.
    func finish(id: String, text: String, error: Bool) -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard let key = running.removeValue(forKey: id) else { return [] }
        if error { entries[key] = nil } else { entries[key] = Entry(tool: entries[key]?.tool ?? "", done: true, text: String(text.prefix(4000)), error: false, at: now()) }
        save()
        return waiters.removeValue(forKey: key) ?? []
    }

    func entry(_ key: String) -> Entry? { lock.lock(); defer { lock.unlock() }; return entries[key] }

    private func save() {
        guard let url else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? encoder.encode(entries) {
            try? d.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
