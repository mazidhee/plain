import Foundation

/// Cross-agent & cross-app Task Reconciliation Engine.
///
/// Inspects every open Things 4 task against real work evidence across the entire Mac —
/// Sent Mail, GitHub PRs/comments/reviews, Git commits & worktrees, Antigravity, Codex,
/// Claude Code, Plain's own bots/delegated runs, Terminal, Browser, and Files — so Plain:
/// 1. Knows when a task was ALREADY finished (by you OR by another agent/subagent),
/// 2. Stops scheduling finished tasks onto your calendar,
/// 3. Ticks off `.verifiedDone` tasks in Things 4 when asked (`reconcile_apply`; an Undo entry in `PlainDB`),
/// 4. Surfaces `.likelyDone` items in Tasks & Needs You for 1-click confirmation.
enum TaskReconciler {
    enum Confidence: String, Codable, Comparable {
        case inProgress = "in_progress"
        case likelyDone = "likely_done"
        case verifiedDone = "verified_done"

        private var rank: Int {
            switch self {
            case .inProgress: return 1
            case .likelyDone: return 2
            case .verifiedDone: return 3
            }
        }
        static func < (lhs: Confidence, rhs: Confidence) -> Bool { lhs.rank < rhs.rank }
    }

    struct Match: Codable, Equatable, Identifiable {
        var id: String { todoID }
        var todoID: String
        var title: String
        var confidence: Confidence
        var reason: String
        var sources: [String]
        var evidenceAt: Date
        var autoTicked: Bool = false
    }

    /// Dismissed task IDs (user said "No, not done yet") so Plain doesn't re-flag them until newer evidence arrives.
    private static var dismissedURL: URL { PlainPaths.file("reconciler-dismissed.json") }
    static func dismissedMap() -> [String: Date] { JSONFiles.load([String: Date].self, from: dismissedURL) ?? [:] }
    static func dismiss(todoID: String, at: Date = Date()) {
        var m = dismissedMap()
        m[todoID] = at
        JSONFiles.save(m, to: dismissedURL)
    }

    /// Words in agent transcripts / git / mail that signal actual completion rather than mere browsing.
    private static let completionCues: [String] = [
        "done", "completed", "finished", "submitted", "sent", "merged", "pushed",
        "commented", "replied", "addressed", "resolved", "fixed", "shipped", "registered", "confirmed"
    ]
    private static let emailTaskCues: [String] = ["email", "mail", "submit", "send", "reply"]
    private static let prTaskCues: [String] = ["pr", "pull request", "comment", "review", "merge", "branch"]
    private static let agentSources: Set<String> = ["Antigravity", "Codex", "Claude Code", "Plain Agent"]

    private static let browserSources: Set<String> = ["Safari", "Ardia", "Zen", "Chrome", "Brave", "Arc"]
    private static let genericOnlyWords: Set<String> = ["organise", "organize", "clean", "read", "call", "email", "mail", "reply", "plan", "study", "notes", "files", "file", "list", "page", "site", "class", "school"]

