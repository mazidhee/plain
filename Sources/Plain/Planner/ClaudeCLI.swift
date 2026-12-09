import Foundation

/// The plan Plain thinks with, from ai.json in Plain's folder: {"backend": "antigravity" | "claude", "model": "<agy model id>"}.
/// No file means Antigravity (the owner's personal Google AI plan) with Gemini 4 Neon Medium; the Claude Code
/// login is their work account, kept only as a fallback they can choose.
enum AIBackend: String { case antigravity, claude }

/// Wren thinks through the owner's own CLI login, never an API key, nothing stored: Antigravity (`agy`) by
/// default, or Claude Code (`claude -p`) when ai.json says so. Each call is one-shot with no tools; Plain
/// gathers the context and asks for JSON back. Every caller goes through here, whichever plan answers.
enum ClaudeCLI {
    enum Failure: Error, Equatable, CustomStringConvertible {
        case notInstalled, notSignedIn, limit(String), failed(String), badAnswer(String)
        var description: String { description(for: ClaudeCLI.backend) }
        func description(for backend: AIBackend) -> String {
            switch (self, backend) {
            case (.notInstalled, .antigravity): return "The Antigravity CLI isn't installed. Install it from antigravity.google, then run `agy` once in Terminal to sign in with your Google account."
            case (.notInstalled, .claude): return "Claude Code isn't installed. Install it, then run `claude` once to sign in."
            case (.notSignedIn, .antigravity): return "Sign in to Antigravity: run `agy` once in Terminal and sign in with your personal Google account."
            case (.notSignedIn, .claude): return "Claude Code isn't signed in to a Claude plan. Run `claude` in a terminal and sign in."
            case (.limit(let s), .antigravity): return "Your Google AI plan's usage limit is reached. \(s)"
            case (.limit(let s), .claude): return "Claude's usage limit is reached. \(s)"
            case (.failed(let s), _): return s
            case (.badAnswer(let s), .antigravity): return "Gemini's answer didn't parse: \(s)"
            case (.badAnswer(let s), .claude): return "Claude's answer didn't parse: \(s)"
            }
        }
    }

    // MARK: Which plan

    static let defaultAgyModel = "gemini-4-neon-medium"
    struct AIConfig: Equatable { var backend: AIBackend; var model: String; var fallback: AIBackend? = nil }

    /// Thread-safe cancellation handle for in-flight model runs (Esc / Stop kills the subprocess immediately).
    final class RunCancel: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private var handlers: [() -> Void] = []

        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

        func onCancel(_ f: @escaping () -> Void) {
            lock.lock()
            let now = cancelled
            if !now { handlers.append(f) }
            lock.unlock()
            if now { f() }
        }

