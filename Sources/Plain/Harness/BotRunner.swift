import Foundation

/// One turn of a bot: a `claude -p` run with real tools, streaming what it does as it does it.
/// Actions that need a yes come back to Plain through the `approve` MCP tool.
///
/// TODO(antigravity): bots still run on Claude Code (the owner's work login), not `agy`. The one-shot calls
/// moved (ClaudeCLI), but a bot turn needs three things `agy -p` (1.5.25) can't give per run:
/// - Asking first. Claude Code hands every action that needs a yes to `mcp__plain__approve`
///   (--permission-prompt-tool), which is how Harness.approve reviews it and puts a card in front of the
///   owner. agy has no such hook: in headless mode an action that would need approval is soft-denied, and
///   its PreToolUse hooks load only from <workspace>/.agents/hooks.json or ~/.gemini/config/hooks.json,
///   never from --settings.
/// - The plain MCP server per run. --settings takes settings.json keys only (no mcpServers); servers come
///   from ~/.gemini/config/mcp_config.json (global, every agy session) or <workspace>/.agents/mcp_config.json,
///   and every bot shares ~/Plain Bots as its workspace while the server is started per bot (`--mcp <id>`),
///   so two bots at once would overwrite each other's file.
/// - The stream and tools differ (step_update/tool_info events, run_command/write_file/read_url names,
///   --conversation instead of --resume, .agents/skills instead of .claude/skills), so describe/intent,
///   rules and the risk checks would all need a second set.
/// Moving needs a per-run workspace folder (with .agents/mcp_config.json and a PreToolUse hook that calls
/// back into Plain for approval) and --add-dir for ~/Plain Bots; that hook path is unverified, so it isn't
/// faked here.
final class BotRunner {
    struct Outcome { var ok: Bool; var text: String; var cost: Double; var seconds: Int }

    let runID = UUID().uuidString
    private let process = Process()
    private var buffer = Data()
    private var lastText = ""
    private var finished = false
    private let started = Date()
    private var model = "sonnet"

    var onEvent: ((BotEvent) -> Void)?
    var onSession: ((String) -> Void)?
    var onEnd: ((Outcome) -> Void)?

    /// What the bot may do without asking, and what it may never do.
    static func toolFlags(_ bot: Bot) -> (allowed: [String], disallowed: [String]) {
        // Task / Agent: Claude Code's own helper agents, so one bot can split a job across several.
        var allowed = ["Read", "Glob", "Grep", "TodoWrite", "Skill", "Task", "Agent"]
        var disallowed: [String] = ["NotebookEdit"]
        if bot.tools.web { allowed += ["WebSearch", "WebFetch"] } else { disallowed += ["WebSearch", "WebFetch"] }
        if !bot.tools.files { disallowed += ["Write", "Edit", "MultiEdit"] }
        if !bot.tools.shell { disallowed += ["Bash"] }
        let plain = ["remember", "message_user", "send_to_bot", "create_routine", "save_skill"] + (bot.tools.plain ? ["today", "mail_waiting", "draft_email", "add_todo", "add_event"] : [])
        allowed += plain.map { "mcp__plain__\($0)" }
        if !bot.tools.plain { disallowed += ["mcp__plain__today", "mcp__plain__mail_waiting", "mcp__plain__draft_email", "mcp__plain__add_todo"] }
        // Wren's tools: looking always with Plain access; changing only at full Plain access.
        let wrenRead = WrenTools.all.filter { $0.effect == .read }.map { "mcp__plain__\($0.name)" }
        let wrenWrite = WrenTools.all.filter { $0.effect == .write && !["add_event", "add_todo", "remember"].contains($0.name) }.map { "mcp__plain__\($0.name)" }
        if bot.tools.plain {
            allowed += wrenRead
            if bot.tools.level("plain") == .read { disallowed += wrenWrite } else { allowed += wrenWrite }
        } else {
            disallowed += wrenRead + wrenWrite
        }
        // Screen tools aren't pre-allowed: the first use in a task asks the user (see Harness.approve).
        if !bot.tools.screen { disallowed += screenTools.map { "mcp__plain__\($0)" } }
        // Read only: it can look, not change.
        let t = bot.tools
        if t.level("files") == .read { disallowed += ["Write", "Edit", "MultiEdit"] }
        if t.level("files") == .off { disallowed += ["Read", "Glob", "Grep"]; allowed.removeAll { ["Read", "Glob", "Grep"].contains($0) } }
        if t.level("plain") == .read { disallowed += ["mcp__plain__draft_email", "mcp__plain__add_todo"]; allowed.removeAll { $0 == "mcp__plain__draft_email" || $0 == "mcp__plain__add_todo" } }
        if t.level("screen") == .read { disallowed += ["screen_click", "screen_type", "screen_key", "screen_scroll", "screen_open_app"].map { "mcp__plain__\($0)" } }
        return (allowed, disallowed)
    }

