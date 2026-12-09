import Foundation

/// Frontier subscription-only agent harness for Plain.
/// Replaces flat 90-tool prompt dumps and cold-restarted text loops with:
/// 1. Domain-scoped progressive tool discovery (`ToolRouter` + `tool_search` on demand)
/// 2. Context micro-compaction (keeps recent tool results raw; compacts bulky earlier results)
/// 3. Persistent multi-turn `agy` stream-json session (warm KV cache across tool rounds) with graceful fallback
/// 4. Strict `--json-schema` enforcement + cancellation (`RunCancel`) + live progress callbacks
enum AgentRuntime {
    enum ToolDomain: String, CaseIterable, Hashable {
        case core, planning, comms, school, work, files, browser, memory, system
    }

    /// Maps every tool into its domain(s) so turns carry ~18–28 focused tools instead of all 90+.
    static func domain(of tool: String) -> ToolDomain {
        switch tool {
        case "get_day", "look_at_day", "list_todos", "tick_todo", "add_todo", "todo_update",
             "delegated_tasks", "run_delegated_task", "reconcile_tasks", "reconcile_apply",
             "search_everything", "open_loops", "track_loop", "resolve_loop", "recent_actions",
             "undo_action", "pending_approvals", "tool_search", "remember", "who_is", "remember_person":
            return .core
        case "calendar_range", "add_event", "move_event", "delete_event", "move_block", "remove_block",
             "set_day", "place_day", "plan_day", "plan_range", "plan_month", "plan_proposal", "plan_apply",
             "plan_changes", "plan_recheck", "plan_dismiss", "capture_accept", "capture_dismiss",
             "workload", "carry_over", "day_review", "brief", "weekly_brief", "add_routine", "set_goal", "meal_plan",
             "check_back", "cancel_check_back", "save_brief", "save_recap",
             "calibration", "study_rebalance", "morning_questions", "slot_personal", "check_slip", "context_check", "prep_next":
            return .planning
        case "mail_waiting", "inbox", "search_mail", "read_email", "mail_draft", "mail_send",
             "teams_messages", "teams_draft", "teams_send",
             "whatsapp_contacts", "whatsapp_read", "whatsapp_photos", "whatsapp_files",
             "whatsapp_search", "whatsapp_recent", "whatsapp_send", "whatsapp_download", "my_messages":
            return .comms
        case "school", "school_file", "set_course", "skip_class", "class_schedule", "class_news",
             "whatsapp_chats", "set_class_channel", "study", "study_now":
            return .school
        case "claude_sessions", "search_code_sessions", "worked_on", "my_work", "code_handoff", "code_jobs", "mac_context":
            return .work
        case "files_list", "tidy_plan", "tidy_apply", "tidy_undo", "files_rename", "files_rename_undo",
             "docs_learn", "docs_recall", "docs_read", "media_transcribe":
            return .files
        case "browser_tabs", "browser_open", "browser_read", "browser_do", "web_look", "web_act":
            return .browser
        case "recall":
            return .memory
        default:
            return .system
        }
    }

    /// Classifies a prompt into active tool domains using fast deterministic intent signals.
    static func activeDomains(for text: String) -> Set<ToolDomain> {
        let t = text.lowercased()
        var out: Set<ToolDomain> = [.core]
        let rules: [(ToolDomain, [String])] = [
            (.planning, ["plan", "day", "week", "month", "calendar", "schedule", "block", "event", "meeting", "move ", "reschedule",
                         "tomorrow", "today", "free time", "workload", "routine", "goal", "meal", "brief", "review", "carry", "sleep", "alarm", "check-back", "laundry", "errand"]),
            (.comms, ["mail", "email", "inbox", "reply", "draft", "send", "whatsapp", "teams", "message", "text ", "ping", "chat with", "follow up"]),
            (.school, ["school", "class", "lecture", "exam", "test", "course", "ecn", "study", "tide", "syllabus", "outline", "assignment", "timetable", "semester", "cgpa", "grade"]),
            (.work, ["work", "rank", "claude", "code", "repo", "commit", "git", "session", "mac", "worked on", "what was i doing", "handoff"]),
            (.files, ["file", "folder", "download", "desktop", "document", "pdf", "tidy", "rename", "organize", "organise", "transcribe", "recording", "video", "drive"]),
            (.browser, ["http://", "https://", "www.", "website", "browser", "ardia", "dia", "portal", "tab", "click", "open page", "google drive"]),
            (.memory, ["remember", "yesterday", "last week", "note", "recall", "forgot", "history"]),
            (.system, ["alarm", "wake", "awake", "health", "diagnose", "ritual", "alert", "job", "status"]),
        ]
        for (dom, keys) in rules where keys.contains(where: { t.contains($0) }) {
            out.insert(dom)
        }
        // Planning queries always benefit from school + work awareness (classes, Tide, Rank).
        if out.contains(.planning) { out.insert(.school); out.insert(.work) }
        // If nothing specific matched (general chat / check-in), include planning + comms.
        if out.count == 1 { out.insert(.planning); out.insert(.comms) }
        return out
    }

