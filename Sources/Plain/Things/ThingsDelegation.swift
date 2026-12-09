import Foundation

/// Things 4 ↔ Plain two-way task delegation ("For me" vs. "For Plain").
///
/// Things 4 stays standalone and fast; Plain recognizes any Things 4 task marked for the agent via:
///   1. Explicit Things 4 API field `assignee: "plain" | "agent" | "wren"`, OR
///   2. Tag matching `plain`, `wren`, `agent`, `for plain`, `delegate` (any case), OR
///   3. Title prefix `[Plain]` or `@plain`.
///
/// When detected, Plain runs the task through its safety-walled `AgentRuntime`, streams progress &
/// checklists back into Things 4 (`PATCH /tasks/{id}`), logs time (`POST /tasks/{id}/time`), routes
/// any Tier-2/Tier-3 sends or payments to `Needs You`, and marks the task complete or waiting.
enum ThingsDelegation {
    struct Run: Codable, Equatable, Identifiable {
        enum State: String, Codable { case queued, running, awaitingApproval = "awaiting_approval", done, failed }
        var id: String              // Things task id
        var title: String
        var context: String?
        var notes: String
        var state: State
        var startedAt: Date
        var updatedAt: Date
        var steps: [String] = []
        var summary: String = ""
        var approvalIDs: [String] = []
    }

    static let agentTags: Set<String> = ["plain", "wren", "agent", "for plain", "delegate", "for-plain"]
    static var storeURL: URL { PlainPaths.file("delegated-tasks.json") }

    static func load() -> [Run] { JSONFiles.load([Run].self, from: storeURL) ?? [] }
    static func save(_ runs: [Run]) { JSONFiles.save(Array(runs.prefix(100)), to: storeURL) }

    /// Whether a Things 4 task is assigned to Plain instead of the owner ("For Plain" vs "For me").
    static func isDelegated(_ task: ThingsTask) -> Bool {
        if let a = task.assignee?.lowercased(), ["plain", "wren", "agent"].contains(a) { return true }
        if task.tags.contains(where: { agentTags.contains($0.lowercased().trimmingCharacters(in: .whitespaces)) }) { return true }
        let low = task.title.lowercased().trimmingCharacters(in: .whitespaces)
        return low.hasPrefix("[plain]") || low.hasPrefix("@plain ") || low.hasPrefix("[wren]")
    }

    static func isDelegated(_ todo: PlannerTodo) -> Bool {
        if let a = todo.assignee?.lowercased(), ["plain", "wren", "agent"].contains(a) { return true }
        if todo.tags.contains(where: { agentTags.contains($0.lowercased().trimmingCharacters(in: .whitespaces)) }) { return true }
        let low = todo.title.lowercased().trimmingCharacters(in: .whitespaces)
        return low.hasPrefix("[plain]") || low.hasPrefix("@plain ") || low.hasPrefix("[wren]")
    }

    /// Clean instruction title with `[Plain]` / `@plain` prefix stripped.
    static func cleanTitle(_ title: String) -> String {
        title.replacingOccurrences(of: #"^(?i)(\[plain\]|\[wren\]|@plain)\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Finds open Things tasks delegated to Plain that haven't already run (or are not currently running/done).
    static func newlyDelegated(in tasks: [ThingsTask], existing: [Run] = load()) -> [ThingsTask] {
        let handled = Set(existing.filter { $0.state == .running || $0.state == .done || $0.state == .awaitingApproval }.map(\.id))
        return tasks.filter { isDelegated($0) && !handled.contains($0.id) }
    }

    /// Splits a Things task list into personal ("For me") and agent-owned ("For Plain") tasks.
    static func partition(_ todos: [PlannerTodo]) -> (forMe: [PlannerTodo], forPlain: [PlannerTodo]) {
        var me: [PlannerTodo] = [], agent: [PlannerTodo] = []
        for t in todos { if isDelegated(t) { agent.append(t) } else { me.append(t) } }
        return (me, agent)
    }

    /// Records or updates a delegated task run.
    @discardableResult
    static func upsert(_ run: Run) -> [Run] {
        var all = load()
        if let i = all.firstIndex(where: { $0.id == run.id }) { all[i] = run } else { all.insert(run, at: 0) }
        save(all)
        return all
    }

    /// Builds the focused standalone prompt for a delegated Things 4 task.
    static func prompt(for task: ThingsTask, now: Date = Date()) -> String {
        let title = cleanTitle(task.title)
        var lines = [
            "Delegated task from Things 4 (id=\(task.id)) — assigned to Plain.",
            "Now: \(Day.key(now)) \(Day.hhmm(now)).",
            "Task: \(title)",
        ]
        if let ctx = task.context, !ctx.isEmpty { lines.append("Project/Area: \(ctx)") }
        if !task.notes.isEmpty { lines.append("Notes:\n\(task.notes)") }
        lines.append("""
        Work through this task thoroughly using your tools:
        - Keep the owner updated via todo_update(id: "\(task.id)", progress: "...") as you hit milestones.
        - Never send emails, messages, or payments directly: stage them via mail_draft / teams_draft / payment_request so they wait in Needs You.
        - When finished (and nothing is waiting on approval), mark it done via todo_update(id: "\(task.id)", complete: true) or state: "waiting" if an approval is pending.
        - Reply with a crisp 2–4 line summary of what you did, any files/drafts created, and anything awaiting approval.
        """)
        return lines.joined(separator: "\n")
    }

    /// Executes a delegated Things 4 task safely through Plain's `agentTurn` (with SafetyGate wall enabled)
    /// and syncs status + summary back to Things 4.
    @discardableResult
    static func execute(_ task: ThingsTask, planner: Planner) async -> Run {
        let now = Date()
        var run = Run(id: task.id, title: cleanTitle(task.title), context: task.context, notes: task.notes,
                      state: .running, startedAt: now, updatedAt: now)
        upsert(run)
        _ = try? await planner.things.request("PATCH", "/tasks/\(task.id)", body: ["state": "in-progress"])
        do {
            let (answer, steps) = try await planner.agentTurn(prompt(for: task, now: now), rounds: 10)
            let pendingApprovals = PlainDB.shared.listApprovals(status: .pending, limit: 10)
                .filter { $0.createdAt >= now }
                .map(\.id)
            run.steps = steps
            run.summary = answer.reply
            run.approvalIDs = pendingApprovals
            run.state = pendingApprovals.isEmpty ? .done : .awaitingApproval
            run.updatedAt = Date()
            upsert(run)

            let elapsedMin = max(1, Int(Date().timeIntervalSince(now) / 60))
            _ = try? await planner.things.addTime(task.id, ["minutes": elapsedMin, "note": "Plain: \(String(answer.reply.prefix(120)))"])
            if run.state == .awaitingApproval {
                _ = try? await planner.things.request("PATCH", "/tasks/\(task.id)", body: ["state": "waiting"])
            }
            await MainActor.run {
                planner.notify(
                    id: "delegate-\(task.id)",
                    title: run.state == .awaitingApproval ? "Plain needs your OK: \(run.title)" : "Plain finished: \(run.title)",
                    body: String(run.summary.prefix(180)),
                    action: run.state == .awaitingApproval ? "plain://needs-you" : "plain://plan"
                )
            }
            return run
        } catch {
            run.state = .failed
            run.summary = "Stopped: \(error)"
            run.updatedAt = Date()
            upsert(run)
            return run
        }
    }
}