    static let screenTools = ["screen_look", "screen_controls", "screen_click", "screen_type", "screen_key", "screen_scroll", "screen_open_app"]

    static func arguments(bot: Bot, system: String, model: String, resume: String?) -> [String] {
        let exe = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let mcp: [String: Any] = ["mcpServers": ["plain": ["command": exe, "args": ["--mcp", bot.id], "env": ["PLAIN_DATA_DIR": PlainPaths.directory.path]]]]
        let mcpJSON = (try? JSONSerialization.data(withJSONObject: mcp)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let (allowed, disallowed) = toolFlags(bot)
        var a = ["-p", "--model", model, "--output-format", "stream-json", "--verbose",
                 "--mcp-config", mcpJSON, "--strict-mcp-config",
                 "--permission-prompt-tool", "mcp__plain__approve",
                 "--setting-sources", "project",
                 "--allowedTools", allowed.joined(separator: ","),
                 "--disallowedTools", disallowed.joined(separator: ","),
                 "--append-system-prompt", system]
        if let resume { a += ["--resume", resume] }
        return a
    }

    func start(bot: Bot, prompt: String, system: String, model: String, resume: String?) {
        guard let bin = ClaudeCLI.claudeBinary else {
            end(Outcome(ok: false, text: ClaudeCLI.Failure.notInstalled.description(for: .claude), cost: 0, seconds: 0))
            return
        }
        process.executableURL = URL(fileURLWithPath: bin)
        self.model = model
        process.arguments = Self.arguments(bot: bot, system: system, model: model, resume: resume)
        process.environment = ClaudeCLI.childEnvironment()
        process.currentDirectoryURL = BotFiles.workspace
        let out = Pipe(), err = Pipe(), inp = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = inp
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            DispatchQueue.main.async { self?.take(d) }
        }
        var errors = ""
        err.fileHandleForReading.readabilityHandler = { h in errors += String(decoding: h.availableData, as: UTF8.self) }
        process.terminationHandler = { [weak self] p in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            let rest = out.fileHandleForReading.readDataToEndOfFile()
            DispatchQueue.main.async {
                guard let self else { return }
                self.take(rest)
                if !self.finished {
                    let why = p.terminationReason == .uncaughtSignal ? "Stopped." : (errors.isEmpty ? "The run ended without an answer." : String(errors.suffix(300)))
                    self.end(Outcome(ok: false, text: why, cost: 0, seconds: Int(Date().timeIntervalSince(self.started))))
                }
            }
        }
        do { try process.run() } catch {
            end(Outcome(ok: false, text: "Couldn't start Claude Code: \(error.localizedDescription)", cost: 0, seconds: 0))
            return
        }
        ClaudeCLI.log("bot \(bot.name) run \(runID.prefix(8)) started\(resume == nil ? "" : " (resumed)")")
        inp.fileHandleForWriting.write(Data(prompt.utf8))
        try? inp.fileHandleForWriting.close()
    }

