import Foundation

extension SelfTest {
    /// Phase 5–6 + Cross-Agent Reconciliation verification:
    /// - Things 4 ↔ Plain two-way delegation ("For me" vs. "For Plain")
    /// - UI SafetyGate Touch ID payment dispatch (without MainActor deadlock!)
    /// - Cross-agent WorkEvidence (Antigravity, Codex, Sent Mail, GitHub PR, Plain Agent)
    /// - TaskReconciler completion detection & auto-skipping already-done tasks
    static func delegationChecks() {
        // 1. ThingsTask delegation detection: explicit assignee, tag, and title prefix
        let byAssignee = ThingsTask(id: "t1", title: "Draft sprint summary", trackedMinutes: 0, context: "Work", list: "today", notes: "", area: "Work", tags: [], assignee: "plain")
        let byTag = ThingsTask(id: "t2", title: "Organize Downloads folder", trackedMinutes: 0, context: nil, list: "today", notes: "", area: nil, tags: ["For Plain"], assignee: nil)
        let byPrefix = ThingsTask(id: "t3", title: "[Plain] Check ECN 451 exam room", trackedMinutes: 0, context: "School", list: "today", notes: "", area: "School", tags: [], assignee: nil)
        let personal = ThingsTask(id: "t4", title: "Call Mom after lecture", trackedMinutes: 0, context: nil, list: "today", notes: "", area: nil, tags: ["personal"], assignee: "me")

        check(ThingsDelegation.isDelegated(byAssignee), "p6: ThingsDelegation detects explicit assignee 'plain'")
        check(ThingsDelegation.isDelegated(byTag), "p6: ThingsDelegation detects 'For Plain' tag")
        check(ThingsDelegation.isDelegated(byPrefix), "p6: ThingsDelegation detects [Plain] title prefix")
        check(!ThingsDelegation.isDelegated(personal), "p6: ThingsDelegation ignores personal 'me' task")
        check(ThingsDelegation.cleanTitle("[Plain] Check ECN 451 exam room") == "Check ECN 451 exam room",
              "p6: ThingsDelegation.cleanTitle strips [Plain] prefix")
        check(ThingsDelegation.cleanTitle("@plain draft memo") == "draft memo",
              "p6: ThingsDelegation.cleanTitle strips @plain prefix")

        // 2. PlannerTodo JSON assignee parsing & partition("For me" vs "For Plain")
        let todoJSON: [String: Any] = [
            "id": "pt1", "title": "Summarize PR feedback", "type": "to-do", "status": "open",
            "assignee": "plain", "tags": ["work"]
        ]
        let parsed = PlannerTodo(json: todoJSON)
        check(parsed?.assignee == "plain", "p6: PlannerTodo parses assignee from Things 4 JSON")
        let personalTodo = PlannerTodo(id: "pt2", title: "Buy groceries", tags: [])
        let split = ThingsDelegation.partition([parsed!, personalTodo])
        check(split.forPlain.count == 1 && split.forPlain[0].id == "pt1", "p6: ThingsDelegation.partition puts agent task in forPlain")
        check(split.forMe.count == 1 && split.forMe[0].id == "pt2", "p6: ThingsDelegation.partition puts personal task in forMe")

        // 3. newlyDelegated skips running, done, and awaitingApproval runs
        let now = Date()
        let existing: [ThingsDelegation.Run] = [
            .init(id: "t1", title: "Draft sprint summary", context: "Work", notes: "", state: .done, startedAt: now, updatedAt: now),
            .init(id: "t2", title: "Organize Downloads folder", context: nil, notes: "", state: .awaitingApproval, startedAt: now, updatedAt: now),
        ]
        let fresh = ThingsDelegation.newlyDelegated(in: [byAssignee, byTag, byPrefix, personal], existing: existing)
        check(fresh.map(\.id) == ["t3"], "p6: ThingsDelegation.newlyDelegated returns only unhandled delegated tasks")

        // 4. Persistence roundtrip & prompt safety rules
        let saved = ThingsDelegation.upsert(existing[1])
        check(saved.contains { $0.id == "t2" && $0.state == .awaitingApproval }, "p6: ThingsDelegation.upsert persists run")
        let prompt = ThingsDelegation.prompt(for: byPrefix, now: now)
        check(prompt.contains("todo_update") && prompt.contains("Needs You") && prompt.contains("Check ECN 451 exam room"),
              "p6: ThingsDelegation.prompt includes Things 4 progress hook and safety boundary")

        // 5. Tool registration & core domain routing
        check(WrenTools.named("delegated_tasks") != nil, "p6: WrenTools registers delegated_tasks")
        check(WrenTools.named("run_delegated_task") != nil, "p6: WrenTools registers run_delegated_task")
        check(WrenTools.named("reconcile_tasks") != nil, "p6: WrenTools registers reconcile_tasks")
        check(AgentRuntime.domain(of: "delegated_tasks") == .core, "p6: delegated_tasks is in core tool domain")
        check(AgentRuntime.domain(of: "run_delegated_task") == .core, "p6: run_delegated_task is in core tool domain")
        check(AgentRuntime.domain(of: "reconcile_tasks") == .core, "p6: reconcile_tasks is in core tool domain")

        // 6. SafetyGate Touch ID payment execution (no MainActor deadlock inside sync selftest)
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("plain-p6-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let tmpDB = PlainDB(url: tmp.appendingPathComponent("plain.sqlite"))

        var policy = SafetyGate.PaymentPolicy()
        policy.enabled = true
        policy.currency = "USD"
        policy.maxPerTransactionCents = 5_000
        policy.maxDailyCents = 10_000
        policy.maxMonthlyCents = 30_000
        policy.requireBiometrics = true

        let staged = SafetyGate.stagePayment(merchant: "Vercel", amountCents: 2_000, currency: "USD",
                                             memo: "Pro plan renewal", vaultInstrumentID: "vault://card_01",
                                             policy: policy, db: tmpDB, now: now)
        if case .success(let apr) = staged {
            let prevBio = SafetyGate.biometricVerifier
            SafetyGate.biometricVerifier = { _ in true }
            let box = SyncBox<SafetyGate.GateResult?>(nil)
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                box.value = await SafetyGate.approveAndExecute(id: apr.id, authMethod: .touchID, policy: policy, db: tmpDB, now: now) { a, payload in
                    let amount = SafetyGate.formatMoney(a.amountCents ?? 0, a.currency ?? "USD")
                    let merchant = a.merchant ?? (payload["merchant"] as? String ?? "")
                    return .done("Authorized \(amount) to \(merchant)", "Payment authorized with Touch ID: \(amount) → \(merchant)")
                }
                sem.signal()
            }
            sem.wait()
            SafetyGate.biometricVerifier = prevBio
            if case .executed(let receipt)? = box.value {
                check(receipt.contains("Vercel") && receipt.contains("USD 20.00"),
                      "p5: SafetyGate commits verified Touch ID payment with receipt", receipt)
            } else {
                check(false, "p5: SafetyGate should execute verified payment", String(describing: box.value))
            }
        } else {
            check(false, "p5: SafetyGate.stagePayment should succeed for valid payment")
        }

        // 7. NeedsYouPage badge count includes awaiting delegated run
        check(NeedsYouPage.badgeCount() >= 1, "p5: NeedsYouPage.badgeCount counts awaiting delegated runs")

        // 8. Cross-agent WorkEvidence readers (Antigravity + Codex transcripts)
        let agyBrain = tmp.appendingPathComponent("agy-brain/conv-1/.system_generated/logs", isDirectory: true)
        try? fm.createDirectory(at: agyBrain, withIntermediateDirectories: true)
        let agyLog = "{\"text\":\"Finished updating the job application site and addressed Kehinde's PR comments.\"}\n"
        try? agyLog.write(to: agyBrain.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)
        let agyHits = WorkEvidence.antigravity(now.addingTimeInterval(-3600), root: tmp.appendingPathComponent("agy-brain"))
        check(agyHits.count == 1 && agyHits[0].source == "Antigravity" && agyHits[0].text.contains("Kehinde"),
              "p6: WorkEvidence.antigravity reads Antigravity transcripts", "\(agyHits)")

        let codexDir = tmp.appendingPathComponent("codex-home", isDirectory: true)
        try? fm.createDirectory(at: codexDir, withIntermediateDirectories: true)
        let codexLine = "{\"ts\":\(Int(now.timeIntervalSince1970)),\"text\":\"Completed course registration portal script and confirmed.\"}\n"
        try? codexLine.write(to: codexDir.appendingPathComponent("history.jsonl"), atomically: true, encoding: .utf8)
        let codexHits = WorkEvidence.codex(now.addingTimeInterval(-3600), root: codexDir)
        check(codexHits.count == 1 && codexHits[0].source == "Codex" && codexHits[0].text.contains("registration"),
              "p6: WorkEvidence.codex reads Codex CLI history", "\(codexHits)")

        // 9. TaskReconciler: detects Sent Mail, GitHub PR comments, Antigravity & Codex completed tasks
        let syntheticCorpus: [WorkEvidence.Hit] = [
            .init(when: now.addingTimeInterval(-1800), source: "Sent Mail", text: "Sent to Dr. Ade: ECN 451 class assignment submission"),
            .init(when: now.addingTimeInterval(-1200), source: "GitHub PR", text: "PR commented (open) rank/job-application-site: Address Kehinde's PR review comments"),
            .init(when: now.addingTimeInterval(-900), source: "Antigravity", text: "Done: fixed job application site layout and pushed PR updates"),
            .init(when: now.addingTimeInterval(-600), source: "Safari", text: "Advanced Monetary Economics lecture slides pdf"),
        ]
        let assignmentTodo = PlannerTodo(id: "r1", title: "Submit class assignment by email")
        let prTodo = PlannerTodo(id: "r2", title: "Work: Job application site & Kehinde's PR comments")
        let untouchedTodo = PlannerTodo(id: "r3", title: "Buy laundry detergent from supermarket")
        let genericOneWord = PlannerTodo(id: "r4", title: "Organise")

        let m1 = TaskReconciler.assess(assignmentTodo, against: syntheticCorpus)
        let m2 = TaskReconciler.assess(prTodo, against: syntheticCorpus)
        let m3 = TaskReconciler.assess(untouchedTodo, against: syntheticCorpus)
        let m4 = TaskReconciler.assess(genericOneWord, against: syntheticCorpus + [
            .init(when: now, source: "Ardia", text: "Done organise notes page"),
        ])

        check(m1?.confidence == .verifiedDone && (m1?.sources.contains("Sent Mail") ?? false),
              "p6: TaskReconciler marks emailed assignment as verifiedDone via Sent Mail", "\(String(describing: m1))")
        check(m2?.confidence == .verifiedDone && (m2?.sources.contains("GitHub PR") ?? false),
              "p6: TaskReconciler marks commented PR task as verifiedDone via GitHub PR + Antigravity", "\(String(describing: m2))")
        check(m3 == nil, "p6: TaskReconciler leaves unrelated open task untouched")
        check(m4 == nil, "p6: TaskReconciler never false-matches generic 1-word tasks like Organise")

        // 10. Dismissing a false positive suppresses it until newer evidence arrives
        let dismissed = [prTodo.id: now]
        check(TaskReconciler.assess(prTodo, against: syntheticCorpus, dismissed: dismissed) == nil,
              "p6: TaskReconciler respects user 'Not done' dismissal")
    }
}

private final class SyncBox<T>: @unchecked Sendable {
    var value: T
    init(_ v: T) { self.value = v }
}
