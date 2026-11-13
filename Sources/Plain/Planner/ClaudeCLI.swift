import Foundation

/// Wren thinks with Claude through the user's own Claude Code login (`claude -p`), the way Tide
/// does: no API key, nothing stored. Each call is one-shot with no tools; Plain gathers the context
/// and asks for JSON back.
enum ClaudeCLI {
    enum Failure: Error, Equatable, CustomStringConvertible {
        case notInstalled, notSignedIn, limit(String), failed(String), badAnswer(String)
        var description: String {
            switch self {
            case .notInstalled: return "Claude Code isn't installed. Install it, then run `claude` once to sign in."
            case .notSignedIn: return "Claude Code isn't signed in to a Claude plan. Run `claude` in a terminal and sign in."
            case .limit(let s): return "Claude's usage limit is reached. \(s)"
            case .failed(let s): return s
            case .badAnswer(let s): return "Claude's answer didn't parse: \(s)"
            }
        }
    }

    /// PLAIN_CLAUDE for tests; else the usual install places.
    static var binary: String? {
        if let p = ProcessInfo.processInfo.environment["PLAIN_CLAUDE"], !p.isEmpty { return p }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin/claude", "\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                "/usr/local/bin/claude", "\(home)/.npm-global/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The environment without API keys, so the call runs on the Claude plan, and without the
    /// variables that would make it think it's nested inside another Claude Code session.
    static func childEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_BEDROCK",
                    "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_MODEL", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"] {
            env.removeValue(forKey: key)
        }
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        return env
    }

    static func arguments(model: String, system: String) -> [String] {
        ["-p", "--model", model, "--output-format", "json", "--tools", "", "--strict-mcp-config",
         "--setting-sources", "", "--no-session-persistence", "--permission-mode", "dontAsk",
         "--system-prompt", system]
    }

    /// Runs one prompt and returns Claude's text.
    static func ask(_ prompt: String, system: String, model: String = "opus", timeout: TimeInterval = 180) async throws -> String {
        guard let bin = binary else { throw Failure.notInstalled }
        let out = try await run(bin, arguments(model: model, system: system), stdin: prompt, timeout: timeout)
        guard let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else {
            if out.localizedCaseInsensitiveContains("login") || out.localizedCaseInsensitiveContains("log in") { throw Failure.notSignedIn }
            throw Failure.failed(String(out.prefix(300)))
        }
        let text = json["result"] as? String ?? ""
        if json["is_error"] as? Bool == true {
            if text.localizedCaseInsensitiveContains("limit") { throw Failure.limit(text) }
            if text.localizedCaseInsensitiveContains("login") || text.localizedCaseInsensitiveContains("api key") { throw Failure.notSignedIn }
            throw Failure.failed(text.isEmpty ? "Claude stopped with an error." : text)
        }
        return text
    }

    /// Asks and decodes the first JSON object in the answer.
    static func askJSON<T: Decodable>(_ prompt: String, system: String, as type: T.Type, model: String = "opus") async throws -> T {
        let text = try await ask(prompt, system: system, model: model)
        guard let data = extractJSON(text) else { throw Failure.badAnswer(String(text.prefix(200))) }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw Failure.badAnswer("\(error)") }
    }

    /// The outermost {...} in a reply, ignoring code fences and prose around it.
    static func extractJSON(_ text: String) -> Data? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return nil }
        return Data(text[a...b].utf8)
    }

    /// Whether Claude Code is installed and signed in with a plan (not an API key).
    static func status() async -> String? {
        guard let bin = binary else { return Failure.notInstalled.description }
        guard let out = try? await run(bin, ["auth", "status"], stdin: nil, timeout: 15),
              let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { return nil }
        if json["loggedIn"] as? Bool == false { return Failure.notSignedIn.description }
        if let method = json["authMethod"] as? String, method != "claude.ai" { return "Claude Code is signed in with an API key. Sign in with your Claude plan instead." }
        return nil
    }

    private static func run(_ bin: String, _ args: [String], stdin: String?, timeout: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = args
            p.environment = childEnvironment()
            p.currentDirectoryURL = PlainPaths.directory
            let outPipe = Pipe(), inPipe = Pipe()
            p.standardOutput = outPipe
            p.standardError = outPipe
            p.standardInput = inPipe
            var output = Data()
            let lock = NSLock()
            outPipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                lock.lock(); output.append(d); lock.unlock()
            }
            var finished = false
            p.terminationHandler = { _ in
                outPipe.fileHandleForReading.readabilityHandler = nil
                let rest = outPipe.fileHandleForReading.readDataToEndOfFile()
                lock.lock(); output.append(rest); let text = String(decoding: output, as: UTF8.self); let done = finished; finished = true; lock.unlock()
                if !done { cont.resume(returning: text) }
            }
            do { try p.run() } catch { cont.resume(throwing: Failure.notInstalled); return }
            if let stdin { inPipe.fileHandleForWriting.write(Data(stdin.utf8)) }
            try? inPipe.fileHandleForWriting.close()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                lock.lock(); let done = finished; finished = true; lock.unlock()
                guard !done else { return }
                p.terminate()
                cont.resume(throwing: Failure.failed("Claude took longer than \(Int(timeout)) seconds."))
            }
        }
    }
}
