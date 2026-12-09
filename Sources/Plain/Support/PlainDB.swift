import Foundation
import SQLite3

/// Plain's unified local SQLite brain (`plain.sqlite`, owner-only 0600, WAL mode, FTS5 full-text search).
/// Holds everything that previously fractured across loose JSON files or external servers:
/// - Typed, temporal, scope-aware memory facts (never storing private topics)
/// - Open loops (what you owe others, what others owe you, active follow-ups)
/// - Unified FTS5 + trigram/token hybrid search across notes, documents, people, code sessions and loops
/// - Universal action & undo journal for every reversible write
/// - Cryptographically hashed pending approvals & payment receipts (4-tier safety)
/// - Durable background job queue (replaces external pg-boss)
/// - Empirical planning calibration samples (actual vs planned minutes, energy by hour/weekday)
final class PlainDB {
    static let shared = PlainDB()

    struct MemoryFact: Codable, Equatable, Identifiable {
        enum Kind: String, Codable { case preference, rule, fact, lesson, goal, calibration }
        var id: String
        var text: String
        var kind: Kind
        var scope: String          // "shared", "school", "work", "career"
        var source: String
        var confidence: Double
        var validUntil: Date?
        var createdAt: Date
        var updatedAt: Date
        var active: Bool
    }

    struct OpenLoop: Codable, Equatable, Identifiable {
        enum Kind: String, Codable { case owedByMe = "owed_by_me", waitingOnThem = "waiting_on_them", project, followUp = "follow_up" }
        enum Status: String, Codable { case open, snoozed, done, dismissed }
        var id: String
        var kind: Kind
        var title: String
        var person: String?
        var source: String
        var sourceRef: String?
        var dueAt: Date?
        var lastTouched: Date
        var status: Status
        var notes: String
        var createdAt: Date
    }

    struct SearchHit: Equatable {
        var docID: String
        var kind: String           // "daily_note", "document", "person", "claude_session", "memory", "open_loop", "mail"
        var title: String
        var snippet: String
        var ref: String
        var score: Double
        var updatedAt: Date
    }

    struct ActionRecord: Codable, Equatable, Identifiable {
        enum Status: String, Codable { case committed, undone, failed }
        var id: String
        var createdAt: Date
        var tool: String
        var tier: Int
        var summary: String
        var argsJSON: String
        var beforeJSON: String?
        var afterJSON: String?
        var inverseTool: String?
        var inverseArgsJSON: String?
        var status: Status
        var undoneAt: Date?
    }

    struct PendingApproval: Codable, Equatable, Identifiable {
        enum Status: String, Codable { case pending, approved, executed, declined, expired }
        var id: String
        var createdAt: Date
        var expiresAt: Date
        var tier: Int              // 2 = external send/side-effect, 3 = financial/payment
        var kind: String           // "mail_send", "whatsapp_send", "teams_send", "calendar_delete", "payment", "code_handoff"
        var title: String
        var summary: String
        var payloadJSON: String
        var payloadHash: String    // SHA-256 hex of canonical payloadJSON
        var amountCents: Int?      // Tier 3 financial amount in minor units
        var currency: String?
        var merchant: String?
        var status: Status
        var decidedAt: Date?
        var authMethod: String?    // "ui_button", "touch_id", "owner_reply"
        var receipt: String?
    }

    struct Job: Codable, Equatable, Identifiable {
        enum Status: String, Codable { case pending, running, waiting, done, failed }
        var id: String
        var kind: String
        var payloadJSON: String
        var status: Status
        var runAfter: Date
        var attempts: Int
        var maxAttempts: Int
        var lastError: String?
        var createdAt: Date
        var updatedAt: Date
    }

    struct CalibrationSample: Codable, Equatable {
        var id: String
        var day: String
        var kind: String
        var plannedMinutes: Int
        var actualMinutes: Int
        var weekday: Int           // 1=Sun…7=Sat
        var hour: Int              // 0…23
        var completed: Bool
        var source: String
        var recordedAt: Date
    }

