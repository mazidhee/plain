import Foundation

extension SelfTest {
    /// Change events for Nod (debounce, dedupe, the watcher's baseline), the heartbeat, and the
    /// idempotency ledger for the app's calls. All on scratch folders with a hand-driven clock.
    static func eventChecks() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("plain-events-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        func files(_ dir: URL) -> [EngineEvent] {
            ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted().compactMap {
                (try? Data(contentsOf: dir.appendingPathComponent($0))).flatMap { try? JSONDecoder().decode(EngineEvent.self, from: $0) }
            }
        }

        // Debounce and dedupe.
        let dir = root.appendingPathComponent("events")
        let w = EventWriter(folder: dir, debounce: 3, remember: 600, now: { clock })
        check(w.note(source: "mail", kind: "new", key: "mail:new:10", summary: "1 new email"), "events: a new key is noted")
        check(!w.note(source: "mail", kind: "new", key: "mail:new:10", summary: "1 new email"), "events: the same key is not noted twice")
        clock += 1
        w.note(source: "mail", kind: "new", key: "mail:new:12", summary: "2 new emails")
        w.note(source: "whatsapp", kind: "new", key: "whatsapp:new:7", summary: "1 new WhatsApp message")
        check(w.flush().isEmpty && files(dir).isEmpty, "events: nothing is written before it settles")
        clock += 2
        let first = w.flush()
        let written = files(dir)
        check(first.count == 1 && written.count == 1 && written[0].source == "mail" && written[0].count == 2 && written[0].key == "mail:new:12" && written[0].summary == "2 new emails",
              "events: changes within the window become one event", "\(written)")
        clock += 1
        w.flush()
        check(files(dir).map(\.source).sorted() == ["mail", "whatsapp"], "events: each source settles on its own clock")
        clock += 60
        check(!w.note(source: "mail", kind: "new", key: "mail:new:12", summary: "x"), "events: a key stays remembered for ten minutes")
        clock += 600
        check(w.note(source: "mail", kind: "new", key: "mail:new:12", summary: "x"), "events: and is forgotten after")
        let json = (try? fm.contentsOfDirectory(atPath: dir.path))?.first.flatMap { try? String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) } ?? ""
        check(json.contains("\"source\"") && json.contains("\"key\"") && json.contains("\"at\"") && json.contains("\"summary\""), "events: a file has source, key, at and summary", json)

        // The watcher: a baseline first, then only a new token is a change.
        let wdir = root.appendingPathComponent("watch")
        let db = root.appendingPathComponent("fake.sqlite")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        var newest = "100"
        try? "a".write(to: db, atomically: true, encoding: .utf8)
        let ww = EventWriter(folder: wdir, debounce: 0, now: { clock })
        let watcher = ChangeWatcher(writer: ww, probes: [
            .init(source: "mail", kind: "new", files: { [db.path] }, token: { newest },
                  summary: { ChangeWatcher.counted($0, $1, one: "1 new email", many: "new emails", fallback: "New email") }),
        ])
        watcher.tick()
        check(files(wdir).isEmpty, "watcher: the first look is a baseline")
        try? "ab".write(to: db, atomically: true, encoding: .utf8)
        watcher.tick()
        check(files(wdir).isEmpty, "watcher: a file change without a new token (a message read) is no event")
        newest = "103"
        try? "abc".write(to: db, atomically: true, encoding: .utf8)
        watcher.tick()
        check(files(wdir).map(\.summary) == ["3 new emails"], "watcher: a new token is an event", "\(files(wdir))")
        newest = "104"
        watcher.tick()
        check(files(wdir).count == 1, "watcher: no token is read while the file hasn't moved")
        check(ChangeWatcher.signature([root.appendingPathComponent("missing").path]).isEmpty, "watcher: a missing file has no signature")

        // Heartbeat.
        let beat = root.appendingPathComponent("heartbeat.json")
        EngineEvents.beat(now: clock, url: beat)
        let hb = (try? Data(contentsOf: beat)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check((hb?["pid"] as? Int) == Int(getpid()) && (hb?["at"] as? Int) == Int(clock.timeIntervalSince1970 * 1000) && (hb?["idempotency"] as? Bool) == true,
              "heartbeat: pid, time and what the engine supports", "\(hb ?? [:])")

        // Idempotency: a retried send never sends twice.
        let ledgerURL = root.appendingPathComponent("completed.json")
        let l = RequestLedger(url: ledgerURL, now: { clock })
        check(l.admit(id: "r1", key: nil, tool: "whatsapp_send") == .run && l.finish(id: "r1", text: "Sent.", error: false).isEmpty, "ledger: calls without a key always run")
        check(l.admit(id: "a1", key: "k1", tool: "whatsapp_send") == .run, "ledger: a new key runs")
        check(l.admit(id: "a2", key: "k1", tool: "whatsapp_send") == .wait, "ledger: a retry while it runs waits for it")
        check(l.finish(id: "a1", text: "Sent to Ada.", error: false) == ["a2"], "ledger: the waiting retry gets the same answer")
        check(l.admit(id: "a3", key: "k1", tool: "whatsapp_send") == .replay(text: "Sent to Ada.", error: false), "ledger: a retry after it finished gets the first answer back")
        check(l.admit(id: "b1", key: "k2", tool: "mail_send") == .run && l.finish(id: "b1", text: "Mail isn't open.", error: true).isEmpty, "ledger: a failure")
        check(l.admit(id: "b2", key: "k2", tool: "mail_send") == .run, "ledger: a failed call can be tried again")
        // The engine restarts: what finished is remembered; what was running may have happened.
        let restarted = RequestLedger(url: ledgerURL, now: { clock })
        check(restarted.admit(id: "c1", key: "k1", tool: "whatsapp_send") == .replay(text: "Sent to Ada.", error: false), "ledger: finished calls survive a restart")
        check(restarted.admit(id: "c2", key: "k2", tool: "mail_send") == .replay(text: RequestLedger.interrupted, error: true), "ledger: a call cut off by a restart isn't run again")
        clock += 24 * 3600 + 1
        check(restarted.admit(id: "c3", key: "k1", tool: "whatsapp_send") == .run, "ledger: keys are kept for 24 hours")
        let perms = (try? fm.attributesOfItem(atPath: ledgerURL.path))?[.posixPermissions] as? NSNumber
        check(perms?.intValue == 0o600, "ledger: owner-only file", "\(perms ?? 0)")
    }
}