        func cancel() {
            lock.lock()
            guard !cancelled else { lock.unlock(); return }
            cancelled = true
            let hs = handlers
            handlers = []
            lock.unlock()
            hs.forEach { $0() }
        }
    }

    /// ai.json, read on every call so a change from the app takes effect at once. A missing or broken file,
    /// or an unknown backend, means Antigravity; a missing or odd model means Gemini 4 Neon Medium.
    static var config: AIConfig {
        let url = PlainPaths.directory.appendingPathComponent("ai.json")
        guard let data = try? Data(contentsOf: url), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return AIConfig(backend: .antigravity, model: defaultAgyModel)
        }
        let backend = (obj["backend"] as? String).flatMap(AIBackend.init(rawValue:)) ?? .antigravity
        let fallback = (obj["fallback"] as? String).flatMap(AIBackend.init(rawValue:)).flatMap { $0 == backend ? nil : $0 }
        let m = ((obj["model"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = m.range(of: #"^[a-z0-9][a-z0-9.\-]{1,80}$"#, options: .regularExpression) != nil
        return AIConfig(backend: backend, model: ok ? m : defaultAgyModel, fallback: fallback)
    }
    static var backend: AIBackend { config.backend }

    /// For messages: "Antigravity" or "Claude Code", and whose plan it is.
    static var name: String { backend == .antigravity ? "Antigravity" : "Claude Code" }
    static var planName: String { backend == .antigravity ? "your Google AI plan" : "your Claude plan" }

    static let levels = ["low", "medium", "high", "xhigh"]

    /// The Antigravity model for a call. Callers still say what weight of thinking they want the Claude way
    /// (haiku, sonnet, opus, or the planner's setting); the model in ai.json is the heaviest Plain uses:
    /// opus-class calls get it, sonnet-class calls at most its Medium, haiku-class calls its Low. So with the
    /// default Gemini 4 Neon Medium, light work runs on Neon Low and everything else on Neon Medium; with
    /// gemini-4-neon-high in ai.json the main calls go High. A model without a level suffix is used as is.
    /// Claude models through agy only when ai.json names one.
    static func agyModel(for choice: String, configured: String = config.model) -> String {
        if choice.hasPrefix("gemini-") { return choice }
        guard let dash = configured.lastIndex(of: "-"),
              let top = levels.firstIndex(of: String(configured[configured.index(after: dash)...])) else { return configured }
        let family = configured[..<dash]
        let c = choice.lowercased()
        let want = c.contains("haiku") ? 0 : c.contains("sonnet") ? min(1, top) : top
        return "\(family)-\(levels[want])"
    }

    /// Background non-interactive purposes that automatically step down one tier when the 5-hour quota bucket
    /// dips below 20%, preserving headroom for interactive chat and planning.
    static let backgroundPurposes: Set<String> = ["triage", "documents", "dream", "capture", "review"]

    /// Quota-aware model selection: respects `agyModel`, stepping background jobs down one level when the
    /// active family's 5-hour bucket is below `lowQuotaThreshold` (20%).
    static func effectiveAgyModel(for choice: String, configured: String = config.model, purpose: String = "other",
                                  quotas: [Quota] = lastQuota, lowQuotaThreshold: Double = 0.20) -> String {
        let base = agyModel(for: choice, configured: configured)
        guard backgroundPurposes.contains(purpose), !quotas.isEmpty else { return base }
        let group = base.hasPrefix("claude-") ? "claude" : "gemini"
        let low = quotas.contains { $0.group.lowercased().contains(group) && $0.window == "5h" && $0.remaining > 0 && $0.remaining < lowQuotaThreshold }
        guard low, let dash = base.lastIndex(of: "-"),
              let idx = levels.firstIndex(of: String(base[base.index(after: dash)...])), idx > 0 else { return base }
        return "\(base[..<dash])-\(levels[idx - 1])"
    }

    // MARK: Binaries and environment

    /// The active plan's CLI.
    static var binary: String? { backend == .antigravity ? agyBinary : claudeBinary }

    /// PLAIN_CLAUDE for tests; else the usual install places.
    static var claudeBinary: String? {
        if let p = ProcessInfo.processInfo.environment["PLAIN_CLAUDE"], !p.isEmpty { return p }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin/claude", "\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                "/usr/local/bin/claude", "\(home)/.npm-global/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// PLAIN_AGY for tests; else the usual install places.
    static var agyBinary: String? {
        if let p = ProcessInfo.processInfo.environment["PLAIN_AGY"], !p.isEmpty { return p }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The environment without API keys, so the call runs on the owner's plan, and without the variables
    /// that would make it think it's nested inside another Claude Code session.
    static func childEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        // Every Anthropic and Claude Code variable goes: API keys would bill the API instead of the plan,
        // and a parent Claude Code session's variables (when Plain was started from one) make the
        // child act as part of that session. The Google ones go too: a Gemini or Google API key, Vertex,
        // application-default credentials or a cloud project would bill something other than the AI Pro
        // plan, and OpenTelemetry settings would send traces elsewhere.
        let googleKeys: Set<String> = ["GOOGLE_API_KEY", "GOOGLE_APPLICATION_CREDENTIALS", "GOOGLE_CLOUD_PROJECT",
                                       "GOOGLE_CLOUD_LOCATION", "AGY_ADC_AUTH"]
        for key in env.keys where key.hasPrefix("ANTHROPIC_") || key.hasPrefix("CLAUDE") || key == "AI_AGENT"
            || key.hasPrefix("GEMINI_") || key.hasPrefix("GOOGLE_GENAI") || key.hasPrefix("OTEL_") || googleKeys.contains(key) {
            env.removeValue(forKey: key)
        }
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        if env["USER"] == nil { env["USER"] = NSUserName() }     // both CLIs find their Keychain login by user
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        return env
    }

    /// An empty private folder for agy to run in, never the owner's home or a repo.
    static var agyWorkspace: URL {
        let d = PlainPaths.directory.appendingPathComponent("antigravity-workspace", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return d
    }

    /// The last calls and how they went, in claude.log (both plans), for working out failures.
    static func log(_ line: String) {
        let url = PlainPaths.file("claude.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "\(stamp) \(line)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close()
        } else {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// One line per model per call in harness/usage.jsonl (owner-only): tokens, the plan's API-price estimate,
    /// how long it took and what it was for. Plain reads it into its usage ledger. Past 2 MB the file
    /// becomes usage.1.jsonl and a new one starts, so at most two files are kept.
    /// An Antigravity result ({status, usage: {input_tokens, output_tokens, thinking_tokens, cache_read_tokens}})
    /// gives the same line: its input_tokens include the cached part and its output_tokens already include
    /// the thinking (total = input + output), so input is written without the cache reads, as Claude counts
    /// it, and output as given. cost_usd is 0: it's a plan.
    static func recordUsage(_ json: [String: Any], model: String, purpose: String, started: Date) {
        let duration = (json["duration_ms"] as? Int) ?? Int(Date().timeIntervalSince(started) * 1000)
        let call = UUID().uuidString.lowercased()
        let failed = json["is_error"] as? Bool == true
        let at = ISO8601DateFormatter().string(from: started)
        var lines: [[String: Any]] = []
        let int = { (v: Any?) -> Int in (v as? Int) ?? Int((v as? Double) ?? 0) }
        if let u = json["usage"] as? [String: Any], json["status"] is String || u["thinking_tokens"] != nil || u["cache_read_tokens"] != nil {
            let cached = int(u["cache_read_tokens"])
            let ms = (json["duration_seconds"] as? Double).map { Int($0 * 1000) } ?? (json["duration_seconds"] as? Int).map { $0 * 1000 } ?? duration
            lines.append(["id": "\(call):\(model)", "at": at, "model": model, "purpose": purpose,
                          "input_tokens": max(0, int(u["input_tokens"]) - cached), "output_tokens": int(u["output_tokens"]),
                          "cache_read_input_tokens": cached, "cache_creation_input_tokens": 0,
                          "cost_usd": 0.0, "duration_ms": ms, "error": (json["status"] as? String).map { $0 != "SUCCESS" } ?? failed])
        } else if let models = json["modelUsage"] as? [String: [String: Any]], !models.isEmpty {
            for (name, u) in models.sorted(by: { $0.key < $1.key }) {
                lines.append(["id": "\(call):\(name)", "at": at, "model": name, "purpose": purpose,
                              "input_tokens": int(u["inputTokens"]), "output_tokens": int(u["outputTokens"]),
                              "cache_read_input_tokens": int(u["cacheReadInputTokens"]),
                              "cache_creation_input_tokens": int(u["cacheCreationInputTokens"]),
                              "cost_usd": (u["costUSD"] as? Double) ?? 0, "duration_ms": duration, "error": failed])
            }
        } else if let u = json["usage"] as? [String: Any] {
            lines.append(["id": "\(call):\(model)", "at": at, "model": model, "purpose": purpose,
                          "input_tokens": int(u["input_tokens"]), "output_tokens": int(u["output_tokens"]),
                          "cache_read_input_tokens": int(u["cache_read_input_tokens"]),
                          "cache_creation_input_tokens": int(u["cache_creation_input_tokens"]),
                          "cost_usd": (json["total_cost_usd"] as? Double) ?? 0, "duration_ms": duration, "error": failed])
        }
        guard !lines.isEmpty else { return }
        let text = lines.compactMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
            .map { String(decoding: $0, as: UTF8.self) + "\n" }.joined()
        usageQueue.sync { appendUsage(text) }
    }

    private static let usageQueue = DispatchQueue(label: "plain.claude.usage")

    static func appendUsage(_ text: String, limit: Int = 2_000_000) {
        let dir = PlainPaths.directory.appendingPathComponent("harness", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = dir.appendingPathComponent("usage.jsonl")
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > limit {
            let old = dir.appendingPathComponent("usage.1.jsonl")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close()
    }

    static func arguments(model: String, system: String) -> [String] {
        ["-p", "--model", model, "--output-format", "json", "--tools", "", "--strict-mcp-config",
         "--setting-sources", "", "--no-session-persistence", "--permission-mode", "dontAsk",
         "--system-prompt", system]
    }

    /// What may go to the model: private topics are left out unless the owner asked about one directly, or
    /// the work is an agent's that the topic allows.
    static func outgoing(_ text: String) -> String { PrivateTopics.redact(text) }

    /// Runs one prompt and returns the model's text. Optional `jsonSchema` enforces structured JSON output
    /// on Antigravity (`--json-schema`), `onDelta` streams partial text chunks live, and `cancel` terminates
    /// the subprocess immediately if the user hits Stop/Esc.
    static func ask(_ prompt: String, system: String, model: String = "opus", timeout: TimeInterval = 180,
                    purpose: String = "other", jsonSchema: String? = nil,
                    onDelta: ((String) -> Void)? = nil, cancel: RunCancel? = nil) async throws -> String {
        let cfg = config
        let prompt = outgoing(prompt), system = outgoing(system)
        if cfg.backend == .antigravity {
            let chosen = effectiveAgyModel(for: model, configured: cfg.model, purpose: purpose)
            do {
                return try await askAgy(agyMessage(prompt, system: system), model: chosen,
                                        readable: [], cwd: agyWorkspace, timeout: timeout, purpose: purpose,
                                        jsonSchema: jsonSchema, onDelta: onDelta, cancel: cancel)
            } catch Failure.limit(let why) {
                guard cfg.fallback == .claude, claudeBinary != nil else { throw Failure.limit(why) }
                log("agy quota reached (\(why.prefix(80))); falling back to Claude Code per ai.json")
                return try await askClaude(prompt, system: system, model: model, timeout: timeout, purpose: purpose, cancel: cancel)
            }
        }
        return try await askClaude(prompt, system: system, model: model, timeout: timeout, purpose: purpose, cancel: cancel)
    }

    private static func askClaude(_ prompt: String, system: String, model: String, timeout: TimeInterval,
                                  purpose: String, cancel: RunCancel? = nil) async throws -> String {
        guard let bin = claudeBinary else { log("no claude binary found"); throw Failure.notInstalled }
        let t0 = Date()
        let (out, err) = try await run(bin, arguments(model: model, system: system), stdin: prompt, timeout: timeout, cancel: cancel)
        guard let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else {
            log("unreadable answer after \(Int(Date().timeIntervalSince(t0)))s. stdout: \(out.prefix(400)) stderr: \(err.prefix(400))")
            let both = out + err
            if both.localizedCaseInsensitiveContains("login") || both.localizedCaseInsensitiveContains("log in") { throw Failure.notSignedIn }
            throw Failure.failed(String((err.isEmpty ? out : err).prefix(300)))
        }
        recordUsage(json, model: model, purpose: purpose, started: t0)
        let text = json["result"] as? String ?? ""
        log("\(json["is_error"] as? Bool == true ? "error" : "ok") in \(Int(Date().timeIntervalSince(t0)))s, model \(model)\(json["is_error"] as? Bool == true ? ": \(text.prefix(300))" : "")")
        if json["is_error"] as? Bool == true {
            if text.localizedCaseInsensitiveContains("limit") { throw Failure.limit(text) }
            if text.localizedCaseInsensitiveContains("login") || text.localizedCaseInsensitiveContains("api key") { throw Failure.notSignedIn }
            throw Failure.failed(text.isEmpty ? "Claude stopped with an error." : text)
        }
        return text
    }

    /// Asks about local image files (photos of notes, outlines, whiteboards): the model may only read them.
    /// Claude Code reads them in place with Read in their folders; Antigravity gets copies in a fresh folder
    /// of its own and may read only that folder, which is removed afterwards.
    static func askAboutFiles(_ prompt: String, paths: [String], system: String, model: String = "sonnet", timeout: TimeInterval = 300, purpose: String = "documents") async throws -> String {
        let t0 = Date()
        let cfg = config
        guard (cfg.backend == .antigravity ? agyBinary : claudeBinary) != nil else { throw Failure.notInstalled }
        let prompt = outgoing(prompt), system = outgoing(system)
        // A file that names a private topic isn't handed over (the model reads these files itself).
        let paths = PrivateTopics.allowed ? paths : paths.filter { p in !PrivateTopics.hides(p) && !(Documents.rawText(p, limit: 20_000).map(PrivateTopics.hides) ?? false) }
        guard !paths.isEmpty else { throw Failure.failed(PrivateTopics.marker) }
        if cfg.backend == .antigravity {
            let fm = FileManager.default
            let dir = agyWorkspace.appendingPathComponent("files-\(UUID().uuidString.lowercased())", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: dir) }
            var copies: [String] = []
            for (i, p) in paths.enumerated() {
                let to = dir.appendingPathComponent("\(i + 1)-" + (p as NSString).lastPathComponent)
                if (try? fm.copyItem(at: URL(fileURLWithPath: p), to: to)) != nil { copies.append(to.path) }
            }
            guard !copies.isEmpty else { throw Failure.failed("The files couldn't be read.") }
            let full = prompt + "\n\nFiles (read each with read_file):\n" + copies.map { "- " + $0 }.joined(separator: "\n")
            return try await askAgy(agyMessage(full, system: system), model: agyModel(for: model, configured: cfg.model),
                                    readable: [dir.path], cwd: dir, timeout: timeout, purpose: purpose)
        }
        guard let bin = claudeBinary else { throw Failure.notInstalled }
        let dirs = Array(Set(paths.map { ($0 as NSString).deletingLastPathComponent }))
        var args = ["-p", "--model", model, "--output-format", "json", "--tools", "Read", "--allowedTools", "Read", "--strict-mcp-config",
                    "--setting-sources", "", "--no-session-persistence", "--permission-mode", "dontAsk", "--system-prompt", system]
        for d in dirs { args += ["--add-dir", d] }
        let full = prompt + "\n\nFiles:\n" + paths.map { "- " + $0 }.joined(separator: "\n")
        let (out, err) = try await run(bin, args, stdin: full, timeout: timeout)
        guard let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { throw Failure.failed(String((err.isEmpty ? out : err).prefix(300))) }
        recordUsage(json, model: model, purpose: purpose, started: t0)
        let text = json["result"] as? String ?? ""
        if json["is_error"] as? Bool == true { throw Failure.failed(text.isEmpty ? "Claude stopped with an error." : text) }
        return text
    }

    /// Asks and decodes the first JSON object in the answer. Pass `schema` to enforce structured output
    /// natively on Antigravity (`--json-schema`).
    static func askJSON<T: Decodable>(_ prompt: String, system: String, as type: T.Type, model: String = "opus",
                                      purpose: String = "other", schema: String? = nil) async throws -> T {
        let text = try await ask(prompt, system: system, model: model, purpose: purpose, jsonSchema: schema)
        guard let data = extractJSON(text) else { throw Failure.badAnswer(String(text.prefix(200))) }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw Failure.badAnswer("\(error)") }
    }

    /// The outermost {...} in a reply, ignoring code fences and prose around it.
    static func extractJSON(_ text: String) -> Data? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return nil }
        return Data(text[a...b].utf8)
    }

    // MARK: Antigravity

    /// agy has no system-prompt flag, so the instructions lead the one user message.
    static func agyMessage(_ prompt: String, system: String) -> String {
        system.isEmpty ? prompt : "<instructions>\n\(system)\n</instructions>\n\n\(prompt)"
    }

    /// The run's settings, never saved: every tool that reaches out or changes something is denied, and file
    /// reads too unless `readable` names folders (then only those). request-review means anything a rule
    /// doesn't allow would need a yes, which headless mode can't get, so it's refused; useG1Credits off so a
    /// spent quota never moves on to paid credits.
    static func agySettings(readable: [String] = []) -> String {
        var deny = ["command(*)", "write_file(*)", "mcp(*)", "read_url(*)", "execute_url(*)", "download_url(*)"]
        var permissions: [String: Any] = [:]
        if readable.isEmpty { deny.insert("read_file(*)", at: 2) } else { permissions["allow"] = readable.map { "read_file(\($0))" } }
        permissions["deny"] = deny
        let s: [String: Any] = ["permissions": permissions, "toolPermission": "request-review", "useG1Credits": false, "disableSlashCommands": true]
        return (try? JSONSerialization.data(withJSONObject: s, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// One turn, the prompt on stdin (so it never shows in the process list), the answer as stream-json.
    /// (agy takes --disable-telemetry only for `agy acp`; print mode refuses it, and telemetry is an account
    /// setting in /config with no settings.json key, so it can't be turned off per run.)
    static func agyArguments(model: String, readable: [String] = [], jsonSchema: String? = nil) -> [String] {
        var args = ["--input-format", "stream-json", "--output-format", "stream-json", "--model", model, "--mode", "accept-edits",
                    "--disable-slash-commands", "--settings", agySettings(readable: readable)]
        if let jsonSchema, !jsonSchema.isEmpty { args += ["--json-schema", jsonSchema] }
        return args
    }

    /// The run's result: the last `result` event of a stream, or a bare json-format envelope.
    static func agyResult(_ out: String) -> [String: Any]? {
        var last: [String: Any]?
        for line in out.split(whereSeparator: \.isNewline) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if obj["event"] as? String == "result", let r = obj["result"] as? [String: Any] { last = r }
            else if obj["event"] == nil, obj["status"] is String { last = obj }
        }
        return last
    }

    /// What a failed run's words mean: a spent quota, a missing sign-in, or neither.
    static func agyFailure(_ text: String) -> Failure? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if t.range(of: #"RESOURCE_EXHAUSTED|quota|credits? balance is too low|out of (AI )?credits|\b429\b|exhausted your|rate.?limit|limit (is )?(reached|exceeded)|limit remaining[^\n]*\b0%"#,
                   options: [.regularExpression, .caseInsensitive]) != nil { return .limit(String(t.prefix(300))) }
        if t.range(of: #"authentication (required|failed)|not (logged|signed) in|log ?in|sign ?in|unauthenticated|oauth"#,
                   options: [.regularExpression, .caseInsensitive]) != nil { return .notSignedIn }
        return nil
    }

    private static func askAgy(_ message: String, model: String, readable: [String], cwd: URL, timeout: TimeInterval,
                               purpose: String, jsonSchema: String? = nil,
                               onDelta: ((String) -> Void)? = nil, cancel: RunCancel? = nil) async throws -> String {
        guard let bin = agyBinary else { log("no agy binary found"); throw Failure.notInstalled }
        let t0 = Date()
        let line = (try? JSONSerialization.data(withJSONObject: ["event": "user", "message": ["content": message]]))
            .map { String(decoding: $0, as: UTF8.self) + "\n" } ?? ""
        let (out, err) = try await run(bin, agyArguments(model: model, readable: readable, jsonSchema: jsonSchema),
                                       stdin: line, timeout: timeout, cwd: cwd, onStdoutLine: onDelta.map { cb in
            { rawLine in
                guard let obj = try? JSONSerialization.jsonObject(with: Data(rawLine.utf8)) as? [String: Any],
                      obj["event"] as? String == "step_update",
                      let step = obj["step_update"] as? [String: Any],
                      let delta = step["text_delta"] as? String, !delta.isEmpty else { return }
                cb(delta)
            }
        }, cancel: cancel)
        let secs = Int(Date().timeIntervalSince(t0))
        guard let r = agyResult(out) else {
            log("agy: unreadable answer after \(secs)s, model \(model). stdout: \(out.suffix(400)) stderr: \(err.suffix(400))")
            if let f = agyFailure(err + "\n" + out) { throw f }
            let why = (err.isEmpty ? out : err).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure.failed(why.isEmpty ? "Antigravity stopped without an answer." : String(why.suffix(300)))
        }
        recordUsage(r, model: model, purpose: purpose, started: t0)
        if let id = r["conversation_id"] as? String, !id.isEmpty { forget(id, bin: bin) }
        let status = r["status"] as? String ?? ""
        let text = r["response"] as? String ?? ""
        let error = (r["error"] as? String) ?? ""
        log("agy: \(status == "SUCCESS" ? "ok" : status.lowercased()) in \(secs)s, model \(model)\(status == "SUCCESS" ? "" : ": \((error.isEmpty ? text : error).prefix(300))")")
        guard status == "SUCCESS" else {
            let why = error.isEmpty ? text : error
            if let f = agyFailure(why + "\n" + err) { throw f }
            throw Failure.failed(why.isEmpty ? "Antigravity stopped (\(status.isEmpty ? "no status" : status))." : String(why.prefix(300)))
        }
        return text
    }

    /// agy keeps every conversation on disk; Plain's are one-shot, so each is deleted once answered (what
    /// --no-session-persistence does for Claude Code). In the background, and only that one id.
    private static func forget(_ id: String, bin: String) {
        guard id.range(of: #"^[A-Za-z0-9-]{8,80}$"#, options: .regularExpression) != nil else { return }
        Task.detached { _ = try? await run(bin, ["conversations", "clean", "--yes", id], stdin: nil, timeout: 30, cwd: agyWorkspace) }
    }

    /// One quota bucket from `agy usage`: "Gemini Models", "5h", 0.88 left, resets at.
    struct Quota: Equatable { var group: String; var window: String; var name: String; var remaining: Double; var reset: Date? }

    static func parseQuota(_ json: [String: Any]) -> [Quota] {
        let groups = ((json["command"] as? [String: Any])?["data"] as? [String: Any])?["groups"] as? [[String: Any]] ?? []
        let iso = ISO8601DateFormatter()
        return groups.flatMap { g in
            ((g["buckets"] as? [[String: Any]]) ?? []).map { b in
                let reset = (b["reset_time"] as? String).flatMap(iso.date(from:)).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
                return Quota(group: g["name"] as? String ?? "", window: b["window"] as? String ?? "", name: b["name"] as? String ?? "",
                             remaining: (b["remaining_fraction"] as? Double) ?? Double((b["remaining_fraction"] as? Int) ?? 1), reset: reset)
            }
        }
    }

    /// The problem with a quota for this model, if one is used up: Gemini models share one group's limits,
    /// Claude models through agy another's.
    static func quotaProblem(_ quotas: [Quota], model: String, now: Date = Date()) -> String? {
        let group = model.hasPrefix("claude-") ? "claude" : "gemini"
        guard let spent = quotas.filter({ $0.group.lowercased().contains(group) && $0.remaining <= 0 })
            .max(by: { ($0.reset ?? now) < ($1.reset ?? now) }) else { return nil }
        let when: String
        if let r = spent.reset {
            let f = DateFormatter(); f.dateFormat = Calendar.current.isDate(r, inSameDayAs: now) ? "h:mm a" : "EEE d MMM, h:mm a"
            when = "It resets \(f.string(from: r))."
        } else { when = "" }
        let window = spent.window == "5h" ? "five-hour" : spent.window
        return Failure.limit("The \(window.isEmpty ? spent.name : window) limit is used up. \(when)".trimmingCharacters(in: .whitespaces)).description(for: .antigravity)
    }

    private static let statusLock = NSLock()
    nonisolated(unsafe) private static var statusCache: (at: Date, model: String, problem: String?, quotas: [Quota])?

    private static func cachedStatus(_ model: String) -> String?? {
        statusLock.lock(); defer { statusLock.unlock() }
        guard let c = statusCache, c.model == model, Date().timeIntervalSince(c.at) < 300 else { return nil }
        return .some(c.problem)
    }
    private static func storeStatus(_ model: String, _ problem: String?, _ quotas: [Quota]) {
        statusLock.lock(); statusCache = (Date(), model, problem, quotas); statusLock.unlock()
    }

    /// The last quota read, for anything that wants to show it (cached up to five minutes).
    static var lastQuota: [Quota] { statusLock.lock(); defer { statusLock.unlock() }; return statusCache?.quotas ?? [] }

    /// Whether the active plan is ready: installed, signed in, and (Antigravity) with quota left for the
    /// model in use. Antigravity's answer comes from `agy usage`, cached five minutes.
    static func status(fresh: Bool = false) async -> String? {
        let cfg = config
        guard cfg.backend == .antigravity else { return await claudeStatus() }
        guard let bin = agyBinary else { return Failure.notInstalled.description(for: .antigravity) }
        let model = agyModel(for: "opus", configured: cfg.model)
        if !fresh, let hit = cachedStatus(model) { return hit }
        guard let (out, err) = try? await run(bin, ["usage", "--json"], stdin: nil, timeout: 15, cwd: agyWorkspace) else { return nil }
        let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any]
        let problem: String?
        var quotas: [Quota] = []
        if let json, json["status"] as? String == "SUCCESS" {
            quotas = parseQuota(json)
            problem = quotaProblem(quotas, model: model)
            log("agy usage: \(quotas.map { "\($0.group) \($0.window) \(Int($0.remaining * 100))%" }.joined(separator: ", "))")
        } else {
            let why = ((json?["error"] as? String) ?? "") + "\n" + err + "\n" + (json == nil ? out : "")
            log("agy usage unreadable: \(why.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))")
            guard agyFailure(why) == .notSignedIn else { return nil }
            problem = Failure.notSignedIn.description(for: .antigravity)
        }
        storeStatus(model, problem, quotas)
        return problem
    }

    /// Whether Claude Code is installed and signed in with a plan (not an API key).
    static func claudeStatus() async -> String? {
        guard let bin = claudeBinary else { return Failure.notInstalled.description(for: .claude) }
        guard let (out, err) = try? await run(bin, ["auth", "status"], stdin: nil, timeout: 15) else { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else {
            log("auth status unreadable: \(out.prefix(200)) \(err.prefix(200))")
            return nil
        }
        log("auth status: loggedIn=\(json["loggedIn"] ?? "?") method=\(json["authMethod"] ?? "?")")
        if json["loggedIn"] as? Bool == false { return Failure.notSignedIn.description(for: .claude) }
        if let method = json["authMethod"] as? String, method != "claude.ai" { return "Claude Code is signed in with an API key. Sign in with your Claude plan instead." }
        return nil
    }

    private static func run(_ bin: String, _ args: [String], stdin: String?, timeout: TimeInterval, cwd: URL? = nil,
                            onStdoutLine: ((String) -> Void)? = nil, cancel: RunCancel? = nil) async throws -> (String, String) {
        if cancel?.isCancelled == true { throw Failure.failed("Stopped.") }
        let who = (bin as NSString).lastPathComponent.contains("agy") || bin == agyBinary ? "Antigravity" : "Claude"
        return try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = args
            p.environment = childEnvironment()
            p.currentDirectoryURL = cwd ?? PlainPaths.directory
            let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
            p.standardOutput = outPipe
            p.standardError = errPipe
            p.standardInput = inPipe
            let lock = NSLock()
            var output = Data(), errors = Data(), lineBuf = Data(), finished = false
            outPipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                guard !d.isEmpty else { return }
                var readyLines: [String] = []
                lock.lock()
                output.append(d)
                if onStdoutLine != nil {
                    lineBuf.append(d)
                    while let nl = lineBuf.firstIndex(of: 0x0A) {
                        let slice = lineBuf[lineBuf.startIndex..<nl]
                        lineBuf.removeSubrange(lineBuf.startIndex...nl)
                        readyLines.append(String(decoding: slice, as: UTF8.self))
                    }
                }
                lock.unlock()
                if let cb = onStdoutLine { readyLines.forEach(cb) }
            }
            errPipe.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; lock.lock(); errors.append(d); lock.unlock() }
            p.terminationHandler = { _ in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let restOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                let restErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                lock.lock()
                output.append(restOut); errors.append(restErr)
                let result = (String(decoding: output, as: UTF8.self), String(decoding: errors, as: UTF8.self))
                let done = finished; finished = true
                lock.unlock()
                if !done { cont.resume(returning: result) }
            }
            cancel?.onCancel {
                lock.lock(); let done = finished; finished = true; lock.unlock()
                guard !done else { return }
                if p.isRunning { p.terminate() }
                cont.resume(throwing: Failure.failed("Stopped."))
            }
            do { try p.run() } catch { log("couldn't start \(bin): \(error)"); cont.resume(throwing: Failure.notInstalled); return }
            if let stdin { inPipe.fileHandleForWriting.write(Data(stdin.utf8)) }
            try? inPipe.fileHandleForWriting.close()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                lock.lock(); let done = finished; finished = true; lock.unlock()
                guard !done else { return }
                p.terminate()
                log("timed out after \(Int(timeout))s")
                cont.resume(throwing: Failure.failed("\(who) took longer than \(Int(timeout)) seconds."))
            }
        }
    }
}