    private let lock = NSLock()
    private var db: OpaquePointer?
    let path: String
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL? = nil) {
        let target = url ?? PlainPaths.file("plain.sqlite")
        self.path = target.path
        open()
    }

    deinit {
        if let db { sqlite3_close_v2(db) }
    }

    /// Opens the database if an earlier open failed. The path is fixed when the store is made
    /// (`shared` reads `PLAIN_DATA_DIR` once), so a later change to it isn't picked up here.
    private func ensureOpen() -> OpaquePointer? {
        if let db { return db }
        open()
        return db
    }

    private func open() {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            if let handle { sqlite3_close_v2(handle) }
            return
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        self.db = handle
        exec(handle, "PRAGMA journal_mode=WAL;")
        exec(handle, "PRAGMA synchronous=NORMAL;")
        exec(handle, "PRAGMA busy_timeout=5000;")
        exec(handle, "PRAGMA foreign_keys=ON;")
        migrate(handle)
    }

    private func exec(_ db: OpaquePointer, _ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func migrate(_ db: OpaquePointer) {
        exec(db, """
        CREATE TABLE IF NOT EXISTS memory_facts (
            id TEXT PRIMARY KEY,
            text TEXT NOT NULL,
            kind TEXT NOT NULL DEFAULT 'fact',
            scope TEXT NOT NULL DEFAULT 'shared',
            source TEXT NOT NULL DEFAULT '',
            confidence REAL NOT NULL DEFAULT 0.9,
            valid_until REAL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            active INTEGER NOT NULL DEFAULT 1
        );
        CREATE INDEX IF NOT EXISTS idx_memory_active ON memory_facts(active, scope);

        CREATE TABLE IF NOT EXISTS open_loops (
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            title TEXT NOT NULL,
            person TEXT,
            source TEXT NOT NULL DEFAULT '',
            source_ref TEXT,
            due_at REAL,
            last_touched REAL NOT NULL,
            status TEXT NOT NULL DEFAULT 'open',
            notes TEXT NOT NULL DEFAULT '',
            created_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_loops_status ON open_loops(status, due_at);

        CREATE TABLE IF NOT EXISTS search_docs (
            doc_id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            title TEXT NOT NULL,
            body TEXT NOT NULL,
            ref TEXT NOT NULL DEFAULT '',
            updated_at REAL NOT NULL
        );
        CREATE VIRTUAL TABLE IF NOT EXISTS search_fts USING fts5(
            doc_id UNINDEXED,
            kind UNINDEXED,
            title,
            body,
            tokenize='porter unicode61'
        );

        CREATE TABLE IF NOT EXISTS action_journal (
            id TEXT PRIMARY KEY,
            created_at REAL NOT NULL,
            tool TEXT NOT NULL,
            tier INTEGER NOT NULL,
            summary TEXT NOT NULL,
            args_json TEXT NOT NULL,
            before_json TEXT,
            after_json TEXT,
            inverse_tool TEXT,
            inverse_args_json TEXT,
            status TEXT NOT NULL DEFAULT 'committed',
            undone_at REAL
        );
        CREATE INDEX IF NOT EXISTS idx_action_created ON action_journal(created_at DESC);

        CREATE TABLE IF NOT EXISTS pending_approvals (
            id TEXT PRIMARY KEY,
            created_at REAL NOT NULL,
            expires_at REAL NOT NULL,
            tier INTEGER NOT NULL,
            kind TEXT NOT NULL,
            title TEXT NOT NULL,
            summary TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            payload_hash TEXT NOT NULL,
            amount_cents INTEGER,
            currency TEXT,
            merchant TEXT,
            status TEXT NOT NULL DEFAULT 'pending',
            decided_at REAL,
            auth_method TEXT,
            receipt TEXT
        );
        CREATE INDEX IF NOT EXISTS idx_approvals_status ON pending_approvals(status, created_at DESC);

        CREATE TABLE IF NOT EXISTS jobs (
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'pending',
            run_after REAL NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0,
            max_attempts INTEGER NOT NULL DEFAULT 3,
            last_error TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_jobs_due ON jobs(status, run_after);

        CREATE TABLE IF NOT EXISTS calibration_samples (
            id TEXT PRIMARY KEY,
            day TEXT NOT NULL,
            kind TEXT NOT NULL,
            planned_min INTEGER NOT NULL,
            actual_min INTEGER NOT NULL,
            weekday INTEGER NOT NULL,
            hour INTEGER NOT NULL,
            completed INTEGER NOT NULL,
            source TEXT NOT NULL DEFAULT '',
            recorded_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_cal_day ON calibration_samples(day DESC);
        """)
    }

    // MARK: - Helpers

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String?) {
        if let value { sqlite3_bind_text(stmt, idx, value, -1, SQLITE_TRANSIENT) }
        else { sqlite3_bind_null(stmt, idx) }
    }

    private func bindDouble(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Double?) {
        if let value { sqlite3_bind_double(stmt, idx, value) }
        else { sqlite3_bind_null(stmt, idx) }
    }

    private func bindInt(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Int?) {
        if let value { sqlite3_bind_int64(stmt, idx, Int64(value)) }
        else { sqlite3_bind_null(stmt, idx) }
    }

    private func colText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard let c = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: c)
    }

    private func colDouble(_ stmt: OpaquePointer?, _ idx: Int32) -> Double? {
        sqlite3_column_type(stmt, idx) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, idx)
    }

    private func colInt(_ stmt: OpaquePointer?, _ idx: Int32) -> Int? {
        sqlite3_column_type(stmt, idx) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, idx))
    }

    // MARK: - Memory Facts

    /// Saves a typed memory fact. Private topics are never persisted in memory.
    @discardableResult
    func upsertFact(id: String = UUID().uuidString, text: String, kind: MemoryFact.Kind = .fact,
                    scope: String = "shared", source: String = "", confidence: Double = 0.9,
                    validUntil: Date? = nil, now: Date = Date()) -> MemoryFact? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !PrivateTopics.matches(clean) else { return nil }
        let safeSource = PrivateTopics.matches(source) ? "" : source
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return nil }
        let ts = now.timeIntervalSince1970
        var stmt: OpaquePointer?
        let sql = """
        INSERT INTO memory_facts (id, text, kind, scope, source, confidence, valid_until, created_at, updated_at, active)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 1)
        ON CONFLICT(id) DO UPDATE SET
            text=excluded.text, kind=excluded.kind, scope=excluded.scope, source=excluded.source,
            confidence=excluded.confidence, valid_until=excluded.valid_until, updated_at=excluded.updated_at, active=1;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        bindText(stmt, 2, clean)
        bindText(stmt, 3, kind.rawValue)
        bindText(stmt, 4, scope)
        bindText(stmt, 5, safeSource)
        sqlite3_bind_double(stmt, 6, confidence)
        bindDouble(stmt, 7, validUntil?.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 8, ts)
        sqlite3_bind_double(stmt, 9, ts)
        guard sqlite3_step(stmt) == SQLITE_DONE else { return nil }
        indexDocLocked(db, docID: "mem:\(id)", kind: "memory", title: "\(kind.rawValue) (\(scope))", body: clean, ref: id, updatedAt: now)
        return MemoryFact(id: id, text: clean, kind: kind, scope: scope, source: safeSource, confidence: confidence, validUntil: validUntil, createdAt: now, updatedAt: now, active: true)
    }

    func activeFacts(scope: String? = nil, now: Date = Date()) -> [MemoryFact] {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return [] }
        let ts = now.timeIntervalSince1970
        let sql = scope == nil
            ? "SELECT id, text, kind, scope, source, confidence, valid_until, created_at, updated_at, active FROM memory_facts WHERE active = 1 AND (valid_until IS NULL OR valid_until > ?) ORDER BY updated_at DESC;"
            : "SELECT id, text, kind, scope, source, confidence, valid_until, created_at, updated_at, active FROM memory_facts WHERE active = 1 AND (scope = 'shared' OR scope = ?) AND (valid_until IS NULL OR valid_until > ?) ORDER BY updated_at DESC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        if let scope {
            bindText(stmt, 1, scope)
            sqlite3_bind_double(stmt, 2, ts)
        } else {
            sqlite3_bind_double(stmt, 1, ts)
        }
        var out: [MemoryFact] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = colText(stmt, 0), let text = colText(stmt, 1), !PrivateTopics.matches(text) else { continue }
            out.append(MemoryFact(
                id: id, text: text,
                kind: MemoryFact.Kind(rawValue: colText(stmt, 2) ?? "fact") ?? .fact,
                scope: colText(stmt, 3) ?? "shared",
                source: colText(stmt, 4) ?? "",
                confidence: colDouble(stmt, 5) ?? 0.9,
                validUntil: colDouble(stmt, 6).map { Date(timeIntervalSince1970: $0) },
                createdAt: Date(timeIntervalSince1970: colDouble(stmt, 7) ?? 0),
                updatedAt: Date(timeIntervalSince1970: colDouble(stmt, 8) ?? 0),
                active: (colInt(stmt, 9) ?? 1) == 1
            ))
        }
        return out
    }

    func retireFact(id: String) {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "UPDATE memory_facts SET active = 0 WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            bindText(stmt, 1, id)
            _ = sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
        deleteDocLocked(db, docID: "mem:\(id)")
    }

    // MARK: - Open Loops

    @discardableResult
    func upsertLoop(_ loop: OpenLoop) -> OpenLoop? {
        guard PrivateTopics.keep(loop.title, loop.notes, loop.person) else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return nil }
        var stmt: OpaquePointer?
        let sql = """
        INSERT INTO open_loops (id, kind, title, person, source, source_ref, due_at, last_touched, status, notes, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            kind=excluded.kind, title=excluded.title, person=excluded.person, source=excluded.source,
            source_ref=excluded.source_ref, due_at=excluded.due_at, last_touched=excluded.last_touched,
            status=excluded.status, notes=excluded.notes;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, loop.id)
        bindText(stmt, 2, loop.kind.rawValue)
        bindText(stmt, 3, loop.title)
        bindText(stmt, 4, loop.person)
        bindText(stmt, 5, loop.source)
        bindText(stmt, 6, loop.sourceRef)
        bindDouble(stmt, 7, loop.dueAt?.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 8, loop.lastTouched.timeIntervalSince1970)
        bindText(stmt, 9, loop.status.rawValue)
        bindText(stmt, 10, loop.notes)
        sqlite3_bind_double(stmt, 11, loop.createdAt.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else { return nil }
        if loop.status == .open {
            let body = [loop.title, loop.person, loop.notes].compactMap { $0 }.joined(separator: " — ")
            indexDocLocked(db, docID: "loop:\(loop.id)", kind: "open_loop", title: loop.title, body: body, ref: loop.id, updatedAt: loop.lastTouched)
        } else {
            deleteDocLocked(db, docID: "loop:\(loop.id)")
        }
        return loop
    }

    func listLoops(status: OpenLoop.Status? = .open, kind: OpenLoop.Kind? = nil, limit: Int = 50) -> [OpenLoop] {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return [] }
        var clauses: [String] = []
        if let status { clauses.append("status = '\(status.rawValue)'") }
        if let kind { clauses.append("kind = '\(kind.rawValue)'") }
        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let sql = "SELECT id, kind, title, person, source, source_ref, due_at, last_touched, status, notes, created_at FROM open_loops \(whereSQL) ORDER BY COALESCE(due_at, 9999999999) ASC, last_touched DESC LIMIT ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var out: [OpenLoop] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = colText(stmt, 0), let title = colText(stmt, 2) else { continue }
            let person = colText(stmt, 3)
            let notes = colText(stmt, 9) ?? ""
            guard PrivateTopics.keep(title, person, notes) else { continue }
            out.append(OpenLoop(
                id: id,
                kind: OpenLoop.Kind(rawValue: colText(stmt, 1) ?? "owed_by_me") ?? .owedByMe,
                title: title, person: person,
                source: colText(stmt, 4) ?? "",
                sourceRef: colText(stmt, 5),
                dueAt: colDouble(stmt, 6).map { Date(timeIntervalSince1970: $0) },
                lastTouched: Date(timeIntervalSince1970: colDouble(stmt, 7) ?? 0),
                status: OpenLoop.Status(rawValue: colText(stmt, 8) ?? "open") ?? .open,
                notes: notes,
                createdAt: Date(timeIntervalSince1970: colDouble(stmt, 10) ?? 0)
            ))
        }
        return out
    }

    func setLoopStatus(id: String, status: OpenLoop.Status, now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE open_loops SET status = ?, last_touched = ? WHERE id = ? OR id LIKE ?;", -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, status.rawValue)
        sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
        bindText(stmt, 3, id)
        bindText(stmt, 4, id + "%")
        let ok = sqlite3_step(stmt) == SQLITE_DONE && sqlite3_changes(db) > 0
        if ok && status != .open { deleteDocLocked(db, docID: "loop:\(id)") }
        return ok
    }

    // MARK: - Unified Hybrid Search (FTS5 BM25 + Local Character-Trigram Cosine Rerank)

    func indexDocument(docID: String, kind: String, title: String, body: String, ref: String = "", updatedAt: Date = Date()) {
        // Never index private topics into the general search DB.
        guard !PrivateTopics.matches(title), !PrivateTopics.matches(body) else { return }
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return }
        indexDocLocked(db, docID: docID, kind: kind, title: title, body: body, ref: ref, updatedAt: updatedAt)
    }

    private func indexDocLocked(_ db: OpaquePointer, docID: String, kind: String, title: String, body: String, ref: String, updatedAt: Date) {
        let trimmedBody = String(body.prefix(16_000))
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "INSERT INTO search_docs (doc_id, kind, title, body, ref, updated_at) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(doc_id) DO UPDATE SET kind=excluded.kind, title=excluded.title, body=excluded.body, ref=excluded.ref, updated_at=excluded.updated_at;", -1, &stmt, nil) == SQLITE_OK {
            bindText(stmt, 1, docID); bindText(stmt, 2, kind); bindText(stmt, 3, title); bindText(stmt, 4, trimmedBody); bindText(stmt, 5, ref)
            sqlite3_bind_double(stmt, 6, updatedAt.timeIntervalSince1970)
            _ = sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
        deleteFTSLocked(db, docID: docID)
        var fts: OpaquePointer?
        if sqlite3_prepare_v2(db, "INSERT INTO search_fts (doc_id, kind, title, body) VALUES (?, ?, ?, ?);", -1, &fts, nil) == SQLITE_OK {
            bindText(fts, 1, docID); bindText(fts, 2, kind); bindText(fts, 3, title); bindText(fts, 4, trimmedBody)
            _ = sqlite3_step(fts)
            sqlite3_finalize(fts)
        }
    }

    private func deleteDocLocked(_ db: OpaquePointer, docID: String) {
        var s: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM search_docs WHERE doc_id = ?;", -1, &s, nil) == SQLITE_OK {
            bindText(s, 1, docID); _ = sqlite3_step(s); sqlite3_finalize(s)
        }
        deleteFTSLocked(db, docID: docID)
    }

    private func deleteFTSLocked(_ db: OpaquePointer, docID: String) {
        var s: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM search_fts WHERE doc_id = ?;", -1, &s, nil) == SQLITE_OK {
            bindText(s, 1, docID); _ = sqlite3_step(s); sqlite3_finalize(s)
        }
    }

    /// Hybrid local search: FTS5 BM25 candidates + trigram/token similarity reranking across all indexed sources.
    func search(_ query: String, kinds: [String]? = nil, limit: Int = 12) -> [SearchHit] {
        let tokens = Self.tokens(query)
        guard !tokens.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return [] }

        // FTS5 query: prefix OR match for high recall, then rerank with exact + BM25 + trigram cosine.
        let ftsQuery = tokens.map { "\($0)*" }.joined(separator: " OR ")
        var sql = """
        SELECT d.doc_id, d.kind, d.title, d.body, d.ref, d.updated_at, bm25(search_fts) AS rank
        FROM search_fts f
        JOIN search_docs d ON d.doc_id = f.doc_id
        WHERE search_fts MATCH ?
        """
        if let kinds, !kinds.isEmpty {
            let list = kinds.map { "'\($0.replacingOccurrences(of: "'", with: ""))'" }.joined(separator: ",")
            sql += " AND d.kind IN (\(list))"
        }
        sql += " ORDER BY rank ASC LIMIT ?;"

        var stmt: OpaquePointer?
        var candidates: [SearchHit] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, ftsQuery)
            sqlite3_bind_int(stmt, 2, Int32(max(limit * 4, 40)))
            let qVec = Self.trigrams(query)
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = colText(stmt, 0), let kind = colText(stmt, 1), let title = colText(stmt, 2), let body = colText(stmt, 3) else { continue }
                guard PrivateTopics.keep(title, body) else { continue }
                let ref = colText(stmt, 4) ?? ""
                let updated = Date(timeIntervalSince1970: colDouble(stmt, 5) ?? 0)
                let bm25 = -(colDouble(stmt, 6) ?? 0) // bm25() in SQLite is negative; negate so higher is better
                let hay = (title + " " + body).lowercased()
                let coverage = Double(tokens.filter { hay.contains($0) }.count) / Double(tokens.count)
                let cos = Self.cosine(qVec, Self.trigrams(title + " " + String(body.prefix(600))))
                let score = bm25 * 0.45 + coverage * 3.0 + cos * 2.5
                candidates.append(SearchHit(docID: id, kind: kind, title: title, snippet: Self.excerpt(body, tokens: tokens), ref: ref, score: score, updatedAt: updated))
            }
        }
        return Array(candidates.sorted { $0.score > $1.score }.prefix(limit))
    }

    static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 2 }
    }

    static func trigrams(_ text: String) -> [String: Double] {
        let s = "  " + text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " } + "  "
        let chars = Array(s)
        guard chars.count >= 3 else { return [:] }
        var counts: [String: Double] = [:]
        for i in 0...(chars.count - 3) {
            let g = String(chars[i..<(i + 3)])
            counts[g, default: 0] += 1
        }
        return counts
    }

    static func cosine(_ a: [String: Double], _ b: [String: Double]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for (k, v) in a { na += v * v; if let bv = b[k] { dot += v * bv } }
        for v in b.values { nb += v * v }
        let denom = sqrt(na) * sqrt(nb)
        return denom > 0 ? dot / denom : 0
    }

    static func excerpt(_ body: String, tokens: [String], radius: Int = 220) -> String {
        let low = body.lowercased()
        if let hit = tokens.compactMap({ low.range(of: $0)?.lowerBound }).min() {
            let idx = low.distance(from: low.startIndex, to: hit)
            let s = body.index(body.startIndex, offsetBy: max(0, idx - 60), limitedBy: body.endIndex) ?? body.startIndex
            let e = body.index(s, offsetBy: min(radius, body.distance(from: s, to: body.endIndex)), limitedBy: body.endIndex) ?? body.endIndex
            return body[s..<e].replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        }
        return String(body.prefix(radius)).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Incrementally syncs DailyNotes, Documents, People, and WrenMemory into the unified search index.
    func syncLocalStores(memoryLines: [String] = []) {
        // Daily notes
        let fm = FileManager.default
        let notesDir = DailyNotes.folder
        for name in ((try? fm.contentsOfDirectory(atPath: notesDir.path)) ?? []) where name.hasSuffix(".md") {
            let url = notesDir.appendingPathComponent(name)
            let day = String(name.dropLast(3))
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let mod = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? Date()
                indexDocument(docID: "note:\(day)", kind: "daily_note", title: "Daily note \(day)", body: text, ref: url.path, updatedAt: mod)
            }
        }
        // Documents index
        for entry in Documents.load().values {
            let name = (entry.path as NSString).lastPathComponent
            indexDocument(docID: "doc:\(entry.path)", kind: "document", title: name, body: "\(entry.path)\n\(entry.summary)", ref: entry.path, updatedAt: entry.modified)
        }
        // People
        for person in People.load() {
            let body = People.line(person) + (person.notes.isEmpty ? "" : "\n" + person.notes.joined(separator: "; "))
            indexDocument(docID: "person:\(person.id)", kind: "person", title: person.name, body: body, ref: person.id, updatedAt: person.lastTalked ?? Date())
        }
        // Memory lines: indexed by position, so clear the old ones first or lines memory no longer
        // has (it shrank, or a line now names a private topic) stay searchable.
        do {
            lock.lock(); defer { lock.unlock() }
            if let db = ensureOpen() {
                exec(db, "DELETE FROM search_docs WHERE doc_id LIKE 'wrenmem:%'; DELETE FROM search_fts WHERE doc_id LIKE 'wrenmem:%';")
            }
        }
        for (i, line) in memoryLines.enumerated() {
            indexDocument(docID: "wrenmem:\(i)", kind: "memory", title: "Memory", body: line, ref: "wren-memory.md", updatedAt: Date())
        }
    }

    // MARK: - Universal Action & Undo Journal

    @discardableResult
    func recordAction(id: String = "act-" + UUID().uuidString.prefix(10).lowercased(),
                      tool: String, tier: Int, summary: String, argsJSON: String,
                      beforeJSON: String? = nil, afterJSON: String? = nil,
                      inverseTool: String? = nil, inverseArgsJSON: String? = nil,
                      status: ActionRecord.Status = .committed, now: Date = Date()) -> ActionRecord {
        lock.lock(); defer { lock.unlock() }
        let rec = ActionRecord(id: id, createdAt: now, tool: tool, tier: tier, summary: summary, argsJSON: argsJSON,
                               beforeJSON: beforeJSON, afterJSON: afterJSON, inverseTool: inverseTool,
                               inverseArgsJSON: inverseArgsJSON, status: status, undoneAt: nil)
        guard let db = ensureOpen() else { return rec }
        var stmt: OpaquePointer?
        let sql = """
        INSERT INTO action_journal (id, created_at, tool, tier, summary, args_json, before_json, after_json, inverse_tool, inverse_args_json, status, undone_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL);
        """
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, rec.id)
            sqlite3_bind_double(stmt, 2, rec.createdAt.timeIntervalSince1970)
            bindText(stmt, 3, rec.tool)
            sqlite3_bind_int(stmt, 4, Int32(rec.tier))
            bindText(stmt, 5, rec.summary)
            bindText(stmt, 6, rec.argsJSON)
            bindText(stmt, 7, rec.beforeJSON)
            bindText(stmt, 8, rec.afterJSON)
            bindText(stmt, 9, rec.inverseTool)
            bindText(stmt, 10, rec.inverseArgsJSON)
            bindText(stmt, 11, rec.status.rawValue)
            _ = sqlite3_step(stmt)
        }
        return rec
    }

    func action(id: String) -> ActionRecord? {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, created_at, tool, tier, summary, args_json, before_json, after_json, inverse_tool, inverse_args_json, status, undone_at FROM action_journal WHERE id = ? OR id LIKE ? ORDER BY created_at DESC LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id); bindText(stmt, 2, id + "%")
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readAction(stmt)
    }

    func recentActions(limit: Int = 25, undoableOnly: Bool = false) -> [ActionRecord] {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return [] }
        let filter = undoableOnly ? "WHERE status = 'committed' AND inverse_tool IS NOT NULL" : ""
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, created_at, tool, tier, summary, args_json, before_json, after_json, inverse_tool, inverse_args_json, status, undone_at FROM action_journal \(filter) ORDER BY created_at DESC LIMIT ?;", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var out: [ActionRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let r = readAction(stmt) { out.append(r) }
        }
        return out
    }

    func markActionUndone(id: String, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "UPDATE action_journal SET status = 'undone', undone_at = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970)
            bindText(stmt, 2, id)
            _ = sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    private func readAction(_ stmt: OpaquePointer?) -> ActionRecord? {
        guard let id = colText(stmt, 0), let tool = colText(stmt, 2), let summary = colText(stmt, 4) else { return nil }
        return ActionRecord(
            id: id,
            createdAt: Date(timeIntervalSince1970: colDouble(stmt, 1) ?? 0),
            tool: tool,
            tier: colInt(stmt, 3) ?? 1,
            summary: summary,
            argsJSON: colText(stmt, 5) ?? "{}",
            beforeJSON: colText(stmt, 6),
            afterJSON: colText(stmt, 7),
            inverseTool: colText(stmt, 8),
            inverseArgsJSON: colText(stmt, 9),
            status: ActionRecord.Status(rawValue: colText(stmt, 10) ?? "committed") ?? .committed,
            undoneAt: colDouble(stmt, 11).map { Date(timeIntervalSince1970: $0) }
        )
    }

    // MARK: - Cryptographically Bound Pending Approvals (Tier 2 & Tier 3)

    func saveApproval(_ a: PendingApproval) {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return }
        var stmt: OpaquePointer?
        let sql = """
        INSERT INTO pending_approvals (id, created_at, expires_at, tier, kind, title, summary, payload_json, payload_hash, amount_cents, currency, merchant, status, decided_at, auth_method, receipt)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            status=excluded.status, decided_at=excluded.decided_at, auth_method=excluded.auth_method, receipt=excluded.receipt;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, a.id)
        sqlite3_bind_double(stmt, 2, a.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 3, a.expiresAt.timeIntervalSince1970)
        sqlite3_bind_int(stmt, 4, Int32(a.tier))
        bindText(stmt, 5, a.kind)
        bindText(stmt, 6, a.title)
        bindText(stmt, 7, a.summary)
        bindText(stmt, 8, a.payloadJSON)
        bindText(stmt, 9, a.payloadHash)
        bindInt(stmt, 10, a.amountCents)
        bindText(stmt, 11, a.currency)
        bindText(stmt, 12, a.merchant)
        bindText(stmt, 13, a.status.rawValue)
        bindDouble(stmt, 14, a.decidedAt?.timeIntervalSince1970)
        bindText(stmt, 15, a.authMethod)
        bindText(stmt, 16, a.receipt)
        _ = sqlite3_step(stmt)
    }

    func approval(id: String) -> PendingApproval? {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, created_at, expires_at, tier, kind, title, summary, payload_json, payload_hash, amount_cents, currency, merchant, status, decided_at, auth_method, receipt FROM pending_approvals WHERE id = ? OR id LIKE ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id); bindText(stmt, 2, id + "%")
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readApproval(stmt)
    }

    func listApprovals(status: PendingApproval.Status? = .pending, limit: Int = 50) -> [PendingApproval] {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return [] }
        let whereSQL = status.map { "WHERE status = '\($0.rawValue)'" } ?? ""
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, created_at, expires_at, tier, kind, title, summary, payload_json, payload_hash, amount_cents, currency, merchant, status, decided_at, auth_method, receipt FROM pending_approvals \(whereSQL) ORDER BY created_at DESC LIMIT ?;", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var out: [PendingApproval] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let a = readApproval(stmt) { out.append(a) }
        }
        return out
    }

    /// Total executed Tier-3 payment spend in minor units since `since` for `currency`.
    func spentCents(since: Date, currency: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return 0 }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(SUM(amount_cents), 0) FROM pending_approvals WHERE tier = 3 AND status = 'executed' AND currency = ? AND decided_at >= ?;", -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, currency.uppercased())
        sqlite3_bind_double(stmt, 2, since.timeIntervalSince1970)
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    private func readApproval(_ stmt: OpaquePointer?) -> PendingApproval? {
        guard let id = colText(stmt, 0), let kind = colText(stmt, 4), let title = colText(stmt, 5) else { return nil }
        return PendingApproval(
            id: id,
            createdAt: Date(timeIntervalSince1970: colDouble(stmt, 1) ?? 0),
            expiresAt: Date(timeIntervalSince1970: colDouble(stmt, 2) ?? 0),
            tier: colInt(stmt, 3) ?? 2,
            kind: kind, title: title,
            summary: colText(stmt, 6) ?? "",
            payloadJSON: colText(stmt, 7) ?? "{}",
            payloadHash: colText(stmt, 8) ?? "",
            amountCents: colInt(stmt, 9),
            currency: colText(stmt, 10),
            merchant: colText(stmt, 11),
            status: PendingApproval.Status(rawValue: colText(stmt, 12) ?? "pending") ?? .pending,
            decidedAt: colDouble(stmt, 13).map { Date(timeIntervalSince1970: $0) },
            authMethod: colText(stmt, 14),
            receipt: colText(stmt, 15)
        )
    }

    // MARK: - Durable Job Queue

    @discardableResult
    func enqueueJob(id: String = "job-" + UUID().uuidString.prefix(10).lowercased(),
                    kind: String, payloadJSON: String = "{}", runAfter: Date = Date(),
                    maxAttempts: Int = 3, now: Date = Date()) -> Job {
        let j = Job(id: id, kind: kind, payloadJSON: payloadJSON, status: .pending, runAfter: runAfter,
                    attempts: 0, maxAttempts: maxAttempts, lastError: nil, createdAt: now, updatedAt: now)
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return j }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO jobs (id, kind, payload_json, status, run_after, attempts, max_attempts, last_error, created_at, updated_at) VALUES (?, ?, ?, 'pending', ?, 0, ?, NULL, ?, ?);", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, j.id); bindText(stmt, 2, j.kind); bindText(stmt, 3, j.payloadJSON)
            sqlite3_bind_double(stmt, 4, j.runAfter.timeIntervalSince1970)
            sqlite3_bind_int(stmt, 5, Int32(j.maxAttempts))
            sqlite3_bind_double(stmt, 6, now.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 7, now.timeIntervalSince1970)
            _ = sqlite3_step(stmt)
        }
        return j
    }

    func claimDueJobs(now: Date = Date(), limit: Int = 5) -> [Job] {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return [] }
        let ts = now.timeIntervalSince1970
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, kind, payload_json, status, run_after, attempts, max_attempts, last_error, created_at, updated_at FROM jobs WHERE status = 'pending' AND run_after <= ? ORDER BY run_after ASC LIMIT ?;", -1, &stmt, nil) == SQLITE_OK else { return [] }
        var claimed: [Job] = []
        sqlite3_bind_double(stmt, 1, ts)
        sqlite3_bind_int(stmt, 2, Int32(limit))
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = colText(stmt, 0), let kind = colText(stmt, 1) else { continue }
            claimed.append(Job(
                id: id, kind: kind, payloadJSON: colText(stmt, 2) ?? "{}", status: .running,
                runAfter: Date(timeIntervalSince1970: colDouble(stmt, 4) ?? ts),
                attempts: (colInt(stmt, 5) ?? 0) + 1, maxAttempts: colInt(stmt, 6) ?? 3,
                lastError: colText(stmt, 7),
                createdAt: Date(timeIntervalSince1970: colDouble(stmt, 8) ?? ts),
                updatedAt: now
            ))
        }
        sqlite3_finalize(stmt)
        for j in claimed {
            var upd: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE jobs SET status = 'running', attempts = ?, updated_at = ? WHERE id = ?;", -1, &upd, nil) == SQLITE_OK {
                sqlite3_bind_int(upd, 1, Int32(j.attempts))
                sqlite3_bind_double(upd, 2, ts)
                bindText(upd, 3, j.id)
                _ = sqlite3_step(upd)
                sqlite3_finalize(upd)
            }
        }
        return claimed
    }

    func finishJob(id: String, ok: Bool, error: String? = nil, retryDelay: TimeInterval = 60, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return }
        let ts = now.timeIntervalSince1970
        var stmt: OpaquePointer?
        if ok {
            if sqlite3_prepare_v2(db, "UPDATE jobs SET status = 'done', last_error = NULL, updated_at = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_double(stmt, 1, ts); bindText(stmt, 2, id); _ = sqlite3_step(stmt); sqlite3_finalize(stmt)
            }
        } else {
            // Requeue with exponential backoff if attempts < max_attempts.
            let sql = """
            UPDATE jobs SET
                status = CASE WHEN attempts < max_attempts THEN 'pending' ELSE 'failed' END,
                run_after = CASE WHEN attempts < max_attempts THEN ? + (? * attempts) ELSE run_after END,
                last_error = ?,
                updated_at = ?
            WHERE id = ?;
            """
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_double(stmt, 1, ts)
                sqlite3_bind_double(stmt, 2, retryDelay)
                bindText(stmt, 3, error)
                sqlite3_bind_double(stmt, 4, ts)
                bindText(stmt, 5, id)
                _ = sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    // MARK: - Calibration Samples

    func recordCalibration(_ s: CalibrationSample) {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return }
        var stmt: OpaquePointer?
        let sql = "INSERT OR REPLACE INTO calibration_samples (id, day, kind, planned_min, actual_min, weekday, hour, completed, source, recorded_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, s.id); bindText(stmt, 2, s.day); bindText(stmt, 3, s.kind)
        sqlite3_bind_int(stmt, 4, Int32(s.plannedMinutes))
        sqlite3_bind_int(stmt, 5, Int32(s.actualMinutes))
        sqlite3_bind_int(stmt, 6, Int32(s.weekday))
        sqlite3_bind_int(stmt, 7, Int32(s.hour))
        sqlite3_bind_int(stmt, 8, s.completed ? 1 : 0)
        bindText(stmt, 9, s.source)
        sqlite3_bind_double(stmt, 10, s.recordedAt.timeIntervalSince1970)
        _ = sqlite3_step(stmt)
    }

    func calibrationSamples(days: Int = 30, now: Date = Date()) -> [CalibrationSample] {
        lock.lock(); defer { lock.unlock() }
        guard let db = ensureOpen() else { return [] }
        let since = now.addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, day, kind, planned_min, actual_min, weekday, hour, completed, source, recorded_at FROM calibration_samples WHERE recorded_at >= ? ORDER BY recorded_at DESC;", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, since)
        var out: [CalibrationSample] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = colText(stmt, 0), let day = colText(stmt, 1), let kind = colText(stmt, 2) else { continue }
            out.append(CalibrationSample(
                id: id, day: day, kind: kind,
                plannedMinutes: colInt(stmt, 3) ?? 0,
                actualMinutes: colInt(stmt, 4) ?? 0,
                weekday: colInt(stmt, 5) ?? 2,
                hour: colInt(stmt, 6) ?? 9,
                completed: (colInt(stmt, 7) ?? 0) == 1,
                source: colText(stmt, 8) ?? "",
                recordedAt: Date(timeIntervalSince1970: colDouble(stmt, 9) ?? 0)
            ))
        }
        return out
    }
}