    /// Builds a focused tool catalog for the turn, plus a compact index of deferred domains discoverable via `tool_search`.
    static func scopedCatalog(for prompt: String, planner: Planner, extraTools: Set<String> = []) -> String {
        let domains = activeDomains(for: prompt)
        let selected = WrenTools.all.filter { domains.contains(domain(of: $0.name)) || extraTools.contains($0.name) }
        let deferred = WrenTools.all.filter { !domains.contains(domain(of: $0.name)) && !extraTools.contains($0.name) }
        var lines = selected.map { t in
            t.signature + (t.unavailable(planner).map { " (unavailable: \($0))" } ?? "")
        }
        if !deferred.isEmpty {
            let names = deferred.map(\.name).joined(separator: ", ")
            lines.append("- More tools available on demand via tool_search(query): \(names)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Context Micro-Compaction

    struct ToolRound {
        var round: Int
        var entries: [(tool: String, args: String, ok: Bool, text: String)]
    }

    /// Formats prior tool rounds for the model: keeps the latest round verbatim and micro-compacts
    /// older bulky outputs (> `maxOldChars`) so context stays crisp across long trajectories.
    static func formatHistory(_ rounds: [ToolRound], maxOldChars: Int = 900) -> String {
        guard !rounds.isEmpty else { return "" }
        let lastIndex = rounds.count - 1
        return rounds.enumerated().map { idx, r in
            let isRecent = idx == lastIndex
            let body = r.entries.map { e in
                let content: String
                if isRecent || e.text.count <= maxOldChars {
                    content = e.text
                } else {
                    let head = String(e.text.prefix(maxOldChars / 2))
                    let tail = String(e.text.suffix(220))
                    content = "\(head)\n… [compacted \(e.text.count - maxOldChars / 2 - 220) chars from earlier round \(r.round + 1)] …\n\(tail)"
                }
                return "\(e.tool)(\(e.args)) → \(e.ok ? "OK" : "FAILED"): \(content)"
            }.joined(separator: "\n\n")
            return "Round \(r.round + 1) results:\n\(body)"
        }.joined(separator: "\n\n")
    }

    // MARK: - Strict Structured Turn Schema (for `agy --json-schema`)

    static let turnSchema: String = {
        let s: [String: Any] = [
            "type": "object",
            "properties": [
                "reply": ["type": "string"],
                "why": ["type": "string"],
                "actions": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "tool": ["type": "string"],
                            "args": ["type": "object"],
                        ],
                        "required": ["tool", "args"],
                    ],
                ],
                "remember": ["type": "array", "items": ["type": "string"]],
            ],
            "required": ["reply"],
        ]
        return (try? JSONSerialization.data(withJSONObject: s, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }()

    // MARK: - Persistent Multi-Turn `agy` Session

    /// Keeps one `agy --input-format stream-json --output-format stream-json` process open across tool rounds
    /// so the conversation stays warm in-process instead of paying cold spawn cost on every round.
    final class PersistentAgySession: @unchecked Sendable {
        private let process = Process()
        private let inPipe = Pipe()
        private let outPipe = Pipe()
        private let errPipe = Pipe()
        private let lock = NSLock()
        private var lineBuffer = Data()
        private var pendingResult: CheckedContinuation<[String: Any], Error>?
        // Bumped for each request, so a timeout or Stop handler left over from an earlier round
        // can only abort the request it was set up for.
        private var generation = 0
        private var onDelta: ((String) -> Void)?
        private var conversationID: String?
        private var closed = false
        private let model: String
        private let purpose: String
        private let bin: String

        init?(model: String, purpose: String = "chat", jsonSchema: String? = nil) {
            guard let bin = ClaudeCLI.agyBinary else { return nil }
            self.bin = bin
            self.model = model
            self.purpose = purpose
            process.executableURL = URL(fileURLWithPath: bin)
            process.arguments = ClaudeCLI.agyArguments(model: model, readable: [], jsonSchema: jsonSchema)
            process.environment = ClaudeCLI.childEnvironment()
            process.currentDirectoryURL = ClaudeCLI.agyWorkspace
            process.standardInput = inPipe
            process.standardOutput = outPipe
            process.standardError = errPipe

            outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                self?.consume(h.availableData)
            }
            process.terminationHandler = { [weak self] _ in
                self?.handleTermination()
            }
            do { try process.run() } catch { return nil }
        }

        deinit { close() }

        func send(_ content: String, timeout: TimeInterval = 180, onDelta: ((String) -> Void)? = nil,
                  cancel: ClaudeCLI.RunCancel? = nil) async throws -> String {
            let safe = ClaudeCLI.outgoing(content)
            let started = Date()
            let result: [String: Any] = try await withCheckedThrowingContinuation { cont in
                lock.lock()
                if closed || !process.isRunning {
                    lock.unlock()
                    cont.resume(throwing: ClaudeCLI.Failure.failed("Antigravity session ended."))
                    return
                }
                self.pendingResult = cont
                self.onDelta = onDelta
                self.generation += 1
                let gen = self.generation
                lock.unlock()

                cancel?.onCancel { [weak self] in
                    self?.abort(ClaudeCLI.Failure.failed("Stopped."), generation: gen)
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                    self?.abort(ClaudeCLI.Failure.failed("Antigravity took longer than \(Int(timeout)) seconds."), generation: gen)
                }

                let payload: [String: Any] = ["event": "user", "message": ["content": safe]]
                if let data = try? JSONSerialization.data(withJSONObject: payload) {
                    inPipe.fileHandleForWriting.write(data + Data("\n".utf8))
                }
            }
            ClaudeCLI.recordUsage(result, model: model, purpose: purpose, started: started)
            if let id = result["conversation_id"] as? String, !id.isEmpty { conversationID = id }
            let status = result["status"] as? String ?? ""
            let text = result["response"] as? String ?? ""
            let err = result["error"] as? String ?? ""
            guard status == "SUCCESS" else {
                let why = err.isEmpty ? text : err
                if let f = ClaudeCLI.agyFailure(why) { throw f }
                throw ClaudeCLI.Failure.failed(why.isEmpty ? "Antigravity stopped (\(status))." : String(why.prefix(300)))
            }
            return text
        }

        private func consume(_ data: Data) {
            guard !data.isEmpty else { return }
            lock.lock()
            lineBuffer.append(data)
            var lines: [Data] = []
            while let nl = lineBuffer.firstIndex(of: 0x0A) {
                lines.append(Data(lineBuffer[lineBuffer.startIndex..<nl]))
                lineBuffer.removeSubrange(lineBuffer.startIndex...nl)
            }
            let deltaCB = onDelta
            lock.unlock()

            for line in lines {
                guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                if let cid = obj["conversation_id"] as? String, !cid.isEmpty {
                    lock.lock(); conversationID = cid; lock.unlock()
                }
                switch obj["event"] as? String {
                case "step_update":
                    if let step = obj["step_update"] as? [String: Any], let d = step["text_delta"] as? String, !d.isEmpty {
                        deltaCB?(d)
                    }
                case "result":
                    if let res = obj["result"] as? [String: Any] {
                        lock.lock()
                        let cont = pendingResult
                        pendingResult = nil
                        onDelta = nil
                        lock.unlock()
                        cont?.resume(returning: res)
                    }
                default: break
                }
            }
        }

        private func abort(_ error: Error, generation gen: Int) {
            lock.lock()
            guard gen == generation else { lock.unlock(); return }
            let cont = pendingResult
            pendingResult = nil
            onDelta = nil
            lock.unlock()
            if cont != nil {
                close()
                cont?.resume(throwing: error)
            }
        }

        private func handleTermination() {
            outPipe.fileHandleForReading.readabilityHandler = nil
            lock.lock()
            closed = true
            let cont = pendingResult
            pendingResult = nil
            onDelta = nil
            lock.unlock()
            cont?.resume(throwing: ClaudeCLI.Failure.failed("Antigravity closed unexpectedly."))
        }

        func close() {
            lock.lock()
            if closed { lock.unlock(); return }
            closed = true
            let cid = conversationID
            conversationID = nil
            lock.unlock()
            outPipe.fileHandleForReading.readabilityHandler = nil
            try? inPipe.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            // Clean up ephemeral conversation from agy history.
            if let cid, cid.range(of: #"^[A-Za-z0-9-]{8,80}$"#, options: .regularExpression) != nil {
                let binary = bin
                Task.detached(priority: .utility) {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: binary)
                    p.arguments = ["conversations", "clean", "--yes", cid]
                    p.environment = ClaudeCLI.childEnvironment()
                    p.currentDirectoryURL = ClaudeCLI.agyWorkspace
                    p.standardOutput = FileHandle.nullDevice
                    p.standardError = FileHandle.nullDevice
                    try? p.run()
                }
            }
        }
    }
}
