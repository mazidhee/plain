import Foundation

/// The owner's Claude Code sessions, which live in Ghostty tabs (one per repo). Plain can list them and hand
/// one an instruction, the way the owner would type it. Typing goes only into a tab that is really at an
/// idle Claude Code prompt: its title shows Claude Code's idle mark (✳) AND the terminal's foreground process
/// is `claude`. A session that's working gets the message queued and typed when it goes idle. With no
/// Claude Code in that folder, a new tab opens there running `claude` with the instruction. Nothing is ever
/// typed into a plain shell.
enum CodeSessions {
    struct Session: Codable, Equatable {
        var id: String
        var tty: String
        var repo: String
        var title: String
        /// idle, working, or shell (not a Claude Code prompt).
        var state: String
    }
    struct Queued: Codable, Equatable { var repo: String; var text: String; var tty: String; var at: Date }

    // MARK: Pure parts (self-tested)

    /// What a Ghostty tab title says about Claude Code: "✳ Fix the …" is idle; a spinner mark is working.
    static func titleState(_ title: String) -> String? {
        guard let first = title.trimmingCharacters(in: .whitespaces).first else { return nil }
        if first == "✳" { return "idle" }
        if "◐◓◑◒⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏·✢✶✻✽".contains(first) { return "working" }
        return nil
    }
    /// Whether `ps -t <tty> -o stat=,comm=` shows claude as the foreground process.
    static func claudeInForeground(_ ps: String) -> Bool {
        ps.split(separator: "\n").contains { line in
            let parts = line.split(separator: " ", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0].contains("+") else { return false }
            return (parts[1] as NSString).lastPathComponent == "claude"
        }
    }
    static func session(id: String, tty: String, repo: String, title: String, ps: String) -> Session {
        let mark = titleState(title)
        let state = claudeInForeground(ps) ? (mark ?? "working") : "shell"
        let name = title.trimmingCharacters(in: .whitespaces).drop { titleState(String($0)) != nil }.trimmingCharacters(in: .whitespaces)
        return Session(id: id, tty: tty, repo: repo, title: name, state: state)
    }
    static func norm(_ path: String) -> String {
        ((path as NSString).expandingTildeInPath as NSString).standardizingPath
    }
    /// Where to send: an idle Claude Code in that folder, else a working one (queue), else none (open a tab).
    static func target(_ repo: String, in sessions: [Session]) -> Session? {
        let here = sessions.filter { norm($0.repo) == norm(repo) && $0.state != "shell" }
        return here.first { $0.state == "idle" } ?? here.first
    }
    /// A shell-safe single-quoted word.
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'" }

    // MARK: Ghostty

    static let sep = "\u{1F}"
    static func list() -> [Session] {
        let r = ArdiaBrowser.script("""
        tell application "Ghostty"
            set out to ""
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in terminals of t
                        set out to out & (id of s) & "\(sep)" & (tty of s) & "\(sep)" & (working directory of s) & "\(sep)" & (name of s) & linefeed
                    end repeat
                end repeat
            end repeat
            return out
        end tell
        """, timeout: 10)
        guard r.ok else { return [] }
        return r.out.split(separator: "\n").compactMap { line in
            let f = line.components(separatedBy: sep); guard f.count >= 4 else { return nil }
            return session(id: f[0], tty: f[1], repo: f[2], title: f[3], ps: ps(f[1]))
        }
    }
    static func ps(_ tty: String) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-t", (tty as NSString).lastPathComponent, "-o", "stat=,comm="]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
    private static func type(_ text: String, into s: Session) -> Bool {
        let esc = ArdiaBrowser.esc
        return ArdiaBrowser.script("""
        tell application "Ghostty"
            set t to first terminal whose id is "\(esc(s.id))"
            input text "\(esc(text))" to t
            send key "enter" to t
        end tell
        """, timeout: 10).ok
    }

    enum Outcome: Equatable { case sent(String), queued(String), opened(String), failed(String) }

    /// Hands a Claude Code session in `repo` an instruction.
    static func send(repo: String, text: String, name: String? = nil) -> Outcome {
        let repo = norm(repo)
        guard FileManager.default.fileExists(atPath: repo) else { return .failed("There's no folder at \(repo).") }
        let all = list()
        if let s = target(repo, in: all) {
            // Check again right before typing: the tab must still be at Claude Code's idle prompt.
            if s.state == "idle", claudeInForeground(ps(s.tty)), type(text, into: s) { return .sent(s.tty) }
            enqueue(Queued(repo: repo, text: text, tty: s.tty, at: Date()))
            return .queued(s.tty)
        }
        return open(repo: repo, text: text, name: name)
    }
    static func open(repo: String, text: String, name: String?) -> Outcome {
        let esc = ArdiaBrowser.esc
        // The instruction goes in a file and the typed line only reads it: a terminal cuts a typed line
        // off at 1,024 characters (MAX_CANON), which left long briefs as an unfinished quote at the prompt.
        let dir = PlainPaths.file("handoffs")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let brief = dir.appendingPathComponent("brief-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6)).md")
        let line: String
        if (try? text.write(to: brief, atomically: true, encoding: .utf8)) != nil {
            line = "claude" + (name.map { " -n " + quote($0) } ?? "") + " \"$(cat " + quote(brief.path) + ")\""
        } else {
            line = "claude" + (name.map { " -n " + quote($0) } ?? "") + " " + quote(text)
        }
        let r = ArdiaBrowser.script("""
        tell application "Ghostty"
            set cfg to new surface configuration
            set initial working directory of cfg to "\(esc(repo))"
            set initial input of cfg to "\(esc(line))" & linefeed
            if (count of windows) is 0 then
                set w to new window with configuration cfg
                set t to selected tab of w
            else
                set t to new tab in front window with configuration cfg
            end if
            return tty of focused terminal of t
        end tell
        """, timeout: 15)
        return r.ok ? .opened(r.out) : .failed("Ghostty didn't open a tab: \(r.out.prefix(160))")
    }

    // MARK: The queue, typed in when the session goes idle

    static var queueFile: URL { PlainPaths.file("code-queue.json") }
    static func loadQueue() -> [Queued] { JSONFiles.load([Queued].self, from: queueFile) ?? [] }
    private static func enqueue(_ q: Queued) {
        var all = loadQueue(); all.append(q); JSONFiles.save(all, to: queueFile)
        startFlushing()
    }
    private static let flushing = Flag()
    final class Flag: @unchecked Sendable { var on = false; let lock = NSLock() }
    static func startFlushing() {
        flushing.lock.lock(); defer { flushing.lock.unlock() }
        guard !flushing.on else { return }
        flushing.on = true
        Task.detached {
            for _ in 0..<1440 {   // up to two hours, every 5 seconds
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if flush() == 0 { break }
            }
            flushing.lock.lock(); flushing.on = false; flushing.lock.unlock()
        }
    }
    /// Types what's waiting into sessions that are idle now. Returns how many are still waiting.
    @discardableResult static func flush() -> Int {
        var waiting = loadQueue(); guard !waiting.isEmpty else { return 0 }
        let now = list()
        waiting.removeAll { q in
            if Date().timeIntervalSince(q.at) > 2 * 3600 { return true }   // given up on after two hours
            guard let s = now.first(where: { $0.tty == q.tty }) else { return true }   // the tab closed
            guard s.state == "idle", claudeInForeground(ps(s.tty)) else { return false }
            return type(q.text, into: s)
        }
        JSONFiles.save(waiting, to: queueFile)
        return waiting.count
    }
}