    func stop() {
        guard process.isRunning else { return }
        process.interrupt()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [process] in if process.isRunning { process.terminate() } }
    }

    private func end(_ o: Outcome) {
        guard !finished else { return }
        finished = true
        onEnd?(o)
    }

    // MARK: Reading the stream

    private func take(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { handle(obj) }
        }
    }

    private func handle(_ e: [String: Any]) {
        switch e["type"] as? String {
        case "system":
            if let s = e["session_id"] as? String { onSession?(s) }
        case "assistant":
            let content = (e["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            for c in content {
                if c["type"] as? String == "text", let t = (c["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                    lastText = t
                    onEvent?(BotEvent(kind: .text, text: t, runID: runID))
                } else if c["type"] as? String == "tool_use", let name = c["name"] as? String {
                    let input = c["input"] as? [String: Any] ?? [:]
                    if let step = Self.describe(name, input) {
                        onEvent?(BotEvent(kind: .tool, text: step.0, tool: name, detail: step.1, runID: runID))
                    }
                }
            }
        case "result":
            if let s = e["session_id"] as? String { onSession?(s) }
            let isError = e["is_error"] as? Bool ?? false
            ClaudeCLI.recordUsage(e, model: model, purpose: "bot", started: started)
            let text = (e["result"] as? String) ?? lastText
            end(Outcome(ok: !isError, text: text.isEmpty ? lastText : text, cost: e["total_cost_usd"] as? Double ?? 0,
                        seconds: Int(Date().timeIntervalSince(started))))
        default: break
        }
    }

    /// What an action would do, for a card asking first: "run a command", "write notes.md".
    static func intent(_ name: String, _ input: [String: Any]) -> String {
        func s(_ k: String) -> String { (input[k] as? String) ?? "" }
        func file(_ p: String) -> String { (p as NSString).lastPathComponent }
        switch name {
        case "Bash": return "run a command"
        case "Write": return "write \(file(s("file_path")))"
        case "Edit", "MultiEdit": return "edit \(file(s("file_path")))"
        case "Read": return "read \(file(s("file_path")))"
        case "WebFetch": return "open \(URL(string: s("url"))?.host ?? "a web page")"
        case "WebSearch": return "search the web"
        case let t where t.hasPrefix("mcp__plain__screen_"): return "use your screen for this task"
        default: return "use \(name.replacingOccurrences(of: "mcp__", with: ""))"
        }
    }

    /// A tool call as a line in the chat: "Searched the web for …", with the details to expand.
    static func describe(_ name: String, _ input: [String: Any]) -> (String, String?)? {
        func s(_ k: String) -> String { (input[k] as? String) ?? "" }
        func file(_ p: String) -> String { (p as NSString).lastPathComponent }
        switch name {
        case "Bash": return ("Ran a command", s("command"))
        case "Read": return ("Read \(file(s("file_path")))", s("file_path"))
        case "Write": return ("Wrote \(file(s("file_path")))", s("file_path"))
        case "Edit", "MultiEdit": return ("Edited \(file(s("file_path")))", s("file_path"))
        case "Glob": return ("Looked for \(s("pattern"))", nil)
        case "Grep": return ("Searched files for \(s("pattern"))", nil)
        case "WebSearch": return ("Searched the web: \(s("query"))", nil)
        case "WebFetch": return ("Read \(URL(string: s("url"))?.host ?? s("url"))", s("url"))
        case "TodoWrite", "ToolSearch": return nil
        case "Task", "Agent": return ("Started a helper: \(s("description").isEmpty ? "a side job" : s("description"))", s("prompt").isEmpty ? nil : String(s("prompt").prefix(400)))
        case "Skill": return ("Used the \(s("skill")) skill", nil)
        case "mcp__plain__approve": return nil
        case "mcp__plain__remember": return ("Remembered: \(s("line"))", nil)
        case "mcp__plain__message_user": return ("Messaged you", s("text"))
        case "mcp__plain__send_to_bot": return ("Asked \(s("bot"))", s("message"))
        case "mcp__plain__create_routine": return ("Made a routine: \(s("title"))", s("schedule"))
        case "mcp__plain__save_skill": return ("Saved a skill: \(s("name"))", s("description"))
        case "mcp__plain__today": return ("Looked at your day", nil)
        case "mcp__plain__mail_waiting": return ("Looked at your mail", nil)
        case "mcp__plain__draft_email": return ("Drafted an email", s("subject"))
        case "mcp__plain__add_todo": return ("Added to Things: \(s("title"))", nil)
        case "mcp__plain__add_event": return ("Put on your calendar: \(s("title"))", nil)
        case "mcp__plain__screen_look": return ("Looked at the screen", nil)
        case "mcp__plain__screen_controls": return ("Read the controls in \(s("app").isEmpty ? "the app" : s("app"))", nil)
        case "mcp__plain__screen_click":
            if let n = input["element"] as? Int { return ("Clicked control \(n)", nil) }
            return ("Clicked at \(Int(input["x"] as? Double ?? 0)), \(Int(input["y"] as? Double ?? 0))", nil)
        case "mcp__plain__screen_type": return ("Typed", s("text"))
        case "mcp__plain__screen_key": return ("Pressed \(s("keys"))", nil)
        case "mcp__plain__screen_scroll": return ("Scrolled", nil)
        case "mcp__plain__screen_open_app": return ("Opened \(s("app"))", nil)
        default: return ("Used \(name.replacingOccurrences(of: "mcp__", with: ""))", nil)
        }
    }
}
