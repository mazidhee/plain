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
        // Every Anthropic and Claude Code variable goes: API keys would bill the API instead of the plan,
        // and a parent Claude Code session's variables (when Plain was started from one) make the
        // child act as part of that session.
        for key in env.keys where key.hasPrefix("ANTHROPIC_") || key.hasPrefix("CLAUDE") || key == "AI_AGENT" {
            env.removeValue(forKey: key)
        }
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        if env["USER"] == nil { env["USER"] = NSUserName() }     // Claude Code finds its Keychain login by user
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        return env
    }

    /// The last calls and how they went, in claude.log, for working out failures.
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

    static func arguments(model: String, system: String) -> [String] {
        ["-p", "--model", model, "--output-format", "json", "--tools", "", "--strict-mcp-config",
         "--setting-sources", "", "--no-session-persistence", "--permission-mode", "dontAsk",
         "--system-prompt", system]
    }

    /// Runs one prompt and returns Claude's text.
    static func ask(_ prompt: String, system: String, model: String = "opus", timeout: TimeInterval = 180) async throws -> String {
        guard let bin = binary else { log("no claude binary found"); throw Failure.notInstalled }
        let t0 = Date()
        let (out, err) = try await run(bin, arguments(model: model, system: system), stdin: prompt, timeout: timeout)
        guard let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else {
            log("unreadable answer after \(Int(Date().timeIntervalSince(t0)))s. stdout: \(out.prefix(400)) stderr: \(err.prefix(400))")
            let both = out + err
            if both.localizedCaseInsensitiveContains("login") || both.localizedCaseInsensitiveContains("log in") { throw Failure.notSignedIn }
            throw Failure.failed(String((err.isEmpty ? out : err).prefix(300)))
        }
        let text = json["result"] as? String ?? ""
        log("\(json["is_error"] as? Bool == true ? "error" : "ok") in \(Int(Date().timeIntervalSince(t0)))s, model \(model)\(json["is_error"] as? Bool == true ? ": \(text.prefix(300))" : "")")
        if json["is_error"] as? Bool == true {
            if text.localizedCaseInsensitiveContains("limit") { throw Failure.limit(text) }
            if text.localizedCaseInsensitiveContains("login") || text.localizedCaseInsensitiveContains("api key") { throw Failure.notSignedIn }
            throw Failure.failed(text.isEmpty ? "Claude stopped with an error." : text)
        }
        return text
    }

    /// Asks about local image files (photos of notes, outlines, whiteboards): Claude may only use Read,
    /// only in the folders holding those files.
    static func askAboutFiles(_ prompt: String, paths: [String], system: String, model: String = "sonnet", timeout: TimeInterval = 300) async throws -> String {
        guard let bin = binary else { throw Failure.notInstalled }
        let dirs = Array(Set(paths.map { ($0 as NSString).deletingLastPathComponent }))
        var args = ["-p", "--model", model, "--output-format", "json", "--tools", "Read", "--allowedTools", "Read", "--strict-mcp-config",
                    "--setting-sources", "", "--no-session-persistence", "--permission-mode", "dontAsk", "--system-prompt", system]
        for d in dirs { args += ["--add-dir", d] }
        let full = prompt + "\n\nFiles:\n" + paths.map { "- " + $0 }.joined(separator: "\n")
        let (out, err) = try await run(bin, args, stdin: full, timeout: timeout)
        guard let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { throw Failure.failed(String((err.isEmpty ? out : err).prefix(300))) }
        let text = json["result"] as? String ?? ""
        if json["is_error"] as? Bool == true { throw Failure.failed(text.isEmpty ? "Claude stopped with an error." : text) }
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
        guard let (out, err) = try? await run(bin, ["auth", "status"], stdin: nil, timeout: 15) else { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else {
            log("auth status unreadable: \(out.prefix(200)) \(err.prefix(200))")
            return nil
        }
        log("auth status: loggedIn=\(json["loggedIn"] ?? "?") method=\(json["authMethod"] ?? "?")")
        if json["loggedIn"] as? Bool == false { return Failure.notSignedIn.description }
        if let method = json["authMethod"] as? String, method != "claude.ai" { return "Claude Code is signed in with an API key. Sign in with your Claude plan instead." }
        return nil
    }

    private static func run(_ bin: String, _ args: [String], stdin: String?, timeout: TimeInterval) async throws -> (String, String) {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = args
            p.environment = childEnvironment()
            p.currentDirectoryURL = PlainPaths.directory
            let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
            p.standardOutput = outPipe
            p.standardError = errPipe
            p.standardInput = inPipe
            let lock = NSLock()
            var output = Data(), errors = Data(), finished = false
            outPipe.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; lock.lock(); output.append(d); lock.unlock() }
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
            do { try p.run() } catch { log("couldn't start \(bin): \(error)"); cont.resume(throwing: Failure.notInstalled); return }
            if let stdin { inPipe.fileHandleForWriting.write(Data(stdin.utf8)) }
            try? inPipe.fileHandleForWriting.close()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                lock.lock(); let done = finished; finished = true; lock.unlock()
                guard !done else { return }
                p.terminate()
                log("timed out after \(Int(timeout))s")
                cont.resume(throwing: Failure.failed("Claude took longer than \(Int(timeout)) seconds."))
            }
        }
    }
}
