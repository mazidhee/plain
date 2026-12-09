import Foundation

extension SelfTest {
    /// The model funnel on a fake `agy` (PLAIN_AGY) and a fake `claude` (PLAIN_CLAUDE) in a temp folder: which
    /// plan ai.json picks and the default without it, the model for each weight of call, the run's settings
    /// and stdin, reading the stream, every failure, usage lines, the quota check and the Claude fallback.
    /// Never runs the real CLIs.
    static func aiBackendChecks() {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("plain-agy-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let aiFile = PlainPaths.directory.appendingPathComponent("ai.json")
        let usageFile = PlainPaths.directory.appendingPathComponent("harness/usage.jsonl")
        defer {
            try? fm.removeItem(at: dir); try? fm.removeItem(at: aiFile)
            unsetenv("PLAIN_AGY"); unsetenv("PLAIN_CLAUDE")
        }
        try? fm.removeItem(at: aiFile)
        func write(_ name: String, _ text: String) { try? text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        func read(_ name: String) -> String { (try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)) ?? "" }
        func setAI(_ json: String?) { if let json { try? json.write(to: aiFile, atomically: true, encoding: .utf8) } else { try? fm.removeItem(at: aiFile) } }

        // A fake agy: answers by the mode file, keeps its arguments, folder and stdin, and notes cleaned conversations.
        let agy = dir.appendingPathComponent("agy")
        write("agy", #"""
        #!/bin/sh
        d=$(dirname "$0")
        case "$1" in
          conversations) echo "$4" >> "$d/cleaned"; exit 0 ;;
          usage) cat "$d/usage"; exit 0 ;;
        esac
        printf '%s\n' "$@" > "$d/args"; pwd -P > "$d/cwd"; cat > "$d/stdin"
        env > "$d/env"
        case "$(cat "$d/mode")" in
          ok)
            printf '%s\n' '{"event":"init","conversation_id":"c0ffee00-1111-2222-3333-444455556666","init":{"cwd":"x","tools":[],"permission_mode":"request-review"}}'
            printf '%s\n' '{"event":"step_update","step_update":{"conversation_id":"c0ffee00-1111-2222-3333-444455556666","step_index":1,"state":"DONE","step_type":"agent_response","text_delta":"partial"}}'
            printf '%s\n' '{"event":"result","result":{"conversation_id":"c0ffee00-1111-2222-3333-444455556666","status":"SUCCESS","response":"Here: {\"word\": \"apple\", \"n\": 3}\n","duration_seconds":2.5,"num_turns":1,"usage":{"input_tokens":1000,"output_tokens":50,"thinking_tokens":20,"cache_read_tokens":400,"total_tokens":1050}}}' ;;
          json) printf '%s\n' '{"conversation_id":"","status":"SUCCESS","response":"plain envelope","duration_seconds":1,"num_turns":1,"usage":{"input_tokens":10,"output_tokens":2,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":12}}' ;;
          prose) printf '%s\n' '{"event":"result","result":{"conversation_id":"","status":"SUCCESS","response":"I would rather not.","duration_seconds":1,"num_turns":1,"usage":{"input_tokens":5,"output_tokens":4,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":9}}}' ;;
          auth) echo "Error: authentication required. Run 'agy' to log in, then retry." >&2; exit 1 ;;
          quota) printf '%s\n' '{"event":"result","result":{"conversation_id":"","status":"ERROR","response":"","error":"RESOURCE_EXHAUSTED: You have exhausted your capacity on this model.","duration_seconds":0,"num_turns":0,"usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0}}}'; exit 1 ;;
          broken) echo "Segmentation fault" >&2; exit 139 ;;
          canceled) printf '%s\n' '{"event":"result","result":{"conversation_id":"","status":"CANCELED","response":"","duration_seconds":0,"num_turns":0,"usage":{}}}' ;;
        esac
        """#)
        let claude = dir.appendingPathComponent("claude")
        write("claude", #"""
        #!/bin/sh
        d=$(dirname "$0")
        printf '%s\n' "$@" > "$d/claude-args"; cat > /dev/null
        printf '%s\n' '{"type":"result","is_error":false,"result":"from claude","usage":{"input_tokens":7,"output_tokens":3}}'
        """#)
        _ = try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agy.path)
        _ = try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        setenv("PLAIN_AGY", agy.path, 1)
        setenv("PLAIN_CLAUDE", claude.path, 1)

        func ask(_ mode: String, model: String = "opus", purpose: String = "test") -> Result<String, Error> {
            write("mode", mode)
            return wait { do { return .success(try await ClaudeCLI.ask("Plan my day.", system: "Answer with JSON.", model: model, timeout: 20, purpose: purpose)) } catch { return .failure(error) } }
        }
        func failure(_ r: Result<String, Error>) -> ClaudeCLI.Failure? { if case .failure(let e) = r { return e as? ClaudeCLI.Failure }; return nil }

        // Which plan: no file is Antigravity on Neon Medium; Claude only when asked; junk falls back.
        check(ClaudeCLI.config == .init(backend: .antigravity, model: "gemini-4-neon-medium") && ClaudeCLI.binary == agy.path,
              "ai: no ai.json means Antigravity with Gemini 4 Neon Medium")
        setAI(#"{"backend": "claude"}"#)
        check(ClaudeCLI.config == .init(backend: .claude, model: "gemini-4-neon-medium") && ClaudeCLI.binary == claude.path, "ai: ai.json can choose Claude Code")
        setAI(#"{"backend": "openai", "model": "gemini-4-neon-high"}"#)
        check(ClaudeCLI.config == .init(backend: .antigravity, model: "gemini-4-neon-high"), "ai: an unknown backend is Antigravity, the model kept")
        setAI(#"{"model": "gemini 4; rm -rf"}"#)
        check(ClaudeCLI.config.model == "gemini-4-neon-medium", "ai: an odd model name falls back to Neon Medium")
        setAI("not json")
        check(ClaudeCLI.config.backend == .antigravity, "ai: a broken ai.json is Antigravity")
        setAI(nil)

        // The weight of each call on the configured model.
        let m = { (c: String, cfg: String) in ClaudeCLI.agyModel(for: c, configured: cfg) }
        check(m("haiku", "gemini-4-neon-medium") == "gemini-4-neon-low" && m("sonnet", "gemini-4-neon-medium") == "gemini-4-neon-medium"
              && m("opus", "gemini-4-neon-medium") == "gemini-4-neon-medium" && m("default", "gemini-4-neon-medium") == "gemini-4-neon-medium",
              "ai: by default haiku-class calls go Neon Low, the rest Neon Medium")
        check(m("opus", "gemini-4-neon-high") == "gemini-4-neon-high" && m("sonnet", "gemini-4-neon-high") == "gemini-4-neon-medium" && m("haiku", "gemini-4-neon-high") == "gemini-4-neon-low",
              "ai: with Neon High chosen, opus/sonnet/haiku are High/Medium/Low")
        check(m("sonnet", "gemini-4-neon-low") == "gemini-4-neon-low" && m("opus", "gemini-4-carbon-high") == "gemini-4-carbon-high",
              "ai: never above the chosen level, and the chosen family is kept")
        check(m("gemini-4-hydrogen-low", "gemini-4-neon-medium") == "gemini-4-hydrogen-low" && m("haiku", "gemini-3.1-pro") == "gemini-3.1-pro",
              "ai: a full Gemini id passes through; a model without a level is used as is")
        check(m("opus", "gemini-4-neon-medium").hasPrefix("gemini") && m("haiku", "claude-opus-5-5-high") == "claude-opus-5-5-low",
              "ai: Claude through agy only when ai.json names it")

        // The run's settings: no tools; reading only the folder it's given.
        let plainSettings = ClaudeCLI.agySettings()
        let fileSettings = ClaudeCLI.agySettings(readable: ["/tmp/x"])
        check(["command(*)", "write_file(*)", "read_file(*)", "mcp(*)", "read_url(*)", "execute_url(*)", "download_url(*)"].allSatisfy(plainSettings.contains)
              && plainSettings.contains("\"useG1Credits\":false") && plainSettings.contains("request-review"),
              "ai: one-shot calls deny every tool and never spend credits", plainSettings)
        check(fileSettings.contains("read_file(/tmp/x)") && !fileSettings.contains("read_file(*)") && fileSettings.contains("write_file(*)"),
              "ai: a files call may read its own folder only", fileSettings)

        // No API key ever reaches the CLI.
        setenv("GEMINI_API_KEY", "k1", 1); setenv("GOOGLE_API_KEY", "k2", 1); setenv("GOOGLE_GENAI_USE_VERTEXAI", "1", 1)
        let env = ClaudeCLI.childEnvironment()
        check(env["GEMINI_API_KEY"] == nil && env["GOOGLE_API_KEY"] == nil && env["GOOGLE_GENAI_USE_VERTEXAI"] == nil && env["PATH"] != nil,
              "ai: Gemini and Google API keys are stripped")

        // A good run: the stream's result, the model for the call, the prompt on stdin and never in the arguments.
        try? fm.removeItem(at: usageFile)
        let ok = ask("ok", model: "haiku", purpose: "triage")
        unsetenv("GEMINI_API_KEY"); unsetenv("GOOGLE_API_KEY"); unsetenv("GOOGLE_GENAI_USE_VERTEXAI")
        let args = read("args").split(separator: "\n").map(String.init)
        let stdin = read("stdin")
        check((try? ok.get()) == "Here: {\"word\": \"apple\", \"n\": 3}\n", "ai: the stream's result is the answer", "\(ok)")
        check(args.contains("gemini-4-neon-low") && args.contains("stream-json") && args.contains("--disable-slash-commands")
              && !args.contains("-p") && !args.contains { $0.contains("Plan my day") },
              "ai: haiku-class call on Neon Low, prompt kept out of the arguments", args.joined(separator: " "))
        let line = (try? JSONSerialization.jsonObject(with: Data(stdin.utf8)) as? [String: Any]) ?? [:]
        let content = ((line["message"] as? [String: Any])?["content"] as? String) ?? ""
        check(line["event"] as? String == "user" && content.hasPrefix("<instructions>\nAnswer with JSON.") && content.hasSuffix("Plan my day."),
              "ai: one user message on stdin, instructions first", stdin)
        check(read("cwd").trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("/antigravity-workspace"), "ai: runs in its own empty folder", read("cwd"))
        check(!read("env").contains("GEMINI_API_KEY") && !read("env").contains("GOOGLE_API_KEY"), "ai: the child never sees an API key")
        let usage = (try? String(contentsOf: usageFile, encoding: .utf8))?.split(separator: "\n").last.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
        check(usage["model"] as? String == "gemini-4-neon-low" && usage["purpose"] as? String == "triage" && usage["input_tokens"] as? Int == 600
              && usage["output_tokens"] as? Int == 50 && usage["cache_read_input_tokens"] as? Int == 400 && usage["cost_usd"] as? Double == 0
              && usage["duration_ms"] as? Int == 2500 && usage["error"] as? Bool == false,
              "ai: usage line from agy's counts (cache reads apart, thinking inside output, no cost)", "\(usage)")
        var cleaned = ""
        for _ in 0..<40 where !cleaned.contains("c0ffee00") { Thread.sleep(forTimeInterval: 0.05); cleaned = read("cleaned") }
        check(cleaned.contains("c0ffee00-1111-2222-3333-444455556666"), "ai: the answered conversation is deleted from agy's history")

        // JSON answers, the json envelope too.
        write("mode", "ok")
        struct Word: Decodable { var word: String; var n: Int }
        let w = wait { try? await ClaudeCLI.askJSON("x", system: "y", as: Word.self, model: "sonnet") }
        check(w?.word == "apple" && w?.n == 3 && read("args").contains("gemini-4-neon-medium"), "ai: askJSON decodes the answer; sonnet-class runs on Neon Medium")
        check((try? ask("json").get()) == "plain envelope", "ai: a plain json envelope is read too")
        write("mode", "prose")
        let bad = wait { () -> ClaudeCLI.Failure? in do { _ = try await ClaudeCLI.askJSON("x", system: "y", as: Word.self); return nil } catch { return error as? ClaudeCLI.Failure } }
        if case .badAnswer? = bad { check(true, "ai: prose where JSON was asked is a bad answer") } else { check(false, "ai: prose where JSON was asked is a bad answer", "\(String(describing: bad))") }

        // Failures map to the existing cases, worded for Antigravity and Google.
        check(failure(ask("auth")) == .notSignedIn, "ai: signed out is notSignedIn")
        check(ClaudeCLI.Failure.notSignedIn.description.contains("Sign in to Antigravity") && ClaudeCLI.Failure.notSignedIn.description.contains("agy"),
              "ai: the sign-in message names Antigravity and agy")
        if case .limit(let why)? = failure(ask("quota")) {
            check(why.contains("RESOURCE_EXHAUSTED") && ClaudeCLI.Failure.limit(why).description.contains("Google AI plan"), "ai: a spent quota is limit, named as the Google plan")
        } else { check(false, "ai: a spent quota is limit") }
        if case .failed(let why)? = failure(ask("broken")) { check(why.contains("Segmentation"), "ai: a crash is failed with its words") } else { check(false, "ai: a crash is failed") }
        if case .failed(let why)? = failure(ask("canceled")) { check(why.contains("CANCELED"), "ai: a non-SUCCESS status without words is failed") } else { check(false, "ai: a canceled run is failed") }
        setenv("PLAIN_AGY", dir.appendingPathComponent("missing-agy").path, 1)
        check(failure(ask("ok")) == .notInstalled && ClaudeCLI.Failure.notInstalled.description.contains("Antigravity"), "ai: no agy is notInstalled")
        setenv("PLAIN_AGY", agy.path, 1)
        check(ClaudeCLI.agyFailure("⚠ Your AI credits balance is too low to continue.").map { if case .limit = $0 { return true } else { return false } } == true,
              "ai: spent Antigravity credits are a spent plan")
        check(ClaudeCLI.agyFailure("Print mode: not logged in and no controlling terminal; cannot complete interactive login") == .notSignedIn
              && ClaudeCLI.agyFailure("429 Too Many Requests: rate limit") != nil && ClaudeCLI.agyFailure("model is busy") == nil,
              "ai: agy's own words for signed out and quota")

        // Private topics stay off the stdin too.
        write("mode", "ok")
        _ = wait { try? await ClaudeCLI.ask("Brief.\n\nMail:\n- Kenny: lunch\n- recruiter@bofa.com: offer letter", system: "s", timeout: 20) }
        check(!read("stdin").contains("offer letter") && read("stdin").contains("Kenny"), "ai: a private topic is left out of agy's prompt")

        // Quota and sign-in from `agy usage`.
        let usageJSON = { (five: Double) in #"{"conversation_id":"","status":"SUCCESS","response":"","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.97,"reset_time":"2026-12-12T15:57:16Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":"# + "\(five)" + #","reset_time":"2026-12-05T20:57:16Z"}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}"# }
        write("usage", usageJSON(0.88))
        check(wait { await ClaudeCLI.status(fresh: true) } == nil && ClaudeCLI.lastQuota.count == 3 && ClaudeCLI.lastQuota.first?.remaining == 0.97,
              "ai: quota left means ready, and the buckets are kept", "\(ClaudeCLI.lastQuota)")
        check(ClaudeCLI.lastQuota.last?.reset == nil, "ai: an unset reset time (1970) is no reset")
        write("usage", usageJSON(0))
        let spent = wait { await ClaudeCLI.status(fresh: true) } ?? ""
        check(spent.contains("five-hour limit is used up") && spent.contains("Google AI plan"), "ai: a spent five-hour Gemini quota is reported", spent)
        check(wait { await ClaudeCLI.status() } == spent, "ai: the quota read is cached")
        check(ClaudeCLI.quotaProblem(ClaudeCLI.lastQuota, model: "claude-opus-5-5-high") == nil, "ai: Claude-through-agy reads its own group")
        write("usage", "Error: authentication required. Run 'agy' to log in, then retry.")
        check(wait { await ClaudeCLI.status(fresh: true) } == ClaudeCLI.Failure.notSignedIn.description(for: .antigravity), "ai: usage refused for sign-in is notSignedIn")
        write("usage", "something else")
        check(wait { await ClaudeCLI.status(fresh: true) } == nil, "ai: an unreadable usage is unknown, not down")

        // Claude Code when chosen: the fake claude answers and agy isn't run.
        setAI(#"{"backend": "claude", "model": "gemini-4-neon-high"}"#)
        try? fm.removeItem(at: dir.appendingPathComponent("args"))
        let viaClaude = wait { try? await ClaudeCLI.ask("hi", system: "s", model: "sonnet", timeout: 20) }
        check(viaClaude == "from claude" && read("claude-args").contains("sonnet") && read("claude-args").contains("--no-session-persistence") && read("args").isEmpty,
              "ai: with Claude chosen, claude -p answers on its own model names and agy isn't run")
        check(ClaudeCLI.Failure.notSignedIn.description.contains("Claude Code") && Planner.plainError(ClaudeCLI.Failure.limit("x")).contains("Claude plan"),
              "ai: with Claude chosen, messages name Claude")
        setAI(nil)
        check(Planner.plainError(ClaudeCLI.Failure.limit("x")).contains("Google AI plan"), "ai: by default, messages name the Google plan")
    }
}