    /// Assesses a single open Things 4 task against pre-gathered `WorkEvidence.Hit` items.
    static func assess(_ todo: PlannerTodo, against corpus: [WorkEvidence.Hit], dismissed: [String: Date] = [:]) -> Match? {
        let titleLow = todo.title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let baseKeywords = WorkEvidence.keywords(todo.title).filter { !genericOnlyWords.contains($0) }
        let extraKeywords = (todo.context.map { WorkEvidence.keywords($0) } ?? []).filter { !genericOnlyWords.contains($0) }
        let keywords = baseKeywords.isEmpty ? extraKeywords : baseKeywords
        guard !keywords.isEmpty else { return nil }

        let isEmailTask = emailTaskCues.contains { titleLow.contains($0) }
        let isPRTask = prTaskCues.contains { titleLow.contains($0) }
        // Single-keyword generic titles cannot match unless it's a direct Sent Mail / GitHub PR / exact title match.
        if keywords.count == 1 && !isEmailTask && !isPRTask && titleLow.count < 14 { return nil }

        let cutoff = dismissed[todo.id]
        var matched: [(hit: WorkEvidence.Hit, score: Int, strong: Bool)] = []

        for h in corpus {
            if let cutoff, h.when <= cutoff { continue }
            let t = h.text.lowercased()
            let overlap = keywords.filter { w in
                t.contains(w) || (w.count >= 6 && t.contains(w.prefix(5)))
            }
            let minNeeded: Int
            if isEmailTask && h.source == "Sent Mail" {
                minNeeded = 1
            } else if isPRTask && (h.source == "GitHub PR" || h.source == "git") {
                minNeeded = 1
            } else {
                minNeeded = max(2, min(3, keywords.count))
            }
            let exactHit = titleLow.count >= 14 && t.contains(titleLow)
            guard exactHit || overlap.count >= minNeeded else { continue }

            let hasCompletionCue = completionCues.contains { t.contains($0) }
            let strong: Bool =
                (h.source == "Sent Mail" && isEmailTask)
                || (h.source == "GitHub PR" && isPRTask && (t.contains("commented") || t.contains("reviewed") || t.contains("merged") || t.contains("authored")))
                || (h.source == "Plain Agent" && t.contains("[completed]"))
                || (agentSources.contains(h.source) && (exactHit || overlap.count >= 2) && hasCompletionCue)
                || (h.source == "git" && overlap.count >= 2)

            // Browser visits alone are only weak "in progress" context, never completion proof.
            if browserSources.contains(h.source) && !exactHit && overlap.count < 2 { continue }
            matched.append((h, overlap.count + (strong ? 3 : 0) + (exactHit ? 3 : 0), strong))
        }

        guard !matched.isEmpty else { return nil }
        matched.sort { a, b in a.score == b.score ? a.hit.when > b.hit.when : a.score > b.score }

        let uniqueSources = Array(Set(matched.map(\.hit.source))).sorted()
        let nonBrowserSources = uniqueSources.filter { !browserSources.contains($0) }
        let latest = matched.map(\.hit.when).max() ?? matched[0].hit.when
        let top = matched[0]

        let hasDirectProof = matched.contains { $0.strong }
        let hasMultiSourceCompletion = nonBrowserSources.count >= 2

        let confidence: Confidence
        if hasDirectProof {
            confidence = .verifiedDone
        } else if hasMultiSourceCompletion || (matched.count >= 2 && agentSources.contains(top.hit.source)) {
            confidence = .likelyDone
        } else {
            confidence = .inProgress
        }

        let snippet = ClaudeSessions.clean(top.hit.text, 95)
        let reason = "\(uniqueSources.joined(separator: " + ")) (\(Day.dayLabel(latest)) \(Day.hhmm(latest))): \"\(snippet)\""
        return Match(
            todoID: todo.id,
            title: todo.title,
            confidence: confidence,
            reason: reason,
            sources: uniqueSources,
            evidenceAt: latest,
            autoTicked: false
        )
    }

    /// Scans all open tasks against the local cross-agent corpus, newest/highest-confidence first.
    static func scan(_ todos: [PlannerTodo], days: Int = 5, corpus: [WorkEvidence.Hit]? = nil, now: Date = Date()) -> [Match] {
        let hits = corpus ?? WorkEvidence.corpus(days: days, now: now)
        let dismissed = dismissedMap()
        return todos
            .compactMap { assess($0, against: hits, dismissed: dismissed) }
            .sorted { a, b in a.confidence == b.confidence ? a.evidenceAt > b.evidenceAt : a.confidence > b.confidence }
    }

    /// With `autoTick`, ticks `.verifiedDone` tasks in Things 4 (only those in `ids` when given),
    /// recording an undoable Tier-1 action in `PlainDB`; returns all matches found (split between
    /// auto-ticked and remaining suggestions). Without it, only reports.
    @discardableResult
    static func reconcile(todos: [PlannerTodo], planner: Planner, autoTick: Bool = false, ids: Set<String>? = nil,
                          days: Int = 5, corpus: [WorkEvidence.Hit]? = nil, now: Date = Date()) async -> [Match] {
        let matches = scan(todos, days: days, corpus: corpus, now: now)
        guard autoTick else { return matches }
        let ticked = await tick(matches, only: ids, now: now) { try await planner.things.complete($0) }
        if ticked.contains(where: \.autoTicked) {
            WorkEvidence.invalidateCache()
            _ = await planner.refreshTodos()
        }
        return ticked
    }

    /// Ticks the `.verifiedDone` matches (only those in `ids` when given) through `complete`,
    /// recording each in the action journal with its Undo; nothing else is touched.
    static func tick(_ matches: [Match], only ids: Set<String>? = nil, db: PlainDB = .shared, now: Date = Date(),
                     complete: (String) async throws -> Void) async -> [Match] {
        var matches = matches
        for i in matches.indices where matches[i].confidence == .verifiedDone && (ids?.contains(matches[i].todoID) ?? true) {
            let m = matches[i]
            do {
                try await complete(m.todoID)
                matches[i].autoTicked = true
                db.recordAction(
                    tool: "reconcile_apply",
                    tier: SafetyGate.Tier.reversibleWrite.rawValue,
                    summary: "Auto-ticked \"\(m.title)\" (\(m.sources.joined(separator: ", ")))",
                    argsJSON: SafetyGate.canonicalJSON(["todo_id": m.todoID, "reason": m.reason]),
                    afterJSON: SafetyGate.canonicalJSON(["status": "completed"]),
                    inverseTool: "todo_update",
                    inverseArgsJSON: SafetyGate.canonicalJSON(["id": m.todoID, "state": "todo", "progress": "Reopened from Plain Undo"]),
                    now: now
                )
            } catch {
                ClaudeCLI.log("reconcile auto-tick failed for \(m.title): \(error)")
            }
        }
        return matches
    }
}
