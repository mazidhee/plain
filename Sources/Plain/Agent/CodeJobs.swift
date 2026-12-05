import Foundation

/// Work handed to Claude Code: continue one of the user's sessions with an instruction (a fork of it when
/// it's open in a terminal right now, so the two never write over each other), or start a new session in a
/// folder. Runs in the background on the user's own Claude login and Claude Code settings (their permission
/// rules apply; edits are accepted, anything else their settings don't allow is refused, never asked).
/// Each job's output and result live in jobs/<id>/ next to Plain's data.
enum CodeJobs {
    struct Failure: Error { var why: String }
    struct Job: Codable {
        var id: String
        var title: String
        var folder: String
        var resumed: String?
        var forked: Bool
        var instruction: String
        var started: Date
        var finished: Date?
        var ok: Bool?
        var result: String?
        var sessionID: String?
        var pid: Int32?
    }

    static var dir: URL {
        let d = PlainPaths.directory.appendingPathComponent("code-jobs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func load(_ id: String) -> Job? {
        JSONFiles.load(Job.self, from: dir.appendingPathComponent("\(id)/job.json"))
    }

    static func save(_ j: Job) {
        let d = dir.appendingPathComponent(j.id, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        JSONFiles.save(j, to: d.appendingPathComponent("job.json"))
    }

    static func all() -> [Job] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return ids.compactMap(load).sorted { $0.started > $1.started }
    }

    /// The session best matching `query` (id, title or project), newest first, from the last 30 days.
    static func session(_ query: String) -> ClaudeSessions.Session? {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        let list = ClaudeSessions.recent(since: Date().addingTimeInterval(-30 * 86400), limit: 200)
        return list.first { $0.id.lowercased() == q }
            ?? list.first { $0.title.lowercased().contains(q) }
            ?? list.first { $0.project.lowercased().contains(q) || $0.folder.lowercased().hasSuffix("/" + q) }
    }

    /// Starts the job and returns at once; the result arrives in the job file and a notification.
    static func start(title: String, folder: String, instruction: String, resume: ClaudeSessions.Session?, notify: @escaping (Job) -> Void) -> Result<Job, Failure> {
        guard let bin = ClaudeCLI.claudeBinary else { return .failure(Failure(why: "Claude Code isn't installed.")) }
        let expanded = (folder as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) {
            do { try FileManager.default.createDirectory(atPath: expanded, withIntermediateDirectories: true) }
            catch { return .failure(Failure(why: "Couldn't make the folder \(expanded): \(error.localizedDescription)")) }
        } else if !isDir.boolValue { return .failure(Failure(why: "\(expanded) isn't a folder.")) }
        let forked = resume?.isWorking() ?? false
        var job = Job(id: String(UUID().uuidString.prefix(8)).lowercased(), title: title, folder: expanded, resumed: resume?.id,
                      forked: forked, instruction: instruction, started: Date())
        var args = ["-p", instruction, "--output-format", "json", "--permission-mode", "acceptEdits"]
        if let r = resume {
            args += ["--resume", r.id]
            if forked { args.append("--fork-session") }
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: expanded)
        p.environment = ClaudeCLI.childEnvironment()
        let out = Pipe()
        let log = dir.appendingPathComponent("\(job.id)/stderr.log")
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        p.standardOutput = out
        p.standardError = try? FileHandle(forWritingTo: log)
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(Failure(why: "Claude Code didn't start: \(error.localizedDescription)")) }
        job.pid = p.processIdentifier
        save(job)
        let id = job.id
        Thread.detachNewThread {
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard var j = load(id) else { return }
            j.finished = Date()
            if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                ClaudeCLI.recordUsage(o, model: "default", purpose: "code", started: j.started)
                j.ok = !((o["is_error"] as? Bool) ?? false) && p.terminationStatus == 0
                j.result = (o["result"] as? String) ?? ""
                j.sessionID = o["session_id"] as? String
            } else {
                j.ok = false
                let err = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
                j.result = String((String(decoding: data, as: UTF8.self) + "\n" + err).suffix(2000)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            save(j)
            DispatchQueue.main.async { notify(j) }
        }
        return .success(job)
    }

    static func describe(_ j: Job) -> String {
        let state = j.finished == nil ? "running since \(Day.hhmm(j.started))" : (j.ok == true ? "done at \(Day.hhmm(j.finished!))" : "stopped with a problem at \(Day.hhmm(j.finished!))")
        var s = "[\(j.id)] \(j.title) — \(j.folder), \(state)"
        if j.resumed != nil { s += j.forked ? " (a copy of the open session)" : " (continued the session)" }
        if let sid = j.sessionID { s += "\n  Continue it in the terminal: cd \"\(j.folder)\" && claude --resume \(sid)" }
        if let r = j.result, !r.isEmpty { s += "\n  Result: \(r.count > 1500 ? String(r.prefix(1500)) + "…" : r)" }
        return s
    }
}
